-- SDCoop: the emote wheel (config emote_wheel, emote_key).
--
-- Hold the key (G on foot), point with the mouse, let go: the character plays
-- the emote and the other players see it. Nothing in single player, in a
-- vehicle, while down, dead, aiming, building, swimming or with a window open.
-- G is also vehicle_seat_key: that one works only for a passenger, the wheel
-- only on foot, so both keep the same key.
--
-- The wheel is the game's own (UMG_RadialMenu_C, the widget inside the Z
-- menu's UI_RadialMenu) with our words in its sectors, opened the way
-- BP_PlayerCharacter does it (@48993..49200, @48031..48503: visible,
-- cursor to the centre, SetInputMode_GameAndUIEx; back: GameOnly).
-- UpdateInput every frame, Index = the sector (-1 = the middle: nothing).
--
-- Emotes play pieces of the game's own animations (LIST; an own animation
-- later is one more row) in the character's two slots: "UpperBody" (the legs
-- stay free: it can walk) and "DefaultSlot" (the whole body). A pose is held
-- or a piece goes back and forth, with soft ends. Each machine plays them
-- itself on its copy of the character:
--   client -> host   EMOTE|name            (name "stop" ends one)
--   host -> clients  EMOTE|player id|name  (those within RANGE)
-- An emote without an end (LIST: no secs) is told again every AGAIN_S, and a
-- copy nobody announces for KEEP_S ends it.
-- What is in the hand (book, bottle) is only a picture: a mesh on the hand
-- socket as the game's own item use puts it (@63550..64045); no item is
-- used up and no function of item use is called. The weapon in hand is not
-- drawn meanwhile (this machine only shows it again itself).
--
-- Sitting is the game's own state ("Sitting?", its key Hyphen; Jump gets up,
-- @57401 / @58105..58795). The game plays that pose on the player's own
-- machine only. So "sit" presses the game's own key function, and whoever
-- sits (by the wheel or by the game's key) is announced:
--   client -> host   EMOSIT|1 / EMOSIT|0
--   host -> clients  EMOSIT|player id|1 / 0
-- again every SIT_EVERY_S (a player who came later or lost one sees it), and
-- a copy nobody announces for SIT_KEEP_S gets up.

local log = require("sdc_log")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local net = require("sdc_net")
local ctx = require("sdc_ctx")
local W = require("sdc_widgets")
local i18n = require("sdc_i18n")
local appearance = require("sdc_appearance")
local items = require("sdc_items")

local M = { stats = { opened = 0, played = 0, sent = 0, shown = 0, relayed = 0, dropped = 0, missing = 0 } }
local S = nil
local addr = ctx.addr
local clock = os.clock

local ANIMS = "/Game/Character/Anims/"
local ITEMS = ANIMS .. "Interaction/Items/"
local POLY = "/Game/PolygonFiles/"
local function asset(path) return path .. "." .. path:match("[^/]+$") end

-- name: the message's word; clip: the animation, played from `from` (0);
-- a, b: then it goes back and forth between these seconds (a == b: held);
-- without them once to its end. Both stay 0.3 s off the clip's ends, where the
-- engine would fade it out (a held one may be nearer).
-- secs: ended after that long; none = until the player ends it.
-- full = the whole body plays (walking ends it).
-- mesh / hand / rot / off: the picture in the hand (the game's data assets:
-- DA_Cigarette, ContextReadBook, DA_WaterBottle)
local LIST = {
    { name = "sit" },
    { name = "kneel", clip = asset(ANIMS .. "Chr_PettingDog"), a = 2.0, b = 5.0, rate = 0.7, full = true },
    { name = "smoke", clip = asset(ITEMS .. "Chr_LightingCigarette"), a = 1.8, b = 2.9, rate = 0.6,
      mesh = asset(POLY .. "PolygonGangWarfare/Meshes/Props/SM_Prop_Cigarette_01") },
    { name = "read", clip = asset(ITEMS .. "Chr_ReadingBook"), a = 1.0, b = 1.9, rate = 0.4,
      mesh = asset(POLY .. "PolygonMilitary/Meshes/Items/SM_Item_Book_01"), hand = "ItemBook_HandR" },
    { name = "drink", clip = asset(ITEMS .. "Chr_DrinkingFromBottle"),
      mesh = asset(POLY .. "PolygonApocalypse/Meshes/Items/SM_Item_Bottle_01"), off = { X = 0, Y = 5, Z = 0 } },
}
local BY_NAME = {}
for _, e in ipairs(LIST) do BY_NAME[e.name] = e end

local FLOOR = asset(ANIMS .. "Interaction/Chr_SittingFloor_Montage")
local SIT_FN = "InpActEvt_IA_SitDown_K2Node_EnhancedInputActionEvent_7"
local WHEEL_CLASS = "/Game/UI/RadialMenu/GenericRadialMenus/UMG/UMG_RadialMenu.UMG_RadialMenu_C"
local WHEEL_MAT = "/Game/UI/RadialMenu/GenericRadialMenus/Materials/M_RadialMenu_Inst1.M_RadialMenu_Inst1"
local FONT_PATH = "/Game/UI/Fonts/Montserrat-Bold_Font.Montserrat-Bold_Font"
local MESH_COMPONENT = "/Script/Engine.StaticMeshComponent"

local VIS_COLLAPSED, VIS_HIT_TEST_INVISIBLE = 1, 3
local MOVE_NONE, MOVE_WALKING = 0, 1
local ZORDER = 60
local WHEEL_PX = 600            -- the Z menu's size
local RANGE = 10000             -- 100 m
local SIT_EVERY_S, SIT_KEEP_S = 3, 10
local RATE_S = 0.4              -- host: one emote of a player at most this often
local MOVED_CM_S = 60           -- a whole-body emote ends when its player walks
local BLEND_S = 0.3
local AGAIN_S, KEEP_S = 3, 10   -- an emote without an end: told again / forgotten
local TEXT = { R = 1, G = 1, B = 1, A = 0.75 }
local PICKED = { R = 1, G = 1, B = 1, A = 1 }

local ui = { failed = 0 }
local st = {}                   -- key, allowed, open, the own sitting
local acts = {}                 -- [character address] = the emote it plays here: { e, pawn, inst, m, dir, at, until_at, comp, guns }
local freed = {}                -- host: [character address] = { mesh, why = {} }: a client's copy that poses by itself
local sitting = {}              -- [player id] = { at, a, posed } (the other players here)
local last_from = {}            -- host: [controller address] = { at, playing, sit_at }

local function reset_state(why)
    ui = { failed = ui.failed or 0 }
    st = { key_name = nil, was_down = true }
    acts, freed, sitting, last_from = {}, {}, {}, {}
end
reset_state()

-- ---------------------------------------------------------------------------
-- What the character can do now
-- ---------------------------------------------------------------------------

local function on() return cfg.get("emote_wheel") ~= false end
local function coop() return S ~= nil and (S.role == "host" or S.role == "client") end
local function T(name) return i18n.T("emote_" .. name) end

local function yes(o, prop) return ue.prop(o, prop) == true end
local function calls(o, fn) return ue.valid(o) and ue.try(function() return o[fn](o) end) == true end

local function down(pawn)
    local d = package.loaded["sdc_down"]
    if type(d) ~= "table" or type(d.is_down) ~= "function" then return false end
    local ok, v = pcall(d.is_down, pawn)
    return ok and v == true
end

-- nil, or why this machine's character cannot do an emote now.
local function refused(pawn)
    if not ue.valid(pawn) then return "no character" end
    if yes(pawn, "PlayerDead?") then return "dead" end
    if yes(pawn, "InVehicle?") then return "in a vehicle" end
    if down(pawn) then return "down" end
    local pose = package.loaded["sdc_down_pose"]
    if type(pose) == "table" and pose.frozen == true then return "reviving" end
    if yes(pawn, "IsADS?") or yes(pawn, "UsingBinoculars?") then return "aiming" end
    if yes(ue.prop(pawn, "BuildingComponent"), "BuildModeOn?") then return "building" end
    if yes(ue.prop(pawn, "FishingComponent"), "CurrentlyFishing?") then return "fishing" end
    if yes(ue.prop(pawn, "PhotoModeComponent"), "UsingPhotoMode?") then return "photo mode" end
    local cmc = ue.prop(pawn, "CharacterMovement")
    if calls(cmc, "IsSwimming") or calls(cmc, "IsFalling") then return "not on the ground" end
    return nil
end

-- nil, or what else holds the screen or the keyboard.
local function screen_busy(pc)
    if ue.in_main_menu() then return "menu" end
    if yes(pc, "bShowMouseCursor") then return "a window" end
    local chat = package.loaded["sdc_chat"]
    if type(chat) == "table" and type(chat.is_open) == "function" then
        local ok, open = pcall(chat.is_open)
        if ok and open == true then return "chat" end
    end
    local panel = package.loaded["sdc_ui"]
    if type(panel) == "table" and panel.open == true then return "panel" end
    return nil
end

local function current_montage(pawn)
    local m = ue.try(function() return pawn:GetCurrentMontage() end)
    return ue.valid(m) and m or nil
end

local function is_playing(pawn, path)
    local m = current_montage(pawn)
    return m ~= nil and ue.short(m) == path:match("[^.]+$")
end

local function other_by_id(id)
    for _, p in ipairs(ue.player_chars() or {}) do
        if ue.valid(p) and appearance.player_id(p) == id
            and ue.try(function() return p:IsLocallyControlled() end) ~= true then return p end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Playing an emote on a character of this machine
-- ---------------------------------------------------------------------------

-- `may_load`: only this player's own choice may wait for the disk; a message
-- never does (sdc_ue.loaded_asset).
local function get_asset(path, may_load)
    local o = ue.loaded_asset(path, "emotes")
    if ue.valid(o) or not may_load then return o end
    local ok, loaded = ue.load_asset(path, "emotes")
    return ok and ue.valid(loaded) and loaded or nil
end

-- The host's copy of a client poses only when a move of the client comes in,
-- and one that stands sends few or none: an emote would jerk or stand still.
-- That is switched off as long as somebody (`why`: emote, sit) needs it.
local function free_pose(pawn, why, want)
    local a = addr(pawn)
    local f = freed[a]
    if want then
        if S.role ~= "host" then return end
        if not f then
            local mesh = ue.prop(pawn, "Mesh")
            if not ue.valid(mesh) or not yes(mesh, "bOnlyAllowAutonomousTickPose") then return end
            f = { mesh = mesh, why = {} }
            freed[a] = f
            ue.set_prop(mesh, "bOnlyAllowAutonomousTickPose", false)
        end
        f.why[why] = true
    elseif f then
        f.why[why] = nil
        if next(f.why) == nil then
            freed[a] = nil
            if ue.valid(f.mesh) then ue.set_prop(f.mesh, "bOnlyAllowAutonomousTickPose", true) end
        end
    end
end

local function each(list, fn)
    if list == nil then return end
    if type(list) == "table" then
        for _, e in pairs(list) do
            if type(e) == "userdata" then e = ue.try(function() return e:get() end) or e end
            fn(e)
        end
    else
        pcall(function() list:ForEach(function(_, e) fn(e:get()) end) end)
    end
end

-- The weapon in hand (and what is mounted on it) not drawn during an emote:
-- its parts, each on its own. Not the actor's bHidden: that is replicated,
-- and sdc_items shows another player's hidden item again. Only parts drawn
-- before are noted and shown again, the same ones: the player may have
-- another weapon in hand by then.
local function hide_guns(pawn)
    local out, seen = {}, {}
    local slot = ue.str(ue.try(function() return ue.prop(pawn, "BP_JigHelperComp").ActiveWeapon.TagName end))
    if slot == nil or slot == "" or slot == "None" then return out end
    local cls = ue.find_object("/Script/Engine.PrimitiveComponent")
    local function hide(o)
        if not ue.valid(o) or seen[addr(o)] then return end
        seen[addr(o)] = true
        each(ue.try(function() return o:K2_GetComponentsByClass(cls) end), function(c)
            if ue.valid(c) and ue.prop(c, "bHiddenInGame") == false
                and pcall(function() c:SetHiddenInGame(true, false) end) then out[#out + 1] = c end
        end)
        local kids, on_it = {}, {}
        pcall(function() o:GetAllChildActors(kids, true) end)
        pcall(function() o:GetAttachedActors(on_it, true, true) end)
        each(kids, hide)
        each(on_it, hide)
    end
    for _, it in pairs(ue.try(function() return items.equipped_of(pawn) end) or {}) do
        if it.slot == slot then hide(it.actor) end
    end
    return out
end

local function hold(pawn, mesh, e)
    local cls = ue.find_object(MESH_COMPONENT)
    local body = ue.prop(pawn, "Mesh")
    if not (ue.valid(mesh) and cls and ue.valid(body)) then return nil end
    local tf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 },
                 Scale3D = { X = 1, Y = 1, Z = 1 } }
    local ok, comp = pcall(function() return pawn:AddComponentByClass(cls, false, tf, false) end)
    if not ok or not ue.valid(comp) then
        log.err_throttled("emotes.prop", "emotes: no mesh for the hand: %s", tostring(comp))
        return nil
    end
    pcall(function() comp:SetCollisionEnabled(0) end)
    pcall(function() comp:SetStaticMesh(mesh) end)
    pcall(function() comp:K2_AttachToComponent(body, FName(e.hand or "Item_HandR"), 0, 0, 0, true) end)
    if e.rot or e.off then
        tf.Rotation = e.rot or tf.Rotation
        tf.Translation = e.off or tf.Translation
        tf.Scale3D = e.scale or tf.Scale3D
        pcall(function() comp:K2_AddLocalTransform(tf, false, {}, false) end)
    end
    return comp
