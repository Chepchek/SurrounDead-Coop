-- Mock: sdc_clear - looking, holding, the host's checks, everyone's copy, the save.
-- usage: lua mock_clear.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path
local now = 100
os.clock = function() return now end
FName = function(s) return s end
FText = function(s) return s end
local BP_HOOKS = {}
RegisterHook = function(p, f) BP_HOOKS[p:match(":(On%a+)")] = f end

local fails, n = 0, 0
local function check(c, what)
    n = n + 1
    print((c and "  ok   " or "  FAIL ") .. what)
    if not c then fails = fails + 1 end
end

local LV = "/Game/Levels/LongdownValley.LongdownValley:PersistentLevel."
local OBJ = {}
local function obj(cls, name, props, m)
    local o = m or {}
    o._c, o._n, o._p, o._ok = cls, name, props or {}, true
    return o
end
local function level(o, path) o._path = LV .. path OBJ[o._path] = o return o end

-- the level: two chairs, a wall, a car of its own; a pack with three instances
local function actor(name, mesh, x)
    local a = level(obj("StaticMeshActor", name, {}), name)
    a._l = { X = x, Y = 0, Z = 0 }
    local c = obj("StaticMeshComponent", "SMC", { StaticMesh = obj("StaticMesh", mesh) })
    c.GetOwner = function() return a end
    a._p.StaticMeshComponent = c
    a.SetActorHiddenInGame = function(_, v) a.hidden = v end
    a.SetActorEnableCollision = function(_, v) a.coll = v end
    a.comp = c
    return a
end
local chair, wall, chair2, car, ism, pack
local function build_level()
    OBJ = {}
    chair, chair2 = actor("StaticMeshActor_1", "SM_Prop_Chair_01", 100), actor("StaticMeshActor_2", "SM_Prop_Chair_01", 150)
    wall, car = actor("StaticMeshActor_3", "SM_Bld_House_01", 100), actor("StaticMeshActor_4", "WreckedCar1", 200)
    pack = level(obj("Actor", "MeshPackActor_0"), "MeshPackActor_0")
    ism = level(obj("HierarchicalInstancedStaticMeshComponent", "HISM_7", { StaticMesh = obj("StaticMesh", "SM_Prop_TrashPile_03") }),
        "MeshPackActor_0.HISM_7")
    ism.GetOwner = function() return pack end
    ism.tf = {}
    for i = 0, 2 do ism.tf[i] = { Translation = { X = i * 200, Y = 50, Z = 0 }, Rotation = { X = 0, Y = 0, Z = 0.5, W = 0.8 }, Scale3D = { X = 2, Y = 2, Z = 2 } } end
    ism.UpdateInstanceTransform = function(_, i, t) ism.tf[i] = t end
end
build_level()

local KEY, LOOK, TOOL, DUR = false, nil, true, 100
local WORN, HINT = {}, nil
local me_pc, me, other_pc, other
local CFG = { clear_objects = true, clear_by_friends = true, clear_key = "U", emote_key = "G" }
local SAID, SENT, GIVEN, BARS, NATIVE, FILES, SLOT = {}, {}, {}, {}, {}, {}, "Slot1"
local DELAY = {}
local H = {}

