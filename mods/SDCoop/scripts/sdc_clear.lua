-- SDCoop: taking things out of the world: rubbish, furniture, road blocks,
-- wrecks (config clear_objects, clear_by_friends, clear_key).
--
-- Look at a thing, hold the key (U on foot), wait for the game's timer bar:
-- the thing is gone for every player, stays gone in the save, and the host
-- can bring it back (panel, World tab). It gives a little cloth, planks or
-- scrap, once per thing. The price: a tool that breaks things must be in the
-- player's hands, and each thing wears it (KINDS.wear, of 100); at 0 it
-- breaks. The host checks and wears it, for a client too. A line on the
-- screen says what can be done with the thing looked at while the tool is in hand (clear_hint).
--
-- What can go is a list of model names (KINDS): only single things the level
-- itself holds. Walls, roads, doors, fences, loot containers, the merged
-- "whole room" models of the mansion and the resort are not on it. In the
-- level (LongdownValley, 2026-12) such a thing is one of two kinds:
--   StaticMeshActor         one actor: hidden, collision off (what the game
--                           does with a broken TrashObject);
--   an instance of a HierarchicalInstancedStaticMeshComponent in one of the
--                           MeshPackActor_LongdownValley_N: its scale goes to
--                           0 (the engine then drops its body). Never removed:
--                           the indices of the others would shift, and it
--                           could not come back.
-- Neither replicates. Every machine has the same level, so a thing is named
-- by path (+ index and place for an instance) and each machine hides its own:
--   client -> host   CLRHI               the list, please (after a join)
--                    CLRASK|entry        this player finished taking it away
--   host -> client   CLRS|entry;entry..  things that are gone (may be empty)
--                    CLR|entry  CLRB|entry   gone / back
--                    CLRNO|reason        the host said no
-- entry = <path>[#index]@x,y,z
--
-- Saved with the game's own save, as sdc_deathbox does its boxes: the list as
-- it was when EMS AsyncSaveActors began goes to <slot>_SDCoop_cleared.json
-- once the game reports that save done; a load brings the world to the list
-- of that slot (none: everything is back).

local log = require("sdc_log")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local ctx = require("sdc_ctx")
local net = require("sdc_net")
local util = require("sdc_util")
local i18n = require("sdc_i18n")
local W = require("sdc_widgets")
local items = require("sdc_items")
local world = require("sdc_world")
local consume = require("sdc_consume")

local M = { stats = { taken = 0, back = 0, asked = 0, refused = 0, missing = 0, saved = 0, worn = 0 } }
local S
local addr = ctx.addr
local clock = os.clock

local RES = "/Game/Inventory/Items/DataAssets/CraftingMaterials/Resources/"
local CLOTH, PLANK, SCRAP = RES .. "DA_Cloth.DA_Cloth", RES .. "DA_WoodPlank.DA_WoodPlank", RES .. "DA_ScrapMetal.DA_ScrapMetal"

-- secs = how long the key is held; wear = what it takes off the tool in hand
-- (a crowbar, hammer, sledgehammer, pickaxe or ice axe: the game's own "can
-- break trash"; a tool has 100 when new, a locked door takes 10); reach = cm
-- from the player to the thing's own point (the host's check).
local KINDS = {
    trash   = { secs = 3, wear = 2, reach = 900 },
    soft    = { secs = 4, wear = 4, reach = 800, give = CLOTH, min = 1, max = 2 },
    wood    = { secs = 5, wear = 4, reach = 800, give = PLANK, min = 1, max = 2 },
    metal   = { secs = 6, wear = 6, reach = 800, give = SCRAP, min = 1, max = 3 },
    barrier = { secs = 8, wear = 10, reach = 1000, give = SCRAP, min = 1, max = 2 },
    wreck   = { secs = 15, wear = 25, reach = 1500, give = SCRAP, min = 5, max = 10 },
}
M.KINDS = KINDS

-- Model name -> kind. NOT first, then the first match; no match = stays.
local NOT = { "^SM_Prop_Car_Ornament", "^SM_Prop_Car_Bear", "^SM_Prop_Barrier_Rail", "^SM_Prop_Barrier_Booth", "^SM_Prop_Barrier_Gate",
              "^SM_Prop_Trailer", "_Glass$" }
local PATTERNS = {
    { "wreck", { "^WreckedCar", "^WreckedBus", "^WreckCar", "^Wreck_", "^SM_Prop_Car_Wrecked", "^SM_Veh_Truck_Trailer", "^SM_Prop_Ute_Wreck", "^SM_Prop_Truck_Rusted",
                 "^SM_Veh_Light_.*Destroyed", "^SM_Veh_Tank_.*Destroyed", "^SM_Veh_Radar_Tank_.*Destroyed", "^SM_Veh_Rocket_Truck_.*Destroyed",
                 "^SM_Veh_Truck_Destroyed", "^SM_Veh_Pickup_.*Destroyed", "^SM_Veh_Armored_Car_Destroyed" } },
    { "trash", { "^SM_Prop_TrashPile", "^SM_Prop_JunkPile", "^SM_Prop_Junk_Stack", "^SM_Prop_BurnPile", "^SM_Prop_Rubbish_", "^SM_Prop_RubbishBin",
                 "^SM_Prop_Rubble_Pile", "^SM_Env_Rubble_P", "^SM_Prop_Trash", "^SM_Prop_Paper", "^SM_Prop_Cardboard", "^SM_Prop_BodyBag",
                 "^SM_Prop_DeadBody", "^SM_DeadBody", "^SM_Prop_Dumpster_Rubbish", "^SM_Prop_Tyre", "^SM_Prop_TireWall", "^SM_Prop_Wall_Brick_Pile",
                 "^SM_Prop_Bin_", "^SM_Prop_DustBin", "^SM_Prop_Cafe_Bin", "^SM_Prop_Luggage", "^SM_Prop_ShoppingCart_Broken", "^SM_Prop_Bike_Broken",
                 "^SM_Prop_FlowerPot", "^SM_Prop_Planter", "^LabTrashCan", "^prop_FBH_TrashCan", "^Prop_PoliceStation_Plant",
                 "^Prop_PoliceStation_FileBox", "^Prop_PoliceStation_EvidenceBox", "^SM_Prop_Mannequin", "^SM_Prop_Toilet_Paper" } },
    { "barrier", { "^SM_Prop_Barricade", "^SM_Prop_Barrier", "^SM_Prop_Sandbag_Wall", "^SM_Prop_SpikeWall", "^SM_Prop_TankTrap", "^SM_Prop_Pole_Barrier",
                   "^SM_Prop_Traffic_Barrel", "^SM_Prop_Road_Barrier", "^prop_FBH_Barricade" } },
    { "soft", { "^SM_Prop_Couch", "^SM_Prop_Bed_Mattress", "^SM_Prop_BedMatress", "^SM_Prop_Bed_Pillow", "^SM_Prop_Chair_Soft", "^SM_Prop_Sleeping_Bag",
                "^SM_Prop_Seat_", "^SM_Prop_Curtain", "^SM_Prop_Window_Curtain", "^SM_Prop_Tent_", "^SM_Prop_Hunting_Tent", "^SM_Prop_Gym_Yoga",
                "^SM_Prop_Gym_Boxing", "^SM_Prop_Deckchair", "^SM_Prop_Camp_Chair", "^SM_Prop_Umbrella", "^SM_Prop_WashingLine", "^SM_Prop_Clothes_",
                "^Futon", "^ConfyChair", "^OfficeChair", "^SM_Prop_OfficeChair", "^prop_FBH_OfficeChair", "^Prop_PoliceStation_OfficeChair",
                "^Prop_PoliceStation_Sofa", "^ResortBeachChair", "^SM_Bld_Diner_Booth_Seat" } },
    { "metal", { "^SM_Prop_Bed_Hospital", "^SM_Prop_Bed_Stretcher", "^SM_Prop_Bed_Military", "^SM_Prop_Bed_Bunk", "^SM_Prop_BunkBed", "^SM_Prop_BathroomSink",
                 "^SM_Prop_Bathtub", "^SM_Prop_Sink", "^SM_Prop_Shower", "^SM_Prop_Toilet_", "^SM_Prop_Fridge", "^SM_Prop_Freezer", "^SM_Prop_Oven_Broken",
                 "^SM_Prop_Kitchen_", "^SM_Prop_Laundry", "^SM_Prop_WashingMachine", "^SM_Prop_Microwave", "^SM_Prop_VendingMachine", "^SM_Prop_Gumball",
                 "^SM_Prop_Arcade_", "^SM_Prop_Television", "^SM_Prop_Electronics", "^SM_Prop_Computer", "^SM_Prop_Chair_Metal", "^SM_Prop_Chair_Folding",
                 "^SM_Prop_Chair_Plastic", "^SM_Prop_Medical_", "^SM_Prop_Gym_", "^SM_Prop_Benchpress", "^SM_Prop_Barbeque", "^SM_Prop_Grill",
                 "^SM_Prop_Lamp", "^SM_Prop_DeskLamp", "^SM_Prop_Floodlights", "^SM_Prop_ShoppingCart_%d", "^SM_Prop_Dumpster_%d", "^SM_Prop_Dumpster_Lid",
                 "^SM_Prop_ShopFridge", "^SM_Prop_Shop_Cash", "^SM_Prop_Shop_Payment", "^SM_Prop_Music_Speaker", "^SM_Prop_MetalSheet",
                 "^SM_Prop_Warehouse_Cage", "^SM_Prop_Warehouse_Pallet", "^SM_Prop_Portaloo", "^SM_Prop_Gunlocker", "^SM_Prop_Fence_MetalSheet",
                 "^LabCabinet", "^LabCounter", "^LabDesk", "^LabChair", "^LabSmallChair", "^LabSmallStorage",
                 "^ExperimentTable", "^OperatingChair", "^ServerTower", "^NPP_D_computer", "^NPP_P_copier", "^NPP_P_shelf", "^Laptop", "^Monitor",
                 "^Prop_PoliceStation_Computer", "^Prop_PoliceStation_CopyMachine", "^Prop_PoliceStation_MetalShelf", "^Prop_PoliceStation_Sinks",
                 "^Prop_PoliceStation_TV", "^Prop_PoliceStation_Phone", "^Prop_PoliceStation_TableLamp", "^Prop_PoliceStation_Cart",
                 "^prop_FBH_CopyMachine", "^prop_FBH_FilingCabinet", "^prop_FBH_Lab_", "^SM_Bld_Diner_Stool" } },
    { "wood", { "^SM_Prop_Table", "^SM_Prop_CoffeeTable", "^SM_Prop_Bedside_Table", "^SM_Prop_Chair", "^SM_Prop_Dining", "^SM_Prop_Desk_", "^SM_Prop_Dresser",
                "^SM_Prop_Bed_", "^SM_Prop_Bedframe", "^SM_Prop_BabyCot", "^SM_Prop_Bookshelf", "^SM_Prop_BookPodium", "^SM_Prop_Shel[fv]", "^SM_Prop_WallShelves",
                "^SM_Prop_WorkShelf", "^SM_Prop_Work[BT]", "^SM_Prop_Cabinets", "^SM_Prop_Cupboard", "^SM_Prop_KitchenCabinet", "^SM_Prop_Bar_", "^SM_Prop_Cafe_Chair",
                "^SM_Prop_Cafe_Table", "^SM_Prop_Church_Pew", "^SM_Prop_Shop_Shelf", "^SM_Prop_Shop_Table", "^SM_Prop_Shop_Desk", "^SM_Prop_Shop_Wall_Shelf",
                "^SM_Prop_ShopShelf", "^SM_Prop_ShopCheckout", "^SM_Prop_ShopCounter", "^SM_Prop_Market_", "^SM_Prop_ParkBench", "^SM_Prop_Outdoor_Seat",
                "^SM_Prop_Piano", "^SM_Prop_Mirror", "^SM_Prop_Crate", "^SM_Prop_PalletStack", "^SM_Prop_Wood_Stack", "^SM_Prop_Dog_House", "^SM_Prop_Ladder_Small",
                "^ExtraTable", "^SideTable", "^OfficeStation", "^ResortChair", "^WhiteBoard", "^SM_Bld_Diner_Table",
                "^decor_dresser_lodge", "^decor_pub", "^decor_table_lodge", "^dressing_FBH_", "^prop_FBH_Bench", "^prop_FBH_OfficeTable", "^prop_FBH_Shelf",
                "^prop_FBH_BiefingTable", "^Prop_PoliceStation_Bench", "^Prop_PoliceStation_BreakRoomChair", "^Prop_PoliceStation_BriefingChair",
                "^Prop_PoliceStation_OfficeTable", "^Prop_PoliceStation_Pulpit", "^Prop_PoliceStation_W[ho]" } },
}

local by_mesh = {}        -- [model name] = kind | false
local function kind_of(mesh)
    if type(mesh) ~= "string" or mesh == "" then return nil end
    local k = by_mesh[mesh]
    if k == nil then
        k = false
        for _, p in ipairs(NOT) do if mesh:find(p) then by_mesh[mesh] = false return nil end end
        for _, row in ipairs(PATTERNS) do
            for _, p in ipairs(row[2]) do
                if mesh:find(p) then k = row[1] break end
            end
            if k then break end
        end
        by_mesh[mesh] = k
    end
    return k or nil
end
M.kind_of = kind_of

-- Loot containers (children of BP_LootContainer) of the same sorts, by class:
-- only when searched and empty, never one marked as storage. Military, police
-- and event crates, gun cases, lockers and fuel pumps are not here. Hidden, a
-- box still refills unseen; brought back, it is there with its new loot.
local BOXES = {}
for kind, names in pairs({
    wood = "ResidentialLoot_Cabinet ResidentialLoot_Cabinets ResidentialLoot_Cupboard ResidentialLoot_Cupboard1 ResidentialLoot_Desk"
        .. " ResidentialLoot_Dresser ResidentialLoot_Dresser1 ResidentialLoot_LodgeCabinet ResidentialLoot_LodgeDresser"
        .. " ResidentialLoot_LodgeWardrobe ResidentialLoot_MansionCupboard ResidentialLoot_MansionDrawer1 ResidentialLoot_MansionDrawer2"
        .. " ClothingLoot_ResortWardrobe ResidentialFoodLoot_KitchenCabinet ResidentialFoodLoot_KitchenCabinets ShopLoot_Counter"
        .. " ShopLoot_Counter1 PoliceLoot_Desk BunkerLoot_Desk",
    metal = "ClothingLoot_WashingMachine ClothingLoot_ClothingRack ResidentialFoodLoot_Fridge ResidentialFoodLoot_Microwave"
        .. " ResidentialFoodLoot_MiniFridge ResidentialFoodLoot_Oven ResidentialFoodLoot_Sink ResidentialLoot_ResortSink"
        .. " ShopLoot_ShopFreezer ShopLoot_ShopFridge ShopLoot_ShopShelves ShopLoot_ShopShelves1 ShopLoot_ShopShelves2"
        .. " ShopLoot_VendingMachine BunkerLoot_Shelves IndustrialLoot_Shelves IndustrialLoot_ToolCabinet IndustrialLoot_Dumpster"
        .. " MedicalLoot_MedicalShelf LaboratoryCabinet LaboratoryCabinet1 LaboratoryCabinet2 LaboratoryCabinet3 LaboratoryCabinet4"
        .. " LaboratoryCabinet5 LaboratoryDesk LaboratoryDrawer",
    trash = "ClothingLoot_Luggage RandomLoot_JunkPile RandomLoot_RubbishBin RandomLoot_TrashBag RandomLoot_TrashPile",
    wreck = "RandomLoot_VehicleWreck IndustrialLoot_PickupTruck PoliceLoot_PoliceCar",
}) do
    for name in names:gmatch("%S+") do BOXES["Container_" .. name .. "_C"] = kind end
end
M.BOXES = BOXES

local LOOK_CM, REACH_CM = 900, 400   -- the look from the camera; from the player to the point looked at
local LOST_S, MISS_S = 0.4, 0.5
local PER_TICK = 12                  -- things hidden / shown per tick (0.1 s)
local RETRY_S, TRIES = 2, 60
local CHUNK = 1200
local NEAR_CM = 2000                 -- "around me"
local LOAD_WAIT_S, LOAD_GIVE_UP_S = 3, 180
local ASK_AGAIN_S, ASK_TRIES = 10, 3

local want, order = {}, {}           -- [key] = entry that must be gone here; the keys in the order they went
local done = {}                      -- [key] = { e, i, tf }: hidden here now
local queue, queued, later = {}, {}, {}
local paid = {}                      -- host: [key] = true: gave its material already
local st, bar = {}, {}
local hint_say, hint_tick              -- the line on the screen, below
local last_ask = {}                  -- host: [controller address] = clock
local pend, loading = nil, nil       -- the save the game has not reported done; { at } a load under way
local hooks = {}
local boxes, BOX_WATCH_S = {}, 120     -- owner: [key] = until when a box just taken away is watched

local function is_client() return S ~= nil and S.role == "client" end
local function owns_world() return S ~= nil and S.role ~= "client" end
local function on() return cfg.get("clear_objects") ~= false end

-- ---------------------------------------------------------------------------
-- Names of things
-- ---------------------------------------------------------------------------

local function key_of(p, i) return i and (p .. "#" .. i) or p end

local function encode(e)
    return world.pack(e.p) .. (e.i and ("#" .. e.i) or "") .. "@" .. e.l
end

local function decode(s)
    local name, l = tostring(s or ""):match("^([^@;]+)@([^@;]+)$")
    if not name or not util.parse_loc(l) then return nil end
    local p, i = name:match("^(.-)#(%d+)$")
    p = world.unpack(p or name)
    if not p:find("^/Game/") then return nil end
    i = i and math.floor(tonumber(i)) or nil
    if i and i > 0x7FFFFFFF then return nil end
    return { p = p, i = i, l = l, k = key_of(p, i) }
end

-- The model of a component / the thing an entry names on this machine:
-- object, its name, its kind (nil: has to stay), true for a loot container. Only the level's own (runtime actors have other names
-- on every machine).
local function mesh_name(comp)
    local m = ue.prop(comp, "StaticMesh")
    return ue.valid(m) and ue.short(m) or nil