end

local function show_prop(pawn, e, may_load)
    return e.mesh and hold(pawn, get_asset(e.mesh, may_load), e) or nil
end

local function playing(act)
    return act ~= nil and ue.valid(act.pawn) and ue.valid(act.inst) and ue.valid(act.m)
        and ue.try(function() return act.inst:Montage_IsActive(act.m) end) == true
end

-- Ends an emote here: the animation fades out, the hand and the weapon as
-- before. `next_one`: another emote follows at once, the weapon stays hidden
-- (returned).
local function end_act(a, next_one)
    local act = acts[a]
    if not act then return nil end
    acts[a] = nil
    if playing(act) then pcall(function() act.inst:Montage_Stop(BLEND_S, act.m) end) end
    if ue.valid(act.comp) and ue.valid(act.pawn) then
        pcall(function() act.comp:K2_DestroyComponent(act.pawn) end)
    end
    if next_one then return act.guns end
    for _, c in ipairs(act.guns or {}) do
        if ue.valid(c) then pcall(function() c:SetHiddenInGame(false, false) end) end
    end
    if ue.valid(act.pawn) then free_pose(act.pawn, "emote", false) else freed[a] = nil end
end

-- true when it plays
local function play_on(pawn, e, may_load)
    local clip = get_asset(e.clip, may_load)
    local inst = ue.try(function() return ue.prop(pawn, "Mesh"):GetAnimInstance() end)
    if not ue.valid(clip) or not ue.valid(inst) then
        M.stats.missing = M.stats.missing + 1
        return false
    end
    local a, now = addr(pawn), clock()
    local ok, m = pcall(function()
        return inst:PlaySlotAnimationAsDynamicMontage(clip, FName(e.full and "DefaultSlot" or "UpperBody"),
            BLEND_S, BLEND_S, e.a and e.a == e.b and 0.0 or 1.0, 1, -1.0, e.from or 0.0)
    end)
    if not ok or not ue.valid(m) then
        log.err_throttled("emotes.play", "emotes: %s did not play: %s", e.name, tostring(m))
        end_act(a)
        return false
    end
    local guns = end_act(a, true)
    local act = { e = e, pawn = pawn, inst = inst, m = m, at = now, until_at = e.secs and now + e.secs or nil }
    acts[a] = act
    free_pose(pawn, "emote", true)
    act.guns = guns or hide_guns(pawn)
    act.comp = show_prop(pawn, e, may_load)
    return true
