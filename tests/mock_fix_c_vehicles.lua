-- Group C critic fixes (2026-11-13) in sdc_vehicles: a failed hook tried again (A1), a
-- client's tow / detach on foot (A3), no promotion beside the host's wheel (A5), a ghost
-- destroyed once (A6), seat-heal records pruned (A7), log-only hooks with debug only (B2),
-- the panel scan only while seated (B3), VSTATE per client in range and packed (B4), the
-- frame's Tab read only while seated (B5), no synchronous asset load on a client (C3).
-- The harness is mock_vehicles.lua's.
-- usage: lua mock_fix_c_vehicles.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path

local T = 100.0
os.clock = function() return T end
local fails, passes = 0, 0
local function check(cond, what)
    if cond then passes = passes + 1; print("  ok   " .. what) else print("  FAIL " .. what); fails = fails + 1 end
end

-- ------------------------------------------------------------ fake objects
local Obj = {}
local next_addr = 4096
local registry = {}          -- class -> list
local by_path = {}

local function reg(cls, o)
    registry[cls] = registry[cls] or {}
    table.insert(registry[cls], o)
end

local function new_obj(cls, short, props, methods, also)
    next_addr = next_addr + 16
    local o = { _cls = cls, _short = short, _p = props or {}, _m = methods or {}, _addr = next_addr, _valid = true }
    setmetatable(o, Obj)
    reg(cls, o)
    for _, c in ipairs(also or {}) do reg(c, o) end
    return o
end
Obj.__index = function(t, k)
    local base = rawget(Obj, k)
    if base ~= nil then return base end
    local m = rawget(t, "_m")[k]
    if m ~= nil then return m end
    local p = rawget(t, "_p")[k]
    if p ~= nil then return p end
    return nil
end
function Obj:IsValid() return self._valid end
function Obj:GetFullName()
    if rawget(self, "_full") then return rawget(self, "_full") end
    return self._cls .. " /Game/Levels/LongdownValley.LongdownValley:PersistentLevel." .. self._short
end
function Obj:GetFName() local s = self._short; return { ToString = function() return s end } end
function Obj:GetClass() local c = self._cls; return { GetFName = function() return { ToString = function() return c end } end } end
function Obj:GetPropertyValue(n) return self._p[n] end
function Obj:SetPropertyValue(n, v) self._p[n] = v end
function Obj:GetAddress() return self._addr end
function Obj:GetOuter() return self._outer end
function Obj:GetOwner() return self._owner end
function Obj:SetOwner(o) self._owner = o end
function Obj:K2_DestroyActor() self._valid = false end
function Obj:K2_GetActorLocation() return self._p.__loc or { X = 0, Y = 0, Z = 0 } end
function Obj:K2_GetActorRotation() return { Pitch = 0, Yaw = 0, Roll = 0 } end
function Obj:GetAttachParentActor() return self._parent end

local function param(v) return { _v = v, get = function(s) return s._v end, set = function(s, x) s._v = x end } end

-- TArray stand-in (UE4SS semantics: reading past the end grows the array)
local function tarray(items)
    local a = { _items = items or {} }
    return setmetatable(a, {
        __index = function(t, k)
            if type(k) == "number" then
                local it = rawget(t, "_items")
                while #it < k do it[#it + 1] = false end
                return it[k]
            end
            if k == "GetArrayNum" then return function(s) return #rawget(s, "_items") end end
            if k == "Empty" then return function(s) rawset(s, "_items", {}) end end
            if k == "ForEach" then
                return function(s, cb)
                    for i, v in ipairs(rawget(s, "_items")) do cb(i, { get = function() return v end }) end
                end
            end
            return nil
        end,
        __newindex = function(t, k, v) rawget(t, "_items")[k] = v end,
    })
end

