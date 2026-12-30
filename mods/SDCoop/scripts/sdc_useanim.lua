-- SDCoop: other players' animations of using an item.
--
-- Eating, drinking, bandages, medkits, pills, injections, splints, repair
-- kits, filling a bottle, reading a book, tearing clothes and lighting a
-- cigarette all go through BP_PlayerCharacter.PlayUsingItemMontage(Asset,
-- Montage, OverrideMesh): a PlayMontageCallbackProxy on the machine of the
-- player who uses the item, and nothing else (no Svr_Montage, unlike
-- reloading, melee, picking up, climbing). Its "Start" / "End" notifies put
-- the item into the hand and take it away (HeldItemInMontage), there too. A
-- use with an amount picked first (OnConsumeConfirm_Event_0) plays the item's
-- ConsumeMontage with PlayAnimMontage instead, just as local.
--
-- So the player's machine tells the host which item, montage and mesh
-- (USEANIM), the host tells the clients around, and each plays the montage on
-- its copy of that character with the item's mesh in the hand (@63550..64045:
-- StaticMeshToInspect or the override, socket HeldItemHand, offset
-- OffsetHeldItemWhileUsing) until it is over. Not by calling
-- PlayUsingItemMontage on the copy: its "Use" / "Open" notifies call
-- MC_PlaySoundAtLocation (@64531, @64623), a multicast, so everyone would hear
-- the sound again.
--
--   client -> host   : USEANIM|<item>|<montage>|<mesh or "">
--   host -> clients  : USEANIM|<player id>|<item>|<montage>|<mesh or "">

local log = require("sdc_log")
local ue = require("sdc_ue")
local net = require("sdc_net")
local appearance = require("sdc_appearance")
local emotes = require("sdc_emotes")
local ownsounds = require("sdc_ownsounds")

local M = { stats = { sent = 0, shown = 0, relayed = 0, dropped = 0, missing = 0 } }
local S

local PLAYER_FN = "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C:PlayUsingItemMontage"
local MENU_FN = "/Game/JigSInventory/Jigsaw/Widgets/JContextMenu/JigContextMenuComp.JigContextMenuComp_C:OnConsumeConfirm_Event_0"
local RANGE = 15000        -- cm: characters are on a client within 150 m
local RATE_S = 0.25        -- host: at most one from a client this often
local MISS_S = 60          -- an asset not in memory here is not searched for again so soon
local KEEP_S = 30          -- the longest an animation is watched
local HOOK_EVERY_S = 5

local hooked, hook_at = {}, -1000
local acts = {}            -- [character address] = { pawn, montage, at }
local missed = {}          -- [path] = time
local last_from = {}       -- host: [controller address] = time

local clock = os.clock
local function addr(o) return ue.try(function() return o:GetAddress() end) end
local function param(p) return ue.try(function() return p:get() end) end

local function coop() return S ~= nil and (S.role == "client" or S.role == "host") end

local function relay(pawn, item, montage, mesh, except)
    local id = appearance.player_id(pawn)
    if not id then return end
    for _, pc in ipairs((ownsounds.pcs_near(S.remote_pcs, ue.location(pawn), RANGE, except))) do
        net.send_to(pc, "USEANIM", tostring(id), item, montage, mesh)
        M.stats.relayed = M.stats.relayed + 1
    end
end

