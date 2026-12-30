-- Mock: sdc_qol - the old magazine's place, Ctrl with bags, putting things away.
-- usage: lua mock_qol.lua <scripts dir>
package.path = arg[1] .. "/?.lua;" .. package.path
local now = 100
os.clock = function() return now end
FText = function(s) return s end
FName = function(s) return s end
local fails, n = 0, 0
local function check(c, what)
    n = n + 1
    print((c and "  ok   " or "  FAIL ") .. what)
    if not c then fails = fails + 1 end
end
local HOOK, H, SAID, SENT, CFG, DOWN = {}, {}, {}, {}, { stow_key = "P" }, {}
RegisterHook = function(p, f) HOOK[p:match(":(.+)$")] = f end
local function O(props, m) local o = m or {} o._p, o._ok = props or {}, true for k, v in pairs(o._p) do if o[k] == nil then o[k] = v end end return o end
local function P(v) return { get = function() return v end } end
local function A(t) return { ForEach = function(_, f) for i, v in ipairs(t) do if f(i, P(v)) then break end end end } end
local function G(k) return { A = k, B = 0, C = 0, D = 0 } end
local function U(k) return k .. ":0:0:0" end
package.loaded["sdc_log"] = setmetatable({ say = function(k, _, _, ...) SAID[#SAID + 1] = table.concat({ k, ... }, " ") end },
    { __index = function() return function() end end })
package.loaded["sdc_config"] = { get = function(k) return CFG[k] end }
package.loaded["sdc_ctx"] = { addr = function(o) return o end }
package.loaded["sdc_emotes"] = { screen_busy = function() end, refused = function() end }
package.loaded["sdc_net"] = { NOW = {}, on = function(k, f) H[k] = f end, send_to = function(_, ...) SENT[#SENT + 1] = table.concat({ ... }, "|") end,
    send_to_host = function(...) SENT[#SENT + 1] = table.concat({ "host", ... }, "|") end }
package.loaded["sdc_consume"] = { equipment_of = function() return { { tag = "Jig.PlayerSlot.Backpack", g = U(50) } } end }
local me, pc, BOXES = nil, O({}, { IsInputKeyDown = function(_, k) return DOWN[k.KeyName] == true end }), {}
package.loaded["sdc_ue"] = {
    valid = function(o) return type(o) == "table" and o._ok == true end, prop = function(o, k) return type(o) == "table" and o._p and o._p[k] or nil end,
    try = function(f) local ok, v = pcall(f) return ok and v or nil end, str = function(s) return s or "" end,
    short = function(o) return o and o._n or "?" end, path = function(o) return o._n end, location = function(o) return o._l end,
    class_name = function(o) return o._c or "" end,
    find_all = function(c) return BOXES[c] or {} end, find_object = function(p) return p end,
    local_pawn = function() return me end, local_pc = function() return pc end, pawn_of = function(p) return p.pawn end,
    delay = function(_, _, f) f() end,
}
local Q = require("sdc_qol")
local S = { role = "host", in_menu = false }
Q.install(S)

-- 1. reload
local MOVED, ITEMS, CONTS = {}, {}, {}
local jig = O({ LocalJSIContainers = A({}) }, {
    DeepSearchForItem = function(_, g, o) o.ItemFound = ITEMS[g.A] end,
    MainDeepSearchContainer = function(_, g, o) o["Array Element"] = CONTS[g.A] end,
    Jig_UnhandledEvent = function(_, from, to, i, s, turn, k) MOVED[#MOVED + 1] = string.format("%s>%s %d %s %s x%d", from._n, to._n, i, s._n, tostring(turn), k) end,
    OnItemStackRequest_Event = function(_, s, w) MOVED[#MOVED + 1] = s._n .. " onto " .. w._n end })
me = O({ BP_JigMultiplayer = jig }, { JigMP_GetLootWidget = function(_, _, o) o["Valid?"] = DOWN.box == true end })
local FIT, TURN = true, false
local function cont(id, equip, props)
    props = props or {} props.ContainerID = G(id)
    local c = O(props, { _n = "c" .. id, ["IsEquipTo?"] = function() return equip == true end,
        CanAddItemToSlot = function(_, _, _, _, r, t) r.Result, t["RotatedVector?"] = FIT, TURN end,
        CheckIfCapacityContainer = function() return false end, IsSupportedByThis = function(s, _, _, o) o["Supported?"] = s.takes ~= false end,
        GetEmptySlotTryRotated_NonPure = function(_, _, a, b, r) a["Found?"], b.ToSlotIndex, r["Rotated?"] = true, 4, true end,
        CheckWeightLimit = function(_, _, _, o) o.Result = true end })
    CONTS[id] = c
    return c
end
local AMMO = O({}, { _n = "DA_Ammo" })
local function item(id, c, i, props)
    props = props or {}
    props.ItemUniqueID, props.ContainerMother, props.SlotIndex, props.ItemDim, props.JigDataAsset = G(id), c, i, { X = 1, Y = 2 }, props.JigDataAsset or AMMO
    ITEMS[id] = O(props, { _n = "i" .. id, IsCTRLDown = function(_, o) o.CTRL_Down = DOWN.LeftControl == true end,
        IsALTDown = function(_, o) o.CTRL_Down = DOWN.LeftAlt == true end, GetType = function(_, o) o.Type = "t" end,
        ["CanStack?"] = function(s, a, b) a.CanStack, b.FreeSpaceAvailable = s.stacks == true, true end })
    return ITEMS[id]
end
local vest, pack, gun = cont(1), cont(2), cont(3, true)
now = now + 2 Q.tick()
check(HOOK.OnServerExecuteInteract and HOOK.JigComp_AddNewPendingRequest and HOOK.ClientFuncHandleReloadResponse and HOOK.EventOnJigItemMouseButtonDown and HOOK.OnDrop, "five hooks")
local new, old = item(11, vest, 7), item(12, gun, 0)
local function reload(ok) HOOK.JigComp_AddNewPendingRequest(P(jig), P(new)) HOOK.JigComp_AddNewPendingRequest(P(jig), P(old))
    old._p.ContainerMother, old.ContainerMother, old._p.SlotIndex = pack, pack, 2
    HOOK.ClientFuncHandleReloadResponse(P(jig), P(ok), P(G(12)), P(G(2)), P(2), P(false), P(G(11)), P(G(3))) end
reload(true) check(MOVED[1] == "c2>c1 7 i12 false x1", "the old magazine goes to slot 7 of the vest: " .. tostring(MOVED[1]))
MOVED, TURN = {}, true reload(true) check(MOVED[1] == "c2>c1 7 i12 true x1", "turned when it fits only so")
MOVED, FIT, TURN = {}, false, false reload(true) check(#MOVED == 0, "a bigger one stays") FIT = true
reload(false) check(#MOVED == 0, "a refused reload: nothing")
CFG.reload_back = false reload(true) check(#MOVED == 0, "switched off") CFG.reload_back = nil
HOOK.JigComp_AddNewPendingRequest(P(O()), P(new)) check(#MOVED == 0, "another component: ignored")

-- 2. Ctrl
local win = O({}, { IsVisible = function() return true end })
local med = item(20, pack, 0, { WindowContainer = win })
local medgrid = cont(4, false, { SlotMother = med, ArrayOfItems = A({}) }) med._p.SlotContainer = medgrid
local inbag, pill = item(21, medgrid, 0), item(22, pack, 5, { ItemCount = 3 })
pack._p.ArrayOfItems, vest._p.ArrayOfItems = A({ med, pill }), A({})
jig._p.LocalJSIContainers = A({ vest, pack })
jig.JSI_CheckIfCanAddStackItemToContainer = function(_, _, r) r.Result = false end
jig.JSI_CheckIfCanAddItemToContainer = function(_, _, r, t, i, f) r.Result, t.AddToContainer, i.ToIndex, f.FinalRotation = true, vest, 9, false end
local function click(s, b) MOVED = {} HOOK.EventOnJigItemMouseButtonDown(P(jig), P(s.ContainerMother), P(s), P({ KeyName = b or "LeftMouseButton" })) return MOVED[1] end
check(click(inbag) == nil, "no Ctrl: nothing") DOWN.LeftControl = true
check(click(inbag) == "c4>c1 9 i21 false x1", "out of the bag: " .. tostring(MOVED[1]))
check(click(pill) == "c2>c4 4 i22 true x3", "into the open bag: " .. tostring(MOVED[1]))
check(click(med) == nil, "the bag never into itself")
medgrid.takes = false check(click(pill) == nil, "a bag that does not take it") medgrid.takes = nil
local pill2 = item(23, medgrid, 1) pill2.stacks, pill.stacks = true, true medgrid._p.ArrayOfItems = A({ pill2 })
check(click(pill) == "i22 onto i23", "onto a stack in the bag") pill.stacks = nil
win.IsVisible = function() return false end check(click(pill) == nil, "no bag open: nothing") win.IsVisible = function() return true end
check(click(inbag, "RightMouseButton") == nil, "the other button") DOWN.box = true check(click(inbag) == nil, "a box is open: the game's own") DOWN.box = nil
DOWN.LeftAlt = true check(click(inbag) == nil, "with Alt: nothing") DOWN.LeftAlt = nil
CFG.ctrl_bags = false check(click(inbag) == nil, "switched off") CFG.ctrl_bags = nil DOWN = {}

-- 3. putting away: inventories as the host has them
local F = { items = "ContainerItems_16_16E3D87B4C0AC5D6C9C861B96B5ABA8B", slots = "ContainerSlots_13_97B5C4324E23EC5C1D899EA59CCDD3AC" }
local function inv(grids)          -- { [uid] = { cols, n, items = { { uid, da, count, at, x, y, subs } } } }
    local J = O({}, { g = grids })
    local function conts()
        local out = {}
        for _, g in ipairs(grids) do
            local sl, its = {}, {}
            for i = 0, g.n - 1 do sl[i + 1] = { HostingUID_12_7B8F2C70428BC8D03C43329582545C16 = G(0) } end
            for _, it in ipairs(g.items) do
                for r = 0, (it.y or 1) - 1 do for k = 0, (it.x or 1) - 1 do sl[it.at + r * g.cols + k + 1].HostingUID_12_7B8F2C70428BC8D03C43329582545C16 = G(it.uid) end end
                local subs = {}
                for _, s in ipairs(it.subs or {}) do subs[#subs + 1] = { UniqueID_9_C5CA265F40546A19DEB2539CEC625BC7 = G(s) } end
                its[#its + 1] = { UniqueServerID_37_C49AE0DA449ACAE3BE4633A263303B68 = G(it.uid), SubContainers_35_9B8F8C174A191BE2B5DAE19C1EB3FAAE = A(subs),
                    ItemInfo_25_937A083B4BD3D9B590E0A69C76A4F6F7 = { Count_8_DD79AF2A46126A338C8DCCB4616D91CD = it.count or 1, ItemID_28_01CA27D84AF7D1014D9E2E83894C1848 = it.da,
                        Durability_22_A3557C454274D193D47AB9B71FB0C0CA = { X = it.dur or 0 }, ItemVec_13_4DB12E4E4F80730BD25ACFA6FA51AD0A = { X = it.x or 1, Y = it.y or 1 } } }
            end
            out[#out + 1] = { ReplicationUID_23_EB27D09649B6E02591DCA98708B06332 = G(g.uid), InContainerUID_24_D1504ED7438699C73EA046AD734E79BF = G(g.inside or 0), Columns_4_1D84448048078D988999ABA138CE1809 = g.cols, [F.slots] = A(sl), [F.items] = A(its) }
        end
        return A(out)
    end
    setmetatable(J, { __index = function(_, k) if k == "MainJigContainers" then return conts() end end })
    return J
end
local function find(J, uid) for _, g in ipairs(J.g) do for i, it in ipairs(g.items) do if it.uid == uid then return it, g, i end end end end
local REFUSE = false
local function player(J)
    J.SERVER_RequestStackItem = function(_, from, to, d, r, max)
        local a, g, i = find(from, d.A) local b = find(to, r.A) local k = math.min(a.count, max - b.count)
        b.count, a.count = b.count + k, a.count - k if a.count == 0 then table.remove(g.items, i) end end
    J.SERVER_RequestMoveItemToAnotherComp = function(_, from, to, u, turn, i, c)
        if REFUSE then return end
        local a, g, k = find(from, u.A) table.remove(g.items, k) a.at = i if turn then a.x, a.y = a.y, a.x end
        for _, tg in ipairs(to.g) do if tg.uid == c.A then tg.items[#tg.items + 1] = a end end end
    return O({ BP_JigMultiplayer = J }, { _n = "pawn", _l = { X = 0, Y = 0, Z = 0 } })
end
local function box(x, grids, props) props = props or {} props.BP_JigMultiplayer = inv(grids) local b = O(props, { _n = "box", _l = { X = x, Y = 0, Z = 0 } }) return b end
local NAIL, BEAN, GUNDA, ROCK = O({ MaxStack = 50, ["CanStack?"] = true }, { _n = "Nail" }), O({ MaxStack = 1 }, { _n = "Bean" }), O({ MaxStack = 1 }, { _n = "Gun" }), O({ MaxStack = 1 }, { _n = "Rock" })
local J, near, far
local function world()
    J = inv({ { uid = 40, cols = 2, n = 2, items = { { uid = 50, da = ROCK, at = 0, subs = { 41 } } } },
        { uid = 41, inside = 50, cols = 4, n = 16, items = { { uid = 60, da = NAIL, count = 30, at = 0 }, { uid = 61, da = BEAN, at = 1, x = 1, y = 2 },
            { uid = 62, da = GUNDA, at = 2, subs = { 42 } }, { uid = 63, da = ROCK, at = 3 } } },
        { uid = 42, cols = 1, n = 1, items = {} }, { uid = 43, cols = 2, n = 4, items = { { uid = 64, da = BEAN, at = 0 } } } })
    near = box(300, { { uid = 70, cols = 3, n = 6, items = { { uid = 80, da = NAIL, count = 40, at = 0 }, { uid = 81, da = BEAN, at = 1 }, { uid = 82, da = GUNDA, at = 2 } } } })
    far = box(5000, { { uid = 71, cols = 3, n = 6, items = { { uid = 83, da = ROCK, at = 0 } } } })
    BOXES = { BuildableMaster_Container_C = { near, far } }
    return player(J)
end
me = world()
local function run(k) for _ = 1, k or 10 do now = now + 0.1 Q.tick() end end
now = now + 2 run(2) DOWN.P = true run(8) DOWN.P = false
local nj = near._p.BP_JigMultiplayer
check(find(nj, 80).count == 50 and find(nj, 60) and find(nj, 60).count == 20, "nails: the stack is filled, the rest beside it")
local bean = find(nj, 61) check(bean and bean.x == 2 and bean.y == 1 and bean.at == 4, "a tall can goes in turned: " .. tostring(bean and bean.at))
check(find(J, 62) and find(J, 63) and find(J, 64), "the gun, a thing only a far box holds and what is in the clothes stay")
check(SAID[#SAID] == "stow_done 2 1 0", "said: " .. tostring(SAID[#SAID])) check(#SAID == 1, "one press, one job")
me = world() near._p.BP_JigMultiplayer.g[1].n = 3 near._p.BP_JigMultiplayer.g[1].items[1].count = 50 run(2) Q.stow() run(5)
check(find(J, 60) and find(J, 61) and SAID[#SAID] == "stow_full", "no room: all stays: " .. SAID[#SAID])
me = world() local ng = near._p.BP_JigMultiplayer.g   -- the box's gun holds nails: its magazine is a grid of its own
ng[1].items = { { uid = 82, da = GUNDA, at = 2, subs = { 72 } } } ng[2] = { uid = 72, inside = 82, cols = 1, n = 2, items = { { uid = 84, da = NAIL, count = 5, at = 0 } } }
run(2) Q.stow() run(8) check(find(J, 60).count == 30 and ng[2].items[1].count == 5 and #ng[2].items == 1, "never into a magazine lying in the box")
me = world() near._p.BP_JigMultiplayer.g[1].n = 3 J.g[2].items = { J.g[2].items[1] } run(2) Q.stow() run(8)
check(find(J, 60).count == 20 and SAID[#SAID] == "stow_some 1 1 1", "a part of a stack went in: said so: " .. SAID[#SAID])
me = world() REFUSE = true Q.stow() run(8) check(find(J, 61) and next(Q._t.jobs()) == nil, "refused by the game: the item stays, the job ends") REFUSE = false
me = world() BOXES = {} Q.stow() check(SAID[#SAID] == "stow_no_box", "no boxes")
BOXES = { BP_LootContainer_C = { near } } Q.stow() check(SAID[#SAID] == "stow_no_box", "a loot box not marked as storage: not used")
near._p.MarkedAsStorageContainer = true Q.stow() run(8) check(not find(J, 61), "marked: used")
-- a client asks, the host works on that player's things
local other, cpc = world(), {} cpc.pawn = other H.STOW({}, cpc) run(8)
check(SENT[#SENT] == "STOWR|2|1|1|0" and not find(J, 61), "a client's request: " .. tostring(SENT[#SENT]))
S.role = "client" H.STOW({}, cpc) check(next(Q._t.jobs()) == nil, "a client starts no job for others")
Q.stow() Q.stow() check(SENT[#SENT] == "host|STOW" and SENT[#SENT - 1] ~= "host|STOW", "the client asks once")
H.STOWR({ "3", "2", "4", "1" }) check(SAID[#SAID] == "stow_some 3 2 1", "its answer") Q.stow() run(205) check(SAID[#SAID] == "stow_host_old", "no answer: an old host")
CFG.emote_key = "P" now = now + 2 run(2) local k = #SENT DOWN.P = true run(3) check(#SENT == k, "the key of the emote wheel: off") DOWN.P = nil

-- 4. the entry in a box's menu
local function menu(b)          -- InteractOptions: tag -> text
    local list = { { "Jig.InteractOptions.Option1", "Interact" } }
    b._c, b.IsA = "Buildable_StorageCrate_C", function(_, c) return c:match("BuildableMaster_Container_C$") ~= nil end
    b.InteractOptions = { list = list, ForEach = function(_, f) for _, e in ipairs(list) do f(P({ TagName = e[1] }), P(e[2])) end end,
        Add = function(_, k, v) list[#list + 1] = { k.TagName, v } end }
    return b
end
CFG.emote_key, S.role = nil, "host"
me = world() menu(near) menu(far)
local stops, stats = 0, {}
local helper = O({ CurrentTracActor = near }, { StopInteraction = function() stops = stops + 1 end })
me._p.BP_JigHelperComp = helper
pc.GetHUD = function() return { UpdateInteractStats = function(_, a, b) stats[#stats + 1] = a .. ": " .. b end } end
now = now + 2 run(3)
local e = near.InteractOptions.list
check(#e == 2 and e[2][1] == "Jig.InteractOptions.Option5" and e[2][2] ~= "" and e[2][2] ~= "stow_menu_entry", "the entry is in the menu: " .. tostring(e[2] and e[2][2]))
check(#far.InteractOptions.list == 2 and stops == 1, "in every box at once, the open menu is built anew once")
local s0 = #SENT helper._p.CurrentTracActor = far run(3) helper._p.CurrentTracActor = near run(3)
check(#e == 2 and stops == 1 and #SENT == s0, "not twice; the host asks nobody")
local function choose(by, opt) HOOK.OnServerExecuteInteract(P(near), P({ TagName = "Jig.InteractOptions." .. opt }), P(by)) end
choose(me, "Option1") check(next(Q._t.jobs()) == nil, "another entry: nothing")
local a0 = #SAID choose(me, "Option5") run(8) check(#SAID == a0 + 1 and SAID[#SAID] == "stow_done 2 1 0", "chosen by the host: " .. tostring(SAID[#SAID]))
other = world() cpc = O({ NetConnection = O() }, { pawn = other }) other._p.Controller = cpc
s0 = #SENT choose(other, "Option5") run(8) check(#SENT == s0 + 1 and SENT[#SENT] == "STOWR|2|1|1|0", "chosen by a client: " .. tostring(SENT[#SENT]))
CFG.stow_menu = false me = world() menu(near) me._p.BP_JigHelperComp = O({ CurrentTracActor = near }, { StopInteraction = function() end }) now = now + 2 run(3)
check(#near.InteractOptions.list == 1, "switched off: no entry") CFG.stow_menu = nil

-- 5. the number of things, for a client
me = world() menu(near) near._p.BP_JigMultiplayer.MainContainersIDs = A({ G(70) }) near._p.InteractOptions = near.InteractOptions
me._p.BP_JigHelperComp = O({ CurrentTracActor = near }, { StopInteraction = function() end })
S.role = "client" now = now + 2 s0 = #SENT run(4)
local ask = SENT[#SENT] check(#SENT == s0 + 1 and ask:match("^host|BOXN|%d+|Buildable_StorageCrate_C|"), "a client asks: " .. tostring(ask))
local f = {} for v in (ask:gsub("^host|BOXN|", "") .. "|"):gmatch("([^|]*)|") do f[#f + 1] = v end
run(25) check(#SENT == s0 + 2, "again while it looks")
S.role = "host" BOXES.Buildable_StorageCrate_C = { far, near } cpc = { pawn = me }
s0 = #SENT now = now + 1 H.BOXN(f, cpc) check(SENT[#SENT] == "BOXNR|" .. f[1] .. "|3", "the host counts: " .. tostring(SENT[#SENT]))
H.BOXN(f, cpc) check(#SENT == s0 + 1, "not too often")
now = now + 1 me._l = { X = 9000, Y = 0, Z = 0 } H.BOXN(f, cpc) check(#SENT == s0 + 1, "a player far away: no answer") me._l = { X = 0, Y = 0, Z = 0 }
now = now + 1 H.BOXN({ "1", "x;y", "0,0,0", "" }, cpc) H.BOXN({ "1" }, cpc) H.BOXN({}, cpc) check(#SENT == s0 + 1, "nonsense: no answer")
S.role = "client" H.BOXNR({ f[1], "3" }) check(#stats == 0, "an old answer is not shown")
local last = tostring(math.floor(tonumber(f[1]) + 1)) H.BOXNR({ last, "3" }) check(stats[1] == "Storage: 3 Items", "shown: " .. tostring(stats[1]))
H.BOXNR({ last, "1" }) check(stats[2] == "Storage: 1 Item", "one: " .. tostring(stats[2]))
me._p.BP_JigHelperComp._p.CurrentTracActor = nil run(3) H.BOXNR({ last, "3" }) check(#stats == 2, "looking away: nothing")
-- 6. a new battery onto a flashlight
S.role, BOXES = "host", {}
local BAT, LAMP = O({}, { _n = "DA_Battery" }), O({}, { _n = "DA_Flashlight" })
local function lamp(uid, holder, c_id, old)       -- a device in `holder` with one place for a battery
    local d = item(uid, holder, 0, { JigDataAsset = LAMP })
    local g = cont(c_id, true, { SlotMother = d, ArrayOfItems = A(old and { old } or {}) }) g._p.JigMultiplayerComp = jig
    g.IsSupportedByThis = function(_, da, _, o) o["Supported?"] = da == BAT end d._p.SlotContainer = g
    return d, g
end
local bag, hand = cont(80), cont(81, true) bag._p.JigMultiplayerComp, hand._p.JigMultiplayerComp = jig, jig
local dead, fresh, dev, cell
local function setup(count, empty)
    dead, fresh = item(90, nil, 0, { JigDataAsset = BAT, Dur = 3 }), item(91, bag, 2, { JigDataAsset = BAT, Dur = 100, ItemCount = count or 1 })
    dev, cell = lamp(92, hand, 82, not empty and dead or nil) dead._p.ContainerMother, dead.ContainerMother = cell, cell hand._p.ArrayOfItems = A({ dev })
    MOVED, me = {}, O({ BP_JigMultiplayer = jig }) Q.reset() now = now + 2 Q.tick()
end
jig.JSI_CheckIfCanAddItemToContainer = function(_, _, r, t, i, f) r.Result, t.AddToContainer, i.ToIndex, f.FinalRotation = DOWN.full ~= true, bag, 9, false end
jig.OnItemSplitRequest_Event = function(_, from, to, s, i, all, k) MOVED[#MOVED + 1] = string.format("split %s>%s %s %d %d/%d", from._n, to._n, s._n, i, k, all) end
local function drop(s, on, fixed) HOOK.OnDrop(P(on), P(nil), P(nil), P(O({ SlotRef = s, FixedSlotRef = fixed }))) end
local function wait(k) for _ = 1, k do now = now + 0.1 Q.tick() end end
setup() drop(fresh, hand) check(#MOVED == 0, "the game's own drop first") wait(3)
check(#MOVED == 1 and MOVED[1] == "c82>c80 9 i90 false x1", "the old one goes out: " .. tostring(MOVED[1]))
wait(3) check(#MOVED == 1, "waits for the host") cell._p.ArrayOfItems = A({}) wait(1)
check(#MOVED == 2 and MOVED[2] == "c80>c82 0 i91 false x1", "the new one goes in: " .. tostring(MOVED[2]))
cell._p.ArrayOfItems = A({ fresh }) wait(2) check(Q.status_line():find("swaps=1", 1, true) and #MOVED == 2, "counted once")
setup(3) drop(fresh, hand) wait(3) cell._p.ArrayOfItems = A({}) wait(1) check(MOVED[2] == "split c80>c82 i91 0 1/3", "one of a stack: " .. tostring(MOVED[2]))
setup() drop(fresh, cell) wait(3) check(#MOVED == 1, "dropped right onto the old one")
setup() drop(fresh, bag, O({ HostedItem = dev })) wait(3) check(#MOVED == 1, "a flashlight that lies in the bag")
setup(1, true) drop(fresh, hand) wait(3) check(#MOVED == 0, "an empty flashlight: the game's own")
setup() fresh._p.ContainerMother = vest drop(fresh, hand) check(#MOVED == 0, "from a box: nothing")
setup() drop(fresh, hand) fresh._p.ItemCount = 0 wait(5) check(#MOVED == 0, "the game did it: left alone")
setup() DOWN.full = true local said = #SAID drop(fresh, hand) wait(5) check(#MOVED == 0 and #SAID == said + 1 and SAID[#SAID] == "swap_no_room", "no room: said, nothing moved") DOWN.full = nil
setup() drop(fresh, hand) wait(3) cell._p.IsPending = nil wait(60) check(#MOVED == 1, "no answer: given up")
drop(fresh, hand) wait(3) check(#MOVED == 2, "and may be tried again")
setup() CFG.quick_swap = false drop(fresh, hand) wait(3) check(#MOVED == 0, "switched off") CFG.quick_swap = nil
setup() drop(pill, hand) wait(3) check(#MOVED == 0, "another thing: nothing")
setup() local gunner, rail = lamp(93, hand, 83, dev) rail.IsSupportedByThis = function(_, _, _, o) o["Supported?"] = false end hand._p.ArrayOfItems = A({ gunner })
drop(fresh, hand) wait(3) check(#MOVED == 1 and MOVED[1]:match("^c82>c80"), "a light on a weapon")
setup(1, true) gunner, rail = lamp(93, hand, 83, dev) rail.IsSupportedByThis = function(_, _, _, o) o["Supported?"] = false end hand._p.ArrayOfItems = A({ gunner })
drop(fresh, hand) drop(fresh, rail) wait(3) check(#MOVED == 0, "an empty light on a weapon: the game's own")
-- 7. a weapon onto a worn one
local GUN, main, worn, spare = O({}, { _n = "DA_Gun" })
local function arm()
    setup() main = cont(84, true) main._p.JigMultiplayerComp = jig main.IsSupportedByThis = function(_, da, _, o) o["Supported?"] = da == GUN end
    worn, spare = item(94, main, 0, { JigDataAsset = GUN }), item(95, bag, 12, { JigDataAsset = GUN })
    main._p.ArrayOfItems = A({ worn })
end
arm() drop(spare, main) wait(3) check(MOVED[1] == "c84>c80 9 i94 false x1", "the worn one goes to the bag: " .. tostring(MOVED[1]))
main._p.ArrayOfItems = A({}) worn._p.ContainerMother, worn.ContainerMother = bag, bag wait(1) check(MOVED[2] == "c80>c84 0 i95 false x1", "the new one is worn")
main._p.ArrayOfItems = A({ spare }) FIT, TURN = true, false wait(1) check(MOVED[3] == "c80>c80 12 i94 false x1", "the old one ends where the new one lay: " .. tostring(MOVED[3]))
arm() drop(spare, main) wait(3) main._p.ArrayOfItems = A({}) worn._p.ContainerMother, worn.ContainerMother = bag, bag wait(45)
check(#MOVED == 3 and MOVED[3] == "c80>c84 0 i94 false x1", "the new one was refused: the old one is worn again: " .. tostring(MOVED[3]))
arm() worn._p.SlotContainer = cont(85) drop(spare, main) wait(3) check(#MOVED == 0, "a worn thing with pockets: the game's own")
arm() drop(pill, main) wait(3) check(#MOVED == 0, "a thing that does not go there")
arm() spare.stacks = true drop(spare, main) wait(3) check(#MOVED == 0, "stacks (grenades): the game's own")
arm() main._p.ArrayOfItems = A({}) drop(spare, main) wait(3) check(#MOVED == 0, "an empty place: the game's own")
print(string.format("%d checks, %d failed", n, fails))
os.exit(fails == 0 and 0 or 1)