-- ------------------------------------------------------------ UE4SS globals
local hooks = {}
function RegisterHook(path, pre, post) hooks[path] = { pre = pre, post = post }; return 1, 2 end
function FindAllOf(cls) local l = {}; for _, o in ipairs(registry[cls] or {}) do if o._valid then l[#l + 1] = o end end; return l end
function FindFirstOf(cls) local l = FindAllOf(cls); return l[1] end
function StaticFindObject(path) return by_path[path] end
function NotifyOnNewObject() end
function ExecuteInGameThread(f) f() end
local delayed = {}
function ExecuteInGameThreadWithDelay(ms, f) delayed[#delayed + 1] = f; return 1 end
function LoopInGameThreadWithDelay() return 1 end
function ExecuteWithDelay(ms, f) delayed[#delayed + 1] = f end
function LoopAsync() end
function FName(s) return { ToString = function() return s end, _fname = s } end
function FText(s) return s end
function LoadAsset() return nil end

-- every hookable function path "exists"
setmetatable(by_path, { __index = function(_, k)
    if k:find(":") then return new_obj("Function", k) end
    return nil
end })

local net_mode = "host"
local timers = {}   -- [addr|fn] = true
local function tkey(o, fn) return tostring(o._addr) .. "|" .. fn end
local ksl = new_obj("KismetSystemLibrary", "Default__KismetSystemLibrary", {}, {
    IsStandalone = function() return net_mode == "standalone" end,
    IsServer = function() return net_mode == "host" end,
    K2_IsTimerActive = function(_, o, fn) return timers[tkey(o, fn)] == true end,
    K2_SetTimer = function(_, o, fn) timers[tkey(o, fn)] = true end,
    K2_ClearTimer = function(_, o, fn) timers[tkey(o, fn)] = nil end,
})
rawset(by_path, "/Script/Engine.Default__KismetSystemLibrary", ksl)

local controllers = {}  -- world controller list (index order)
local gps = new_obj("GameplayStatics", "Default__GameplayStatics", {}, {
    GetPlayerController = function(_, wc, i) return controllers[i + 1] end,
    GetNumPlayerControllers = function() return #controllers end,
})
rawset(by_path, "/Script/Engine.Default__GameplayStatics", gps)
local montage = new_obj("AnimMontage", "Chr_SitInCar_Montage", {}, {})
rawset(by_path, "/Game/Character/Anims/Interaction/Chr_SitInCar_Montage.Chr_SitInCar_Montage", montage)
local truck_cls = new_obj("BlueprintGeneratedClass", "Vehicle_PickupTruck_C", {}, {})
rawset(by_path, "/Game/Blueprints/Vehicles/Types/PickupTruck/Vehicle_PickupTruck.Vehicle_PickupTruck_C", truck_cls)
local gas_da = new_obj("JigsawItem_DataAsset_C", "DA_GasCan", {}, {})
rawset(by_path, "/Game/Inventory/Items/DataAssets/CraftingMaterials/Vehicle/DA_GasCan.DA_GasCan", gas_da)
rawset(by_path, "/Game/Inventory/Items/DataAssets/CraftingMaterials/Vehicle/DA_VehicleRepairKit.DA_VehicleRepairKit",
    new_obj("JigsawItem_DataAsset_C", "DA_VehicleRepairKit", {}, {}))

-- ------------------------------------------------------------ modules
local cfg = require("sdc_config")
cfg.load(os.tmpname())
local log = require("sdc_log")
local toasts = {}
log.toast_sink = function(text) toasts[#toasts + 1] = text end
local ctx = require("sdc_ctx")
local net = require("sdc_net")
local sent = {}
local raw = {}   -- every message as sent (a packed VSTATE once)
net.send_to = function(pc, kind, ...)
    local args = { ... }
    raw[#raw + 1] = { to = pc, kind = kind, args = args }
    -- (0.7.3: VSTATE|*|<12 fields>|<12 fields>|...: one entry per vehicle record, as the single form was)
    if kind == "VSTATE" and args[1] == "*" then
        for i = 2, #args, 12 do sent[#sent + 1] = { to = pc, kind = kind, args = table.move(args, i, i + 11, 1, {}) } end
        return true
    end
    sent[#sent + 1] = { to = pc, kind = kind, args = args }; return true
end
net.send_to_host = function(kind, ...) sent[#sent + 1] = { to = "host", kind = kind, args = { ... } }; return true end
net.broadcast = function(pcs, kind, ...) for _, pc in ipairs(pcs) do net.send_to(pc, kind, ...) end end
local function last_sent(kind, to)
    for i = #sent, 1, -1 do
        local s = sent[i]
        if s.kind == kind and (to == nil or s.to == to) then return s end
    end
    return nil
end
local function deliver(kind, args, from_pc)
    local h = net.handlers[kind]
    assert(h, "no handler " .. kind)
    h(args, from_pc)
end

-- a respawn-like resolver already installed (chain test)
local gi = new_obj("SD_GameInstance_C", "SD_GameInstance_C_0", {}, {})
local respawn_said = nil
ctx.scope_resolver = function(wco) if wco == gi then return respawn_said end return nil end

local V = require("sdc_vehicles")
local S = { role = "host", remote = {}, remote_pcs = {}, client = nil }
V.install(S)

-- ------------------------------------------------------------ world
local host_vp = {}      -- widgets in the host viewport
local next_pid = 100
local function new_char(name, loc, is_local)
    local cmc = new_obj("CharacterMovementComponent", name .. "_CMC",
        { MovementMode = 1, bServerAcceptClientAuthoritativePosition = true }, {})
    cmc._m.SetMovementMode = function(s, m) s._p.MovementMode = m end
    cmc._m.DisableMovement = function(s) s._p.MovementMode = 0 end
    local dc = new_obj("VehicleDrivingComponent_C", name .. "_VDC", {}, {})
    local helper = new_obj("BP_JigHelperComp_C", name .. "_Helper", {}, {})
    local ch = new_obj("BP_PlayerCharacter_C", name, {
        __loc = loc, CharacterMovement = cmc, VehicleDrivingComponent = dc, BP_JigHelperComp = helper,
        ["InVehicle?"] = false, ["PlayerDead?"] = false }, {})
    dc._outer = ch
    helper._owner = ch
    ch._local = is_local
    next_pid = next_pid + 1
    local pid = next_pid
    local ps = new_obj("PlayerState", name .. "_PS", {}, {
        GetPlayerId = function() return pid end, GetPlayerName = function() return name end })
    ch._pid = pid
    local cap = new_obj("CapsuleComponent", name .. "_Capsule", {}, {})
    cap._m.UnWeldFromParent = function() ch._welded = false; ch._unwelds = (ch._unwelds or 0) + 1 end
    local mesh = new_obj("SkeletalMeshComponent", name .. "_Mesh", { vis = 2,
        bOnlyAllowAutonomousTickPose = not is_local }, {})
    mesh._m.GetCollisionResponseToChannel = function(m, c) if c == 3 then return m._p.vis end return 2 end
    mesh._m.SetCollisionResponseToChannel = function(m, c, r) if c == 3 then m._p.vis = r end end
    ch._p.PlayerState, ch._p.CapsuleComponent, ch._p.Mesh = ps, cap, mesh
    local jig = new_obj("BP_JigComponent_C", name .. "_Jig", {}, {})
    jig._n = { DA_GasCan = 0, DA_VehicleRepairKit = 0 }
    local function da_key(da)
        if da == rawget(by_path, "/Game/Inventory/Items/DataAssets/CraftingMaterials/Vehicle/DA_GasCan.DA_GasCan") then return "DA_GasCan" end
        if da == rawget(by_path, "/Game/Inventory/Items/DataAssets/CraftingMaterials/Vehicle/DA_VehicleRepairKit.DA_VehicleRepairKit") then
            return "DA_VehicleRepairKit"
        end
        return "?"
    end
    jig._m.FindJigItemByDA = function(s, da, _t, _a, _b, _c, out) out.Result = (s._n[da_key(da)] or 0) >= 1 end
    jig._m.ServerFindThenConsumeByItemID = function(s, da, n, out)
        local k = da_key(da)
        if (s._n[k] or 0) >= (n or 1) then
            s._n[k] = s._n[k] - (n or 1)
            out.Result = true
        else
            out.Result = false
        end
    end
    ch._p.BP_JigMultiplayer = jig
    ch._m.ActorHasTag = function(_, n) return (n.ToString and n:ToString() or n) == "Player" end
    ch._m.IsLocallyControlled = function(s) return s._local == true end
    -- KeepWorld rules: the world location stays
    ch._m.K2_AttachToActor = function(s, parent, _sock, _l, _r, _sc, weld) s._parent = parent; s._welded = weld == true end
    ch._m.K2_DetachFromActor = function(s) s._parent = nil; s._welded = false end
    ch._m.StopMontage = function(s, m, inc) s._stop_everywhere = (s._stop_everywhere or 0) + 1; if inc then s._montage = nil end end
    ch._m.K2_SetActorLocationAndRotation = function(s, loc) s._p.__loc = { X = loc.X, Y = loc.Y, Z = loc.Z } end
    ch._m.PlayMontage = function(s, m) s._montage = m end
    ch._m.PlayAnimMontage = function(s, m) s._montage = m end
    ch._m.GetCurrentMontage = function(s) return s._montage end
    ch._m.StopAnimMontage = function(s) s._montage = nil end
    ch._m.SetWeaponsAndBackpackVisibility = function(s, hide) s._weapons_hidden = hide end
    ch._m.ResetVehicleCameraArmLength = function() end
    ch._m.VehicleInteraction = function(s, enter, vref)
        s._p["InVehicle?"] = enter          -- @151395, before the checks
        s._vi = (s._vi or 0) + 1
        if enter then
            -- @62073..62266: the vehicle's per-vehicle flags stop it half-way
            local vp = vref and vref._p or {}
            if vp.IsHeld or vp["InRefuellingArea?"] or vp["InRepairingArea?"] or vp["InStorageArea?"] then
                s._aborted = (s._aborted or 0) + 1
                return
            end
            s._p.VehicleDrivingComponent._p.Vehicle = vref; cmc._p.MovementMode = 0; s._weapons_hidden = true
        else s._weapons_hidden = false end
    end
    return ch
end

local host_ch = new_char("HostChar", { X = 1000, Y = 0, Z = 100 }, true)
local host_pc = new_obj("BP_PlayerController_C", "HostPC", { Pawn = host_ch, Player = new_obj("LocalPlayer", "LP", {}, {}) },
    { IsLocalController = function() return true end }, { "PlayerController" })
host_ch._p.Controller = host_pc
local conn = new_obj("IpConnection", "Conn", {}, {})
local cl_ch = new_char("ClientChar", { X = 1100, Y = 50, Z = 100 }, false)
local cl_pc = new_obj("BP_PlayerController_C", "ClientPC", { Pawn = cl_ch, NetConnection = conn }, {}, { "PlayerController" })
cl_ch._p.Controller = cl_pc
cl_ch._owner = cl_pc
local conn2 = new_obj("IpConnection", "Conn2", {}, {})
local cl2_ch = new_char("Client2Char", { X = 900, Y = -50, Z = 100 }, false)
local cl2_pc = new_obj("BP_PlayerController_C", "Client2PC", { Pawn = cl2_ch, NetConnection = conn2 }, {}, { "PlayerController" })
cl2_ch._p.Controller = cl2_pc
cl2_ch._owner = cl2_pc
controllers = { host_pc, cl_pc, cl2_pc }
local r1 = { key = cl_pc:GetFullName(), pc = cl_pc, name = "Friend", index = 1 }
local r2 = { key = cl2_pc:GetFullName(), pc = cl2_pc, name = "Friend2", index = 2 }
S.remote[r1.key] = r1
S.remote[r2.key] = r2
S.remote_pcs = { cl_pc, cl2_pc }

-- the game's player 0, as a Blueprint asks GameplayStatics (through sdc_ctx)
local function player0(wco, fname)
    fname = fname or "GetPlayerCharacter"
    local h = hooks["/Script/Engine.GameplayStatics:" .. fname]
    local idx = param(0)
    if h and h.pre then h.pre(param(gps), param(wco), idx) end
    local pc = controllers[idx:get() + 1]
    if fname == "GetPlayerController" then return pc end
    return pc and pc._p.Pawn or nil
end

local post_fired = {}
local function fire_post(fn, ...)
    local h = hooks["/Game/Blueprints/Vehicles/BP_VehicleMaster.BP_VehicleMaster_C:" .. fn]
    post_fired[fn] = (post_fired[fn] or 0) + 1
    if h and h.pre then h.pre(...) end   -- BP hooks: the only callback = after the body
end

local function new_vehicle(name, loc)
    local mc = new_obj("ChaosWheeledVehicleMovementComponent", name .. "_VMC",
        { bRequiresControllerForInputs = false, bUpdateOnlyIfRendered = true, hb = true }, {})
    mc._m.SetRequiresControllerForInputs = function(s, b) s._p.bRequiresControllerForInputs = b end
    mc._m.SetHandbrakeInput = function(s, b) s._p.hb = b end
    mc._m.SetBrakeInput = function() end
    local fc = new_obj("VehicleFuelComponent_C", name .. "_Fuel", { CurrentFuel = 30, MaxFuel = 1000, Empty = false }, {})
    fc._m.StartFuelSpend = function(s) timers[tkey(s, "FuelSpend")] = true end
    fc._m.StopSpendFuel = function(s) timers[tkey(s, "FuelSpend")] = nil end
    fc._m.UpdateUIFuel = function() end
    local hc = new_obj("VehicleHealthComponent_C", name .. "_Health", { CurrentHealth = 25, MaxHealth = 100 }, {})
    hc._m.UpdateUIHealth = function() end
    local snd = new_obj("AudioComponent", name .. "_Engine", { active = false }, {})
    snd._m.IsActive = function(s) return s._p.active end
    snd._m.Activate = function(s) s._p.active = true; s._p.starts = (s._p.starts or 0) + 1 end
    snd._m.FadeOut = function(s) s._p.active = false end
    local resp = { [2] = 2, [4] = 2 }
    local mesh = new_obj("SkeletalMeshComponent", name .. "_Mesh", { visible = true, mat = nil }, {})
    mesh._m.GetCollisionResponseToChannel = function(_, c) return resp[c] end
    mesh._m.SetCollisionResponseToChannel = function(_, c, r) resp[c] = r end
    mesh._m.IsVisible = function(s) return s._p.visible end
    mesh._m.GetSocketLocation = function(_, n)
        local nm = n.ToString and n:ToString() or tostring(n)
        if nm == "PassengerSide" then return { X = loc.X, Y = loc.Y + 200, Z = loc.Z } end
        return { X = loc.X, Y = loc.Y - 200, Z = loc.Z }
    end
    mesh._m.SetMaterial = function(s, i, m) s._p.mat = m end
    mesh._m.AddForce = function(s, f) s._p.force = f end
    local hb = new_obj("BoxComponent", name .. "_HitBox", { ov = true }, {})
    hb._m.GetGenerateOverlapEvents = function(s) return s._p.ov end
    local pl = new_obj("SceneComponent", name .. "_PlayerLocation", {}, {
        K2_GetComponentLocation = function() return { X = loc.X + 20, Y = loc.Y - 40, Z = loc.Z + 50 } end,
        K2_GetComponentRotation = function() return { Pitch = 0, Yaw = 90, Roll = 0 } end,
    })
    local colors = tarray({ new_obj("Material", "Red", {}, {}), new_obj("Material", "Blue", {}, {}), new_obj("Material", "Green", {}, {}) })
    local v = new_obj("Vehicle_ModifiedPickupUtilityTruck_C", name, {
        __loc = loc, VehicleMovementComponent = mc, FuelComponent = fc, VehicleHealthComponent = hc,
        EngineSound = snd, Mesh = mesh, HitBoxCollision = hb, PlayerLocation = pl, Colors = colors,
        Tags = tarray({ FName("Vehicle") }), ["LightsOn?"] = false, ["EngineOn?"] = true, VehicleColor = 0,
        ["TowingVehicle?"] = false, Role = 3 }, {}, { "BP_VehicleMaster_C" })
    for _, c in ipairs({ mc, fc, hc, snd, mesh, hb, pl }) do c._outer = v end
    v._resp = resp
    v._m.GetActorRightVector = function() return { X = 0, Y = 1, Z = 0 } end
    -- the game's own functions (only what they do to player 0 and the vehicle)
    v._m.Interact_GetInVehicle = function(self)
        resp[2], resp[4] = 0, 0
        local ch = player0(self)
        ch:K2_AttachToActor(self, FName("None"), 1, 1, 1, true)
        ch:K2_SetActorLocationAndRotation(pl:K2_GetComponentLocation(), {})   -- @11932: to PlayerLocation
        ch:PlayMontage(montage, 1)
        local ui = new_obj("VehicleUI_C", "VehicleUI_" .. tostring(#host_vp + 1), {}, {})
        ui._m.RemoveFromParent = function(u) for i, w in ipairs(host_vp) do if w == u then table.remove(host_vp, i) end end end
        host_vp[#host_vp + 1] = ui
        self._p.VehicleUI = ui
        fc:StartFuelSpend()
        timers[tkey(self, "CheckWater")] = true
        if fc._p.CurrentFuel > 0 then snd:Activate(true); timers[tkey(self, "VehicleSound")] = true; timers[tkey(self, "Event_Noise")] = true end
        self._entered_by = ch
        delayed[#delayed + 1] = function() local c = player0(self); c:VehicleInteraction(true, self); self._vi_by = c end
        fire_post("Interact_GetInVehicle", param(self))
    end
    v._m.Event_ExitVehicle = function(self)
        local ch = player0(self)
        ch:K2_DetachFromActor(1, 1, 1)
        ch:StopAnimMontage(montage)
        snd:FadeOut(2.5, 0, 0)
        timers[tkey(self, "VehicleSound")] = nil
        timers[tkey(self, "CheckWater")] = nil
        timers[tkey(self, "Event_Noise")] = nil
        local ui = self._p.VehicleUI
        if ui then ui:RemoveFromParent() end
        self._p.VehicleUI = nil
        self._exited_by = ch
    end
    v._m.ExitVehicle = function(self)   -- the host's own exit (input): checks pass
        local ch = player0(self)
        self:Event_ExitVehicle()
        ch._p.CharacterMovement:SetMovementMode(1, 0)
        resp[2], resp[4] = 2, 2
        mc:SetHandbrakeInput(true)
        fc:StopSpendFuel()
        fire_post("ExitVehicle", param(self), param(true))
        ch:VehicleInteraction(false, nil)
    end
    v._m.TurnOnOffLights = function(self) self._p["LightsOn?"] = not self._p["LightsOn?"]; fire_post("TurnOnOffLights", param(self)) end
    v._m.Horn = function(self) self._honks = (self._honks or 0) + 1; fire_post("Horn", param(self)) end
    v._m.Event_FlipVehicle = function(self) self._flips = (self._flips or 0) + 1; fire_post("Event_FlipVehicle", param(self)) end
    v._m.VehicleEngineFX = function(self, vis) self._fx = (self._fx or 0) + 1 end
    v._m.AddTowingComp = function(self) self._p["TowingVehicle?"] = not self._p["TowingVehicle?"]; fire_post("AddTowingComp", param(self)) end
    v._m.RemoveTowingComp = function(self) self._p["TowingVehicle?"] = false; fire_post("RemoveTowingComp", param(self)) end
    v._m[ "BndEvt__BP_MPLootContainer_AIOSubject_K2Node_ComponentBoundEvent_0_OnOptimizationUpdate__DelegateSignature" ] =
        function(self) mesh._p.visible = true; hb._p.ov = true; self._woken = (self._woken or 0) + 1 end
    return v
end

local truck = new_vehicle("Vehicle_ModifiedPickupUtilityTruck_C_2147480001", { X = 1050, Y = 0, Z = 80 })
local function run_delayed() local d = delayed; delayed = {}; for _, f in ipairs(d) do f() end end
local function vstr(v) local l = v:K2_GetActorLocation(); return { tostring(l.X), tostring(l.Y), tostring(l.Z), v._cls } end
local function with(t, ...) local r = {}; for _, x in ipairs(t) do r[#r + 1] = x end; for _, x in ipairs({ ... }) do r[#r + 1] = x end; return r end

-- ------------------------------------------------------------ this file's probes
local lines = {}
for _, lv in ipairs({ "debug", "info", "warn", "err" }) do
    local f = log[lv]
    log[lv] = function(fmt, ...)
        local ok, s = pcall(string.format, fmt, ...)
        lines[#lines + 1] = lv .. ": " .. tostring(ok and s or fmt)
        return f(fmt, ...)
    end
end
local function said(pat)
    for i = #lines, 1, -1 do if lines[i]:find(pat, 1, true) then return lines[i] end end
    return nil
end
local function n_said(pat)
    local n = 0
    for _, l in ipairs(lines) do if l:find(pat, 1, true) then n = n + 1 end end
    return n
end
local finds = {}
local find0 = FindAllOf
FindAllOf = function(cls) finds[cls] = (finds[cls] or 0) + 1; return find0(cls) end
local loads = 0
LoadAsset = function() loads = loads + 1; return nil end
local reg0 = RegisterHook
local fail_left, attempts = {}, {}   -- [path] = registrations that still fail / were tried
RegisterHook = function(path, ...)
    attempts[path] = (attempts[path] or 0) + 1
    if (fail_left[path] or 0) > 0 then
        fail_left[path] = fail_left[path] - 1
        error("UFunction::Func 0x0 (its class is loading)")
    end
    return reg0(path, ...)
end
local VEH = "/Game/Blueprints/Vehicles/BP_VehicleMaster.BP_VehicleMaster_C:"
local CHR = "/Game/Blueprints/BP_PlayerCharacter.BP_PlayerCharacter_C:"
local BUY_HOOK = "/Game/Inventory/Traders/Traders/BP_VehicleTraderSpawner.BP_VehicleTraderSpawner_C:SpawnVehicle"
local SIT_PATH = "/Game/Character/Anims/Interaction/Chr_SitInCar_Montage.Chr_SitInCar_Montage"
local DEBUG_HOOKS = { VEH .. "OnBeginFuelInteract", VEH .. "OnBeginRepairInteract",
    CHR .. "InpActEvt_IA_Interact_K2Node_EnhancedInputActionEvent_61", CHR .. "OnInteractActorOverDistance",
    CHR .. "AddJigWidgetToContent" }
local function all_hooked(list, yes)
    for _, p in ipairs(list) do if (hooks[p] ~= nil) ~= yes then return false end end
    return true
end
local function vstates(to)
    local out = {}
    for _, m in ipairs(raw) do if m.kind == "VSTATE" and m.to == to then out[#out + 1] = m end end
    return out
end
local function has_record(m, x)
    for i = 2, #m.args, 12 do if m.args[i] == x then return true end end
    return false
end

-- ------------------------------------------------------------ A1 / B2: hooks
print("A1. a hook whose registration fails is tried again")
log.debug_enabled = false
fail_left[BUY_HOOK] = 2
fail_left[VEH .. "Event_FlipVehicle"] = 1000
ctx.tick(S.remote_pcs)
V.tick()
check(hooks[BUY_HOOK] == nil and n_said(BUY_HOOK .. " is not ready to be hooked yet") == 1
    and said("SpawnVehicle (post) FAILED") == nil, "A1: the first try failed: one quiet line, tried again")
T = T + 0.5
V.tick()
check(hooks[BUY_HOOK] == nil and attempts[BUY_HOOK] == 2 and n_said(BUY_HOOK .. " is not ready to be hooked yet") == 1,
    "A1: the second try failed too, no second line")
T = T + 0.5
V.tick()
check(hooks[BUY_HOOK] ~= nil and said("hook SpawnVehicle (post) ok (try 3)") ~= nil,
    "A1: registered on the third try (up to 0.7.3 never: the client paid and got no car)")
for _ = 1, 130 do T = T + 0.5; V.tick() end
check(attempts[VEH .. "Event_FlipVehicle"] == 120 and said("hook Event_FlipVehicle (post) FAILED 120 times, given up") ~= nil,
    "A1: a hook that never registers is given up after 120 tries, with one more line")

print("B2. hooks that only write log lines: with config debug only")
check(all_hooked(DEBUG_HOOKS, false), "B2: box entry / quick-close cause hooks not registered without debug")
check(hooks[VEH .. "OnEndFuelInteract"] ~= nil and hooks[VEH .. "OnEndRepairInteract"] ~= nil
    and hooks[CHR .. "InpActEvt_IA_Inventory_K2Node_EnhancedInputActionEvent_63"] ~= nil,
    "B2: the working hooks are (box exit gives the option back, the inventory key)")
log.debug_enabled = true
T = T + 0.5
V.tick()
check(all_hooked(DEBUG_HOOKS, true), "B2: registered once debug is on")
log.debug_enabled = false

-- ------------------------------------------------------------ B3 / B5: nobody seated
print("B3 / B5. nobody of this machine seated: no panel scan, no Tab read")
local reads = 0
host_pc._m.IsInputKeyDown = function() reads = reads + 1; return false end
T = T + 20
V.tick()
finds.VehicleUI_C = 0
for _ = 1, 5 do T = T + 1; V.tick(); V.frame_tick() end
check((finds.VehicleUI_C or 0) == 0, "B3: no VehicleUI_C scan (0.7.3: one a second on every machine)")
check(reads == 0 and V._t.ik.poll == false, "B5: the frame call returns at once, no key read")
host_ch._p.BP_JigHelperComp._p.InteractExecutedActor = truck
truck:Interact_GetInVehicle()
host_ch._p.BP_JigHelperComp._p.InteractExecutedActor = nil
T = T + 0.1
run_delayed()
finds.VehicleUI_C = 0
for _ = 1, 3 do T = T + 1; V.tick(); V.frame_tick() end
check(finds.VehicleUI_C == 3, "B3: seated: the safety net once a second")
check(reads == 3 and V._t.ik.poll == true, "B5: seated: Tab read each frame")
truck:ExitVehicle()
T = T + 1
V.tick()
finds.VehicleUI_C, reads = 0, 0
T = T + 4
V.tick()
V.frame_tick()
check(finds.VehicleUI_C == 1, "B3: still scanned within 10 s of the exit")
check(reads == 0, "B5: out: no key read")
T = T + 11
V.tick()
finds.VehicleUI_C = 0
T = T + 1
V.tick()
check(finds.VehicleUI_C == 0, "B3: 10 s after the exit: no scan")

-- ------------------------------------------------------------ B4: VSTATE
print("B4. VSTATE: per client only the vehicles in range, one packed message a tick")
local far = new_vehicle("Vehicle_ModifiedPickupUtilityTruck_C_2147480002", { X = 31050, Y = 0, Z = 80 })
T = T + 3
V.tick()
for _ = 1, 6 do T = T + 0.5; V.tick() end
raw = {}
truck._p["LightsOn?"] = not truck._p["LightsOn?"]   -- a change: goes at once
T = T + 0.5
V.tick()
local m1, m2 = vstates(cl_pc), vstates(cl2_pc)
check(#m1 == 1 and #m2 == 1 and m1[1].args[1] == "*" and has_record(m1[1], "1050"), "B4: one packed message to each client")
local any_far = false
for _, m in ipairs(raw) do if m.kind == "VSTATE" and has_record(m, "31050") then any_far = true end end
check(not any_far, "B4: a vehicle 300 m from both clients goes to neither")
raw = {}
T = T + 0.5
V.tick()
check(#vstates(cl_pc) == 0, "B4: no change, no refresh due: nothing")
cl_ch._p.__loc = { X = 31000, Y = 100, Z = 100 }   -- client 1 drives over there
for _ = 1, 4 do T = T + 0.5; V.tick() end
local got1, got2 = false, false
for _, m in ipairs(vstates(cl_pc)) do if has_record(m, "31050") then got1 = true end end
for _, m in ipairs(vstates(cl2_pc)) do if has_record(m, "31050") then got2 = true end end
check(got1 and not got2, "B4: in range now: that client gets its state at the next read, the other does not")
cl_ch._p.__loc = { X = 1100, Y = 50, Z = 100 }
local vs1 = last_sent("VSTATE", cl_pc)
check(vs1 ~= nil and #vs1.args == 12, "B4: a record has 12 fields")

-- ------------------------------------------------------------ A3: tow from a player on foot
print("A3. a tow / detach from a client on foot next to the vehicle")
truck._p["TowingVehicle?"] = false
deliver("VTOW", with(vstr(truck), "1"), cl2_pc)
check(truck._p["TowingVehicle?"] == true, "A3: hitched on the host (the game offers it only on foot: no seat needed)")
deliver("VTOW", with(vstr(truck), "0"), cl2_pc)
check(truck._p["TowingVehicle?"] == false, "A3: detached on the host")
cl2_ch._p.__loc = { X = 9000, Y = 0, Z = 100 }
deliver("VTOW", with(vstr(truck), "1"), cl2_pc)
check(truck._p["TowingVehicle?"] == false and said("tow request: no") ~= nil, "A3: a player 80 m away: not applied")
cl2_ch._p.__loc = { X = 900, Y = -50, Z = 100 }

-- ------------------------------------------------------------ A5: no promotion beside the host's wheel
print("A5. three players: a remote driver demoted while the host holds the wheel; the passenger stays")
host_ch._p.BP_JigHelperComp._p.InteractExecutedActor = truck
truck:Interact_GetInVehicle()
host_ch._p.BP_JigHelperComp._p.InteractExecutedActor = nil
T = T + 0.1
run_delayed()
T = T + 2
V.tick()
local st = V._t.vs()[truck._addr]
check(st and st.host_seat == "driver" and host_ch._parent == truck, "A5: the host drives")
local k1, k2 = cl_pc:GetFullName(), cl2_pc:GetFullName()
cl_ch._parent, cl2_ch._parent = truck, truck
V._t.seats()[k1] = { vaddr = truck._addr, vname = truck._short, seat = "driver", at = T }
V._t.seats()[k2] = { vaddr = truck._addr, vname = truck._short, seat = "passenger", at = T }
st.driver_key, st.pax, st.host_till = k1, { [2] = k2 }, 0
sent = {}
T = T + 1
V.tick()
local to2 = 0
for _, m in ipairs(sent) do if m.kind == "VSEAT" and m.to == cl2_pc then to2 = to2 + 1 end end
check(st.driver_key == nil and st.pax[2] == k2 and V._t.seats()[k2].seat == "passenger",
    "A5: nobody but the host drives; client 2 stays the passenger")
check(to2 == 0, "A5: no VSEAT to client 2 (up to 0.7.3: promoted to driver beside the host, demoted 0.5 s later)")
check(host_ch._parent == truck and st.host_seat == "driver", "A5: the host keeps the wheel")

-- ------------------------------------------------------------ A7: seat-heal records
print("A7. a seated client that left: its seat-heal record goes")
T = T + 1
V.tick()
check(V._t.att()[cl2_ch._addr] ~= nil, "A7: client 2 seated: its record exists")
cl2_pc._p.NetConnection = nil
cl2_ch._valid = false
S.remote_pcs = { cl_pc }
T = T + 1
V.tick()
check(V._t.att()[cl2_ch._addr] == nil, "A7: gone with the player (0.7.3: kept for good)")

-- ------------------------------------------------------------ client
print("client")
V.reset("test")
net_mode = "client"
S.role = "client"
S.client = { acked = true }
S.remote, S.remote_pcs = {}, {}
local me = cl_ch
me._local = true
host_ch._local = false
me._parent, host_ch._parent = nil, nil
host_pc._p.Player = nil
cl_pc._p.Player = new_obj("LocalPlayer", "LP2", {}, {})
cl_pc._p.NetConnection = nil
host_pc._p.NetConnection = nil
controllers = { cl_pc }
ctx.reset()
truck._p.Role, far._p.Role = 1, 1
V.tick()
deliver("VCAP", { "1" }, cl_pc)

print("A6. a ghost the client destroyed stays valid a while: destroyed and counted once")
local ghost = new_vehicle("Vehicle_PickupTruck_C_2147460000", { X = 7000, Y = 0, Z = 80 })
local destroys = 0
ghost.K2_DestroyActor = function() destroys = destroys + 1 end   -- valid until the garbage collector
local g0 = V.stats.ghosts
for _ = 1, 6 do T = T + 1; V.tick() end
check(destroys == 1 and V.stats.ghosts == g0 + 1, "A6: destroyed once, counted once (" .. destroys .. ")")
ghost._valid = false

print("B4c. the client applies a packed VSTATE; the single form still works")
local msg = { "*", "1050", "0", "80", truck._cls, "1", "600.0", "50.0", "0", "1", "0", "", "",
    "31050", "0", "80", far._cls, "2", "300.0", "40.0", "0", "1", "0", "", "" }
deliver("VSTATE", msg, cl_pc)
check(truck._p.VehicleColor == 1 and truck._p.FuelComponent._p.CurrentFuel == 600
    and far._p.VehicleColor == 2 and far._p.FuelComponent._p.CurrentFuel == 300, "B4c: both records applied")
deliver("VSTATE", { "1050", "0", "80", truck._cls, "2", "610.0", "50.0", "0", "1", "0" }, cl_pc)
check(truck._p.VehicleColor == 2 and truck._p.FuelComponent._p.CurrentFuel == 610, "B4c: the single form (older host) applied")
finds.BP_VehicleMaster_C = 0
for _ = 1, 20 do
    T = T + 0.5
    deliver("VSTATE", { "*", "90000", "0", "80", truck._cls, "1", "600.0", "50.0", "0", "1", "0", "", "" }, cl_pc)
end
check(finds.BP_VehicleMaster_C <= 8, "B4c: a vehicle not here: the list rescanned " .. finds.BP_VehicleMaster_C
    .. " times in 10 s (0.7.3: on every message)")

print("D1. the records of one VSTATE are matched together, one vehicle each")
do
    local function rec(x, v, color, fuel) return { tostring(x), "0", "80", v._cls, tostring(color), tostring(fuel), "50.0", "0", "1", "0", "", "" } end
    local function packed(...) local m = { "*" } for _, r in ipairs({ ... }) do for _, x in ipairs(r) do m[#m + 1] = x end end return m end
    local a = new_vehicle("Vehicle_ModifiedPickupUtilityTruck_C_2147460001", { X = 60000, Y = 0, Z = 80 })
    local b = new_vehicle("Vehicle_ModifiedPickupUtilityTruck_C_2147460002", { X = 61000, Y = 0, Z = 80 })
    a._p.Role, b._p.Role = 1, 1
    T = T + 6
    deliver("VSTATE", packed(rec(60000, a, 1, 111.0), rec(61000, b, 2, 222.0)), cl_pc)
    check(a._p.VehicleColor == 1 and b._p.VehicleColor == 2, "D1: two identical trucks, each its own record")
    -- b's record is nearer to a's copy than to b's (b drives towards a, the copy lags)
    T = T + 6
    deliver("VSTATE", packed(rec(60400, b, 1, 333.0), rec(60000, a, 2, 444.0)), cl_pc)
    check(a._p.VehicleColor == 2 and a._p.FuelComponent._p.CurrentFuel == 444
        and b._p.VehicleColor == 1 and b._p.FuelComponent._p.CurrentFuel == 333,
        "D1: a record nearer to the other truck still lands on its own (one by one both went to the same car)")
    -- a car this client does not have: its record must not overwrite a neighbour that has its own
    b._valid = false
    T = T + 6
    deliver("VSTATE", packed(rec(60000, a, 1, 555.0), rec(60600, a, 2, 999.0)), cl_pc)
    check(a._p.VehicleColor == 1 and a._p.FuelComponent._p.CurrentFuel == 555,
        "D1: the record of a missing car is not put on the neighbour")
    a._valid = false
    T = T + 6
end

print("A3c. this player's own tow / detach on foot goes to the host")
me._p.__loc = { X = 1100, Y = 50, Z = 100 }
sent = {}
truck._p["TowingVehicle?"] = false
truck:AddTowingComp()
local tw = last_sent("VTOW", "host")
check(tw ~= nil and tw.args[5] == "1", "A3c: the hitch is sent, no seat asked")
sent = {}
T = T + 1
truck._p["TowingVehicle?"] = false   -- the game's detach: AddTowingComp -> RemoveTowingComp
fire_post("RemoveTowingComp", param(truck))
fire_post("AddTowingComp", param(truck))
local n_tow = 0
for _, m in ipairs(sent) do if m.kind == "VTOW" then n_tow = n_tow + 1; tw = m end end
check(n_tow == 1 and tw.args[5] == "0", "A3c: the detach is sent once")
me._p.__loc = { X = 9000, Y = 0, Z = 100 }
sent = {}
T = T + 1
truck:AddTowingComp()
check(last_sent("VTOW", "host") == nil, "A3c: a vehicle this player is not at: nothing sent")
me._p.__loc = { X = 1100, Y = 50, Z = 100 }

print("C3. a client never loads an asset synchronously on a message path")
rawset(by_path, SIT_PATH, nil)   -- the sit montage is not in memory here
-- integration 2026-11-13: one deliberate preload of the sit montage per
-- world, 12 s after the own character exists (off the message path)
loads = 0
T = T + 13
V.tick()
T = T + 13
V.tick()
check(loads <= 1, "C3: the sit montage preloaded at most once per world (" .. loads .. ")")
loads = 0
host_ch._parent = truck
host_ch._montage = nil
T = T + 1
V.tick()
check(loads == 0 and said("Chr_SitInCar_Montage not loaded here") ~= nil, "C3: the sit montage: no LoadAsset on a client")
deliver("VBUYR", { "1", "ok", "Vehicle_X", "5000", "100" }, cl_pc)
check(loads == 0, "C3: the money asset (VBUYR): from memory only")
rawset(by_path, SIT_PATH, montage)
host_ch._parent = nil

print(string.format("%d passed, %d failed", passes, fails))
os.exit(fails == 0 and 0 or 1)
