-- SDCoop: the bottom layer of the vehicle sync (sdc_vehicles and its parts):
-- the game's classes and numbers, which vehicles this machine has, and how to
-- read and set the game's vehicle pieces (engine, fuel, seats, sit pose).
-- The only state: the vehicle list, the sit montages, the "our own call"
-- guard (C.applying) and the session (C.S, set by sdc_vehicles.install).

local log = require("sdc_log")
local util = require("sdc_util")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local ctx = require("sdc_ctx")

local C = { S = nil }

-- ---------------------------------------------------------------------------
-- Constants
-- ---------------------------------------------------------------------------

local VEH_CLASS = "BP_VehicleMaster_C"
local VEH_PATH = "/Game/Blueprints/Vehicles/BP_VehicleMaster.BP_VehicleMaster_C"
local CHAR_CLASS = "BP_PlayerCharacter_C"
local CHAR_PATH = "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C"
local SPAWNER_CLASSES = { "BP_VehicleSpawner_C", "BP_VehicleUniqueSpawner_C" }
local TRADER_CLASS = "BP_VehicleTraderSpawner_C"
local TRADER_PATH = "/Game/Inventory/Traders/Traders/BP_VehicleTraderSpawner.BP_VehicleTraderSpawner_C"
local SIT_MONTAGE = "/Game/Character/Anims/Interaction/Chr_SitInCar_Montage.Chr_SitInCar_Montage"
local AIO_EVENT = "BndEvt__BP_MPLootContainer_AIOSubject_K2Node_ComponentBoundEvent_0_OnOptimizationUpdate__DelegateSignature"
local DRIVE_TAGS = { "ScaresAnimals", "Player", "AI", "BanditCanAttack", "MilitaryCanAttack" }   -- @8004..8431

local ECC_PAWN, ECC_CAMERA = 2, 4
local ECR_IGNORE, ECR_BLOCK = 0, 2
local KEEP_WORLD = 1
local MOVE_WALKING = 1
local PUSH_FORCE = 4e7          -- Interact_PushVehicle @12585
local SCOPE_S = 1.0             -- our own calls + the BP's 0.1 s delayed VehicleInteraction
local HOST_WINDOW_S = 0.6       -- the host's own interaction with a client-driven vehicle
local RELEASE_S = 1.5           -- sdc_ctx caches player_for per second
local MATCH_M = 2500            -- cm: host / client copies of one vehicle
local NEAR_M = 1500             -- cm: a player acting on a vehicle stands this close (host copies)
local STATE_EVERY_S = 10
local CAP_EVERY_S = 10
local PENDING_S = 4
local PUSH_COOLDOWN_S = 2

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------

local function on(key) return cfg.get(key) ~= false end
local function enabled() return on("vehicle_sync") end

local function num(v)
    if type(v) == "number" then return v end
    return tonumber(v)
end

local function addr(o)
    if o == nil then return nil end
    return ctx.addr(o)
end

local function vec(v)
    if v == nil then return nil end
    local x = ue.try(function() return v.X end)
    local y = ue.try(function() return v.Y end)
    local z = ue.try(function() return v.Z end)
    if type(x) == "number" and type(y) == "number" and type(z) == "number" then return { X = x, Y = y, Z = z } end
    return nil
end

local function f0(x) return string.format("%.0f", tonumber(x) or 0) end