end

-- Every frame while something plays: a piece of a clip goes back and forth.
local function step_acts()
    for _, act in pairs(acts) do
        local e = act.e
        if e.a and e.a < e.b and ue.valid(act.inst) and ue.valid(act.m) then
            local at = ue.try(function() return act.inst:Montage_GetPosition(act.m) end)
            local dir = nil
            if type(at) == "number" then
                if act.dir ~= -1 and at >= e.b then dir = -1
                elseif (act.dir == -1 and at <= e.a) or (act.dir == nil and at >= e.a) then dir = 1 end
            end
            if dir and dir ~= act.dir then
                act.dir = dir
                pcall(function() act.inst:Montage_SetPlayRate(act.m, dir * e.rate) end)
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Network
-- ---------------------------------------------------------------------------

local function near_pcs(pawn, except)
    local snd = package.loaded["sdc_ownsounds"] or require("sdc_ownsounds")
    return (snd.pcs_near(S.remote_pcs, ue.location(pawn), RANGE, except))
end

-- Host: a player's emote / sitting to the clients around.
local function relay(kind, pawn, word, except)
    local id = appearance.player_id(pawn)
    if not id then return end
    for _, pc in ipairs(near_pcs(pawn, except)) do
        net.send_to(pc, kind, tostring(id), word)
        M.stats.relayed = M.stats.relayed + 1
    end
