-- SDCoop: a client swims.
--
-- The game's water check, SwimmingComponent.WaterDetection (a 10 ms timer), is
-- started by BaseComponent.Svr_Initialise (a server RPC) -> LoadComponent, so
-- it runs only on the host's copy of a client's character: it sets
-- IsSwimming? and calls OnRep_IsSwimming? there (the world's physics volume
-- becomes water, the movement mode MOVE_Swimming). On the client nothing did
-- that: the component's Player is None there (BaseComponent sets it only where
-- Svr_Initialise ran), so a replicated OnRep does nothing, and the host's mode
-- (SETMOVE 4) lasted one frame because the client's volume is not water - the
-- client walked on the bottom.
--
-- Here a client runs the same check for its own character, the way
-- WaterTrace / WaterDetection do it:
--   * a line trace on trace channel 9 (water) from 164 above the capsule's
--     bottom down to it; depth = 1 - distance / 164; swimming from 0.65, not on
--     a ladder;
--   * swimming: IsSwimming? and the game's OnRep_IsSwimming?, then the character
--     is brought down to 30 below the surface at 250 / s (never lifted).
-- The game's timer itself is not started: it calls OnRep_IsSwimming? on every
-- tick, and on a client that sends SERVER_ChangeActiveSlot (a reliable server
-- RPC) each time. So OnRep runs only when the state changes, and in between
-- only the volume flag, the movement mode and the height are kept. Oxygen and
-- drowning stay the host's (its own check of this character). On the host this
-- module only keeps the host's own character out of a client's water (below).

local log = require("sdc_log")
local ue  = require("sdc_ue")
local cfg = require("sdc_config")

local M = {}

local TRACE_WATER = 9        -- ETraceTypeQuery of the game's WaterTrace
local TRACE_HEIGHT = 164     -- WaterTrace: from capsule bottom + 164 down to it
local SWIM_DEPTH = 0.65      -- WaterDetection @64
local FLOAT_BELOW = 30       -- WaterDetection @762
local FLOAT_SPEED = 250      -- WaterDetection @808
local DT_MAX = 0.1
local MOVE_WALKING, MOVE_NAVWALKING, MOVE_FALLING, MOVE_SWIMMING = 1, 2, 3, 4
local NO_COLOR = { R = 0, G = 0, B = 0, A = 0 }
local LOG_FIRST, LOG_EVERY = 20, 50

local S
local st = {}
local stats = { enters = 0, leaves = 0, floated = 0, kept = 0, grounded = 0, errors = 0 }
M.stats = stats

local function fresh() return { key = nil, swimming = false, wet = false, wanted = false, last = nil } end
st = fresh()

function M.install(state) S = state end
function M.is_swimming() return st.swimming end
function M.frame_wanted() return st.wanted end

local function enabled()
    return S ~= nil and S.role == "client" and cfg.get("client_swimming") ~= false
end

local function note(n, fmt, ...)
    if n <= LOG_FIRST or n % LOG_EVERY == 0 then log.info(fmt, ...) end
end

-- depth (0..1, 1 = under water) and the water's height, or nil when the trace
-- could not be made
function M.depth(pawn)
    local ksl = ue.ksl()
    local loc = ue.location(pawn)
    local capsule = ue.prop(pawn, "CapsuleComponent")
    if not ksl or not loc or not ue.valid(capsule) then return nil end
    local half = tonumber(ue.prop(capsule, "CapsuleHalfHeight"))
    if not half then return nil end
    local bottom = loc.Z - half
    local hit = {}
    local ok, got = pcall(function()
        return ksl:LineTraceSingle(pawn, { X = loc.X, Y = loc.Y, Z = bottom + TRACE_HEIGHT },
            { X = loc.X, Y = loc.Y, Z = bottom }, TRACE_WATER, false, {}, 0, hit, true, NO_COLOR, NO_COLOR, 0.0)
    end)
    if not ok then
        stats.errors = stats.errors + 1
        log.err_throttled("swim-trace", "swim: water trace: %s", tostring(got))
        return nil
    end
    if got ~= true then return 0, nil, loc end
    local dist = tonumber(ue.try(function() return hit.Distance end))
    if not dist then return nil end
    local at = ue.vec(hit.ImpactPoint) or ue.vec(hit.Location)
    return 1 - dist / TRACE_HEIGHT, at and at.Z or nil, loc