local function safe(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then log.err_throttled("veh." .. name, "vehicles: %s: %s", name, tostring(err)) end
    end
end

local logged = {}
local function info_once(key, msg, ...)
    if logged[key] then return end
    logged[key] = true
    log.info(msg, ...)
end

-- Guard for our own calls into the game's vehicle functions: their hooks
-- (post) see them and must not report them as player actions.
C.applying = 0
local function apply(fn)
    C.applying = C.applying + 1
    local ok, err = pcall(fn)
    C.applying = C.applying - 1
    return ok, err
end

-- A hook's "self" as a valid object, or nil.
local function hook_self(p)
    local v = util.param(p)
    if ue.valid(v) then return v end
    return nil
end

-- ---------------------------------------------------------------------------
-- Discovery (one FindAllOf per tick; objects are used only until the next)
-- ---------------------------------------------------------------------------

local cur = { list = {}, by = {}, at = -100 }

local cls_of = {}   -- [address] = { s = short name, cls = class name } (a class never changes)

local function discover(force)
    local t = os.clock()
    if not force and t - cur.at < 0.25 then return end
    local list, by, cls = {}, {}, {}
    for _, v in ipairs(ue.find_all(VEH_CLASS)) do
        if ue.valid(v) then
            local s = ue.short(v)
            if s ~= "" and s ~= "<none>" and not s:find("^Default__") then
                local a = addr(v)
                if a then
                    list[#list + 1] = v
                    by[a] = v
                    local c = cls_of[a]
                    if not c or c.s ~= s then c = { s = s, cls = ue.class_name(v) } end
                    cls[a] = c
                end
            end
        end
    end
    cls_of = cls
    cur.list, cur.by, cur.at = list, by, t
end

-- The ticks refresh the list every 2 s (a vehicle bought / destroyed shows up
-- that much later; vehicle_by refreshes at once on a miss).
local function discover_slow()
    if os.clock() - cur.at >= 2 or os.clock() < cur.at then discover(true) end
end

local function vehicle_by(a, name)
    if not a then return nil end
    local v = cur.by[a]
    if v and ue.valid(v) and ue.short(v) == name then return v end
    discover(true)
    v = cur.by[a]
    if v and ue.valid(v) and ue.short(v) == name then return v end
    return nil
end

-- The copy of one vehicle on this machine: nearest, same class preferred.
-- (a packed VSTATE matches several records against one list: the location
-- in one call, the class from discover's cache; `nodisc`: the caller keeps
-- the list fresh itself)
local function loc_xyz(v)
    local l = v:K2_GetActorLocation()
    return l.X, l.Y, l.Z
end

local function vehicle_at(x, y, z, cls, maxd, nodisc)
    if not (x and y and z) then return nil end
    if not nodisc then discover(false) end
    local best, bestd = nil, (maxd or MATCH_M) ^ 2
    for _, v in ipairs(cur.list) do
        if ue.valid(v) then
            local ok, lx, ly, lz = pcall(loc_xyz, v)
            if ok and type(lx) == "number" and type(ly) == "number" and type(lz) == "number" then
                local d = (lx - x) * (lx - x) + (ly - y) * (ly - y) + (lz - z) * (lz - z)
                if cls and cls ~= "" then
                    local c = cls_of[addr(v) or -1]
                    if (c and c.cls or ue.class_name(v)) ~= cls then d = d * 4 + 1 end
                end
                if d <= bestd then best, bestd = v, d end
            end
        end
    end
    return best
end

local function chars()
    local t = {}
    -- (shared with the other ticks for a quarter second)
    for _, c in ipairs(ue.find_all_recent(CHAR_CLASS) or {}) do
        if ue.valid(c) and not ue.short(c):find("^Default__") then t[#t + 1] = c end
    end
    return t
end

-- Address of the known vehicle a character is attached to, or nil.
local function parent_vehicle(ch)
    local p = ue.try(function() return ch:GetAttachParentActor() end)
    if not ue.valid(p) then return nil end
    local a = addr(p)
    if a and cur.by[a] then return a end
    return nil
end

local function locally_controlled(ch)
    return ue.try(function() return ch:IsLocallyControlled() end) == true
end

-- ---------------------------------------------------------------------------
-- The game's vehicle pieces
-- ---------------------------------------------------------------------------

local function mcomp(v)
    local m = ue.prop(v, "VehicleMovementComponent")
    if ue.valid(m) then return m end
    return nil
end

-- true: the engine uses the replicated inputs (ReplicatedState); false: this
-- machine's own raw inputs (the game's setting).
local function set_requires(v, want)
    local m = mcomp(v)
    if not m then return false end
    if ue.prop(m, "bRequiresControllerForInputs") == want then return true end
    pcall(function() m:SetRequiresControllerForInputs(want) end)
    if ue.prop(m, "bRequiresControllerForInputs") ~= want then ue.set_prop(m, "bRequiresControllerForInputs", want) end
    local ok = ue.prop(m, "bRequiresControllerForInputs") == want
    if not ok then log.err_throttled("veh.requires", "vehicles: cannot set bRequiresControllerForInputs on %s", ue.short(v)) end
    return ok
end

local function fuel_of(v)
    local fc = ue.prop(v, "FuelComponent")
    if not ue.valid(fc) then return nil, nil, nil end
    return num(ue.prop(fc, "CurrentFuel")), num(ue.prop(fc, "MaxFuel")), fc
end

local function health_of(v)
    local hc = ue.prop(v, "VehicleHealthComponent")
    if not ue.valid(hc) then return nil, nil, nil end
    return num(ue.prop(hc, "CurrentHealth")), num(ue.prop(hc, "MaxHealth")), hc
end

local function timer_active(o, fn)
    local k = ue.ksl()
    return k ~= nil and ue.try(function() return k:K2_IsTimerActive(o, fn) end) == true
end

-- Timers by function name are the same timers the Blueprint sets with
-- bind(self.X) (K2_SetTimer / K2_ClearTimer find the same dynamic delegate).
local function set_timer(o, fn, secs)
    local k = ue.ksl()
    if k then pcall(function() k:K2_SetTimer(o, fn, secs, true, false, 0, 0) end) end
end

local function clear_timer(o, fn)
    local k = ue.ksl()
    if k then pcall(function() k:K2_ClearTimer(o, fn) end) end
end

local function engine_sound(v, run)
    local snd = ue.prop(v, "EngineSound")
    if not ue.valid(snd) then return false end
    local active = ue.try(function() return snd:IsActive() end) == true
    if run then
        -- A FadeOut (the game's exit @23409, its death in a vehicle @9456,
        -- stop_services) keeps the component active until the sound has
        -- faded, 2.5 s: GetPlayState() is then FadingOut (4). Started again
        -- at once (Activate(true) restarts it): a car that keeps its driver
        -- went quiet for ~3 s on the host after the host's refused get-in or
        -- its exit as a passenger (up to 0.7.3).
        if not active or ue.try(function() return snd:GetPlayState() end) == 4 then
            pcall(function() snd:Activate(true) end)
        end
        if not timer_active(v, "VehicleSound") then set_timer(v, "VehicleSound", 0.2) end
    else
        if active then pcall(function() snd:FadeOut(2.5, 0, 0) end) end
        clear_timer(v, "VehicleSound")
    end
    return true
end

-- Mesh vs. characters, as Interact_GetInVehicle (@11074) / ExitVehicle (@304).
-- solid: occupied, but nobody at the wheel - characters collide with it as
-- with an empty one (SEATK.crewed decides), only the camera passes.
local function set_collision(v, occupied, solid)
    local mesh = ue.prop(v, "Mesh")
    if not ue.valid(mesh) then return end
    for _, chan in ipairs({ ECC_PAWN, ECC_CAMERA }) do
        local r = ue.try(function() return mesh:GetCollisionResponseToChannel(chan) end)
        local pass = occupied and not (solid and chan == ECC_PAWN)
        if pass and r ~= ECR_IGNORE then
            pcall(function() mesh:SetCollisionResponseToChannel(chan, ECR_IGNORE) end)
        elseif not pass and r == ECR_IGNORE then
            pcall(function() mesh:SetCollisionResponseToChannel(chan, ECR_BLOCK) end)
        end
    end
end

local function tag_names(v)
    local tags = ue.prop(v, "Tags")
    if not tags then return nil, nil end
    local names = {}
    local ok = pcall(function()
        tags:ForEach(function(_, el) names[#names + 1] = ue.str(el:get()) end)
    end)
    if not ok then return nil, nil end
    return tags, names
end

-- The tags the game adds while someone drives (AI targets the vehicle).
local function ensure_tags(v)
    local tags, names = tag_names(v)
    if not tags then return end
    local have = {}
    for _, n in ipairs(names) do have[n] = true end
    local n = #names
    for _, t in ipairs(DRIVE_TAGS) do
        if not have[t] then
            n = n + 1
            local i = n
            if not pcall(function() tags[i] = FName(t) end) then return end
        end
    end
end

local function strip_tags(v)
    local tags, names = tag_names(v)
    if not tags then return end
    local drop, keep, changed = {}, {}, false
    for _, t in ipairs(DRIVE_TAGS) do drop[t] = true end
    for _, n in ipairs(names) do
        if drop[n] then changed = true else keep[#keep + 1] = n end
    end
    if not changed then return end
    pcall(function()
        tags:Empty()
        for i, n in ipairs(keep) do tags[i] = FName(n) end
    end)
end

-- The sit montage. The host may load it once (a host that never ran an entry
-- itself); a client takes it only from memory (no synchronous load there: it
-- is in memory once that machine ran any get-in).
local sit = { obj = nil, tried = false }
local function sit_montage()
    if sit.obj and ue.valid(sit.obj) then return sit.obj end
    if C.S and C.S.role == "host" and not sit.tried then
        sit.tried = true
        ue.load_asset(SIT_MONTAGE, "vehicles")
    end
    sit.obj = ue.loaded_asset(SIT_MONTAGE, "vehicles")
    return sit.obj
end

-- A seat's pose (sdc_vehseats: "car" | "floor"): Chr_SittingFloor_Montage
-- for "floor" (the game's own sit-down pose, BP_PlayerCharacter @58424; same
-- loading rule as the sit montage; its Sitting? / regeneration branch is not
-- touched), Chr_SitInCar otherwise or when it is not in memory.
sit.FLOOR = "/Game/Character/Anims/Interaction/Chr_SittingFloor_Montage.Chr_SittingFloor_Montage"
function sit.pose(pose)
    if pose == "floor" then
        if not (sit.floor and ue.valid(sit.floor)) then
            if C.S and C.S.role == "host" and not sit.floor_tried then
                sit.floor_tried = true
                ue.load_asset(sit.FLOOR, "vehicles")
            end
            sit.floor = ue.loaded_asset(sit.FLOOR, "vehicles")
        end
        if sit.floor and ue.valid(sit.floor) then return sit.floor end
    end
    return sit_montage()
end

local function playing_sit(ch)
    local m = ue.try(function() return ch:GetCurrentMontage() end)
    if not ue.valid(m) then return false, m end
    local s = ue.short(m)
    return s:find("SitInCar", 1, true) ~= nil or s:find("SittingFloor", 1, true) ~= nil, m
end

local function stop_sit(ch)
    local yes, m = playing_sit(ch)
    if yes then pcall(function() ch:StopAnimMontage(m) end) end
end

-- Driver seat (PlayerLocation, as @11537) or its mirror across the vehicle's
-- centre line (the passenger seat the game does not have).
local function seat_transform(v, passenger)
    local pl = ue.prop(v, "PlayerLocation")
    if not ue.valid(pl) then return nil, nil end
    local loc = vec(ue.try(function() return pl:K2_GetComponentLocation() end))
    local r = ue.try(function() return pl:K2_GetComponentRotation() end)
    if not loc then return nil, nil end
    local rot = {
        Pitch = num(ue.try(function() return r.Pitch end)) or 0,
        Yaw = num(ue.try(function() return r.Yaw end)) or 0,
        Roll = 0,
    }
    if passenger then
        local o = ue.location(v)
        local rv = vec(ue.try(function() return v:GetActorRightVector() end))
        if not (o and rv) then return nil, nil end
        local s = (loc.X - o.X) * rv.X + (loc.Y - o.Y) * rv.Y + (loc.Z - o.Z) * rv.Z
        loc = { X = loc.X - 2 * s * rv.X, Y = loc.Y - 2 * s * rv.Y, Z = loc.Z - 2 * s * rv.Z }
    end
    return loc, rot
end

local function socket_loc(v, name)
    local mesh = ue.prop(v, "Mesh")
    if not ue.valid(mesh) then return nil end
    return vec(ue.try(function() return mesh:GetSocketLocation(FName(name)) end))
end

-- A character out of a vehicle on this machine (the host's copy of it):
-- VehicleInteraction(false) as the character's own exit path (@88168).
local function char_out(ch)
    apply(function() ch:VehicleInteraction(false, nil) end)
    local dc = ue.prop(ch, "VehicleDrivingComponent")
    if ue.valid(dc) then ue.set_prop(dc, "Vehicle", nil) end
    if ue.prop(ch, "InVehicle?") == true then ue.set_prop(ch, "InVehicle?", false) end
end

-- ExitVehicle's tail after Event_ExitVehicle (@216..519). With someone left
-- inside (a passenger who takes the wheel) the vehicle keeps running.
local function exit_tail(v, ch, still_occupied)
    local cmc = ch and ue.prop(ch, "CharacterMovement")
    if ue.valid(cmc) then pcall(function() cmc:SetMovementMode(MOVE_WALKING, 0) end) end
    set_collision(v, still_occupied)
    if still_occupied then return end
    local m = mcomp(v)
    if m then pcall(function() m:SetHandbrakeInput(true) end) end
    local _, _, fc = fuel_of(v)
    if fc then pcall(function() fc:StopSpendFuel() end) end
end

-- Everything a driver keeps running (@7691..9142), without a character.
local function stop_services(v, still_occupied)
    engine_sound(v, false)
    clear_timer(v, "CheckWater")
    clear_timer(v, "Event_Noise")
    local _, _, fc = fuel_of(v)
    if fc then pcall(function() fc:StopSpendFuel() end) end
    local m = mcomp(v)
    if m then pcall(function() m:SetHandbrakeInput(true) end) end
    set_collision(v, still_occupied)
    if not still_occupied then strip_tags(v) end
end

-- ---------------------------------------------------------------------------
-- The module
-- ---------------------------------------------------------------------------

-- The class name of a known vehicle (discover's cache), else asked.
function C.class_of(a, v)
    return (cls_of[a] and cls_of[a].cls) or ue.class_name(v)
end

-- A new world / role: no vehicle, montage or "already said" survives.
function C.reset()
    cur.list, cur.by, cur.at = {}, {}, -100
    sit.obj, sit.tried, sit.pawn_at = nil, false, nil
    sit.floor, sit.floor_tried = nil, false
    for k in pairs(logged) do logged[k] = nil end
end

C.VEH_CLASS = VEH_CLASS
C.VEH_PATH = VEH_PATH
C.CHAR_CLASS = CHAR_CLASS
C.CHAR_PATH = CHAR_PATH
C.SPAWNER_CLASSES = SPAWNER_CLASSES
C.TRADER_CLASS = TRADER_CLASS
C.TRADER_PATH = TRADER_PATH
C.SIT_MONTAGE = SIT_MONTAGE
C.AIO_EVENT = AIO_EVENT
C.ECC_PAWN = ECC_PAWN
C.ECC_CAMERA = ECC_CAMERA
C.ECR_IGNORE = ECR_IGNORE
C.ECR_BLOCK = ECR_BLOCK
C.KEEP_WORLD = KEEP_WORLD
C.MOVE_WALKING = MOVE_WALKING
C.PUSH_FORCE = PUSH_FORCE
C.SCOPE_S = SCOPE_S
C.HOST_WINDOW_S = HOST_WINDOW_S
C.RELEASE_S = RELEASE_S
C.MATCH_M = MATCH_M
C.NEAR_M = NEAR_M
C.STATE_EVERY_S = STATE_EVERY_S
C.CAP_EVERY_S = CAP_EVERY_S
C.PENDING_S = PENDING_S
C.PUSH_COOLDOWN_S = PUSH_COOLDOWN_S
C.on = on
C.enabled = enabled
C.num = num
C.addr = addr
C.vec = vec
C.f0 = f0
C.safe = safe
C.info_once = info_once
C.apply = apply
C.hook_self = hook_self
C.cur = cur
C.discover = discover
C.discover_slow = discover_slow
C.vehicle_by = vehicle_by
C.vehicle_at = vehicle_at
C.loc_xyz = loc_xyz
C.chars = chars
C.parent_vehicle = parent_vehicle
C.locally_controlled = locally_controlled
C.mcomp = mcomp
C.set_requires = set_requires
C.fuel_of = fuel_of
C.health_of = health_of
C.timer_active = timer_active
C.set_timer = set_timer
C.clear_timer = clear_timer
C.engine_sound = engine_sound
C.set_collision = set_collision
C.ensure_tags = ensure_tags
C.sit = sit
C.sit_montage = sit_montage
C.playing_sit = playing_sit
C.stop_sit = stop_sit
C.seat_transform = seat_transform
C.socket_loc = socket_loc
C.char_out = char_out
C.exit_tail = exit_tail
C.stop_services = stop_services

return C
