-- SDCoop: small conveniences of the inventory (config reload_back, ctrl_bags,
-- stow_menu, stow_key). Single player too.
--
-- 1. Reload (reload_back). The game puts the magazine taken out of the weapon
-- into the first free place, while the new one still counts as lying in its
-- own. When the answer to the reload is on the screen, the old magazine is
-- moved to the place the new one left, if it fits there: the same move as
-- dragging it with the mouse (Jig_UnhandledEvent; the host checks it).
--
-- 2. Ctrl + click (ctrl_bags). EventOnJigItemMouseButtonDown does nothing when
-- no box is open (@6020). Then: an item in a bag that lies in the inventory
-- goes out of it, into the pockets and the backpack; an item elsewhere goes
-- into the bag whose window is open. Onto a stack first, as the game does it
-- with a box.
--
-- 3. "Put away" (stow_menu: an entry of a storage box's own menu; stow_key: a
-- key, none by default). What lies in the worn backpack goes into boxes
-- within STOW_CM that hold the same kind already. Weapons, magazines, bags
-- (items with a grid of their own) stay, and so does everything in clothes,
-- the vest and the quick slots. The host does it, one item at a time, with the
-- requests a player's own drag sends (SERVER_RequestStackItem,
-- SERVER_RequestMoveItemToAnotherComp); the item goes into the grid where its
-- kind lies, so the box's window takes it.
--   client -> host   STOW
--   host -> client   STOWR|stacks moved|boxes|boxes in reach|left for no room
-- The entry is the game's: Buildable_MASTER.InteractOptions (tag -> text, not
-- saved, not replicated) gets Option5, which BuildableMaster_Container leaves
-- unused; choosing it runs OnServerExecuteInteract(Option5, ByActor) on the host.
--
-- 4. The number of things in a box ("Storage: 0 Items"). The game counts its
-- own MainJigContainers, which stays empty on a client, also after it opened the
-- box (the window is filled from the host's data, not from there). While a client looks at a box, a tent or a vehicle, it asks the host for the number.
--   client -> host   BOXN|number of the question|class|x,y,z|uid
--   host -> client   BOXNR|number of the question|things
--
-- 5. A new battery or filter onto a device that has one (quick_swap). The game
-- refuses that drop: the old one has to come out first. After a drop of one on a
-- flashlight, a mask, night vision, a weapon with a light on it (or
-- right onto the taken place): the old one goes where the game would put a
-- thing picked up, then the new one goes in, each as the player's own drag, and
-- the old one ends where the new one lay if it fits. The same for a weapon, a
-- helmet and so on dropped onto a worn one; not for worn things with pockets.
-- A drop the game did itself is left alone.
--
-- Rules: no object is kept beyond the call that got it, except the boxes of a
-- job under way (checked with valid each time); hooks never throw.

local log = require("sdc_log")
local util = require("sdc_util")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local net = require("sdc_net")
local ctx = require("sdc_ctx")
local consume = require("sdc_consume")
local wire = require("sdc_wire")
local i18n = require("sdc_i18n")

local M = { stats = { back = 0, no_fit = 0, out = 0, into = 0, stowed = 0, jobs = 0, failed = 0, menus = 0, swaps = 0, asked = 0, told = 0 } }
local S
local addr = ctx.addr
local clock = os.clock

local JIG_FN = "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C:"

local F_ITEMS = "ContainerItems_16_16E3D87B4C0AC5D6C9C861B96B5ABA8B"
local F_USID = "UniqueServerID_37_C49AE0DA449ACAE3BE4633A263303B68"
local F_INFO = "ItemInfo_25_937A083B4BD3D9B590E0A69C76A4F6F7"
local F_COUNT = "Count_8_DD79AF2A46126A338C8DCCB4616D91CD"
local F_ITEMID = "ItemID_28_01CA27D84AF7D1014D9E2E83894C1848"
local F_DUR = "Durability_22_A3557C454274D193D47AB9B71FB0C0CA"
local F_VEC = "ItemVec_13_4DB12E4E4F80730BD25ACFA6FA51AD0A"
local F_SUBS = "SubContainers_35_9B8F8C174A191BE2B5DAE19C1EB3FAAE"
local F_CONT_UID = "ReplicationUID_23_EB27D09649B6E02591DCA98708B06332"
local F_HOLDER = "InContainerUID_24_D1504ED7438699C73EA046AD734E79BF"
local F_SUB_ID = "UniqueID_9_C5CA265F40546A19DEB2539CEC625BC7"
local F_SLOTS = "ContainerSlots_13_97B5C4324E23EC5C1D899EA59CCDD3AC"
local F_HOST = "HostingUID_12_7B8F2C70428BC8D03C43329582545C16"
local F_COLS = "Columns_4_1D84448048078D988999ABA138CE1809"
local ZERO = "0:0:0:0"

local BOX = "/Game/Blueprints/BuildingSystem/Actors/Containers/BuildableMaster_Container.BuildableMaster_Container_C"
local OPTION = "Jig.InteractOptions.Option5"
-- what has a "Storage" line: [class] = how far from the named place the host looks for it (cm)
local STORES = { BuildableMaster_Container_C = 100, BuildableMaster_Tent_C = 100, BP_VehicleMaster_C = 400 }
local CLASS = {
    BuildableMaster_Container_C = BOX,
    BuildableMaster_Tent_C = "/Game/Blueprints/BuildingSystem/Actors/Tents/BuildableMaster_Tent.BuildableMaster_Tent_C",
    BP_VehicleMaster_C = "/Game/Blueprints/Vehicles/BP_VehicleMaster.BP_VehicleMaster_C",
}
local COUNT_S = 2                -- the number again this often while looking at the box
local COUNT_CM = 2000            -- the host answers a player this close

local MAG_KEEP_S = 15            -- a reload answered later than this is not touched
local STOW_CM = 1500
local PER_TICK = 2               -- moves of one job per tick (0.1 s)
local LOOK_S = 0.004             -- boxes are looked through this long per tick (a base has 40 of them)
local SWAP = { DA_Battery = true, DA_RadiationFilter = true }
local SWAP_S = 4                 -- each step of a swap is given up after this long
local ANSWER_S = 20              -- no word from the host: its version cannot do it

local hooked = {}
local mags = {}                  -- [uid] = { cont = uid, idx, at }: where a magazine lay
local jobs = {}                  -- host: [pawn address] = job
local st = {}

local function is_client() return S ~= nil and S.role == "client" end

-- ---------------------------------------------------------------------------
-- The own inventory's widgets
-- ---------------------------------------------------------------------------

local function own_comp(c)
    local comp, me = c and c:get(), ue.local_pawn()
    local mine = ue.valid(me) and ue.prop(me, "BP_JigMultiplayer")
    if not ue.valid(comp) or not ue.valid(mine) or addr(comp) ~= addr(mine) then return nil end
    return comp, me
end

local function each(arr, fn)
    if arr == nil then return end
    pcall(function() arr:ForEach(function(_, e) return fn(e:get()) end) end)
end

local function is_equip(cont) return ue.try(function() return cont["IsEquipTo?"](cont) end) == true end
local function pending(slot) return ue.prop(slot, "IsPending") == true end
local function uid_of(slot) return ue.try(function() return util.guid_str(slot.ItemUniqueID) end) or ZERO end
local function dim_of(slot)
    local v = ue.prop(slot, "ItemDim")
    local x, y = tonumber(ue.try(function() return v.X end)), tonumber(ue.try(function() return v.Y end))
    return x and y and { X = x, Y = y } or nil
end

-- The grids of an item that holds things (a bag's window parts, or its one grid).
local function grids_of(slot)
    local out = {}
    local special, one = ue.prop(slot, "SpecialContainerRef"), ue.prop(slot, "SlotContainer")
    if ue.valid(special) then each(ue.prop(special, "AllContainers"), function(g) if ue.valid(g) then out[#out + 1] = g end end) end
    if #out == 0 and ue.valid(one) then out[1] = one end
    return out
end

-- The game's own drag: from its grid to place `idx` of grid `to`; `turn`: rotated from how it lies now.
local function drag(comp, slot, to, idx, turn, n)
    return pcall(function() comp:Jig_UnhandledEvent(slot.ContainerMother, to, idx, slot, turn == true, n) end)
end

-- ---------------------------------------------------------------------------
-- 1. The old magazine goes where the new one lay
-- ---------------------------------------------------------------------------

-- JigComp_AddNewPendingRequest(NewItem), post: the weapon names both magazines
-- before it asks the host.
local function on_pending(c, item_p)
    if cfg.get("reload_back") == false or not own_comp(c) then return end
    local slot = util.param(item_p)
    local cont = ue.valid(slot) and ue.prop(slot, "ContainerMother")
    if not ue.valid(cont) or is_equip(cont) then return end
    local idx, now = tonumber(ue.prop(slot, "SlotIndex")), clock()
    local to = ue.try(function() return util.guid_str(cont.ContainerID) end)
    if not idx or not to or to == ZERO then return end
    for u, m in pairs(mags) do if now - m.at > MAG_KEEP_S then mags[u] = nil end end
    mags[uid_of(slot)] = { cont = to, idx = math.floor(idx), at = now }
end

local function put_back(old, place)
    local me = ue.local_pawn()
    local comp = ue.valid(me) and ue.prop(me, "BP_JigMultiplayer")
    if not ue.valid(comp) then return end
    local o_slot, o_cont, o_res, o_turn = {}, {}, {}, {}
    local ok, err = pcall(function()
        comp:DeepSearchForItem(util.guid_of(old), o_slot)
        comp:MainDeepSearchContainer(util.guid_of(place.cont), o_cont)
    end)
    local slot, cont = o_slot.ItemFound, o_cont["Array Element"]
    if not ok then return log.warn("qol: finding the old magazine failed: %s", tostring(err)) end
    if not ue.valid(slot) or not ue.valid(cont) or pending(slot) then return end
    local from, dim = ue.prop(slot, "ContainerMother"), dim_of(slot)
    if not ue.valid(from) or not dim or is_equip(from) then return end
    if addr(from) == addr(cont) and tonumber(ue.prop(slot, "SlotIndex")) == place.idx then return end
    ok, err = pcall(function() cont:CanAddItemToSlot(place.idx, dim, true, o_res, o_turn) end)
    if not ok or o_res.Result ~= true then
        M.stats.no_fit = M.stats.no_fit + 1
        return log.debug("qol: the old one stays: %s", ok and "it does not fit where the new one lay" or tostring(err))
    end
    ok, err = drag(comp, slot, cont, place.idx, o_turn["RotatedVector?"], 1)
    if not ok then return log.warn("qol: moving the old magazine failed: %s", tostring(err)) end
    M.stats.back = M.stats.back + 1
    log.debug("qol: the old one %s goes to slot %d of %s", old, place.idx, place.cont)
end

-- ClientFuncHandleReloadResponse(Success?, UnloadUID, UnloadToContainerUID,
-- ToIndex, FinalRot, ReloadUID, ReloadToContainerUID), post.
local function on_reloaded(c, ok_p, old_p, _, _, _, new_p)
    if cfg.get("reload_back") == false or not own_comp(c) then return end
    local new = ue.try(function() return util.guid_str(util.param(new_p)) end)
    local old = ue.try(function() return util.guid_str(util.param(old_p)) end)
    local place = new and mags[new]
    if new then mags[new] = nil end
    if util.param(ok_p) ~= true or not place or not old or old == ZERO or clock() - place.at > MAG_KEEP_S then return end
    -- (out of the game's own call)
    ue.delay("qol.mag", 50, function() put_back(old, place) end)
end

-- ---------------------------------------------------------------------------
-- 2. Ctrl + click between a bag and the rest of the inventory
-- ---------------------------------------------------------------------------

-- The item whose window is open and that lies in the inventory (not worn), or
-- nil. `not_this`: never that item.
local function open_bag(comp, not_this)
    local found, seen = nil, {}
    local function walk(cont, depth)
        if found or depth > 4 or not ue.valid(cont) then return end
        local k = addr(cont)
        if not k or seen[k] then return end
        seen[k] = true
        local worn = is_equip(cont)
        each(ue.prop(cont, "ArrayOfItems"), function(slot)
            if found or not ue.valid(slot) then return end
            if not worn and addr(slot) ~= not_this and #grids_of(slot) > 0 then
                local w = ue.prop(slot, "WindowContainer")
                if ue.valid(w) and ue.try(function() return w:IsVisible() end) == true then
                    found = slot
                    return
                end
            end
            for _, g in ipairs(grids_of(slot)) do walk(g, depth + 1) end
        end)
    end
    each(ue.prop(comp, "LocalJSIContainers"), function(cont) walk(cont, 0) end)
    return found
end

local function can_stack(slot)
    local o1, o2 = {}, {}
    local ok = pcall(function() slot["CanStack?"](slot, o1, o2) end)
    return ok and o1.CanStack == true, o2.FreeSpaceAvailable == true
end

-- A stack in these grids `slot` can go onto.
local function stack_in(grids, slot)
    if not can_stack(slot) then return nil end
    local da, me, with = ue.prop(slot, "JigDataAsset"), addr(slot), nil
    if not ue.valid(da) then return nil end
    for _, g in ipairs(grids) do
        each(ue.prop(g, "ArrayOfItems"), function(s)
            if with or not ue.valid(s) or addr(s) == me or pending(s) then return end
            if addr(ue.prop(s, "JigDataAsset")) ~= addr(da) then return end
            local can, room = can_stack(s)
            if can and room then with = s end
        end)
        if with then return with end
    end
    return nil
end

-- A free place in these grids: grid, index, turned.
local function room_in(grids, slot)
    local da, dim = ue.prop(slot, "JigDataAsset"), dim_of(slot)
    local weight = tonumber(ue.prop(slot, "ItemWeight")) or 0
    if not ue.valid(da) or not dim then return nil end
    for _, g in ipairs(grids) do
        local idx, turn = nil, false
        pcall(function()
            if is_equip(g) or g:CheckIfCapacityContainer() == true then return end
            local o_type, o_sup, o1, o2, o3, o_w = {}, {}, {}, {}, {}, {}
            slot:GetType(o_type)
            g:IsSupportedByThis(da, o_type.Type, o_sup)
            if o_sup["Supported?"] ~= true then return end
            g:GetEmptySlotTryRotated_NonPure(dim, o1, o2, o3)
            if o1["Found?"] ~= true then return end
            g:CheckWeightLimit(weight, slot.ContainerMother, o_w)
            if o_w.Result ~= true then return end
            idx, turn = math.floor(o2.ToSlotIndex), o3["Rotated?"] == true
        end)
        if idx and idx >= 0 then return g, idx, turn end
    end
    return nil
end

local function put_on(comp, slot, with)
    return pcall(function() comp:OnItemStackRequest_Event(slot, with) end)
end

-- true / nil and why not.
local function quick_move(comp, slot)
    local from = ue.prop(slot, "ContainerMother")
    if not ue.valid(from) or is_equip(from) or pending(slot) then return nil, "not this one" end
    local n = tonumber(ue.prop(slot, "ItemCount")) or 1
    local holder = ue.prop(from, "SlotMother")
    local lies_in = ue.valid(holder) and ue.prop(holder, "ContainerMother")
    if ue.valid(lies_in) and not is_equip(lies_in) then
        -- in a bag that lies in the inventory: out, where the game itself
        -- would put a thing taken from a box
        local o_res, o_with = {}, {}
        pcall(function() comp:JSI_CheckIfCanAddStackItemToContainer(slot, o_res, o_with) end)
        local with = o_with.WithItem
        if o_res.Result == true and ue.valid(with) and addr(with) ~= addr(slot) and addr(ue.prop(with, "ContainerMother")) ~= addr(from) then
            M.stats.out = M.stats.out + 1
            return put_on(comp, slot, with)
        end
        local o_ok, o_to, o_idx, o_rot = {}, {}, {}, {}
        local ok, err = pcall(function() comp:JSI_CheckIfCanAddItemToContainer(slot, o_ok, o_to, o_idx, o_rot) end)
        if not ok then return nil, tostring(err) end
        local to, idx = o_to.AddToContainer, tonumber(o_idx.ToIndex)
        if o_ok.Result ~= true or not ue.valid(to) or not idx or addr(to) == addr(from) then return nil, "no room" end
        M.stats.out = M.stats.out + 1
        return drag(comp, slot, to, math.floor(idx), o_rot.FinalRotation, n)
    end
    local bag = open_bag(comp, addr(slot))
    if not bag then return nil, "no bag is open" end
    -- never into something that lies inside the item itself
    local up, hops = ue.prop(bag, "ContainerMother"), 0
    while ue.valid(up) and hops < 5 do
        local m = ue.prop(up, "SlotMother")
        if not ue.valid(m) then break end
        if addr(m) == addr(slot) then return nil, "the bag is inside it" end
        up, hops = ue.prop(m, "ContainerMother"), hops + 1
    end
    local grids = grids_of(bag)
    local with = stack_in(grids, slot)
    if with then
        M.stats.into = M.stats.into + 1
        return put_on(comp, slot, with)
    end
    local to, idx, turn = room_in(grids, slot)
    if not to then return nil, "it does not fit into the bag" end
    M.stats.into = M.stats.into + 1
    return drag(comp, slot, to, idx, turn, n)
end

-- EventOnJigItemMouseButtonDown(Container, SlotRef, Button), post.
local function on_click(c, _, slot_p, button_p)
    if cfg.get("ctrl_bags") == false then return end
    local b = util.param(button_p)
    if ue.str(ue.try(function() return b.KeyName end)) ~= "LeftMouseButton" then return end
    local slot = util.param(slot_p)
    if not ue.valid(slot) then return end
    local pc = ue.local_pc()
    local function down(k) return ue.try(function() return pc:IsInputKeyDown({ KeyName = FName(k) }) end) == true end
    local ctrl, alt = {}, {}
    pcall(function() slot:IsCTRLDown(ctrl) slot:IsALTDown(alt) end)
    if not (ctrl.CTRL_Down == true or down("LeftControl")) or alt.CTRL_Down == true then return end
    local comp, me = own_comp(c)
    if not comp then return end
    -- a box, a trader or another player's things are open: the game did it
    local o_w, o_valid = {}, {}
    if not pcall(function() me:JigMP_GetLootWidget(o_w, o_valid) end) or o_valid["Valid?"] == true then return end
    local ok, why = quick_move(comp, slot)
    log.debug("qol: ctrl on %s: %s", ue.short(ue.prop(slot, "JigDataAsset")), ok and "moved" or tostring(why))
end

-- ---------------------------------------------------------------------------
-- 3. Putting things away (the world's owner)
-- ---------------------------------------------------------------------------

-- A grid inside an item: a magazine, a gun's loader, a bag. MainJigContainers
-- lists those of a box's things beside the box's own grid, and the server's
-- stack request looks at MaxStack only, not at a magazine's capacity: loose
-- rounds would go into a magazine lying in the box, past what it holds.
local function nested(cont)
    return util.guid_str(cont[F_HOLDER]) ~= ZERO
end

-- The grids of a JigComponent: { uid, cols, free = { [slot] = true }, n, items }.
-- `only`: these uids; without it the component's own grids (a box).
local function read_grids(jig, only)
    local out = {}
    local ok, err = pcall(function()
        jig.MainJigContainers:ForEach(function(_, c)
            local cont = c:get()
            local g = { uid = util.guid_str(cont[F_CONT_UID]), items = {}, free = {}, n = 0 }
            if only then
                if not only[g.uid] then return end
            elseif nested(cont) then
                return
            end
            g.cols = math.floor(tonumber(cont[F_COLS]) or 0)
            cont[F_SLOTS]:ForEach(function(_, s)
                g.free[g.n] = util.guid_str(s:get()[F_HOST]) == ZERO
                g.n = g.n + 1
            end)
            cont[F_ITEMS]:ForEach(function(_, e)
                local item = e:get()
                local info = item[F_INFO]
                local da, subs, v = info[F_ITEMID], 0, info[F_VEC]
                item[F_SUBS]:ForEach(function() subs = subs + 1 end)
                g.items[#g.items + 1] = { uid = util.guid_str(item[F_USID]), id = ue.path(da), da = da, subs = subs,
                    n = math.floor(tonumber(info[F_COUNT]) or 1), dur = math.floor(tonumber(info[F_DUR].X) or 0),
                    x = math.max(1, math.floor(tonumber(v.X) or 1)), y = math.max(1, math.floor(tonumber(v.Y) or 1)) }
            end)
            out[#out + 1] = g
        end)
    end)
    if not ok then return nil, err end
    return out
end

-- The first place of the grid for x by y cells: index, turned.
local function free_place(g, x, y)
    if g.cols < 1 then return nil end
    local rows = g.n // g.cols
    local function fits(i, w, h)
        local col, row = i % g.cols, i // g.cols
        if col + w > g.cols or row + h > rows then return false end
        for r = 0, h - 1 do
            for k = 0, w - 1 do if not g.free[i + r * g.cols + k] then return false end end
        end
        return true
    end
    for i = 0, g.n - 1 do
        if fits(i, x, y) then return i, false end
        if x ~= y and fits(i, y, x) then return i, true end
    end
    return nil
end

-- The uids of the worn backpack's grids, or nil.
local function backpack_grids(pawn, jig)
    local uid = nil
    for _, e in ipairs(consume.equipment_of(nil, ue.prop(pawn, "BP_JigHelperComp")) or {}) do
        if e.tag == "Jig.PlayerSlot.Backpack" and e.g ~= ZERO then uid = e.g end
    end
    if not uid then return nil end
    local set, any = {}, false
    pcall(function()
        jig.MainJigContainers:ForEach(function(_, c)
            c:get()[F_ITEMS]:ForEach(function(_, e)
                local item = e:get()
                if util.guid_str(item[F_USID]) ~= uid then return end
                item[F_SUBS]:ForEach(function(_, s)
                    set[util.guid_str(s:get()[F_SUB_ID])] = true
                    any = true
                end)
            end)
        end)
    end)
    return any and set or nil
end

local function boxes_near(me)
    local out = {}
    local function look(cls, want)
        for _, b in ipairs(ue.find_all(cls)) do
            if ue.valid(b) and (not want or ue.prop(b, want) == true) and ue.prop(b, "bHidden") ~= true then
                local l, jig = ue.location(b), ue.prop(b, "BP_JigMultiplayer")
                if l and ue.valid(jig) and util.dist_sq(l, me) <= STOW_CM * STOW_CM then
                    out[#out + 1] = { jig = jig, d = util.dist_sq(l, me), name = ue.short(b) }
                end
            end
        end
    end
    look("BuildableMaster_Container_C")
    look("BP_LootContainer_C", "MarkedAsStorageContainer")
    table.sort(out, function(a, b) return a.d < b.d end)
    return out
end

local function tell(pc, moved, used, near, left)
    if pc then return net.send_to(pc, "STOWR", moved, used, near, left) end
    M.answer(moved, used, near, left)
end

-- Does this box hold one of these kinds? (Reads the kinds only.)
local function holds(jig, kinds)
    local yes = false
    pcall(function()
        jig.MainJigContainers:ForEach(function(_, c)
            local cont = c:get()
            if nested(cont) then return end
            cont[F_ITEMS]:ForEach(function(_, e)
                if kinds[ue.path(e:get()[F_INFO][F_ITEMID])] then yes = true return true end
            end)
            if yes then return true end
        end)
    end)
    return yes
end

-- A job: what to put away and the boxes around. `pc`: who asked (nil: the host itself).
local function start(pawn, pc)
    local k = ue.valid(pawn) and addr(pawn)
    if not k or jobs[k] or ue.prop(pawn, "PlayerDead?") == true then return end
    local jig, me = ue.prop(pawn, "BP_JigMultiplayer"), ue.location(pawn)
    if not ue.valid(jig) or not me then return end
    local bag = backpack_grids(pawn, jig)
    if not bag then return tell(pc, -1, 0, 0, 0) end
    local boxes = boxes_near(me)
    if #boxes == 0 then return tell(pc, 0, 0, 0, 0) end
    local have, kinds = {}, {}
    for _, g in ipairs(read_grids(jig, bag) or {}) do
        for _, it in ipairs(g.items) do
            if it.subs == 0 and it.id ~= "" then
                have[#have + 1] = it
                kinds[it.id] = true
            end
        end
    end
    if #have == 0 then return tell(pc, 0, 0, #boxes, 0) end
    M.stats.jobs = M.stats.jobs + 1
    jobs[k] = { pawn = pawn, pc = pc, bag = bag, look = boxes, near = #boxes, have = have, kinds = kinds, boxes = {}, list = {},
                i = 1, moved = 0, left = 0, used = {}, n_used = 0 }
end

-- The boxes one after another; true when all are looked through.
local function look_on(job)
    local t0 = clock()
    while #job.look > 0 do
        local b = table.remove(job.look, 1)
        if ue.valid(b.jig) and holds(b.jig, job.kinds) then
            b.grids = read_grids(b.jig)
            if b.grids then job.boxes[#job.boxes + 1] = b end
        end
        if clock() - t0 >= LOOK_S then break end
    end
    if #job.look > 0 then return false end
    local there = {}
    for _, b in ipairs(job.boxes) do
        for _, g in ipairs(b.grids) do for _, it in ipairs(g.items) do there[it.id] = true end end
    end
    for _, it in ipairs(job.have) do if there[it.id] then job.list[#job.list + 1] = it.uid end end
    job.have, job.look = nil, nil
    return true
end

local function item_now(job, jig, uid)
    for _, g in ipairs(read_grids(jig, job.bag) or {}) do
        for _, it in ipairs(g.items) do if it.uid == uid then return it end end
    end
    return nil
end

-- Where this item goes: "stack", box, its stack | "move", box, grid, index, turned | nil
local function target(job, it)
    local max = math.floor(tonumber(ue.prop(it.da, "MaxStack")) or 1)
    if max > 1 and ue.prop(it.da, "CanStack?") == true then
        for _, b in ipairs(job.boxes) do
            for _, g in ipairs(b.grids) do
                for _, o in ipairs(g.items) do
                    if o.id == it.id and o.n < max and o.dur == it.dur then return "stack", b, o, max end
                end
            end
        end
    end
    for _, b in ipairs(job.boxes) do
        for _, g in ipairs(b.grids) do
            local same = false
            for _, o in ipairs(g.items) do if o.id == it.id then same = true break end end
            local idx, turn = nil, nil
            if same then idx, turn = free_place(g, it.x, it.y) end
            if idx then return "move", b, g, idx, turn end
        end
    end
    return nil
end

-- One request; true when the item (or part of it) went.
local function step(job, jig)
    local uid = job.list[job.i]
    local it = item_now(job, jig, uid)
    if not it then job.i = job.i + 1 return end
    local how, b, x, y, turn = target(job, it)
    if not how then
        job.left, job.i = job.left + 1, job.i + 1
        return
    end
    if not ue.valid(b.jig) then
        for n = #job.boxes, 1, -1 do if job.boxes[n] == b then table.remove(job.boxes, n) end end
        return
    end
    local ok, err = pcall(function()
        if how == "stack" then
            jig:SERVER_RequestStackItem(jig, b.jig, util.guid_of(uid), util.guid_of(x.uid), y)
        else
            jig:SERVER_RequestMoveItemToAnotherComp(jig, b.jig, util.guid_of(uid), turn, y, util.guid_of(x.uid), it.n, util.guid_of(ZERO), 0)
        end
    end)
    local after = item_now(job, jig, uid)
    b.grids = read_grids(b.jig) or {}
    if ok and (not after or after.n < it.n) then
        if not job.used[b] then job.used[b], job.n_used = true, job.n_used + 1 end
        if job.part ~= uid then job.part, job.moved = uid, job.moved + 1 end   -- a stack that goes in parts is one thing
        if not after then job.i = job.i + 1 end
        M.stats.stowed = M.stats.stowed + 1
        return
    end
    M.stats.failed = M.stats.failed + 1
    log.warn("qol: putting %s into %s (%s) failed: %s", it.id:match("[^.]+$") or "?", b.name, how, ok and "the game refused it" or tostring(err))
    job.left, job.i = job.left + 1, job.i + 1
end

local function work()
    for k, job in pairs(jobs) do
        local jig = ue.valid(job.pawn) and ue.prop(job.pawn, "PlayerDead?") ~= true and ue.prop(job.pawn, "BP_JigMultiplayer")
        if not ue.valid(jig) then
            jobs[k] = nil
        else
            local ready = not job.look or look_on(job)
            for _ = 1, PER_TICK do if ready and job.i <= #job.list then step(job, jig) end end
            if ready and job.i > #job.list then
                jobs[k] = nil
                log.info("qol: %s put away %d item(s) into %d of %d box(es), %d stayed", ue.short(job.pawn), job.moved, job.n_used,
                    job.near, job.left)
                tell(job.pc, job.moved, job.n_used, job.near, job.left)
            end
        end
    end
end

-- What the player reads.
function M.answer(moved, used, near, left)
    st.asked = nil
    if moved < 0 then return log.say("stow_no_bag", "info", 4) end
    if near == 0 then return log.say("stow_no_box", "info", 4) end
    if moved == 0 then return log.say(left > 0 and "stow_full" or "stow_nothing", "info", 4) end
    log.say(left > 0 and "stow_some" or "stow_done", "info", 4, moved, used, left)
end

function M.stow()
    local me = ue.local_pawn()
    if not ue.valid(me) then return end
    if is_client() then
        if st.asked then return end
        st.asked = clock()
        net.send_to_host("STOW")
        return
    end
    start(me, nil)
end

local function on_stow(_, pc)
    if S and S.role == "host" then start(ue.pawn_of(pc), pc) end
end

local function on_answer(f)
    if not is_client() then return end
    local function n(i) return math.floor(tonumber(f[i]) or 0) end
    M.answer(n(1), n(2), n(3), n(4))
end

-- ---------------------------------------------------------------------------
-- The entry in a box's menu
-- ---------------------------------------------------------------------------

local function has_entry(box)
    local n = nil
    pcall(function()
        n = false
        box.InteractOptions:ForEach(function(k) if ue.str(k:get().TagName) == OPTION then n = true end end)
    end)
    return n
end

-- true when the entry was added just now.
local function add_entry(box)
    if has_entry(box) ~= false then return false end
    local ok, err = pcall(function() box.InteractOptions:Add({ TagName = FName(OPTION) }, FText(i18n.T("stow_menu_entry"))) end)
    if not ok then
        log.err_throttled("qol.menu", "qol: the entry in a box's menu failed: %s", tostring(err))
        return false
    end
    M.stats.menus = M.stats.menus + 1
    return has_entry(box) == true
end

-- BuildableMaster_Container.OnServerExecuteInteract(Option, ByActor, Payload),
-- post, on the world's owner.
local function on_option(c, opt_p, by_p)
    if S == nil or is_client() then return end
    if ue.try(function() return ue.str(opt_p:get().TagName) end) ~= OPTION then return end
    local by = util.param(by_p)
    if not ue.valid(by) then return end
    local pc = ue.prop(by, "Controller")
    start(by, ue.valid(pc) and ue.valid(ue.prop(pc, "NetConnection")) and pc or nil)
end

-- ---------------------------------------------------------------------------
-- The number of things in a box, for clients
-- ---------------------------------------------------------------------------

local base_of = {}               -- [class name] = its key in STORES or false
local function store_base(o)
    local cn = ue.class_name(o)
    if cn == "" then return nil end
    if base_of[cn] == nil then
        local r = false
        for name in pairs(STORES) do
            local cls = ue.find_object(CLASS[name])
            if cls and ue.try(function() return o:IsA(cls) end) == true then r = name end
        end
        base_of[cn] = r
    end
    return base_of[cn] or nil
end

local function first_uid(o)
    local jig, s = ue.prop(o, "BP_JigMultiplayer"), nil
    if not ue.valid(jig) then return "" end
    pcall(function() jig.MainContainersIDs:ForEach(function(_, e) s = s or util.guid_str(e:get()) end) end)
    return s and s ~= ZERO and s or ""
end

-- Client: what is being looked at.
local function look(o, base, now)
    local k = addr(o)
    if st.look_k ~= k then st.look_k, st.look_at = k, -100 end
    if now - st.look_at < COUNT_S or not base then return end
    local l = ue.location(o)
    if not l then return end
    st.look_at, st.seq = now, (st.seq or 0) + 1
    M.stats.asked = M.stats.asked + 1
    net.send_to_host("BOXN", st.seq, ue.class_name(o), util.loc_str(l), wire.uid_enc(first_uid(o)))
end

-- The host's own box for a client's words.
local seen = {}                  -- [class|place|uid] = the box
local function box_of(cls, place, uid)
    local id = cls .. "|" .. place .. "|" .. uid
    if ue.valid(seen[id]) then return seen[id] end
    local l, best, best_d = util.parse_loc(place), nil, nil
    if not l then return nil end
    for _, o in ipairs(ue.find_all(cls)) do
        local base = ue.valid(o) and store_base(o)
        if base then
            if uid ~= "" and first_uid(o) == uid then best = o break end
            local at = ue.location(o)
            local d = at and util.dist_sq(at, l)
            if d and d <= STORES[base] ^ 2 and (not best_d or d < best_d) then best, best_d = o, d end
        end
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    if n > 200 then seen = {} end
    seen[id] = best
    return best
end

local last_ask = {}              -- host: [controller address] = clock
local function on_count(f, pc)
    if S == nil or S.role ~= "host" then return end
    local k, now, seq = addr(pc) or -1, clock(), tonumber(f[1])
    local cls, place = f[2], f[3]
    if not seq or type(cls) ~= "string" or not cls:match("^[%w_]+$") or type(place) ~= "string" or #place > 60 then return end
    if now - (last_ask[k] or -100) < 0.05 then return end
    last_ask[k] = now
    local box, pawn = box_of(cls, place, wire.uid_dec(f[4]) or ""), ue.pawn_of(pc)
    if not ue.valid(box) then last_ask[k] = now + 1 end     -- each miss is a search through the world
    local a, b = ue.valid(box) and ue.location(box), ue.valid(pawn) and ue.location(pawn)
    if not a or not b or util.dist_sq(a, b) > COUNT_CM * COUNT_CM then return end
    local n = 0
    local ok = pcall(function()
        box.BP_JigMultiplayer.MainJigContainers:ForEach(function(_, c) c:get()[F_ITEMS]:ForEach(function() n = n + 1 end) end)
    end)
    if not ok then return end
    M.stats.told = M.stats.told + 1
    net.send_to(pc, "BOXNR", math.floor(seq), n)
end

-- The words are the game's ("{A} {B}", "Item" / "Items").
local function on_number(f)
    local n = tonumber(f[2])
    if not is_client() or not n or tonumber(f[1]) ~= st.seq or not st.look_k then return end
    n = math.floor(n)
    pcall(function() ue.local_pc():GetHUD():UpdateInteractStats(FName("Storage"), FText(n .. (n == 1 and " Item" or " Items")), false) end)
end

-- Every 0.1 s: the box under the crosshair.
local function watch(now)
    local helper = ue.prop(ue.local_pawn(), "BP_JigHelperComp")
    local o = ue.valid(helper) and ue.prop(helper, "CurrentTracActor")
    if not ue.valid(o) then st.look_k = nil return end
    local base = store_base(o)
    if not base then st.look_k = nil return end
    if base == "BuildableMaster_Container_C" and cfg.get("stow_menu") ~= false and st.menu_k ~= addr(o) then
        st.menu_k = addr(o)
        if add_entry(o) then
            for _, b in ipairs(ue.find_all(base)) do if ue.valid(b) then add_entry(b) end end
            -- the menu on the screen was built without it: the game builds it anew
            pcall(function() helper:StopInteraction() end)
            st.look_k = nil
            return
        end
    end
    if is_client() then look(o, base, now) end
end

-- ---------------------------------------------------------------------------
-- The key, hooks, tick (0.1 s)
-- ---------------------------------------------------------------------------

local function key_setting()
    local function get(k) return (tostring(cfg.get(k) or ""):gsub("%s+", "")) end
    local name, clash = get("stow_key"), nil
    for _, k in ipairs({ "chat_key", "menu_key", "players_hud_key", "emote_key", "clear_key", "vehicle_seat_key" }) do
        if name ~= "" and get(k):lower() == name:lower() then clash = k end
    end
    local id = name .. "|" .. tostring(clash)
    if id == st.key_name then return end
    st.key_name, st.was, st.key = id, true, nil
    if clash then
        log.warn("qol: stow_key = %s is also %s: off - set another key", name, clash)
    elseif name ~= "" and name:lower() ~= "none" then
        st.key = { KeyName = FName(name) }
    end
end

-- ---------------------------------------------------------------------------
-- 5. A battery or a filter in place of the one in the device, a weapon in place
-- of the one worn
-- ---------------------------------------------------------------------------

local JSI = "/Game/JigSInventory/Jigsaw/Widgets/JSIContainer.JSIContainer_C:"

local function cont_id(c) return ue.try(function() return util.guid_str(c.ContainerID) end) or ZERO end

local function first_in(cont)
    local s = nil
    each(ue.prop(cont, "ArrayOfItems"), function(e) if not s and ue.valid(e) then s = e end end)
    return s
end

local function takes(cell, da, slot)
    local o_type, o_sup = {}, {}
    local ok = pcall(function() slot:GetType(o_type) cell:IsSupportedByThis(da, o_type.Type, o_sup) end)
    return ok and o_sup["Supported?"] == true
end

-- The taken place of `dev` (or of what is mounted on it) for `slot`, the one
-- with the least left in it. None when a place is empty: the game fills that.
local function cell_for(dev, slot, da)
    local best, left, empty = nil, nil, false
    local function walk(d, depth)
        if depth > 3 then return end
        for _, g in ipairs(grids_of(d)) do
            if is_equip(g) then
                local in_it = first_in(g)
                if takes(g, da, slot) then
                    local dur = in_it and (tonumber(ue.prop(in_it, "Dur")) or 0)
                    if not dur then empty = true elseif not left or dur < left then best, left = g, dur end
                elseif in_it then
                    walk(in_it, depth + 1)
                end
            end
        end
    end
    walk(dev, 0)
    return not empty and best or nil
end

-- A worn thing that may come off by itself: no pockets.
local function plain(dev)
    for _, g in ipairs(grids_of(dev)) do if not is_equip(g) then return false end end
    return true
end

local function slot_of(comp, uid)
    local o = {}
    pcall(function() comp:DeepSearchForItem(util.guid_of(uid), o) end)
    return ue.valid(o.ItemFound) and o.ItemFound or nil
end

-- JSIContainer.OnDrop(MyGeometry, PointerEvent, Operation), any inventory grid
-- or place: what was dropped on what, as ids. The rest is done from the tick.
local function on_drop(c, _, _, op_p)
    if cfg.get("quick_swap") == false or st.swap then return end
    local cont, op = util.param(c), util.param(op_p)
    local slot = ue.valid(op) and ue.prop(op, "SlotRef")
    if not ue.valid(slot) or not ue.valid(cont) then return end
    local da = ue.prop(slot, "JigDataAsset")
    if not ue.valid(da) then return end
    local small = SWAP[ue.short(da)] == true
    if not small and (not is_equip(cont) or can_stack(slot)) then return end
    local me = ue.local_pawn()
    local comp, from = ue.valid(me) and ue.prop(me, "BP_JigMultiplayer"), ue.prop(slot, "ContainerMother")
    if not ue.valid(comp) or not ue.valid(from) or is_equip(from) then return end
    local function own(g) return addr(ue.prop(g, "JigMultiplayerComp")) == addr(comp) end
    if not own(from) or not own(cont) then return end
    local dev, cell
    if is_equip(cont) then
        dev = first_in(cont)
        if not dev then return end
        if small then
            if SWAP[ue.short(ue.prop(dev, "JigDataAsset"))] then cell = takes(cont, da, slot) and cont or nil end
        elseif not ue.valid(ue.prop(cont, "SlotMother")) and plain(dev) and takes(cont, da, slot) then
            cell = cont
        else
            return
        end
    else
        local at = ue.prop(op, "FixedSlotRef")
        dev = ue.valid(at) and ue.prop(at, "HostedItem")
    end
    if not ue.valid(dev) or addr(dev) == addr(slot) then return end
    cell = cell or cell_for(dev, slot, da)
    if not cell then return end
    local old, now = first_in(cell), clock()
    if not old then return end
    st.swap = { new = uid_of(slot), from = cont_id(from), n = tonumber(ue.prop(slot, "ItemCount")) or 1, old = uid_of(old),
        idx = math.floor(tonumber(ue.prop(slot, "SlotIndex")) or -1), cell = cell, id = cont_id(cell), what = ue.short(da), at = now, due = now + 0.15, step = 1 }
end

local function swap_step(now)
    local w = st.swap
    if now < w.due then return end
    local me = ue.local_pawn()
    local comp = ue.valid(me) and ue.prop(me, "BP_JigMultiplayer")
    local function done(why)
        st.swap = nil
        if why then log.debug("qol: %s not swapped: %s", w.what, why) end
    end
    if not ue.valid(comp) or not ue.valid(w.cell) or cont_id(w.cell) ~= w.id then return done("the device is gone") end
    local slot, inside = slot_of(comp, w.new), first_in(w.cell)
    if now - w.at > SWAP_S then
        local back = w.step == 3 and not inside and slot_of(comp, w.old)
        if back then drag(comp, back, w.cell, 0, false, 1) end
        return done("no answer at step " .. w.step .. (back and ", the old one goes back" or ""))
    end
    if w.step == 3 then                         -- the new one was asked for
        if not inside then return end
        M.stats.swaps = M.stats.swaps + 1
        log.debug("qol: a new %s is in", w.what)
        if w.n == 1 and w.idx >= 0 then put_back(w.old, { cont = w.from, idx = w.idx }) end
        return done()
    end
    local from = slot and ue.prop(slot, "ContainerMother")
    if not ue.valid(from) then return done("the game moved it") end
    if pending(slot) or (inside and pending(inside)) then return end
    if cont_id(from) ~= w.from or (tonumber(ue.prop(slot, "ItemCount")) or 1) ~= w.n then return done("the game moved it") end
    if inside then
        if w.step == 2 then return end          -- the old one is on its way out
        if uid_of(inside) ~= w.old then return done("the game put another in") end
        local o_ok, o_to, o_idx, o_rot = {}, {}, {}, {}
        pcall(function() comp:JSI_CheckIfCanAddItemToContainer(inside, o_ok, o_to, o_idx, o_rot) end)
        local to, idx = o_to.AddToContainer, tonumber(o_idx.ToIndex)
        if o_ok.Result ~= true or not ue.valid(to) or not idx or is_equip(to) then
            log.say("swap_no_room", "info", 4)
            return done("no room for the old one")
        end
        local ok, err = drag(comp, inside, to, math.floor(idx), o_rot.FinalRotation, 1)
        if not ok then return done(tostring(err)) end
        w.step, w.at = 2, now
        return
    end
    local ok, err
    if w.n > 1 then
        ok, err = pcall(function() comp:OnItemSplitRequest_Event(from, w.cell, slot, 0, w.n, 1, false) end)
    else
        ok, err = drag(comp, slot, w.cell, 0, false, 1)
    end
    if not ok then return done(tostring(err)) end
    w.step, w.at = 3, now
end

local function try_hook(fn, cb, path)
    path = (path or JIG_FN) .. fn
    if hooked[fn] or not ue.find_object(path) then return end
    hooked[fn] = pcall(RegisterHook, path, function(c, ...)
        local ok, err = pcall(cb, c, ...)
        if not ok then log.err_throttled("qol." .. fn, "qol: %s hook: %s", fn, tostring(err)) end
    end) or nil
end

function M.tick()
    if S == nil then return end
    local now = clock()
    if now >= (st.slow_at or 0) then
        st.slow_at = now + 1
        key_setting()
        try_hook("JigComp_AddNewPendingRequest", on_pending)
        try_hook("ClientFuncHandleReloadResponse", on_reloaded)
        try_hook("EventOnJigItemMouseButtonDown", on_click)
        try_hook("OnDrop", on_drop, JSI)
        if not is_client() then try_hook("OnServerExecuteInteract", on_option, BOX .. ":") end
        st.live = S.in_menu == false and ue.valid(ue.local_pawn())
    end
    if next(jobs) then work() end
    if st.swap then swap_step(now) end
    if st.asked and now - st.asked > ANSWER_S then
        st.asked = nil
        log.say("stow_host_old", "info", 4)
    end
    if not st.live then return end
    if ue.valid(ue.local_pawn()) then watch(now) end
    if not st.key then return end
    local pc = ue.local_pc()
    local down = pc and ue.try(function() return pc:IsInputKeyDown(st.key) end) == true
    local pressed = down and not st.was
    st.was = down
    if not pressed then return end
    local em, pawn = package.loaded["sdc_emotes"], ue.local_pawn()
    if not ue.valid(pawn) or em.screen_busy(pc) or em.refused(pawn) then return end
    M.stow()
end

-- Level change.
function M.reset()
    mags, jobs, st, seen, last_ask = {}, {}, { was = true }, {}, {}
end
M.reset()

function M.install(state)
    S = state
    net.on("STOW", on_stow)
    net.on("STOWR", on_answer)
    net.on("BOXN", on_count)
    net.on("BOXNR", on_number)
    net.NOW.STOW, net.NOW.STOWR, net.NOW.BOXN, net.NOW.BOXNR = true, true, true, true
end

function M.status_line()
    local s, n = M.stats, 0
    for _ in pairs(hooked) do n = n + 1 end
    return string.format("qol: hooks=%d stow key=%s | magazines back=%d no room=%d ctrl out=%d into=%d put away=%d jobs=%d failed=%d | menus=%d swaps=%d numbers asked=%d told=%d",
        n, tostring(st.key_name), s.back, s.no_fit, s.out, s.into, s.stowed, s.jobs, s.failed, s.menus, s.swaps, s.asked, s.told)
end

-- tests, ui_test.txt "qol=..." (sdc_ui)
function M.command(v)
    if v == "stow" then M.stow() return "asked" end
    return M.status_line()
end
M._t = { free_place = free_place, quick_move = quick_move, start = start, jobs = function() return jobs end }

return M