-- This player used something.
local function announce(pawn, item, montage, mesh)
    if not coop() or (S.role == "host" and #(S.remote_pcs or {}) == 0) then return end
    if not (ue.valid(pawn) and ue.valid(item) and ue.valid(montage)) then return end
    if ue.try(function() return pawn:IsLocallyControlled() end) ~= true then return end   -- a copy, shown by show()
    local a, m, s = ue.path(item), ue.path(montage), ue.valid(mesh) and ue.path(mesh) or ""
    M.stats.sent = M.stats.sent + 1
    if S.role == "client" then net.send_to_host("USEANIM", a, m, s) else relay(pawn, a, m, s, nil) end
end

local function on_use(c, item_p, montage_p, mesh_p)
    announce(param(c), param(item_p), param(montage_p), mesh_p and param(mesh_p))
end

local function on_confirm(c, slot_p)
    local comp, slot = param(c), param(slot_p)
    if not (ue.valid(comp) and ue.valid(slot)) then return end
    local item = ue.prop(slot, "JigDataAsset")
    announce(ue.try(function() return comp:GetOwner() end), item, ue.prop(item, "ConsumeMontage"), nil)
end

-- A path of a message: only something of the wanted class already in memory.
local function known(path, class)
    if type(path) ~= "string" or path:sub(1, 6) ~= "/Game/" then return nil end
    if clock() - (missed[path] or -1000) < MISS_S then return nil end
    local o = ue.loaded_asset(path, "useanim")
    if ue.valid(o) and ue.class_name(o):find(class, 1, true) then return o end
    if not o then missed[path] = clock() end
    M.stats.missing = M.stats.missing + 1
    return nil
end

local function over(a, act)
    acts[a] = nil
    if ue.valid(act.comp) then pcall(function() act.comp:K2_DestroyComponent(act.comp) end) end
    if not ue.valid(act.pawn) then return end
    emotes.free_pose(act.pawn, "use", false)
end

local function numbers(v, names)
    local out = {}
    for k in names:gmatch("%a") do
        out[k] = tonumber(ue.try(function() return v[k] end))
        if not out[k] then return nil end
    end
    return out
end

local function in_hand(pawn, item, mesh)
    mesh = mesh or ue.prop(item, "StaticMeshToInspect")
    if not ue.valid(mesh) then return nil end
    local t = ue.prop(item, "OffsetHeldItemWhileUsing")
    local function part(k, names) return numbers(ue.try(function() return t[k] end), names) end
    local hand = ue.str(ue.prop(item, "HeldItemHand"))
    return emotes.hold(pawn, mesh, { hand = hand ~= "" and hand or nil, rot = part("Rotation", "XYZW"),
        off = part("Translation", "XYZ"), scale = part("Scale3D", "XYZ") })
end

-- True when it plays here.
local function show(pawn, item_path, montage_path, mesh_path)
    if not ue.valid(pawn) or ue.prop(pawn, "PlayerDead?") == true then return end
    local item, montage = known(item_path, "DataAsset"), known(montage_path, "AnimMontage")
    if not item or not montage then return end
    local mesh = (mesh_path or "") ~= "" and known(mesh_path, "StaticMesh") or nil
    local a = addr(pawn)
    if not a then return end
    if acts[a] then over(a, acts[a]) end
    emotes.free_pose(pawn, "use", true)      -- the host's copy of a client who stands still
    local ok, err = pcall(function() pawn:PlayAnimMontage(montage, 1.15, FName("None")) end)
    if not ok then
        emotes.free_pose(pawn, "use", false)
        log.err_throttled("useanim", "useanim: %s did not play: %s", ue.short(montage), tostring(err))
        return
    end
    acts[a] = { pawn = pawn, montage = montage, at = clock(), comp = in_hand(pawn, item, mesh) }
    M.stats.shown = M.stats.shown + 1
    if M.stats.shown <= 5 then log.info("useanim: %s plays %s here", ue.short(pawn), ue.short(montage)) end
    return true
end

local function on_message(f, pc)
    if not coop() then return end
    if S.role == "client" then
        local id = tonumber(f[1])
        if id then show(emotes.other_by_id(math.floor(id)), f[2], f[3], f[4]) end
        return
    end
    local pawn, a, now = ue.pawn_of(pc), addr(pc), clock()
    if not ue.valid(pawn) or not a or now - (last_from[a] or -100) < RATE_S then
        M.stats.dropped = M.stats.dropped + 1
        return
    end
    last_from[a] = now
    -- not something that plays here: not passed on, and nothing from them for a while
    if not show(pawn, f[1], f[2], f[3]) then last_from[a] = now + 2 return end
    relay(pawn, f[1] or "", f[2] or "", f[3] or "", pc)
end

local function try_hook(path, fn)
    if hooked[path] or not ue.find_object(path) then return end
    local ok = pcall(RegisterHook, path, function(...)
        local okc, err = pcall(fn, ...)
        if not okc then log.err_throttled("useanim.hook", "useanim: hook: %s", tostring(err)) end
    end)
    hooked[path] = ok or nil
    log.info("useanim: %s hook %s", path:match("[^:]+$"), ok and "ok" or "FAILED")
end

function M.tick()
    if not coop() then return end
    local now = clock()
    if now - hook_at >= HOOK_EVERY_S then
        hook_at = now
        try_hook(PLAYER_FN, on_use)
        try_hook(MENU_FN, on_confirm)
    end
    for a, act in pairs(acts) do
        local on = ue.valid(act.pawn) and ue.valid(act.montage) and now - act.at < KEEP_S and ue.try(function()
            return ue.prop(act.pawn, "Mesh"):GetAnimInstance():Montage_IsActive(act.montage)
        end) == true
        if not on then over(a, act) end
    end
end

-- Level change: the characters went with their world.
function M.reset() acts, last_from, missed = {}, {}, {} end

function M.status_line()
    local s, n = M.stats, 0
    for _ in pairs(hooked) do n = n + 1 end
    return string.format("useanim: hooks=%d sent=%d shown=%d relayed=%d dropped=%d missing=%d", n, s.sent, s.shown,
        s.relayed, s.dropped, s.missing)
end

function M.install(state)
    S = state
    net.on("USEANIM", on_message)
    net.NOW.USEANIM = true
end

return M