end

local function announce(kind, pawn, word)
    M.stats.sent = M.stats.sent + 1
    if S.role == "client" then
        net.send_to_host(kind, word)
    else
        relay(kind, pawn, word, nil)
    end
end

local function show_emote(pawn, word)
    if not ue.valid(pawn) or yes(pawn, "PlayerDead?") then return end
    local a = addr(pawn)
    if word == "stop" then end_act(a) return end
    local e, act = BY_NAME[word], acts[addr(pawn)]
    if act and act.e == e and not e.secs and e.a and playing(act) then
        act.at = clock()                       -- told again
        return
    end
    if play_on(pawn, e, false) then
        M.stats.shown = M.stats.shown + 1
        if M.stats.shown <= 5 then log.info("emotes: %s plays %s here", ue.short(pawn), word) end
    end
end

local function known(word) return word == "stop" or (BY_NAME[word] ~= nil and BY_NAME[word].clip ~= nil) end

local function on_emote(f, pc)
    if not coop() or not on() then return end
    if S.role == "client" then
        local id = tonumber(f[1])
        if id and known(f[2]) then show_emote(other_by_id(math.floor(id)), f[2]) end
        return
    end
    local pawn = ue.pawn_of(pc)
    if not ue.valid(pawn) or not known(f[1]) then
        M.stats.dropped = M.stats.dropped + 1
        return
    end
    local a, now = addr(pc), clock()
    local r = last_from[a] or { at = -100 }
    last_from[a] = r
    if (f[1] == "stop" and not r.playing) or (f[1] ~= "stop" and now - r.at < RATE_S) then
        M.stats.dropped = M.stats.dropped + 1
        return
    end
    r.playing = f[1] ~= "stop"
    if r.playing then r.at = now end
    show_emote(pawn, f[1])
    relay("EMOTE", pawn, f[1], pc)