end

local function object_of(e)
    local o = ue.find_object(e.p)
    if not ue.valid(o) then return nil end
    if e.i then
        if not ue.class_name(o):find("InstancedStaticMeshComponent", 1, true) then return nil end
        local owner = ue.try(function() return o:GetOwner() end)
        if not ue.valid(owner) or ue.is_runtime_spawned(owner) then return nil end
        local mesh = mesh_name(o)
        return o, mesh, kind_of(mesh)
    end
    if ue.is_runtime_spawned(o) then return nil end
    local cls = ue.class_name(o)
    if BOXES[cls] then return o, cls, BOXES[cls], true end
    if cls ~= "StaticMeshActor" then return nil end
    local mesh = mesh_name(ue.prop(o, "StaticMeshComponent"))
    return o, mesh, kind_of(mesh)
end

-- A loot container that may go. What is in it only the world's owner knows;
-- a client sees whether it was searched, and the host has the last word.
local function box_empty(o)
    if ue.prop(o, "ContainerLooted") ~= true or ue.prop(o, "MarkedAsStorageContainer") == true then return false end
    if not owns_world() then return true end
    local jig = ue.prop(o, "BP_JigMultiplayer")
    if not ue.valid(jig) then return false end
    -- the game makes the loot when the box is first opened: until then it has
    -- no grids at all, which is not "empty"
    local grids = ue.try(function() return #jig.MainJigContainers end)
    if not grids or grids < 1 then return false end
    local inv = consume.inventory(jig, false)
    return not inv.bad and #inv.list == 0
end

-- ---------------------------------------------------------------------------
-- Hiding and showing on this machine
-- ---------------------------------------------------------------------------

local function q4(r)
    local function n(f, d) return tonumber(ue.try(function() return r[f] end)) or d end
    return { X = n("X", 0), Y = n("Y", 0), Z = n("Z", 0), W = n("W", 1) }
end

local function v3(v) return ue.vec(v) end

-- An instance's place and scale as a plain table.
local function read_tf(ism, i)
    local tf = world.ism.transform(ism, i)
    if tf == nil then return nil end
    local t, s = v3(ue.try(function() return tf.Translation end)), v3(ue.try(function() return tf.Scale3D end))
    if not t or not s then return nil end
    return { Translation = t, Rotation = q4(ue.try(function() return tf.Rotation end)), Scale3D = s }
end

local function put_tf(ism, i, tf, scale)
    return pcall(function()
        ism:UpdateInstanceTransform(i, { Translation = tf.Translation, Rotation = tf.Rotation, Scale3D = scale or tf.Scale3D },
            true, true, true)
    end)
end

local function show_actor(a, shown)
    local ok = pcall(function() a:SetActorHiddenInGame(not shown) end)
    return pcall(function() a:SetActorEnableCollision(shown) end) and ok
end

-- true done, false cannot, nil not here (yet)
local function hide(e)
    local o = object_of(e)
    if not o then return nil end
    if not e.i then
        if not show_actor(o, false) then return false end
        done[e.k] = { e = e }
        return true
    end
    local i = world.ism.instance(o, util.parse_loc(e.l), e.i)
    local tf = i and read_tf(o, i)
    if not tf then return false end
    if tf.Scale3D.X == 0 then return false end
    if not put_tf(o, i, tf, { X = 0, Y = 0, Z = 0 }) then return false end
    done[e.k] = { e = e, i = i, tf = tf }
    return true
end

local function unhide(k)
    local d = done[k]
    if not d then return true end
    local o = object_of(d.e)
    if not o then return nil end
    done[k] = nil
    if d.i then return (put_tf(o, d.i, d.tf)) end
    return show_actor(o, true)
end

local function push(k)
    if queued[k] then return end
    queued[k] = true
    queue[#queue + 1] = k
end

local function settle(k, now)
    local e, res = want[k], true
    if e and not done[k] then res = hide(e) elseif not e and done[k] then res = unhide(k) end
    if res == nil then
        local t = later[k] or { n = 0 }
        t.n, t.at = t.n + 1, now + RETRY_S
        later[k] = t.n < TRIES and t or nil
        if t.n < TRIES then return end
    end
    later[k] = nil
    if not res then
        M.stats.missing = M.stats.missing + 1
        log.info("clear: %s could not be %s here (%s)", k, e and "taken away" or "brought back", res == nil and "not in this world" or "refused")
    end
end

local function work(now)
    for k, t in pairs(later) do if now >= t.at then push(k) end end
    if #queue == 0 then return end
    local rest = {}
    for n, k in ipairs(queue) do
        if n <= PER_TICK then
            queued[k] = nil
            settle(k, now)
        else
            rest[#rest + 1] = k
        end
    end
    queue = rest
end

local function add(e)
    if want[e.k] then return false end
    want[e.k] = e
    order[#order + 1] = e.k
    push(e.k)
    return true
end

local function drop(k)
    local e = want[k]
    if not e then return nil end
    want[k] = nil
    for n = #order, 1, -1 do if order[n] == k then table.remove(order, n) break end end
    push(k)
    return e
end

-- ---------------------------------------------------------------------------
-- What the player looks at
-- ---------------------------------------------------------------------------

-- A weak pointer out of a hit result: UE4SS hands it out as the object, or as
-- a wrapper with Get.
local function deref(v)
    if ue.valid(v) then return v end
    for _, f in ipairs({ "Get", "get" }) do
        local ok, o = pcall(function() return v[f](v) end)
        if ok and ue.valid(o) then return o end
    end
    return nil
end

local BLACK = { R = 0, G = 0, B = 0, A = 0 }
local told_blind = false

-- The thing in the middle of the screen: entry (+ kind, or no kind when it
-- has to stay), or nil when there is nothing in reach.
local function aim(pc, pawn)
    local cam, ksl, me = ue.prop(pc, "PlayerCameraManager"), ue.ksl(), ue.location(pawn)
    if not ue.valid(cam) or not ksl or not me then return nil end
    local from = v3(ue.try(function() return cam:GetCameraLocation() end))
    local rot = ue.try(function() return cam:GetCameraRotation() end)
    local pitch, yaw = tonumber(ue.try(function() return rot.Pitch end)), tonumber(ue.try(function() return rot.Yaw end))
    if not from or not pitch or not yaw then return nil end
    pitch, yaw = math.rad(pitch), math.rad(yaw)
    local to = { X = from.X + math.cos(pitch) * math.cos(yaw) * LOOK_CM, Y = from.Y + math.cos(pitch) * math.sin(yaw) * LOOK_CM,
                 Z = from.Z + math.sin(pitch) * LOOK_CM }
    local hit = {}
    -- channel 0 = visibility, as the game's own look (BP_JigHelperComp.TraceToWorld)
    local ok, got = pcall(function()
        return ksl:LineTraceSingle(pawn, from, to, 0, false, { pawn }, 0, hit, true, BLACK, BLACK, 0.0)
    end)
    if not ok or got ~= true then return nil end
    local at = v3(ue.try(function() return hit.ImpactPoint end)) or v3(ue.try(function() return hit.Location end))
    if not at or util.dist_sq(at, me) > REACH_CM * REACH_CM then return nil end
    local comp = deref(ue.try(function() return hit.Component end))
    if not comp then
        if not told_blind then
            told_blind = true
            log.warn("clear: the hit result names no component here (%s)", type(ue.try(function() return hit.Component end)))
        end
        return nil
    end
    local e = {}
    if ue.class_name(comp):find("InstancedStaticMeshComponent", 1, true) then
        local i = tonumber(ue.try(function() return hit.Item end))
        if not i or i < 0 then return e end
        e.p, e.i = ue.path(comp), math.floor(i)
        local tf = read_tf(comp, e.i)
        if not tf then return e end
        e.l = util.loc_str(tf.Translation)
    else
        local owner = ue.try(function() return comp:GetOwner() end)
        if not ue.valid(owner) then return e end
        e.p = ue.path(owner)
        local l = ue.location(owner)
        if not l then return e end
        e.l = util.loc_str(l)
    end
    e.k = key_of(e.p, e.i)
    local o, mesh, kind, box = object_of(e)
    e.mesh = mesh
    if not o or want[e.k] then return e end
    if box and not box_empty(o) then e.why = "box" else e.kind = kind end
    return e
end

local function is_tool(a)
    return ue.valid(a) and ue.prop(ue.prop(a, "BP_WeaponsPickupComponent"), "CanDamageTrashObjects?") == true
end

-- The slot ("Jig.PlayerSlot...") of the tool in the player's hands, or nil.
-- The host knows it of a client too: ActiveWeapon is the host's own value.
local function tool_slot(pawn)
    local slot = ue.str(ue.try(function() return ue.prop(pawn, "BP_JigHelperComp").ActiveWeapon.TagName end))
    if slot == "" or slot == "None" then return nil end
    for _, it in pairs(ue.try(function() return items.equipped_of(pawn) end) or {}) do
        if it.slot == slot and is_tool(it.actor) then return slot end
    end
    return nil
end

-- World's owner: the item in that slot: uid, durability (nil: not found).
local function tool_item(pawn, slot)
    local jig = ue.prop(pawn, "BP_JigMultiplayer")
    if not ue.valid(jig) then return nil end
    for _, e in ipairs(consume.equipment_of(nil, ue.prop(pawn, "BP_JigHelperComp")) or {}) do
        if e.tag == slot then
            local inv = consume.inventory(jig, true)
            local it = inv and inv.by_uid and inv.by_uid[e.g]
            return e.g, it and tonumber(it.dur)
        end
    end
    return nil
end

-- The price: the game's own function, as its locked doors use it (at 0 the
-- item breaks; the owner's machine is told by the game).
local function wear_tool(pawn, uid, dur, k)
    local jig, out = ue.prop(pawn, "BP_JigMultiplayer"), {}
    local ok, err = pcall(function() jig:ServerFuncUpdateDurabilityByUID(util.guid_of(uid), k.wear, true, out) end)
    if not ok then return log.warn("clear: wearing the tool of %s failed: %s", ue.short(pawn), tostring(err)) end
    M.stats.worn = M.stats.worn + 1
    local left = math.max(0, dur - k.wear)
    log.info("clear: the tool of %s: %.0f -> %.0f%s", ue.short(pawn), dur, left, left <= 0 and ", broken" or "")
    return left
end

-- ---------------------------------------------------------------------------
-- The game's timer bar (HUD_Game.InteractTimerUI, as in sdc_down_pose)
-- ---------------------------------------------------------------------------

local function hud_of(pc)
    local h = ue.try(function() return pc:GetHUD() end)
    return ue.valid(h) and h or nil
end

local function bar_off(pc)
    if not bar.on then return end
    bar = {}
    local h = pc and hud_of(pc)
    if h then pcall(function() h:InteractTimerUI(false, FText("")) end) end
end

local function bar_on(pc, text, cur, max)
    local h = hud_of(pc)
    if not h then return end
    if not bar.on then
        if not pcall(function() h:InteractTimerUI(true, FText(text)) end) then return end
        bar = { on = true }
    end
    local w = ue.prop(h, "InteractTimerWidget")
    if not ue.valid(w) then return end
    if bar.max ~= max then
        ue.set_prop(w, "MaxTime", max)
        bar.max = max
    end
    ue.set_prop(w, "CurrentTime", math.min(cur, max))
end

-- ---------------------------------------------------------------------------
-- Host: a thing goes / comes back
-- ---------------------------------------------------------------------------

local function to_all(kind, ...)
    if S and S.role == "host" then net.broadcast(S.remote_pcs or {}, kind, ...) end
end

local function give(pawn, k)
    if not k.give then return end
    local ok, da = ue.load_asset(k.give, "clear")
    if not ok or not ue.valid(da) then
        log.warn("clear: %s is not here: nothing given", k.give)
        return
    end
    local n = math.random(k.min, k.max)
    local ok2, given, err = pcall(world.give, pawn, da, n)
    if ok2 and given then return log.info("clear: %s gets %s x%d", ue.short(pawn), ue.short(da), n) end
    log.warn("clear: giving %s x%d failed: %s", ue.short(da), n, tostring(ok2 and err or given))
end

-- nil when done, else why not. `pc`: the client who asks; nil = the host.
local function take(e, pawn, pc)
    if not on() then return "off" end
    if pc and cfg.get("clear_by_friends") == false then return "off" end
    if not ue.valid(pawn) or ue.prop(pawn, "PlayerDead?") == true then return "far" end
    local o, mesh, name, box = object_of(e)
    if not name then return "no" end
    e.p = ue.path(o)            -- as it is called here: a lookup takes any letter case
    e.k = key_of(e.p, e.i)
    local k = KINDS[name]
    if e.i then
        -- named by this machine's own index and place
        local i = world.ism.instance(o, util.parse_loc(e.l), e.i)
        local tf = i and read_tf(o, i)
        if not tf then return "no" end
        e.i, e.l = math.floor(i), util.loc_str(tf.Translation)
        e.k = key_of(e.p, e.i)
    else
        local l = ue.location(o)
        if not l then return "no" end
        e.l = util.loc_str(l)
    end
    if want[e.k] then return "gone" end
    if box and not box_empty(o) then return "box" end
    local me = ue.location(pawn)
    if not me or util.dist_sq(me, util.parse_loc(e.l)) > k.reach * k.reach then return "far" end
    local a, now = pc and addr(pc), clock()
    if a and last_ask[a] and now - last_ask[a] < k.secs * 0.7 then return "far" end
    local slot = tool_slot(pawn)
    if not slot then return "tool" end
    local uid, dur = tool_item(pawn, slot)
    if not dur then
        log.warn("clear: %s: the item in %s is not in the inventory here", ue.short(pawn), slot)
        return "tool"
    end
    if dur <= 0 then return "worn" end
    if a then last_ask[a] = now end
    e.t = name
    add(e)
    if box then boxes[e.k] = clock() + BOX_WATCH_S end
    M.stats.taken = M.stats.taken + 1
    to_all("CLR", encode(e))
    log.info("clear: %s took away %s (%s, %s)", ue.short(pawn), tostring(mesh), name, e.k)
    if not paid[e.k] then
        paid[e.k] = true
        give(pawn, k)
    end
    if wear_tool(pawn, uid, dur, k) == 0 then
        if pc then net.send_to(pc, "CLRNO", "broke") else log.say("clear_broke", "info", 4) end
    end
    return nil
end

local function bring_back(k)
    local e = drop(k)
    if not e then return false end
    M.stats.back = M.stats.back + 1
    to_all("CLRB", encode(e))
    log.info("clear: %s is back", k)
    return true
end

-- Somebody may have had the box open while another player took it apart: what
-- is put in after that must not vanish, the box comes back.
local function watch_boxes(now)
    for k, till in pairs(boxes) do
        local o = want[k] and object_of(want[k])
        if not o or now > till then
            boxes[k] = nil
        elseif ue.prop(o, "ContainerLooted") == true and not box_empty(o) then
            boxes[k] = nil
            log.info("clear: something was put into %s: it comes back", k)
            bring_back(k)
        end
    end
end

-- How many things are gone (the panel).
function M.count() return #order end

-- The panel's two buttons (the world's owner): how many came back.
function M.restore_last()
    if not owns_world() then return 0 end
    local n = #order > 0 and bring_back(order[#order]) and 1 or 0
    log.say(n > 0 and "clear_back" or "clear_none", "info", 4, n)
    return n
end

function M.restore_near()
    local me = owns_world() and ue.location(ue.local_pawn())
    if not me then return 0 end
    local near = {}
    for _, k in ipairs(order) do
        if util.dist_sq(me, util.parse_loc(want[k].l)) <= NEAR_CM * NEAR_CM then near[#near + 1] = k end
    end
    for _, k in ipairs(near) do bring_back(k) end
    log.say(#near > 0 and "clear_back" or "clear_none", "info", 4, #near)
    return #near
end

-- ---------------------------------------------------------------------------
-- The line under the crosshair
-- ---------------------------------------------------------------------------

local HINT_S, HINT_Y = 0.25, 120      -- how often it looks; px below the middle (at 1080)
local VIS_HIDDEN, VIS_SHOWN = 1, 3    -- collapsed, not hit-testable
local hint = { failed = 0 }

local function hint_build()
    local w = StaticConstructObject(W.umg("UserWidget"), ue.game_instance())
    local tree = StaticConstructObject(W.umg("WidgetTree"), w)
    w.WidgetTree = tree
    local canvas = W.new("CanvasPanel", tree)
    tree.RootWidget = canvas
    local t = package.loaded["sdc_emotes"].label(tree, "")
    local slot = canvas:AddChildToCanvas(t)
    slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    slot:SetAlignment({ X = 0.5, Y = 0 })
    slot:SetPosition({ X = 0, Y = HINT_Y })
    slot:SetAutoSize(true)
    w:AddToViewport(5)
    w:SetVisibility(VIS_HIDDEN)
    hint = { failed = 0, w = w, t = t }
end

-- nil = nothing to say.
function hint_say(text)
    if text == nil and not hint.text then return end
    if text and not ue.valid(hint.w) then
        if hint.failed >= 3 then return end
        local ok, err = pcall(hint_build)
        if not ok then
            hint = { failed = hint.failed + 1 }
            return log.warn("clear: the line on the screen was not built (%d/3): %s", hint.failed, tostring(err))
        end
    end
    if not ue.valid(hint.w) then hint.text = nil return end
    if text == hint.text then return end
    pcall(function()
        if text then
            -- the game takes every widget off the screen when the player dies
            if not hint.w:IsInViewport() then hint.w:AddToViewport(5) end
            hint.t:SetText(FText(text))
        end
        if (text ~= nil) ~= (hint.text ~= nil) then hint.w:SetVisibility(text and VIS_SHOWN or VIS_HIDDEN) end
    end)
    hint.text = text
end

function hint_tick(pc, now)
    if now < (st.hint_at or 0) then return end
    st.hint_at = now + HINT_S
    if cfg.get("clear_hint") == false or st.denied then return hint_say(nil) end
    if is_client() then
        if not st.host_ok then return hint_say(nil) end
    elseif not on() then
        return hint_say(nil)
    end
    local em, pawn = package.loaded["sdc_emotes"], ue.local_pawn()
    if not ue.valid(pawn) or em.screen_busy(pc) or em.refused(pawn) then return hint_say(nil) end
    -- only with the tool in hand; without it the key itself says what is needed
    if not tool_slot(pawn) then return hint_say(nil) end
    local e = aim(pc, pawn)
    local k = e and e.kind and KINDS[e.kind]
    if not k then return hint_say(nil) end
    hint_say(string.format(i18n.T(e.kind == "trash" and "clear_hint_trash" or "clear_hint_take"), tostring(cfg.get("clear_key")), k.secs, k.wear))
end

-- ---------------------------------------------------------------------------
-- Holding the key
-- ---------------------------------------------------------------------------

local function stop(pc, used)
    st.hold, st.miss_at = nil, nil
    if used then st.used = true end
    bar_off(pc)
end

local SAY = { off = "clear_off", box = "clear_box", tool = "clear_tool", worn = "clear_worn", broke = "clear_broke", no = "clear_no", far = "clear_far" }
local function say_no(why)
    M.stats.refused = M.stats.refused + 1
    if SAY[why] then log.say(SAY[why], "info", 3) end
end

local function finish(pc, pawn, e)
    stop(pc, true)
    if is_client() then
        M.stats.asked = M.stats.asked + 1
        net.send_to_host("CLRASK", encode(e))
        return
    end
    local why = take(e, pawn, nil)
    if why then say_no(why) end
end

local function hold(now)
    local pc = ue.local_pc()
    if not pc or not st.key then return hint_say(nil) end
    if ue.try(function() return pc:IsInputKeyDown(st.key) end) ~= true then
        if st.hold then stop(pc) end
        st.used, st.miss_at = false, nil
        return hint_tick(pc, now)
    end
    hint_say(nil)
    if st.used then return end
    local em = package.loaded["sdc_emotes"]
    local pawn = ue.local_pawn()
    if not ue.valid(pawn) or em.screen_busy(pc) or em.refused(pawn) then return stop(pc, true) end
    if is_client() and not st.host_ok then
        if (st.asks or 0) < ASK_TRIES then return end      -- its answer is on the way
        stop(pc, true)
        return log.say("clear_host_old", "info", 4)
    end
    if not is_client() and not on() then return stop(pc, true) end
    local e = aim(pc, pawn)
    local h = st.hold
    if h then
        if e and e.k == h.e.k then
            h.seen = now
        elseif now - h.seen > LOST_S then
            return stop(pc)
        end
        if now >= (h.tool_at or 0) then      -- still in hand
            h.tool_at = now + 0.5
            if not tool_slot(pawn) then
                stop(pc, true)
                return say_no("tool")
            end
        end
    else
        if not e or not e.kind then
            st.miss_at = st.miss_at or now
            if now - st.miss_at >= MISS_S then
                stop(pc, true)
                say_no(e and (e.why or "no") or "far")
            end
            return
        end
        if not tool_slot(pawn) then
            stop(pc, true)
            return say_no("tool")
        end
        h = { e = e, at = now, seen = now, secs = KINDS[e.kind].secs }
        st.hold = h
    end
    if now - h.at >= h.secs then return finish(pc, pawn, h.e) end
    bar_on(pc, i18n.T("clear_bar_" .. h.e.kind), now - h.at, h.secs)
end

-- The mod's other keys: one press must not do two things.
local function key_setting()
    local function get(k) return (tostring(cfg.get(k) or ""):gsub("%s+", "")) end
    local name, clash = get("clear_key"), nil
    for _, k in ipairs({ "chat_key", "menu_key", "players_hud_key", "emote_key", "vehicle_seat_key" }) do
        if name ~= "" and get(k):lower() == name:lower() then clash = k end
    end
    local id = name .. "|" .. tostring(clash)
    if id == st.key_name then return end
    st.key_name, st.used, st.key = id, true, nil
    if clash then
        log.warn("clear: clear_key = %s is also %s: off - set another key", name, clash)
    elseif name ~= "" and name:lower() ~= "none" then
        st.key = { KeyName = FName(name) }
    end
end

-- ---------------------------------------------------------------------------
-- Messages
-- ---------------------------------------------------------------------------

local function on_ask(f, pc)
    if not S or S.role ~= "host" then return end
    local e = decode(f[1])
    if not e then return end
    local why = take(e, ue.pawn_of(pc), pc)
    if why == "gone" then
        net.send_to(pc, "CLR", encode(e))
    elseif why then
        net.send_to(pc, "CLRNO", why)
    end
end

local function send_all(pcs)
    local buf, len = {}, 0
    local function flush()
        net.broadcast(pcs, "CLRS", table.concat(buf, ";"))
        buf, len = {}, 0
    end
    for _, k in ipairs(order) do
        local s = encode(want[k])
        if len + #s + 1 > CHUNK then flush() end
        buf[#buf + 1] = s
        len = len + #s + 1
    end
    flush()
end

local function on_hi(_, pc)
    if S and S.role == "host" then send_all({ pc }) end
end

local function on_list(f)
    if not is_client() then return end
    st.host_ok, st.denied = true, nil
    for s in tostring(f[1] or ""):gmatch("[^;]+") do
        local e = decode(s)
        if e then add(e) end
    end
end

local function on_back(f)
    if not is_client() then return end
    local e = decode(f[1])
    if e then drop(e.k) end
end

local function on_no(f)
    if not is_client() then return end
    if f[1] == "off" then st.denied = true end      -- no line on the screen for what the host does not allow
    say_no(f[1])
end

-- ---------------------------------------------------------------------------
-- The save
-- ---------------------------------------------------------------------------

local SAVE_FN = "/Script/EasyMultiSave.EMSAsyncSaveGame:AsyncSaveActors"
local LOAD_FN = "/Script/EasyMultiSave.EMSAsyncLoadGame:AsyncLoadActors"
local DELETE_FN = "/Script/EasyMultiSave.EMSFunctionLibrary:DeleteAllSaveDataForSlot"
local PC_FN = "/Game/Blueprints/BP_PlayerController.BP_PlayerController_C:"
local SAVED_FN = PC_FN .. "OnCompleted_9CDBA9034C950D925C1539BE037C23EF"
local FAILED_FN = PC_FN .. "OnFailed_9CDBA9034C950D925C1539BE037C23EF"

-- sdc_persist's file functions and the slot's three file names, or nil.
local function files(slot)
    local P = package.loaded["sdc_persist"]
    local F = type(P) == "table" and P.files
    if not F or type(slot) ~= "string" or slot == "" or slot == F.TEMP_SLOT then return nil end
    local dir = P.savegames_dir()
    if not dir then return nil end
    local base = dir .. F.safe_slot(slot) .. F.TAG .. "_cleared.json"
    return F, P, base, base .. ".bak", base .. ".tmp"
end

-- The list as it is now, to be written when the game says the save is done.
local function snapshot()
    local list, ps = {}, {}
    for _, k in ipairs(order) do
        local e = want[k]
        list[#list + 1] = { p = e.p, i = e.i, l = e.l, t = e.t }
    end
    for k in pairs(paid) do ps[#ps + 1] = k end
    table.sort(ps)
    return { doc = { format = 1, saved_at = os.date("%Y-%m-%d %H:%M:%S"), items = list, paid = ps,
             note = "SDCoop: things taken out of this world; hidden again when the save is loaded" } }
end

local function commit()
    local p = pend
    pend = nil
    if not p then return end
    p.doc.slot = p.slot
    local F, P, main, bak, tmp = files(p.slot)
    if not F then return end
    if #p.doc.items == 0 and #p.doc.paid == 0 and not F.exists(main) then return end
    local ok, err = F.write(tmp, P.json_encode(p.doc) .. "\n")
    if ok then ok, err = F.rotate(main, bak, tmp) end
    if not ok then
        log.err("clear: writing %s failed: %s (the slot keeps its last list)", main, tostring(err))
        return
    end
    M.stats.saved = M.stats.saved + 1
    log.info("clear: %d thing(s) taken away saved with slot %s", #p.doc.items, p.slot)
end

-- The list is taken inside the game's call; the slot's name 50 ms later, out
-- of it. Written when both the name and the game's "saved" are there.
local function on_save()
    -- (a load not finished: the list is not read yet, an empty one must not replace the file)
    if not owns_world() or loading then return end
    local p = snapshot()
    p.ok = not hooks.saved_ok       -- no hook on the end of a save: written at once
    pend = p
    ue.delay("clear-save", 50, function()
        if pend ~= p then return end
        p.slot = ue.ems_current_slot()
        if not files(p.slot) then pend = nil elseif p.ok then commit() end
    end)
end

local function on_saved()
    pend.ok = true
    if pend.slot then commit() end
end

local function read_doc(slot)
    local F, P, main, bak = files(slot)
    if not F then return nil end
    for _, path in ipairs({ main, bak }) do
        local data = F.read(path)
        local ok, d = pcall(P.json_decode, data or "")
        if data and ok and type(d) == "table" and type(d.items) == "table" then return d end
        if data then log.warn("clear: %s is damaged", path) end
    end
    return nil
end

-- The world as the loaded slot has it.
local function restore()
    local slot = ue.ems_current_slot()
    local doc = read_doc(slot) or { items = {} }
    local list, keep = {}, {}
    for _, r in ipairs(doc.items) do
        if type(r) == "table" and type(r.p) == "string" and util.parse_loc(r.l) then
            local i = tonumber(r.i) and math.floor(tonumber(r.i)) or nil
            local e = { p = r.p, i = i, l = r.l, t = r.t, k = key_of(r.p, i) }
            list[#list + 1] = e
            keep[e.k] = true
        end
    end
    for n = #order, 1, -1 do
        local k = order[n]
        if not keep[k] then to_all("CLRB", encode(drop(k))) end
    end
    for _, e in ipairs(list) do add(e) end
    paid = {}
    for _, k in ipairs(type(doc.paid) == "table" and doc.paid or {}) do paid[k] = true end
    if #list > 0 then
        log.info("clear: %d thing(s) taken away in slot %s", #list, tostring(slot))
        if S.role == "host" then send_all(S.remote_pcs or {}) end
    end
end

local function own_save_end(c)
    if not pend or not owns_world() then return false end
    local pc = c and c:get()
    if not ue.valid(pc) then return true end
    local ok, mine = pcall(function() return pc:IsLocalController() end)
    return not (ok and mine == false)
end

local function install_hooks()
    local function native(name, path, fn)
        if hooks[name] or not ue.find_object(path) then return end
        hooks[name] = true
        local ok, err = ue.hook_native(path, "clear", fn)
        if not ok then log.warn("clear: %s hook FAILED: %s", name, tostring(err)) end
    end
    native("save", SAVE_FN, on_save)
    native("load", LOAD_FN, function() if owns_world() then loading = { at = clock() } end end)
    native("delete", DELETE_FN, function(_, _, name_p)
        local F, _, main, bak, tmp = files(ue.str(name_p and name_p:get()))
        if not F then return end
        for _, path in ipairs({ main, bak, tmp }) do if F.exists(path) then F.remove(path) end end
    end)
    if not hooks.saved and ue.find_object(SAVED_FN) then
        hooks.saved = true
        hooks.saved_ok = pcall(RegisterHook, SAVED_FN, function(c) if own_save_end(c) then on_saved() end end)
        pcall(RegisterHook, FAILED_FN, function(c)
            if own_save_end(c) then
                pend = nil
                log.warn("clear: the game's save failed: the slot keeps its last list")
            end
        end)
    end
end

-- ---------------------------------------------------------------------------
-- Tick (0.1 s) and setup
-- ---------------------------------------------------------------------------

function M.tick()
    if S == nil then return end
    local now = clock()
    if now >= (st.slow_at or 0) then
        st.slow_at = now + 1
        key_setting()
        install_hooks()
        if owns_world() and next(boxes) then watch_boxes(now) end
        st.live = S.in_menu == false and ue.valid(ue.local_pawn())
        if loading and owns_world() then
            if S.in_menu == false and now - loading.at >= LOAD_WAIT_S then
                loading = nil
                restore()
            elseif now - loading.at > LOAD_GIVE_UP_S then
                loading = nil
            end
        end
        if st.live and is_client() and not st.host_ok and S.client and S.client.acked == true
            and (st.asks or 0) < ASK_TRIES and now >= (st.ask_at or 0) then
            st.asks, st.ask_at = (st.asks or 0) + 1, now + ASK_AGAIN_S
            net.send_to_host("CLRHI")
        end
    end
    if #queue > 0 or next(later) then work(now) end
    if st.live then hold(now) else
        if st.hold then stop(ue.local_pc(), true) end
        hint_say(nil)
    end
end

-- Level change: the new level has everything in its place again.
function M.reset()
    want, order, done, queue, queued, later, paid = {}, {}, {}, {}, {}, {}, {}
    st, bar, last_ask, pend = { used = true }, {}, {}, nil
    boxes = {}
    if hint.w and ue.valid(hint.w) then pcall(function() hint.w:RemoveFromParent() end) end
    hint = { failed = 0 }
end
M.reset()

function M.install(state)
    S = state
    net.on("CLRHI", on_hi)
    net.on("CLRASK", on_ask)
    net.on("CLRS", on_list)
    net.on("CLR", on_list)
    net.on("CLRB", on_back)
    net.on("CLRNO", on_no)
    for _, k in ipairs({ "CLRASK", "CLRNO" }) do net.NOW[k] = true end    -- CLRS / CLR / CLRB: net.FAST
end

function M.status_line()
    local s, n = M.stats, 0
    for _ in pairs(done) do n = n + 1 end
    return string.format("clear: %s key=%s gone=%d hidden here=%d waiting=%d | taken=%d back=%d asked=%d refused=%d missing=%d saved=%d tools worn=%d host answers=%s",
        on() and "on" or "off", tostring(st.key_name), #order, n, #queue, s.taken, s.back, s.asked, s.refused, s.missing, s.saved, s.worn,
        tostring(st.host_ok == true))
end

-- ui_test.txt "clear=..." (sdc_ui, only with ui_open_at_menu): aim = what is
-- looked at; take = take it away at once; last / near = the panel's buttons.
function M.command(v)
    if v == "last" then return M.restore_last() end
    if v == "near" then return M.restore_near() end
    local pc, pawn = ue.local_pc(), ue.local_pawn()
    local e = pc and ue.valid(pawn) and aim(pc, pawn)
    if not e then return "nothing in reach" end
    if v == "take" and e.kind then finish(pc, pawn, e) end
    return string.format("%s %s %s", tostring(e.mesh), tostring(e.kind), tostring(e.k))
end

-- tests
M._t = { aim = aim, encode = encode, decode = decode, want = function() return want end, done = function() return done end,
         st = function() return st end, paid = function() return paid end, take = take }

return M