end

-- the character may be moved by the water: alive, on foot
local function on_foot(pawn)
    return ue.prop(pawn, "PlayerDead?") ~= true and ue.prop(pawn, "InVehicle?") ~= true
        and ue.prop(pawn, "NoClipEnabled") ~= true
end

local function movement(pawn)
    local cmc = ue.prop(pawn, "CharacterMovement")
    return ue.valid(cmc) and cmc or nil
end

-- the physics volume of the own character as water or not (the game's own flag:
-- OnRep_IsSwimming? @65 / @940)
local function set_wet(pawn, wet)
    local cmc = movement(pawn)
    local vol = cmc and ue.try(function() return cmc:GetPhysicsVolume() end)
    if not ue.valid(vol) then return false end
    if (ue.prop(vol, "bWaterVolume") == true) ~= wet then ue.set_prop(vol, "bWaterVolume", wet) end
    st.wet = wet
    return true
end

local function run_onrep(comp)
    local ok, err = pcall(function() comp["OnRep_IsSwimming?"](comp) end)
    if not ok then
        stats.errors = stats.errors + 1
        log.err_throttled("swim-onrep", "swim: OnRep_IsSwimming?: %s", tostring(err))
    end
end

local function switch(pawn, comp, on, why)
    -- BaseComponent.Player: OnRep_IsSwimming? works through it
    if not ue.valid(ue.prop(comp, "Player")) then ue.set_prop(comp, "Player", pawn) end
    ue.set_prop(comp, "IsSwimming?", on)
    ue.set_prop(comp, "InWater?", on)
    st.swimming = on
    if on then st.wet = true end
    run_onrep(comp)
    if on then
        stats.enters = stats.enters + 1
        note(stats.enters, "swim: into the water (%s, %d so far)", why, stats.enters)
    else
        set_wet(pawn, false)
        stats.leaves = stats.leaves + 1
        note(stats.leaves, "swim: out of the water (%s, %d so far)", why, stats.leaves)
    end
end

-- Between two changes: what the game's own check keeps by calling OnRep on
-- every tick (a late value from the host, or its relayed walking mode, may
-- have taken it away).
local function keep(pawn, comp)
    if ue.prop(comp, "IsSwimming?") ~= true then ue.set_prop(comp, "IsSwimming?", true) end
    set_wet(pawn, true)
    local cmc = movement(pawn)
    local mode = cmc and tonumber(ue.prop(cmc, "MovementMode"))
    -- never out of a disabled mode (a knockdown, a hard landing) or flying
    if mode == MOVE_WALKING or mode == MOVE_NAVWALKING or mode == MOVE_FALLING then
        pcall(function() cmc:SetMovementMode(MOVE_SWIMMING, 0) end)
        stats.kept = stats.kept + 1
    end
end

local function float(pawn, loc, surface, dt)
    if not surface or dt <= 0 then return end
    local target = surface - FLOAT_BELOW
    if loc.Z <= target then return end
    local z = math.max(target, loc.Z - FLOAT_SPEED * dt)
    if pcall(function() pawn:K2_SetActorLocation({ X = loc.X, Y = loc.Y, Z = z }, false, {}, false) end) then
        stats.floated = stats.floated + 1
    end
end

-- Leaves the water without the game's OnRep (dead, seated, switched off, a
-- new character): only what would keep affecting others is undone.
local function drop(pawn, why)
    if not st.swimming and not st.wet then return end
    if ue.valid(pawn) then
        local comp = ue.prop(pawn, "SwimmingComponent")
        if ue.valid(comp) and st.swimming then
            ue.set_prop(comp, "IsSwimming?", false)
            ue.set_prop(comp, "InWater?", false)
        end
        set_wet(pawn, false)
    end
    st.swimming, st.wet = false, false
    log.info("swim: water state dropped (%s)", why)
