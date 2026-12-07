-- SDCoop: the inventory key while this machine's player sits in a vehicle.
-- Part of the vehicle sync: sdc_vehicles passes its pieces in (attach),
-- registers the hooks named here and runs ik.poll_tab every frame.

local log = require("sdc_log")
local util = require("sdc_util")
local ue = require("sdc_ue")
local C = require("sdc_vehcore")

local api = nil   -- sdc_vehicles' pieces (ik.attach)

-- ---------------------------------------------------------------------------
-- The inventory key in a seat (0.7.0: "the passenger cannot open the
-- inventory, the driver can"; the host sat next to a client who drove).
-- ---------------------------------------------------------------------------
-- The game (BP_PlayerCharacter): the key (IMC_General: Tab -> IA_Inventory)
-- runs InpActEvt_IA_Inventory_..._63 -> @136591 -> @108034: ToggleInventory
-- (@107882) unless IsAiming?() (IsADS? and not InMeleeStance?) or
-- UsingBinoculars? or JournalOpen? or BuildingComponent.BuildModeOn? or
-- InMeleeStance?; then the press does nothing and leaves no trace. Neither
-- that branch nor ToggleInventory looks at the vehicle. But in a vehicle an
-- aim can neither start nor end: Event_AimFirearm / Event_StopAimFirearm
-- (@115650 / @115473) and Event_MeleeAim / Event_StopMeleeAim (@133972 /
-- @133744) return while InVehicle?, and the entry's VehicleInteraction(true)
-- ends only a firearm aim (@62942 -> @3769; in melee stance IsAiming? is
-- false, @62980): an aim flag the character has in the seat stays until the
-- exit and eats every press, while the interact key (the exit, @108405 ->
-- @108525) still works.
-- The 0.7.0 logs cannot tell what met the host's presses (nothing logs the
-- host's own inventory; sdc_uiinput is client only; sdc_ctx never redirected
-- a BP_JigComponent_C call). So, for this machine's player in a seat:
--   * IA_Inventory (post): one line per press - did the game's branch run
--     ToggleInventory, the window, its five conditions, InVehicle?, Vehicle,
--     the seat, the montage. A press eaten only by an aim flag: the flag goes
--     (IsADS? through the game's own Svr_SetADS, @115946 -> @10217) and the
--     window toggles the game's way (ToggleInventory, as @107882).
--   * ToggleInventory (post) and the game's callers that close the window
--     (the key again, IA_Interact @108341, OnInteractActorOverDistance from a
--     CheckDistanceFromActor timer, AddJigWidgetToContent): a window that
--     closes within QUICK_CLOSE_S of opening in a seat gets a line naming
--     what closed it (0.7.0 client as a passenger: open 0.44 s / 0.31 s at
--     16:33:10 / 16:37:00; as the driver 34 s / 10 s at 16:52). The three
--     callers' hooks only name the cause in that line: registered with
--     config debug only.
--   * Tab itself (read on the game thread each frame while seated): a press
--     after which the IA_Inventory event never ran (the key did not reach
--     the character) gets a line; in the passenger seat, with Tab mapped to
--     IA_Inventory, no modifier, no window / menu / console / cursor up and
--     nothing the game would refuse, the window opens the game's way
--     (ToggleInventory).
local ik = {
    IA = C.CHAR_PATH .. ":InpActEvt_IA_Inventory_K2Node_EnhancedInputActionEvent_63",
    INTERACT = C.CHAR_PATH .. ":InpActEvt_IA_Interact_K2Node_EnhancedInputActionEvent_61",
    DISTANCE = C.CHAR_PATH .. ":OnInteractActorOverDistance",
    LOOT = C.CHAR_PATH .. ":AddJigWidgetToContent",
    TOGGLE = "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C:ToggleInventory",
    IA_ASSET = "/Game/Input/InventoryPlayerActions/IA_Inventory.IA_Inventory",
    MODS = { "LeftAlt", "RightAlt", "LeftShift", "RightShift", "LeftControl", "RightControl" },
    SAME_CALL_S = 0.05,     -- a caller's post-hook follows ToggleInventory's within one call
    QUICK_CLOSE_S = 1.5,
    CHECK_S = 0.4,          -- Tab: the IA_Inventory event must have run by then
    CONFIRM_S = 0.1,        -- ... and still not one tick later (a hitch: same frame)
    MAP_EVERY_S = 10,
    key_at = nil,           -- last IA_Inventory event of this machine's player
    seen = false,           -- the IA_Inventory hook ran at least once (it works)
    toggle_at = nil, opened_at = nil,
    close = nil,            -- a quick close waiting for its caller's post-hook
    tab = nil,              -- { at, yes }: Tab is mapped to IA_Inventory here
    poll = false,           -- the frame's Tab read is on (ik.maybe_seated, set by the 0.5 s tick)
}

function ik.live()
    return C.enabled() and C.S ~= nil and (C.S.role == "host" or C.S.role == "client")
end

-- This machine's player's vehicle, the vehicle and the seat name, or nil.
function ik.seat_of(ch)
    local va = ch and C.parent_vehicle(ch)
    local v = va and C.cur.by[va]
    if not (v and ue.valid(v)) then return nil, nil, nil end
    local seat
    if C.S and C.S.role == "host" then
        local st = api.vs()[va]
        seat = st and st.host_seat or "?"
    else
        local ls = api.local_seat()
        seat = (ls and ls.vaddr == va) and ls.seat or "?"
    end
    return va, v, seat
end

function ik.flags(ch)
    local bc = ue.prop(ch, "BuildingComponent")
    local f = {
        ads = ue.prop(ch, "IsADS?") == true,
        melee = ue.prop(ch, "InMeleeStance?") == true,
        binos = ue.prop(ch, "UsingBinoculars?") == true,
        journal = ue.prop(ch, "JournalOpen?") == true,
        build = ue.valid(bc) and ue.prop(bc, "BuildModeOn?") == true,
    }
    f.aiming = f.ads and not f.melee
    return f
end

-- The conditions of @108034 that are set, in the game's order.
function ik.blockers(f)
    local b = {}
    if f.aiming then b[#b + 1] = "IsAiming?()" end
    if f.binos then b[#b + 1] = "UsingBinoculars?" end
    if f.journal then b[#b + 1] = "JournalOpen?" end
    if f.build then b[#b + 1] = "BuildModeOn?" end
    if f.melee then b[#b + 1] = "InMeleeStance?" end
    return b
end

-- Only an aim (which the game cannot end in a vehicle) stops the key.
function ik.aim_only(f)
    return (f.aiming or f.melee) and not (f.binos or f.journal or f.build)
end

function ik.state(ch, f)
    local dc = ue.prop(ch, "VehicleDrivingComponent")
    local hv = ue.valid(dc) and ue.prop(dc, "Vehicle") or nil
    local m = ue.try(function() return ch:GetCurrentMontage() end)
    return string.format("IsADS?=%s InMeleeStance?=%s UsingBinoculars?=%s JournalOpen?=%s BuildModeOn?=%s InVehicle?=%s Vehicle=%s montage=%s",
        tostring(f.ads), tostring(f.melee), tostring(f.binos), tostring(f.journal), tostring(f.build),
        tostring(ue.prop(ch, "InVehicle?") == true), ue.valid(hv) and ue.short(hv) or "None",
        ue.valid(m) and ue.short(m) or "none")
end

-- The character's Jig component and whether its inventory window is open.
function ik.window(ch)
    local comp = ue.prop(ch, "BP_JigMultiplayer")
    if not ue.valid(comp) then return nil, false end
    local w = ue.prop(comp, "InventoryWidgetRef")
    return comp, ue.valid(w) and ue.try(function() return w:IsInViewport() end) == true
end

-- The aim flags off. IsADS? through the game's own server setter (@115946 ->
-- @10217: the flag and its replication; on a client the RPC reaches the
-- host). InMeleeStance? has none (the owner sets it, @1424 / @1700): set here,
-- and on the host marked for replication as the game's server does
-- (sdc_pawnstate does the same for a client's copy).
function ik.clear_aim(ch, f)
    local done = {}
    pcall(function() ch:FlushNetDormancy() end)
    if f.melee and ue.set_prop(ch, "InMeleeStance?", false) then
        done[#done + 1] = "InMeleeStance?"
        if C.S and C.S.role == "host" then
            local push = ue.find_object("/Script/Engine.Default__NetPushModelHelpers")
            if push then pcall(function() push:MarkPropertyDirtyFromRepIndex(ch, 27, FName("InMeleeStance?")) end) end
        end
    end
    if f.ads then
        ue.set_prop(ch, "IsADS?", false)
        pcall(function() ch:Svr_SetADS(false) end)
        done[#done + 1] = "IsADS?"
    end
    return #done > 0 and table.concat(done, " and ") or "nothing"
end

-- BP_JigComponent.ToggleInventory (post), this machine's player only.
function ik.on_toggle(comp_p)
    if not ik.live() then return end
    local comp = util.param(comp_p)
    if not ue.valid(comp) then return end
    local owner = ue.try(function() return comp:GetOwner() end)
    if not (ue.valid(owner) and C.locally_controlled(owner)) then return end
    local t = os.clock()
    ik.toggle_at = t
    local _, open = ik.window(owner)
    if open then
        ik.opened_at, ik.close = t, nil
        return
    end
    local since = ik.opened_at
    ik.opened_at = nil
    if not since or t - since > ik.QUICK_CLOSE_S then return end
    local va, v, seat = ik.seat_of(owner)
    if not va then return end
    ik.close = { at = t, open_for = t - since, who = api.char_label(owner), seat = seat, vname = ue.short(v),
                 cause = C.applying > 0 and "this module" or nil }
    ue.delay("veh-invclose", 100, ik.report_close)
end

function ik.report_close()
    local c = ik.close
    ik.close = nil
    if not c then return end
    local fn = c.key and log.info or log.warn
    fn("vehicles: inventory: the window of %s (%s seat of %s) closed %.2f s after it opened, by %s",
        c.who, tostring(c.seat), c.vname, c.open_for,
        c.cause or (ik.callers_on and "no caller seen (not the inventory or interact key, no distance check, no loot / trade window)"
            or "a caller not watched (not the inventory key; the interact key / distance check / loot window hooks are on with config debug only)"))
end

-- Post-hooks of the game's functions that call ToggleInventory: the caller of
-- a quick close (its post-hook runs right after ToggleInventory's).
function ik.caller(what)
    return function(self_p, a1)
        local c = ik.close
        if not c or c.cause or os.clock() - c.at > ik.SAME_CALL_S then return end
        local ch = C.hook_self(self_p)
        if not (ch and C.locally_controlled(ch)) then return end
        if what == "distance" then
            local by = util.param(a1)
            c.cause = string.format("the 3 m distance check of %s (CheckDistanceFromActor -> OnInteractActorOverDistance: the window of a container / body / vehicle storage closes once its player is 3 m from where it opened it - in a moving car at once)",
                ue.valid(by) and ue.short(by) or "?")
        elseif what == "interact" then
            c.cause = "the interact key (IA_Interact @108341: the game closes an open inventory first)"
        else
            c.cause = "a loot / trade window (AddJigWidgetToContent toggles the inventory first)"
        end
    end
end

-- InpActEvt_IA_Inventory_K2Node_EnhancedInputActionEvent_63 (post): the
-- game's branch has run (ToggleInventory inside it, or nothing).
function ik.on_key(self_p)
    if C.applying > 0 or not ik.live() then return end
    local ch = C.hook_self(self_p)
    if not (ch and C.locally_controlled(ch)) then return end
    local t = os.clock()
    ik.key_at, ik.seen = t, true
    local toggled = ik.toggle_at ~= nil and t - ik.toggle_at <= ik.SAME_CALL_S
    local c = ik.close
    if toggled and c and not c.cause and t - c.at <= ik.SAME_CALL_S then
        c.cause, c.key = "the inventory key again", true
    end
    local va, v, seat = ik.seat_of(ch)
    if not va and ue.prop(ch, "InVehicle?") ~= true then return end
    api.stats.inv_keys = api.stats.inv_keys + 1
    local who = api.char_label(ch)
    local where = va and string.format("the %s seat of %s", tostring(seat), ue.short(v)) or "no seat (InVehicle? set)"
    local f = ik.flags(ch)
    local comp, open = ik.window(ch)
    if toggled then
        log.info("vehicles: inventory key: %s in %s: the game's branch ran ToggleInventory -> window %s (%s)",
            who, where, open and "open" or "closed", ik.state(ch, f))
        return
    end
    local b = ik.blockers(f)
    if #b == 0 then
        log.warn("vehicles: inventory key: %s in %s: the game's branch (@108034) ran no ToggleInventory although none of its conditions is set (window %s, Jig component %s; %s)",
            who, where, open and "open" or "closed", comp and "ok" or "MISSING", ik.state(ch, f))
        return
    end
    if not (va and comp and ik.aim_only(f)) then
        log.warn("vehicles: inventory key: %s in %s: the game ate the key (@108034: %s) - left as the game has it (%s)",
            who, where, table.concat(b, ", "), ik.state(ch, f))
        return
    end
    local cleared = ik.clear_aim(ch, f)
    C.apply(function() comp:ToggleInventory() end)
    local _, now_open = ik.window(ch)
    api.stats.inv_fixed = api.stats.inv_fixed + 1
    log.warn("vehicles: inventory key: %s in %s: the game ate the key (@108034: %s), an aim it cannot end in a vehicle (its stop steps return while InVehicle?, @115473 / @133744): %s cleared, the window toggled the game's way (ToggleInventory, as @107882) -> window %s (%s)",
        who, where, table.concat(b, ", "), cleared, now_open and "open" or "closed", ik.state(ch, ik.flags(ch)))
end

-- Tab mapped to IA_Inventory for this player (the settings can remap keys):
-- true / false / nil (cannot tell).
function ik.tab_mapped()
    local t = os.clock()
    if ik.tab and t - ik.tab.at < ik.MAP_EVERY_S then return ik.tab.yes end
    local yes = nil
    local ia = ue.find_object(ik.IA_ASSET)
    if ia then
        for _, ss in ipairs(ue.find_all("EnhancedInputLocalPlayerSubsystem")) do
            local keys = ue.valid(ss) and ue.try(function() return ss:QueryKeysMappedToAction(ia) end) or nil
            if keys then
                local found = false
                local ok = pcall(function()
                    keys:ForEach(function(_, e)
                        local k = e:get()
                        if ue.str(k and k.KeyName) == "Tab" then found = true end
                    end)
                end)
                if ok then yes = found end
                break
            end
        end
    end
    ik.tab = { at = t, yes = yes }
    return yes
end

function ik.modifier(pc)
    for _, k in ipairs(ik.MODS) do
        if ue.try(function() return pc:IsInputKeyDown({ KeyName = FName(k) }) end) == true then return k end
    end
    return nil
end

function ik.console_open()
    for _, c in ipairs(ue.find_all("Console")) do
        local s = ue.str(ue.prop(c, "ConsoleState"))
        if s ~= "" and s ~= "None" then return true end
    end
    return false
end

-- What else holds the screen: a game window (sdc_uiinput's list, the
-- inventory included), the co-op panel, the console.
function ik.screen_busy()
    local ui = package.loaded["sdc_uiinput"]
    local open = type(ui) == "table" and type(ui.game_ui_open) == "function" and ue.try(ui.game_ui_open) or nil
    if open then return open end
    local panel = package.loaded["sdc_ui"]
    if type(panel) == "table" and panel.open == true then return "the co-op panel" end
    if ik.console_open() then return "the console" end
    return nil
end

-- Tab pressed while this machine's player sits (ik.poll_tab, game thread).
function ik.on_tab()
    if not ik.live() then return end
    local lp = ue.local_pawn()
    local va = lp and ik.seat_of(lp)
    if not va then return end
    local t = os.clock()
    -- the game may have run the event before this callback: it counts too
    if ik.key_at and t - ik.key_at <= ik.CHECK_S then return end
    local pc = ue.local_pc()
    local press = { at = t, va = va, mod = pc and ik.modifier(pc) or nil }
    ue.delay("veh-invtab", math.floor(ik.CHECK_S * 1000), function() ik.check_tab(press, false) end)
end

function ik.check_tab(press, confirm)
    if ik.key_at and ik.key_at >= press.at - ik.CHECK_S then return end
    local lp = ue.local_pawn()
    local va, v, seat = ik.seat_of(lp)
    if not va or va ~= press.va then return end
    if not confirm then
        ue.delay("veh-invtab2", math.floor(ik.CONFIRM_S * 1000), function() ik.check_tab(press, true) end)
        return
    end
    api.stats.inv_lost = api.stats.inv_lost + 1
    local pc = ue.local_pc()
    local comp, open = ik.window(lp)
    local f = ik.flags(lp)
    local b = ik.blockers(f)
    local busy = ik.screen_busy()
    local cursor = pc ~= nil and ue.prop(pc, "bShowMouseCursor") == true
    local mapped = ik.tab_mapped()
    local why
    if seat ~= "passenger" then why = "not the passenger seat"
    elseif not ik.seen then why = "the IA_Inventory hook has not run once yet"
    elseif mapped ~= true then why = mapped == false and "Tab is not the inventory key here" or "the inventory key mapping is unknown"
    elseif press.mod then why = press.mod .. " was held"
    elseif open or busy then why = (busy or "the inventory window") .. " is open"
    elseif cursor then why = "the mouse cursor is on (some UI holds the input)"
    elseif #b > 0 and not ik.aim_only(f) then why = "the game would refuse it (" .. table.concat(b, ", ") .. ")"
    elseif not comp then why = "no Jig component"
    end
    local did = "left as it is (" .. tostring(why) .. ")"
    if not why then
        local cleared = (#b > 0) and ik.clear_aim(lp, f) or nil
        C.apply(function() comp:ToggleInventory() end)
        local _, now_open = ik.window(lp)
        api.stats.inv_fixed = api.stats.inv_fixed + 1
        did = string.format("%sthe window opened the game's way (ToggleInventory, as @107882) -> window %s",
            cleared and (cleared .. " cleared, ") or "", now_open and "open" or "closed")
    end
    log.warn("vehicles: inventory key: Tab pressed while %s sits in the %s seat of %s, but the game's IA_Inventory event did not run within %.1f s (the key never reached the character's input; Tab mapped to the inventory=%s, cursor=%s, screen=%s, %s): %s",
        api.char_label(lp), tostring(seat), ue.short(v), ik.CHECK_S + ik.CONFIRM_S, tostring(mapped), tostring(cursor),
        busy or "free", ik.state(lp, f), did)
end

-- Tab is read on the game thread, every frame while this machine's player may
-- sit. No UE4SS key bind: UE4SS runs those on its own thread, while the game
-- thread runs native hooks that take no lock. Lua on both threads at once
-- broke the shared Lua registry. That was the 0.7.1 host crashes (lua_rawgeti /
-- luaH_getint while wrapping a hook param); they began with this Tab bind.
-- Gate from Lua state only (no engine call), read by the 0.5 s tick into
-- ik.poll (a seat taken shows within 0.5 s); a stale seat only costs one key
-- read a frame: on_tab checks the real seat.
function ik.maybe_seated()
    if not ik.live() then return false end
    if C.S.role == "host" then
        for _, st in pairs(api.vs()) do
            if st.host_seat then return true end
        end
        return false
    end
    return api.local_seat() ~= nil
end

-- The 0.5 s tick: the frame's Tab read on or off.
function ik.set_poll(on)
    if ik.poll and not on then ik.tab_down = false end
    ik.poll = on == true
end

function ik.poll_tab()
    local pc = ue.local_pc()
    if not pc then return end
    if not ik.TAB_KEY then ik.TAB_KEY = { KeyName = FName("Tab") } end
    local down = ue.try(function() return pc:IsInputKeyDown(ik.TAB_KEY) end) == true
    if down and not ik.tab_down then ik.on_tab() end
    ik.tab_down = down
    -- the seat key and a parked car's hold (sdc_vehicles)
    api.frame(pc)
end

-- sdc_vehicles' pieces: stats, vs() (the host's vehicle records),
-- local_seat() (a client's own seat), char_label(ch), frame(pc) (the seat
-- key's share of the frame).
function ik.attach(a) api = a end

return ik
