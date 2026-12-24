-- SDCoop: loot containers far from every player whose outline check never stops.
--
-- How the game does it (work\re\pseudo: BP_LootContainer, BP_MASTER_
-- PicklockContainer, BP_MASTER_ToolRequiredContainer): BeginPlay starts the
-- looping 0.5 s timer DistanceOutline (GetPlayerCharacter once or twice per
-- call); the AIOptimizer's OnOptimizationUpdate(beyond the last layer, or
-- layer 1) hides the container and clears that timer, layer 0 shows it and
-- starts the timer again. That event comes only when the layer changes. After
-- a save is loaded with the world already up, the event of nearly every
-- container comes before its BeginPlay has started the timer: hidden, no
-- collision, layer -1, and the timer runs for good (24.12.2026, in the game:
-- 2874 of 2929 loot containers and all 114 locked ones; 11 000-12 000
-- GetPlayerCharacter calls a second, 120-380 ms of every second in sdc_ctx's
-- hook, the host at 26 fps).
--
-- What this module does: while sdc_ctx counts more than CALLS_S player-0
-- calls a second for BUSY_S, it looks at the containers once, in slices, and
-- sends every one that is in a "far" layer with the timer still running the
-- game's own event with that layer. (Not K2_ClearTimer: OutlineTimer would stay
-- valid, and layer 0 starts the timer only when it is not.)

local ue = require("sdc_ue")
local log = require("sdc_log")
local ctx = require("sdc_ctx")

local M = { stats = { passes = 0, stopped = 0, looked = 0 } }

local CALLS_S = 2500       -- (a quiet world: 50-400 a second)
local BUSY_S = 3
local AGAIN_S = 20         -- the next pass at the earliest
local NOTHING_S = 300      -- after a pass that found nothing to stop
local SLICE_S = 0.003
local TIMER = "DistanceOutline"
local EV = "BndEvt__%s_AIOSubject_K2Node_ComponentBoundEvent_0_OnOptimizationUpdate__DelegateSignature"
local CLASSES = {
    { "BP_LootContainer_C", EV:format("BP_MPLootContainer") },
    { "BP_MASTER_PicklockContainer_C", EV:format("BP_CookingStation") },
    { "BP_MASTER_ToolRequiredContainer_C", EV:format("BP_CookingStation") },
}

local S = nil
local clock = os.clock
local st = { calls = nil, at = nil, busy = 0, next_at = -1000, run = nil }

local function layer_of(sub) return sub:GetCurrentOptimizationLayer() end
local function timer_on(ksl, o) return ksl:K2_IsTimerActive(o, TIMER) end

-- true: this one's timer was stopped
local function settle(ksl, o, fn)
    if not ue.valid(o) then return false end
    local sub = ue.prop(o, "AIOSubject")
    if not ue.valid(sub) then return false end
    local ok, layer = pcall(layer_of, sub)
    -- (0 = near; the event does nothing for a layer past 1)
    if not ok or (layer ~= -1 and layer ~= 1) then return false end
    local okt, active = pcall(timer_on, ksl, o)
    if not okt or active ~= true then return false end
    return pcall(function() o[fn](o, layer == -1, layer, false) end)
end

local function finish(R)
    st.run = nil
    M.stats.passes = M.stats.passes + 1
    st.next_at = clock() + (R.stopped > 0 and AGAIN_S or NOTHING_S)
    log.info("boxsleep: %.0f player checks a second: %d of %d container(s) far from everyone still checked for a player: stopped the game's own way (%.0f ms in slices)",
        R.rate, R.stopped, #R.list, R.ms)
end

local function step(R)
    if st.run ~= R then return end   -- the world changed
    local t0 = clock()
    local ksl = ue.ksl()
    if not ksl then st.run = nil return end
    while R.i <= #R.list do
        local e = R.list[R.i]
        R.i = R.i + 1
        M.stats.looked = M.stats.looked + 1
        if settle(ksl, e[1], e[2]) then
            R.stopped = R.stopped + 1
            M.stats.stopped = M.stats.stopped + 1
        end
        if R.i <= #R.list and clock() - t0 >= SLICE_S then
            R.ms, R.at = R.ms + (clock() - t0) * 1000, clock()
            ue.delay("boxsleep", 1, function() step(R) end)
            return
        end
    end
    R.ms = R.ms + (clock() - t0) * 1000
    finish(R)
end

local function start(rate)
    local list = {}
    for _, c in ipairs(CLASSES) do
        for _, o in ipairs(ue.find_all(c[1])) do list[#list + 1] = { o, c[2] } end
    end
    local R = { list = list, i = 1, stopped = 0, rate = rate, ms = 0, at = clock() }
    st.run = R
    step(R)
end

local function tick()
    if not S or (S.role ~= "host" and S.role ~= "client") then
        st.calls, st.busy = nil, 0
        return
    end
    local now, n = clock(), ctx.calls()
    local last, at = st.calls, st.at
    st.calls, st.at = n, now
    -- (the counter starts over with each [PERF] window)
    if not last or n < last or now - at <= 0 then return end
    local rate = (n - last) / (now - at)
    if rate < CALLS_S then st.busy = 0 return end
    st.busy = st.busy + (now - at)
    -- a pass whose next slice never came is dropped
    if st.run and now - st.run.at > 10 then st.run = nil end
    if st.busy < BUSY_S or st.run or now < st.next_at then return end
    st.busy = 0
    start(rate)
end

-- main.lua, every second (any role)
function M.tick()
    local ok, err = pcall(tick)
    if not ok then log.err_throttled("boxsleep.tick", "boxsleep: tick: %s", tostring(err)) end
end

function M.reset()
    st.calls, st.busy, st.next_at, st.run = nil, 0, -1000, nil
end

function M.install(state) S = state end

return M