end

-- The other players' sitting pose (the tick holds it).
local function note_sit(id, word)
    if word == "1" then
        local s = sitting[id]
        if not s then
            s = {}
            sitting[id] = s
            log.info("emotes: player %d sits down", id)
        end
        s.at = clock()
    elseif sitting[id] then
        sitting[id].at = -1e9
    end
end

local function on_sit(f, pc)
    if not coop() or not on() then return end
    if S.role == "client" then
        local id = tonumber(f[1])
        if id and (f[2] == "0" or f[2] == "1") then note_sit(math.floor(id), f[2]) end
        return
    end
    if f[1] ~= "0" and f[1] ~= "1" then return end
    local pawn = ue.pawn_of(pc)
    local id = ue.valid(pawn) and appearance.player_id(pawn) or nil
    if not id then return end
    -- (one dropped here comes again within SIT_EVERY_S)
    local a, now = addr(pc), clock()
    local r = last_from[a] or { at = -100 }
    last_from[a] = r
    if now - (r.sit_at or -100) < RATE_S then
        M.stats.dropped = M.stats.dropped + 1
        return
    end
    r.sit_at = now
    note_sit(id, f[1])
    relay("EMOSIT", pawn, f[1], pc)
end

-- ---------------------------------------------------------------------------
-- This player's emotes
-- ---------------------------------------------------------------------------

-- The game's own key function first (its checks, its regeneration); a game
-- version without it: the same steps here.
local function toggle_sit(pawn)
    local was = yes(pawn, "Sitting?")
    if not was then
        if acts[addr(pawn)] then
            end_act(addr(pawn))
            announce("EMOTE", pawn, "stop")
        end
        pcall(function() pawn[SIT_FN](pawn, {}, 0.0, 0.0, nil) end)
        if yes(pawn, "Sitting?") then return true end
        if refused(pawn) or yes(pawn, "Sprinting?") or yes(pawn, "CrouchSprinting?") or current_montage(pawn) then
            return false
        end
    end
    local cmc, floor = ue.prop(pawn, "CharacterMovement"), get_asset(FLOOR, true)
    if not (ue.valid(cmc) and ue.valid(floor)) then return false end
    if was then
        pcall(function() pawn:StopAnimMontage(floor) end)
        pcall(function() cmc:SetMovementMode(MOVE_WALKING, 0) end)
    else
        pcall(function() cmc:DisableMovement() end)
        pcall(function() pawn:PlayAnimMontage(floor, 1.0, FName("None")) end)
    end
    ue.set_prop(pawn, "Sitting?", not was)
    return true
end

-- An emote without an end, chosen again: it ends.
local function do_emote(e)
    local pawn = ue.local_pawn()
    local why = refused(pawn)
    local act = not why and acts[addr(pawn)] or nil
    if not why and e.name ~= "sit" then
        if yes(pawn, "Sitting?") then why = "sitting"
        elseif current_montage(pawn) and not playing(act) then why = "busy" end
    end
    if why then
        log.info("emotes: %s not played: %s", e.name, why)
        return false
    end
    if e.name == "sit" then return toggle_sit(pawn) end
    if act and act.e == e and e.a and not e.secs and playing(act) then
        end_act(addr(pawn))
        announce("EMOTE", pawn, "stop")
        return true
    end
    if not play_on(pawn, e, true) then
        log.info("emotes: %s did not play", e.name)
        return false
    end
    M.stats.played = M.stats.played + 1
    log.info("emotes: this player plays %s", e.name)
    announce("EMOTE", pawn, e.name)
    return true
