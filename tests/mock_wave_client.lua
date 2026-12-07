-- Mock test (0.7.3 wave, group "session"): client pieces.
-- sdc_sync's weather on a client:
--   4. the host's weather state goes into the UDW channels and their "Manual
--      Override" switches
-- sdc_ai_kills (2, the host's difficulty): a client's kill XP uses the
--      Difficulty.XPMultiplier CVar (the host's for the session): when the
--      own LevellingComponent's Difficulty_MultiplierValue differs, the
--      game's own Event_Multiplier gets the CVar's value before AddXP
-- Every other module is an automatic stub; sdc_log / sdc_config are real.
-- usage: lua mock_wave_client.lua <scripts dir>
local dir = arg[1] or "."
package.path = dir .. "/?.lua;" .. package.path

local fails, checks = 0, 0
local function check(cond, what)
    checks = checks + 1
    if cond then io.write("  ok   ", what, "\n") else io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end
local LOGS = {}
local real_print = print
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    LOGS[#LOGS + 1] = table.concat(parts, "\t")
end
local function count(pat, from)
    local n = 0
    for i = (from or 0) + 1, #LOGS do if LOGS[i]:find(pat, 1, true) then n = n + 1 end end
    return n
end

local function stub()
    return setmetatable({}, { __index = function(t, k)
        local f = function() return nil end
        rawset(t, k, f)
        return f
    end })
end
local REAL = { sdc_util = true, sdc_sync = true, sdc_log = true, sdc_config = true, sdc_ai_kills = true }
table.insert(package.searchers, 2, function(name)
    if REAL[name] or not name:match("^sdc_") then return nil end
    return function() return stub() end
end)
FName = function(s) return s end

local T = 100.0
os.clock = function() return T end

-- the weather actor
local CH = { "Cloud Coverage", "Rain", "Snow", "Thunder/Lightning", "Wind Intensity", "Fog", "Dust", "Material Wetness",
             "Material Snow Coverage", "Material Dust Coverage" }
local W = { _valid = true, _name = "Ultra_Dynamic_Weather_0", calls = {} }
for _, c in ipairs(CH) do W[c] = 0; W[c .. " - Manual Override"] = false end

local ue = stub()
ue.valid = function(o) return type(o) == "table" and o._valid == true end
ue.prop = function(o, k) if not ue.valid(o) then return nil end return rawget(o, k) end
ue.set_prop = function(o, k, v) if not ue.valid(o) then return false end rawset(o, k, v) return true end
ue.call = function(o, fn) if not ue.valid(o) then return false end o.calls[#o.calls + 1] = fn return true end
ue.short = function(o) return ue.valid(o) and o._name or "<none>" end
ue.name = ue.short
ue.find_first = function(cls) if cls == "Ultra_Dynamic_Weather_C" then return W end return nil end
ue.find_all_recent = function(cls) if cls == "Ultra_Dynamic_Weather_C" then return { W } end return {} end
ue.role = function() return 3 end
ue.path = function() return "" end
ue.ROLE_SIMULATED = 1
package.loaded["sdc_ue"] = ue

local cfg = require("sdc_config")
local sync = require("sdc_sync")
cfg.set("sync_env", true)
local HOST = "cc=0.800;r=0.500;s=0.000;t=0.000;w=0.300;f=1.000;d=0.000;mw=0.200;ms=0.000;md=0.000"

print("weather")
sync.apply_env(nil, "", HOST)
check(W["Cloud Coverage"] == 0.8 and W["Rain"] == 0.5 and W["Cloud Coverage - Manual Override"] == true
    and W["Rain - Manual Override"] == true, "the host's state in the channels, overrides on")
-- the next states move there over the 5 s between them, no jumps
do
    local function near(a, b) return math.abs(a - b) < 0.001 end
    sync.apply_env(nil, "", "cc=0.300;r=0.500")
    check(W["Cloud Coverage"] == 0.8, "ramp: a channel under the override does not jump")
    T = T + 1
    sync.weather_ramp_tick()
    check(near(W["Cloud Coverage"], 0.7) and W["Rain"] == 0.5, "ramp: a fifth of the way after 1 s, an unchanged channel left")
    T = T + 1.5
    sync.weather_ramp_tick()
    check(near(W["Cloud Coverage"], 0.55), "ramp: half way after 2.5 s")
    sync.apply_env(nil, "", "cc=0.050;r=0.500")
    T = T + 2.5
    sync.weather_ramp_tick()
    check(near(W["Cloud Coverage"], 0.3), "ramp: a newer state starts from where the channel is")
    T = T + 10
    sync.weather_ramp_tick()
    check(near(W["Cloud Coverage"], 0.05), "ramp: arrives exactly and stops")
    W["Cloud Coverage"] = 0.99
    T = T + 1
    sync.weather_ramp_tick()
    check(W["Cloud Coverage"] == 0.99, "ramp: nothing more written once there")
    sync.apply_env(nil, "", "cc=0.800")
    sync.reset_client_state()
    T = T + 3
    sync.weather_ramp_tick()
    check(W["Cloud Coverage"] == 0.99, "ramp: a new connection drops it")
    W["Cloud Coverage"] = 0.8
end
cfg.set("sync_env", false)
W["Cloud Coverage - Manual Override"] = false   -- (applied, it would call the channel's OnRep)
local before = #W.calls
sync.apply_env(nil, "", HOST)
check(#W.calls == before, "sync_env off: nothing at all")

-- ===================================================================== kill XP
print("kill XP multiplier")
local CU = { _valid = true, _name = "Default__ConsoleUtils", calls = {}, xp = 2.5 }
CU.GetFloatCVar = function(self, n) if n == "Difficulty.XPMultiplier" then return self.xp end end
local order = {}
local comp = { _valid = true, _name = "LevellingComponent", calls = {}, Difficulty_MultiplierValue = 1.0, CurrentLevel = 1,
               MultiplyValue = 1 }
comp.Event_Multiplier = function(self, v) order[#order + 1] = "mult"; self.Difficulty_MultiplierValue = v end
comp.AddXP = function(self, xp) order[#order + 1] = "addxp" end
local pc = { _valid = true, _name = "PC", calls = {}, ZombieKills = 0, LevellingComponent = comp }
ue.local_pc = function() return pc end
ue.find_object = function(path) if path:find("ConsoleUtils", 1, true) then return CU end return nil end
local kills = require("sdc_ai_kills")
local firsts = {}
kills.init({ S = { role = "client" }, ZM = "/Game/Z.Z_C:", hook = function() end,
             first = function(k, n) firsts[k] = (firsts[k] or 0) + 1; return firsts[k] <= (n or 1) end,
             cvar_bool = function() return false end })
local mark2 = #LOGS
kills.on_message("AIKILL", { "z", "", "0" })
check(pc.ZombieKills == 1 and table.concat(order, ",") == "mult,addxp" and comp.Difficulty_MultiplierValue == 2.5,
    "a kill: Event_Multiplier(2.5) before AddXP: " .. table.concat(order, ","))
check(count("XP multiplier of the own controller 1.0, Difficulty.XPMultiplier is 2.5", mark2) == 1, "  logged")
order = {}
kills.on_message("AIKILL", { "z", "", "0" })
check(table.concat(order, ",") == "addxp", "the same value already: only AddXP")
CU.xp = nil
comp.Difficulty_MultiplierValue = 1.0
order = {}
kills.on_message("AIKILL", { "z", "", "0" })
check(table.concat(order, ",") == "addxp", "the CVar unreadable: left as it is")

print = real_print
print(string.format("wave client: %d checks, %s", checks, fails == 0 and "ALL OK" or (fails .. " FAILED")))
os.exit(fails == 0 and 0 or 1)