package.loaded["sdc_log"] = setmetatable({ say = function(k, _, _, a) SAID[#SAID + 1] = k .. (a and (" " .. tostring(a)) or "") end },
    { __index = function() return function() end end })
package.loaded["sdc_config"] = { get = function(k) return CFG[k] end }
package.loaded["sdc_ctx"] = { addr = function(o) return o end }
package.loaded["sdc_i18n"] = { T = function(k) return k end }
package.loaded["sdc_items"] = { equipped_of = function() return { { slot = "Jig.Primary",
    actor = obj("BP_CrowbarPickup_C", "crowbar", { BP_WeaponsPickupComponent = obj("C", "c", { ["CanDamageTrashObjects?"] = TOOL }) }) } } end }
package.loaded["sdc_emotes"] = { refused = function(p) return p.busy end, screen_busy = function() return nil end }
package.loaded["sdc_consume"] = { equipment_of = function() return { { tag = "Jig.Pistol", g = "9:9:9:9" }, { tag = "Jig.Primary", g = "1:2:3:4" } } end,
    inventory = function() return { by_uid = { ["1:2:3:4"] = DUR and { dur = DUR } or nil, ["9:9:9:9"] = { dur = 50 } } } end }
package.loaded["sdc_widgets"] = { umg = function(k) return k end, new = function(k) return obj(k, k, {}, { AddChildToCanvas = function()
    return setmetatable({}, { __index = function() return function() end end }) end }) end }
StaticConstructObject = function(k)
    return obj(k, k, {}, { AddToViewport = function() end, IsInViewport = function() return true end, RemoveFromParent = function() end,
        SetVisibility = function(o, v) o.vis = v if v == 1 then HINT = nil end end })
end
package.loaded["sdc_emotes"].label = function() return { SetText = function(_, t) HINT = t end } end
package.loaded["sdc_world"] = {
    pack = function(p) return (p:gsub("^/Game/Levels/([%w_]+)%.%1:PersistentLevel%.", "~%1~")) end,
    unpack = function(s) return (s:gsub("^~([%w_]+)~", "/Game/Levels/%1.%1:PersistentLevel.")) end,
    give = function(p, da, k) GIVEN[#GIVEN + 1] = p._n .. " " .. da._n .. (k > 0 and "" or " none") return true end,
    ism = { transform = function(c, i) return c.tf[i] end,
            instance = function(c, l, hint)
                local function at(i) local t = c.tf[i] return t and math.abs(t.Translation.X - l.X) < 35 end
                if at(hint) then return hint end
                for i = 0, 9 do if at(i) then return i end end
            end },
}
package.loaded["sdc_net"] = { NOW = {}, on = function(k, f) H[k] = f end,
    send_to = function(pc, ...) SENT[#SENT + 1] = table.concat({ pc._n, ... }, "|") end,
    broadcast = function(pcs, ...) for _, pc in ipairs(pcs) do SENT[#SENT + 1] = table.concat({ pc._n, ... }, "|") end end,
    send_to_host = function(...) SENT[#SENT + 1] = table.concat({ "host", ... }, "|") end }
package.loaded["sdc_persist"] = { savegames_dir = function() return "D/" end, json_encode = function(d) return d end,
    json_decode = function(d) return type(d) == "table" and d or error("bad") end,
    files = { TAG = "_SDCoop", TEMP_SLOT = "tmp", safe_slot = function(s) return s end, read = function(p) return FILES[p] end,
        write = function(p, d) FILES[p] = d return true end, exists = function(p) return FILES[p] ~= nil end,
        remove = function(p) FILES[p] = nil end,
        rotate = function(m, b, t) FILES[b], FILES[m], FILES[t] = FILES[m], FILES[t], nil return true end } }
local ENC = package.loaded["sdc_persist"]
ENC.json_encode = function(d) return setmetatable(d, { __concat = function(a) return a end }) end

local ksl = { LineTraceSingle = function(_, _, _, _, _, _, _, _, hit)
    if not LOOK then return false end
    hit.ImpactPoint = { X = LOOK.x or 100, Y = 0, Z = 0 }
    hit.Component = { Get = function() return LOOK.comp end }
    hit.Item = LOOK.item or -1
    return true
end }
package.loaded["sdc_ue"] = {
    valid = function(o) return type(o) == "table" and o._ok == true end,
    prop = function(o, k) return type(o) == "table" and o._p and o._p[k] or nil end,
    set_prop = function(o, k, v) o._p[k] = v end,
    try = function(f) local ok, v = pcall(f) return ok and v or nil end,
    game_instance = function() return {} end,
    short = function(o) return o._n end, path = function(o) return o._path end, class_name = function(o) return o._c end,
    str = function(s) return s end, vec = function(v) return type(v) == "table" and v.X and v or nil end,
    find_object = function(p) return OBJ[p] or (p:find("^/Script") or p:find("BP_PlayerController")) and p or nil end,
    is_runtime_spawned = function(o) return (tonumber(o._n:match("_(%d+)$")) or 0) > 2000000000 end,
    location = function(o) return o and o._l end, ksl = function() return ksl end,
    local_pc = function() return me_pc end, local_pawn = function() return me end, pawn_of = function(pc) return pc.pawn end,
    load_asset = function(p) return true, obj("DA", p:match("[^.]+$")) end,
    delay = function(_, _, f) DELAY[#DELAY + 1] = f end,
    ems_current_slot = function() return SLOT end,
    hook_native = function(p, _, f) NATIVE[p:match(":(%a+)$")] = f return true end,
}
local C = require("sdc_clear")

local function player(name)
    local hud = obj("HUD", "hud", { InteractTimerWidget = obj("W", "w") }, {
        InteractTimerUI = function(_, v, t) BARS[#BARS + 1] = v and t or "off" end })
    local pawn = obj("BP_PlayerCharacter_C", name, { BP_JigHelperComp = { ActiveWeapon = { TagName = "Jig.Primary" } },
        BP_JigMultiplayer = obj("BP_JigMultiplayer_C", "jig", {}, { ServerFuncUpdateDurabilityByUID = function(_, g, m, destroy)
            WORN[#WORN + 1] = string.format("%s %s %d %s", name, g.B, m, tostring(destroy)) DUR = math.max(0, DUR - m) end }) })
    pawn._p.BP_JigHelperComp._p = {}
    pawn._l = { X = 0, Y = 0, Z = 0 }
    local cam = obj("Cam", "cam", {}, { GetCameraLocation = function() return { X = -100, Y = 0, Z = 0 } end,
        GetCameraRotation = function() return { Pitch = 0, Yaw = 0 } end })
    local pc = obj("BP_PlayerController_C", "pc" .. name, { PlayerCameraManager = cam }, { GetHUD = function() return hud end,
        IsInputKeyDown = function() return KEY end, IsLocalController = function() return name == "A" end })
    pc.pawn = pawn
    return pc, pawn
end
local S
local function start(role)
    build_level()
    C.reset()
    SAID, SENT, GIVEN, BARS, DELAY = {}, {}, {}, {}, {}
    KEY, LOOK, TOOL, DUR, WORN, HINT = false, nil, true, 100, {}, nil
    me_pc, me = player("A")
    other_pc, other = player("B")
    S = { role = role, in_menu = false, remote_pcs = role == "host" and { other_pc } or {}, client = { acked = true } }
    C.install(S)
    now = now + 100
    C.tick()
end
local function run(s) for _ = 1, math.floor(s * 10 + 0.5) do now = now + 0.1 C.tick() end end
local function delays() local d = DELAY DELAY = {} for _, f in ipairs(d) do f() end end
local function press(look, s) KEY = false run(0.1) LOOK, KEY = look, true run(s) KEY = false run(0.1) end
local function gone(a) return a.hidden == true and a.coll == false end
local T1 = "~LongdownValley~"

print("1. what can go")
for m, k in pairs({ SM_Prop_Couch_02 = "soft", SM_Prop_Table_01 = "wood", SM_Prop_Fridge_01 = "metal", WreckedBus2 = "wreck", SM_Veh_Truck_Trailer_Drawbar_02_Preset = "wreck", Wreck_Trailer = "wreck", SM_Prop_Trailer_Steps_01 = false, SM_Bld_Trailer_01 = false, SM_Prop_Barrier_Long_01 = "barrier",
    SM_Prop_TrashPile_09 = "trash", LabDesk2 = "metal", SM_Prop_Fence_01 = false, SM_Bld_House_02 = false, SM_Prop_Wall_Brick_01 = false,
    CityRoad = false, LabRoom01 = false, LabHallwaySmallDoors1 = false, Furniture_Mansion_Kitchen = false, ResortFurniture2 = false,
    SM_Prop_Container_01 = false, SM_Prop_Barrier_Rail_End_01 = false, SM_Prop_Shelter_01 = false, SM_Prop_ToiletStalls_01 = false }) do
    check(C.kind_of(m) == (k or nil), m .. " -> " .. tostring(k))
end

print("2. alone: hold, gone, material once, back")
start("standalone")
press({ comp = chair.comp }, 2)
check(not chair.hidden and BARS[1] == "clear_bar_wood" and BARS[#BARS] == "off", "let go early: it stays, the bar goes")
press({ comp = chair.comp }, 5.3)
check(gone(chair) and #GIVEN == 1 and GIVEN[1] == "A DA_WoodPlank", "held 5 s: gone, a plank")
check(#SENT == 0, "nobody to tell")
start("standalone")
KEY, LOOK = true, { comp = chair.comp } run(4) LOOK = { comp = chair2.comp } run(3)
check(not chair.hidden and not chair2.hidden, "looking away starts over")
KEY = false run(0.2)
press({ comp = chair.comp }, 5.3) KEY = true LOOK = { comp = chair2.comp } run(0.1) KEY = false
check(C.count() == 1 and C.restore_last() == 1, "the last one comes back")
run(0.2)
check(chair.hidden == false and chair.coll == true and C.count() == 0, "shown, solid again")
press({ comp = chair.comp }, 5.3)
check(gone(chair) and #GIVEN == 1, "taken away again: no second plank")
KEY, LOOK = true, { comp = chair2.comp } run(12) KEY = false run(0.1)
check(gone(chair2), "one press takes one thing")
me._l = { X = 90000, Y = 0, Z = 0 }
check(C.restore_near() == 0 and C.count() == 2, "nothing near: nothing comes back")
me._l = { X = 0, Y = 0, Z = 0 }
check(C.restore_near() == 2 and C.count() == 0, "all near come back")

print("3. what refuses")
start("standalone")
press({ comp = wall.comp }, 1)
check(SAID[1] == "clear_no" and #SAID == 1 and not wall.hidden, "a wall: said once")
press(nil, 1)
check(SAID[2] == "clear_far", "nothing in reach")
press({ comp = chair.comp, x = 600 }, 6)
check(not chair.hidden, "6 m away: no")
TOOL = false press({ comp = car.comp }, 16)
check(SAID[#SAID] == "clear_tool" and not car.hidden, "a wreck without a tool: no")
press({ comp = chair.comp }, 6)
check(SAID[#SAID] == "clear_tool" and not chair.hidden and #WORN == 0, "furniture without a tool: no")
TOOL = true press({ comp = car.comp }, 15.3)
check(gone(car) and GIVEN[1] == "A DA_ScrapMetal", "with a crowbar: gone, scrap")
me.busy = "in a vehicle" press({ comp = chair.comp }, 6)
check(not chair.hidden, "not from a vehicle") me.busy = nil
CFG.clear_objects = false press({ comp = chair.comp }, 6)
check(not chair.hidden and gone(car), "switched off: nothing new, what is gone stays") CFG.clear_objects = true
CFG.clear_key = "G" run(1.1) press({ comp = chair.comp }, 6)
check(not chair.hidden, "the emote wheel's key: off") CFG.clear_key = "U" run(1.1)
local rt = actor("StaticMeshActor_2147480001", "SM_Prop_Chair_01", 100) press({ comp = rt.comp }, 6)
check(not rt.hidden, "a thing made while playing has no common name: no")

print("3b. the price")
start("standalone")
press({ comp = chair.comp }, 5.3)
check(#WORN == 1 and WORN[1] == "A 2 4 true", "a chair wears the tool in hand by 4 (the game's function, breaks at 0): " .. tostring(WORN[1]))
press({ comp = car.comp }, 15.3)
check(WORN[2] == "A 2 25 true" and DUR == 71, "a wreck by 25")
KEY, LOOK = true, { comp = chair2.comp } run(2) TOOL = false run(4) KEY = false run(0.1)
check(not chair2.hidden and SAID[#SAID] == "clear_tool" and BARS[#BARS] == "off", "put away while holding: stops, said")
TOOL = true me._p.BP_JigHelperComp.ActiveWeapon.TagName = "Jig.Pistol" press({ comp = chair2.comp }, 6)
check(not chair2.hidden and #WORN == 2, "worn but not in hand: no")
me._p.BP_JigHelperComp.ActiveWeapon.TagName = "Jig.Primary" DUR = 3 press({ comp = chair2.comp }, 5.3)
check(gone(chair2) and DUR == 0 and SAID[#SAID] == "clear_broke", "the last of it: the thing goes, the tool breaks, said")
C.restore_near() run(0.2) press({ comp = chair.comp }, 6)
check(not chair.hidden and SAID[#SAID] == "clear_worn", "a tool at 0: no")
DUR = nil press({ comp = chair.comp }, 6)
check(not chair.hidden, "a tool the inventory does not know: no free work")
start("standalone") LOOK = { comp = chair.comp } run(0.6)
check(HINT == "clear_hint_take", "looking at a chair: the line") LOOK = { comp = wall.comp } run(0.6) check(HINT == nil, "a wall: none")
TOOL, LOOK = false, { comp = chair.comp } run(0.6) check(HINT == nil, "no tool in hand: no line")
KEY = true run(0.1) check(HINT == nil, "not while the key is held") KEY = false
CFG.clear_hint = false run(0.6) check(HINT == nil, "switched off") CFG.clear_hint = nil

print("3c. loot containers")
local INV, box = {}, nil
do
    local get = package.loaded["sdc_consume"].inventory
    package.loaded["sdc_consume"].inventory = function(j, f) if j == (box and box._p.BP_JigMultiplayer) then return { list = INV, by_uid = {} } end return get(j, f) end
end
local function new_box(cls, name)
    box = level(obj(cls, name, { ContainerLooted = false, BP_JigMultiplayer = obj("BP_JigMultiplayer_C", "boxjig", {}, { MainJigContainers = { {} } }) }), name)
    box._l = { X = 100, Y = 0, Z = 0 }
    box.SetActorHiddenInGame = function(o, v) o.hidden = v end
    box.SetActorEnableCollision = function(o, v) o.coll = v end
    local c = obj("StaticMeshComponent", "SMC", {}) c.GetOwner = function() return box end
    box.comp = c
    return box
end
start("host") local b = new_box("Container_ClothingLoot_WashingMachine_C", "WM_1")
press({ comp = b.comp }, 7)
check(not b.hidden and SAID[#SAID] == "clear_box", "not searched: search it first")
b._p.ContainerLooted, INV = true, { {} } press({ comp = b.comp }, 7)
check(not b.hidden and SAID[#SAID] == "clear_box", "searched, something left: no")
INV, b._p.BP_JigMultiplayer.MainJigContainers = {}, {} press({ comp = b.comp }, 7)
check(not b.hidden, "marked searched, but its loot was never made: no") b._p.BP_JigMultiplayer.MainJigContainers = { {} }
INV, b._p.MarkedAsStorageContainer = {}, true press({ comp = b.comp }, 7) check(not b.hidden, "a storage box: no")
b._p.MarkedAsStorageContainer = false press({ comp = b.comp }, 6.3)
check(gone(b) and GIVEN[1] == "A DA_ScrapMetal" and WORN[1] == "A 2 6 true", "searched and empty: gone, scrap, the tool wears by 6")
run(5) check(gone(b), "stays gone")
b._p.ContainerLooted, INV = false, { {} } run(2) check(gone(b), "refilled unseen: stays gone")
b._p.ContainerLooted = true run(2) check(b.hidden == false and C.count() == 0, "an item put in by who had it open: it comes back")
start("host") b = new_box("Container_MlitaryLoot_MilitaryCrate_C", "MC_1") b._p.ContainerLooted, INV = true, {} press({ comp = b.comp }, 7)
check(not b.hidden and SAID[#SAID] == "clear_no", "a military crate stays")
start("host") b = new_box("Container_ClothingLoot_WashingMachine_C", "WM_1") b._p.ContainerLooted, INV = true, { {} }
H.CLRASK({ "~LongdownValley~WM_1@100,0,0" }, other_pc) run(0.2)
check(not b.hidden and SENT[#SENT] == "pcB|CLRNO|box", "a client asks for a full one: the host says no")
start("client") b = new_box("Container_ClothingLoot_WashingMachine_C", "WM_1") b._p.ContainerLooted = true H.CLRS({ "" }, me_pc)
press({ comp = b.comp }, 6.3) check(SENT[#SENT] == "host|CLRASK|~LongdownValley~WM_1@100,0,0", "a client's searched box: the host is asked")

print("4. an instance of a pack")
start("host")
press({ comp = ism, item = 1 }, 3.3)
check(ism.tf[1].Scale3D.X == 0 and ism.tf[1].Rotation.W == 0.8 and ism.tf[0].Scale3D.X == 2, "only that one: scale 0, its place kept")
check(SENT[#SENT] == "pcB|CLR|" .. T1 .. "MeshPackActor_0.HISM_7#1@200,50,0", "told to the client: " .. tostring(SENT[#SENT]))
check(#GIVEN == 0, "rubbish gives nothing")
C.restore_last() run(0.2)
check(ism.tf[1].Scale3D.X == 2 and SENT[#SENT]:find("^pcB|CLRB|"), "back at its size, told")

print("5. the host checks a client")
WORN = {}
local A1 = T1 .. "StaticMeshActor_1@100,0,0"
SENT = {}
H.CLRASK({ A1 }, other_pc) run(0.2)
check(gone(chair) and SENT[1] == "pcB|CLR|" .. A1 and GIVEN[1] == "B DA_WoodPlank", "gone for all, the plank to who did it")
check(#WORN == 1 and WORN[1] == "B 2 4 true", "the client's own tool pays")
H.CLRASK({ T1 .. "StaticMeshActor_2@150,0,0" }, other_pc) run(0.2)
check(not chair2.hidden, "the next one at once: too fast")
now = now + 6
H.CLRASK({ A1 }, other_pc)
check(SENT[#SENT] == "pcB|CLR|" .. A1, "gone already: told again, nothing given") check(#GIVEN == 1, "... really nothing")
H.CLRASK({ T1 .. "StaticMeshActor_3@100,0,0" }, other_pc) run(0.2)
check(not wall.hidden and SENT[#SENT] == "pcB|CLRNO|no", "a wall is refused by the host too")
TOOL = false now = now + 20 H.CLRASK({ T1 .. "StaticMeshActor_4@200,0,0" }, other_pc) run(0.2)
check(not car.hidden and SENT[#SENT] == "pcB|CLRNO|tool", "a wreck without a tool")
other._l = { X = 5000, Y = 0, Z = 0 } H.CLRASK({ T1 .. "StaticMeshActor_2@4990,0,0" }, other_pc) run(0.2)
check(not chair2.hidden and SENT[#SENT] == "pcB|CLRNO|far", "from afar, with a made-up place: refused") other._l = { X = 0, Y = 0, Z = 0 }
CFG.clear_by_friends = false H.CLRASK({ T1 .. "StaticMeshActor_2@150,0,0" }, other_pc) run(0.2)
check(not chair2.hidden and SENT[#SENT] == "pcB|CLRNO|off", "friends not allowed") CFG.clear_by_friends = true
local c0 = #SENT
for _, bad in ipairs({ "", "x", "@", "/Script/Engine.Actor@1,2,3", T1 .. "Nope_1@1,2,3", T1 .. "MeshPackActor_0@0,0,0", T1 .. "StaticMeshActor_1#3@1,2,3" }) do H.CLRASK({ bad }, other_pc) end
H.CLRASK({}, other_pc) run(0.2)
check(C.count() == 1, "nonsense does nothing (" .. (#SENT - c0) .. " answers)")
TOOL = true other._p.BP_JigHelperComp.ActiveWeapon.TagName = "None" H.CLRASK({ T1 .. "StaticMeshActor_2@150,0,0" }, other_pc) run(0.2)
check(not chair2.hidden and SENT[#SENT] == "pcB|CLRNO|tool", "a client with the tool not in hand: refused by the host")
SENT = {} H.CLRHI({}, other_pc)
check(#SENT == 1 and SENT[1] == "pcB|CLRS|" .. A1, "the list for who joins")

print("6. a client")
start("client")
check(SENT[1] == "host|CLRHI", "asks for the list")
press({ comp = chair.comp }, 6)
check(#SENT == 1, "no answer yet: nothing sent")
H.CLRS({ T1 .. "StaticMeshActor_2@150,0,0;" .. T1 .. "MeshPackActor_0.HISM_7#2@400,50,0;" .. T1 .. "StaticMeshActor_99@1,1,1" }, me_pc) run(0.3)
check(gone(chair2) and ism.tf[2].Scale3D.X == 0, "the list is applied")
press({ comp = chair.comp }, 5.3)
check(SENT[#SENT] == "host|CLRASK|" .. A1 and not chair.hidden and #GIVEN == 0, "own work: the host is asked, nothing by itself")
H.CLR({ A1 }, me_pc) run(0.2) check(gone(chair), "the host's word: gone")
H.CLRB({ A1 }, me_pc) run(0.2) check(chair.hidden == false, "back")
H.CLR({ A1 }, me_pc) H.CLRB({ A1 }, me_pc) run(0.2) check(chair.hidden == false, "gone and back in one moment: back")
local late = LV .. "StaticMeshActor_99" run(1) actor("StaticMeshActor_99", "SM_Prop_Chair_01", 1) run(4)
check(gone(OBJ[late]), "a thing that was not loaded yet goes later")
H.CLRNO({ "tool" }, me_pc) check(SAID[#SAID] == "clear_tool", "the host's no is said")
check(C.restore_last() == 0 and C.count() == 3, "a client brings nothing back")
start("client") run(31) press({ comp = chair.comp }, 6)
check(SAID[1] == "clear_host_old" and #SENT == 3, "a host without this: said, after three questions")

H.CLRNO({ "off" }, me_pc) TOOL, LOOK, KEY = true, { comp = chair2.comp }, false me._p.BP_JigHelperComp.ActiveWeapon.TagName = "Jig.Primary" DUR = 50 run(0.6)
check(HINT == nil, "not allowed by the host: no line")
H.CLR({ "" }, me_pc) run(0.6) check(HINT == "clear_hint_take", "something was cleared since: allowed again, the line is back")

print("7. the save")
local MAIN = "D/Slot1_SDCoop_cleared.json"
start("host")
NATIVE.AsyncSaveActors() delays() BP_HOOKS.OnCompleted({ get = function() return me_pc end })
check(FILES[MAIN] == nil, "nothing gone: no file")
press({ comp = chair.comp }, 5.3) press({ comp = ism, item = 1 }, 3.3)
NATIVE.AsyncSaveActors() delays()
check(FILES[MAIN] == nil, "not before the game says it is saved")
BP_HOOKS.OnCompleted({ get = function() return other_pc end })
check(FILES[MAIN] == nil, "another player's save is not this one")
BP_HOOKS.OnCompleted({ get = function() return me_pc end })
check(FILES[MAIN] and #FILES[MAIN].items == 2 and #FILES[MAIN].paid == 2 and FILES[MAIN].slot == "Slot1", "saved: two things")
press({ comp = chair2.comp }, 5.3)
NATIVE.AsyncSaveActors() delays() BP_HOOKS.OnFailed({ get = function() return me_pc end }) BP_HOOKS.OnCompleted({ get = function() return me_pc end })
check(#FILES[MAIN].items == 2, "a failed save changes nothing")
-- the same world, the older save loaded
SENT = {} NATIVE.AsyncLoadActors() run(4.5)
check(chair2.hidden == false and gone(chair) and SENT[1]:find("CLRB|" .. T1 .. "StaticMeshActor_2", 1, true), "load: what was taken after the save is back")
-- a new level
start("host") NATIVE.AsyncLoadActors() run(2) check(not chair.hidden, "not before the world is up")
NATIVE.AsyncSaveActors() delays() BP_HOOKS.OnCompleted({ get = function() return me_pc end })
check(#FILES[MAIN].items == 2, "saved before the list is read: the file keeps it") run(2.5)
check(gone(chair) and ism.tf[1].Scale3D.X == 0 and C.count() == 2, "a fresh start: gone again")
C.restore_last() C.restore_last() run(0.2) press({ comp = chair.comp }, 5.3)
check(gone(chair) and #GIVEN == 0, "already paid in that save: nothing given")
SLOT = "Other" NATIVE.AsyncLoadActors() run(4.5)
check(chair.hidden == false and C.count() == 0, "another slot: everything is in its place") SLOT = "Slot1"
FILES[MAIN .. ".bak"], FILES[MAIN] = FILES[MAIN], "broken"
start("host") NATIVE.AsyncLoadActors() run(4.5) check(gone(chair), "a damaged file: the copy before it")
NATIVE.DeleteAllSaveDataForSlot(nil, nil, { get = function() return "Slot1" end })
check(next(FILES) == nil, "the slot deleted: its files too")
start("client") NATIVE.AsyncSaveActors() delays() check(next(FILES) == nil, "a client saves nothing")

print(string.format("\n%d checks, %d failed", n, fails))
os.exit(fails == 0 and 0 or 1)