end

-- ---------------------------------------------------------------------------
-- The wheel
-- ---------------------------------------------------------------------------

local function set_color(t, c)
    pcall(function() t:SetColorAndOpacity({ SpecifiedColor = c, ColorUseRule = 0 }) end)
end

local function label(tree, text)
    local t = W.new("TextBlock", tree)
    pcall(function()
        local f = t.Font
        local fo = ue.find_object(FONT_PATH)
        if fo then
            f.FontObject = fo
            f.TypefaceFontName = FName("Default")
        end
        f.Size = 15
        t:SetFont(f)
    end)
    set_color(t, TEXT)
    pcall(function() t:SetShadowOffset({ X = 1, Y = 1 }) end)
    pcall(function() t:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.8 }) end)
    t:SetText(FText(text))
    return t
end

local function build(pc)
    local cls = get_asset(WHEEL_CLASS, true)
    local wbl = ue.widget_lib()
    if not (ue.valid(cls) and wbl) then error("the game's wheel is not there") end
    local w = StaticConstructObject(W.umg("UserWidget"), ue.game_instance())
    if not ue.valid(w) then error("cannot construct UMG.UserWidget") end
    local tree = StaticConstructObject(W.umg("WidgetTree"), w)
    if not ue.valid(tree) then error("cannot construct UMG.WidgetTree") end
    w.WidgetTree = tree
    local canvas = W.new("CanvasPanel", tree)
    tree.RootWidget = canvas
    local wheel = wbl:Create(pc, cls, pc)
    if not ue.valid(wheel) then error("the game's wheel was not created") end
    ue.set_prop(wheel, "Segments", #LIST)
    ue.set_prop(wheel, "ItemOffsetRadius", 165.0)
    ue.set_prop(wheel, "MouseDeadzone", 0.05)
    ue.set_prop(wheel, "AutoCenterMouse", false)   -- Construct would move the cursor while it is built
    local mat = get_asset(WHEEL_MAT, true)
    if ue.valid(mat) then ue.set_prop(wheel, "MaterialBase", mat) end
    local slot = canvas:AddChildToCanvas(wheel)
    slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    slot:SetAlignment({ X = 0.5, Y = 0.5 })
    slot:SetPosition({ X = 0, Y = 0 })
    slot:SetSize({ X = WHEEL_PX, Y = WHEEL_PX })
    w:AddToViewport(ZORDER)
    local texts = {}
    for i, e in ipairs(LIST) do
        texts[i] = label(tree, T(e.name))
        wheel:AddChildToRadialMenu(texts[i], {})
    end
    w:SetVisibility(VIS_COLLAPSED)
    ui = { failed = ui.failed, w = w, wheel = wheel, texts = texts, lang = i18n.language() }
    log.info("emotes: the wheel is built (%d emotes)", #LIST)
end

local function ensure_wheel(pc)
    if ue.valid(ui.w) and ue.valid(ui.wheel) then
        -- the game's RemoveAllWidgets (a death) takes it off the screen
        if not calls(ui.w, "IsInViewport") then pcall(function() ui.w:AddToViewport(ZORDER) end) end
        if ui.lang ~= i18n.language() then
            ui.lang = i18n.language()
            for i, e in ipairs(LIST) do pcall(function() ui.texts[i]:SetText(FText(T(e.name))) end) end
        end
        return true
    end
    if ui.failed >= 3 then return false end
    local ok, err = pcall(build, pc)
    if ok then return true end
    ui = { failed = ui.failed + 1 }
    log.err("emotes: the wheel was not built (%d/3): %s", ui.failed, tostring(err))
    return false
end

local function open_wheel(pc)
    if not ensure_wheel(pc) then return end
    pcall(function() ui.wheel:SetIndex(-1) end)
    ui.picked = nil
    for _, t in ipairs(ui.texts) do set_color(t, TEXT) end
    ui.w:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    local wbl = ue.widget_lib()
    pcall(function() wbl:SetInputMode_GameAndUIEx(pc, ui.w, 2, false, false) end)
    pcall(function()
        local v = ue.find_object("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportSize(pc)
        pc:SetMouseLocation(math.floor(v.X / 2), math.floor(v.Y / 2))
    end)
    st.open = true
    M.stats.opened = M.stats.opened + 1
end

-- `pick`: play the sector under the mouse.
local function close_wheel(pc, pick)
    if not st.open then return end
    st.open = false
    if ue.valid(ui.w) then pcall(function() ui.w:SetVisibility(VIS_COLLAPSED) end) end
    if ue.valid(pc) and not yes(pc, "bShowMouseCursor") then W.game_input(pc, "emotes") end
    if pick and ui.picked then do_emote(LIST[ui.picked]) end
end

local function point()
    pcall(function() ui.wheel:UpdateInput() end)
    local i = ue.prop(ui.wheel, "Index")
    local now = type(i) == "number" and i >= 0 and LIST[i + 1] and math.floor(i) + 1 or nil
    if now == ui.picked then return end
    if ui.picked then set_color(ui.texts[ui.picked], TEXT) end
    if now then set_color(ui.texts[now], PICKED) end
    ui.picked = now
end

-- ---------------------------------------------------------------------------
-- Frame and tick
-- ---------------------------------------------------------------------------

function M.frame_wanted() return st.allowed == true or st.open == true or next(acts) ~= nil end

-- Every frame while the player may open the wheel (one key read) or an emote plays.
function M.frame_tick()
    if next(acts) then step_acts() end
    local pc = ue.local_pc()
    if not pc or not st.key then
        if st.open then close_wheel(pc, false) end
        return
    end
    local is_down = ue.try(function() return pc:IsInputKeyDown(st.key) end) == true
    local pressed = is_down and not st.was_down
    st.was_down = is_down
    if st.open then
        local why = screen_busy(pc) or refused(ue.local_pawn())
        if why then
            close_wheel(pc, false)
        elseif is_down or st.key_test then
            point()
        else
            point()
            close_wheel(pc, true)
        end
    elseif pressed and st.allowed and not screen_busy(pc) and not refused(ue.local_pawn()) then
        open_wheel(pc)
    end
end

-- The mod's other keys: one press must not do two things. (Not
-- vehicle_seat_key: see the header.)
local OTHER_KEYS = { { "chat_key", "Enter" }, { "menu_key", "F7" }, { "players_hud_key", "F8" } }
local function key_setting()
    local name = (tostring(cfg.get("emote_key") or ""):gsub("%s+", ""))
    local clash = nil
    for _, k in ipairs(OTHER_KEYS) do
        local other = (tostring(cfg.get(k[1]) or ""):gsub("%s+", ""))
        if other == "" then other = k[2] end
        if other:lower() == name:lower() then clash = k[1] end
    end
    local id = name .. "|" .. tostring(clash)
    if id == st.key_name then return end
    st.key_name, st.was_down = id, true      -- a key already held is no press
    st.key = nil
    if clash then
        log.warn("emotes: emote_key = %s is also %s: the wheel is off - set another key", name, clash)
    elseif name ~= "" and name:lower() ~= "none" then
        st.key = { KeyName = FName(name) }
    end
end

-- The own character: sitting announced, a whole-body emote ended by walking.
local function own_tick(now)
    local pawn = ue.local_pawn()
    if not ue.valid(pawn) then return end
    -- knocked down while sitting: nothing in the game gets this player up, and
    -- after the revive they would walk about in the sitting pose
    if yes(pawn, "Sitting?") and down(pawn) then ue.set_prop(pawn, "Sitting?", false) end
    local sits = yes(pawn, "Sitting?") and not yes(pawn, "PlayerDead?")
    if sits ~= (st.sits == true) or (sits and now - (st.sit_at or -100) >= SIT_EVERY_S) then
        st.sits, st.sit_at = sits, now
        announce("EMOSIT", pawn, sits and "1" or "0")
    end
    local act = acts[addr(pawn)]
    if not act or not playing(act) then return end          -- (acts_tick clears an ended one)
    local e = act.e
    local over = refused(pawn) or (yes(pawn, "Sprinting?") and "sprinting")
        or ((yes(pawn, "HipFire?") or yes(pawn, "Attacking?")) and "attacking")     -- the weapon is not drawn meanwhile
    if not over and e.full then
        local v = ue.try(function() return pawn:GetVelocity() end)
        local x, y = v and v.X, v and v.Y
        if type(x) == "number" and type(y) == "number" and x * x + y * y > MOVED_CM_S * MOVED_CM_S then over = "walking" end
    end
    if over then
        end_act(addr(pawn))
        announce("EMOTE", pawn, "stop")
    elseif e.a and not e.secs and now - act.at >= AGAIN_S then
        act.at = now
        announce("EMOTE", pawn, e.name)
    end
end

-- Emotes that are over: their time, another animation of the game, the
-- character gone, or (another player's) nobody tells about it any more.
local function acts_tick(now)
    for a, act in pairs(acts) do
        if not playing(act) or (act.until_at and now >= act.until_at) or now - act.at > KEEP_S then end_act(a) end
    end
end

local function release_sit(id, s)
    sitting[id] = nil
    local p = other_by_id(id)
    if not p or addr(p) ~= s.a then return end
    if s.posed and not down(p) and is_playing(p, FLOOR) then
        pcall(function() p:StopAnimMontage(current_montage(p)) end)
    end
    free_pose(p, "sit", false)
end

-- The other players who sit: the pose held (another montage may take it for a
-- moment).
local function others_tick(now)
    for id, s in pairs(sitting) do
        local p = other_by_id(id)
        if now - s.at > SIT_KEEP_S then
            release_sit(id, s)
        elseif p and not down(p) and not yes(p, "PlayerDead?") and not yes(p, "InVehicle?") then
            local a = addr(p)
            if s.a ~= a then s.a, s.posed = a, nil end
            free_pose(p, "sit", true)
            if not current_montage(p) then
                local floor = get_asset(FLOOR, false)
                if ue.valid(floor) then
                    s.posed = pcall(function() p:PlayAnimMontage(floor, 1.0, FName("None")) end) or s.posed
                end
            end
        end
    end
end

function M.tick()
    local now = clock()
    local live = coop() and on()
    if not live then
        if st.open then close_wheel(ue.local_pc(), false) end
        st.allowed = false
        if next(sitting) then for id, s in pairs(sitting) do release_sit(id, s) end end
        for a in pairs(acts) do end_act(a) end
        return
    end
    key_setting()
    local pc = ue.local_pc()
    local was = st.allowed
    st.allowed = st.key ~= nil and pc ~= nil and not ue.in_main_menu() and ue.valid(ue.local_pawn())
    if st.allowed and not was then
        st.was_down = true
        local away = {}
        for _, e in ipairs(LIST) do
            for _, path in ipairs({ e.clip or e.mesh, e.clip and e.mesh }) do
                if not ue.find_object(path) then away[#away + 1] = path:match("[^.]+$") end
            end
        end
        log.info("emotes: not in memory here: %s", #away > 0 and table.concat(away, ", ") or "nothing")
    end
    own_tick(now)
    if next(sitting) then others_tick(now) end
    if next(acts) then acts_tick(now) end
end

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------

function M.is_open() return st.open == true end
-- (also sdc_clear's: what keeps the player's hands or the screen busy)
M.refused, M.screen_busy, M.label = refused, screen_busy, label
-- (sdc_useanim: the pose of the host's copy, a player's character here)
M.free_pose, M.other_by_id, M.hold = free_pose, other_by_id, hold

-- Level change: everything of the old world goes with it.
function M.reset(why)
    if why == "loadmap" and ue.valid(ui.w) then pcall(function() ui.w:RemoveFromParent() end) end
    reset_state()
end

function M.status_line()
    local n = 0
    for _ in pairs(sitting) do n = n + 1 end
    local s = M.stats
    return string.format("emotes: %s key=%s allowed=%s open=%s sitting=%d | opened=%d played=%d sent=%d shown=%d "
        .. "relayed=%d dropped=%d missing=%d", on() and "on" or "off", tostring(st.key_name), tostring(st.allowed),
        tostring(st.open), n, s.opened, s.played, s.sent, s.shown, s.relayed, s.dropped, s.missing)
end

function M.install(state)
    S = state
    net.on("EMOTE", on_emote)
    net.on("EMOSIT", on_sit)
    net.NOW.EMOTE, net.NOW.EMOSIT = true, true
end

-- ui_test.txt "emote=..." (sdc_ui, only with ui_open_at_menu): a check in the
-- game without a mouse. The wheel stays until "close" (no key holds it).
function M.command(v)
    if not coop() then return "not in co-op" end
    local pc = ue.local_pc()
    if v == "wheel" then
        open_wheel(pc)
        st.key_test = st.open
        return st.open == true
    elseif v == "close" then
        st.key_test = nil
        close_wheel(pc, false)
        return true
    end
    return BY_NAME[v] ~= nil and do_emote(BY_NAME[v])
end

-- tests
M._t = { LIST = LIST, do_emote = function(name) return BY_NAME[name] and do_emote(BY_NAME[name]) end,
         st = function() return st end, ui = function() return ui end, acts = function() return acts end,
         sitting = function() return sitting end, refused = refused, FLOOR = FLOOR }

return M
