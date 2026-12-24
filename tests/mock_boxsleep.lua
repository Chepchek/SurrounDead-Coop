-- Mock harness: sdc_boxsleep - containers far from everyone whose outline timer never stops.
-- usage: lua mock_boxsleep.lua <scripts dir>
package.path = arg[1] .. "/?.lua;" .. package.path
local T, checks, fails = 100.0, 0, 0
os.clock = function() return T end
local function check(c, what) checks = checks + 1; if c then print("  ok   " .. what) else print("  FAIL " .. what); fails = fails + 1 end end

local boxes, delayed, calls, finds = {}, {}, 0, 0
local FN = "BndEvt__%s_AIOSubject_K2Node_ComponentBoundEvent_0_OnOptimizationUpdate__DelegateSignature"
local function box(cls, layer, timer)
    local b = { cls = cls, timer = timer, events = {}, valid = true }
    b.AIOSubject = { GetCurrentOptimizationLayer = function() return layer end }
    b[FN:format(cls == "BP_LootContainer_C" and "BP_MPLootContainer" or "BP_CookingStation")] = function(self, beyond, l, seen)
        self.events[#self.events + 1] = { beyond, l, seen }
        if beyond or l == 1 then self.timer = false end
        T = T + 0.001
    end
    boxes[#boxes + 1] = b
    return b
end
package.loaded["sdc_log"] = { info = function() end, err_throttled = function(_, f, ...) error(string.format(f, ...)) end }
package.loaded["sdc_ctx"] = { calls = function() return calls end }
package.loaded["sdc_ue"] = {
    valid = function(o) return o ~= nil and o.valid ~= false end,
    prop = function(o, k) return o[k] end,
    ksl = function() return { K2_IsTimerActive = function(_, o, n) return n == "DistanceOutline" and o.timer end } end,
    find_all = function(c) finds = finds + 1; local l = {} for _, b in ipairs(boxes) do if b.cls == c then l[#l + 1] = b end end return l end,
    delay = function(_, _, f) delayed[#delayed + 1] = f end,
}
local m = require("sdc_boxsleep")
local S = { role = "host" }
m.install(S)
local function sec(n, rate) for _ = 1, n do T = T + 1; calls = calls + rate; m.tick() end end
local function drain() local n = 0 while #delayed > 0 do n = n + 1; table.remove(delayed, 1)() end return n end

local far = {}
for i = 1, 40 do far[i] = box("BP_LootContainer_C", -1, true) end
local pick, tool = box("BP_MASTER_PicklockContainer_C", -1, true), box("BP_MASTER_ToolRequiredContainer_C", 1, true)
local near, off = box("BP_LootContainer_C", 0, true), box("BP_LootContainer_C", -1, false)
local gone = box("BP_LootContainer_C", -1, true); gone.valid = false

sec(60, 400)
check(finds == 0, "a quiet world: nothing listed")
sec(2, 12000); sec(5, 300)
check(finds == 0, "a short burst: nothing")
sec(5, 12000)
check(#delayed > 0, "a storm: the pass runs in slices")
check(drain() > 3, "several slices")
local on = 0
for _, b in ipairs(far) do if b.timer then on = on + 1 end end
check(on == 0 and far[1].events[1][1] == true and far[1].events[1][2] == -1, "far containers: the game's event 'beyond the last layer', timer off")
check(not pick.timer and not tool.timer and tool.events[1][1] == false and tool.events[1][2] == 1, "locked ones too, each with its own layer")
check(near.timer and #near.events == 0, "the near one keeps its check")
check(#off.events == 0 and #gone.events == 0, "stopped already / gone: not touched")
check(m.stats.stopped == 42, "42 stopped (" .. m.stats.stopped .. ")")
local f0 = finds
sec(10, 12000); drain()
check(finds == f0, "no second pass at once")
sec(15, 12000); drain()
check(finds > f0, "still a storm: once more")
f0 = finds
sec(200, 12000); drain()
check(finds == f0, "nothing found to stop: a long wait")
m.reset(); for i = 1, 40 do far[i].timer = true end
sec(5, 12000); m.reset(); drain()
check(far[40].timer == true, "the world changed in the middle: the pass ends")
calls = 0; S.role = "solo"; sec(30, 12000)
check(#delayed == 0, "no co-op role: nothing")
S.role = "client"; sec(6, 12000); drain()
check(far[40].timer == false, "a client too")
print(string.format("mock_boxsleep: %d checks, %s", checks, fails == 0 and "ALL OK" or (fails .. " FAILED")))
os.exit(fails == 0 and 0 or 1)