end

-- One pass of the check; sets whether the frame loop has to run it too (near
-- or in water).
local function step(now)
    local pawn = ue.local_pawn()
    if not pawn or not ue.class_name(pawn):find("PlayerCharacter", 1, true) then
        st.wanted = false
        return
    end
    local key = ue.name(pawn)
    if st.key ~= key then
        -- the water flag belongs to the world, not to the character
        if st.wet then set_wet(pawn, false) end
        st = fresh()
        st.key = key
    end
    local comp = ue.prop(pawn, "SwimmingComponent")
    if not ue.valid(comp) then st.wanted = false return end
    if not enabled() then
        drop(pawn, "switched off")
        st.wanted = false
        return
    end
    if not on_foot(pawn) then
        drop(pawn, "dead, seated or flying")
        st.wanted = false
        return
    end
    local depth, surface, loc = M.depth(pawn)
    if not depth then st.wanted = false return end
    local dt = math.min(math.max(now - (st.last or now), 0), DT_MAX)
    st.last = now
    local deep = depth >= SWIM_DEPTH and ue.prop(pawn, "ClimbingLadder?") ~= true
    if deep then
        if not st.swimming then
            switch(pawn, comp, true, string.format("depth %.2f", depth))
        else
            keep(pawn, comp)
        end
        float(pawn, loc, surface, dt)
    elseif st.swimming or ue.prop(comp, "IsSwimming?") == true then
        -- also a late "swimming" from the host after this character left
        switch(pawn, comp, false, string.format("depth %.2f", depth))
    end
    st.wanted = st.swimming or depth > 0
end

-- Host. The water flag belongs to the world: while the host's own check of a
-- client in water keeps it set, the engine puts a character that lands on dry
-- ground into MOVE_Swimming. For the host's own character, which its own check
-- says is not swimming, that is undone. Returns whether the flag is set (the
-- frame loop then watches).
local function host_watch()
    if cfg.get("client_swimming") == false then return false end
    local pawn = ue.local_pawn()
    local cmc = pawn and movement(pawn)
    local vol = cmc and ue.try(function() return cmc:GetPhysicsVolume() end)
    if not ue.valid(vol) or ue.prop(vol, "bWaterVolume") ~= true then return false end
    if tonumber(ue.prop(cmc, "MovementMode")) == MOVE_SWIMMING then
        local comp = ue.prop(pawn, "SwimmingComponent")
        if ue.valid(comp) and ue.prop(comp, "IsSwimming?") ~= true and ue.prop(pawn, "PlayerDead?") ~= true then
            pcall(function() cmc:SetMovementMode(MOVE_WALKING, 0) end)
            stats.grounded = stats.grounded + 1
            note(stats.grounded, "swim: host: own character was swimming on dry ground (another player's water); walking again (%d so far)",
                stats.grounded)
        end
    end
    return true
end

-- 100 ms: finds water (client) / looks at the world's water flag (host).
function M.tick()
    local role = S and S.role
    -- left the session while in water
    if role ~= "client" and (st.swimming or st.wet) then drop(ue.local_pawn(), "not a client any more") end
    if role == "host" then
        if not st.wanted then st.wanted = host_watch() end
    elseif role ~= "client" then
        st.wanted = false
    elseif not st.wanted then
        step(os.clock())
    end
end

-- Every frame while near or in water.
function M.frame_tick()
    if S and S.role == "host" then
        st.wanted = host_watch()
    else
        step(os.clock())
    end
end

function M.reset()
    if st.swimming or st.wet then drop(ue.local_pawn(), "new world") end
    st = fresh()
end

function M.status_line()
    return string.format("swim: on=%s swimming=%s | client: enters=%d leaves=%d kept=%d floated=%d | host: grounded=%d | errors=%d",
        tostring(cfg.get("client_swimming") ~= false), tostring(st.swimming), stats.enters, stats.leaves, stats.kept,
        stats.floated, stats.grounded, stats.errors)
end

return M
