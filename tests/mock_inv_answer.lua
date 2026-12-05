-- sdc_stations: the client logs when the host's inventory answer (CLIENT_ContainerDataResponse of its own
-- character) arrives, with its size, and warns once when a finished restore (PSDONE) got none after the verdict.
-- usage: lua mock_inv_answer.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path

local fails, checks = 0, 0
local function check(cond, what)
  checks = checks + 1
  if cond then print("  ok   " .. what) else print("  FAIL " .. what); fails = fails + 1 end
end

local T = 500
os.clock = function() return T end

local lines = {}
local function rec(level) return function(fmt, ...) lines[#lines + 1] = level .. " " .. string.format(fmt, ...) end end
package.loaded["sdc_log"] = setmetatable({ debug_enabled = false, TEXT = {}, info = rec("I"), warn = rec("W") },
  { __index = function() return function() end end })
local function count(pat) local n = 0; for _, l in ipairs(lines) do if l:find(pat) then n = n + 1 end end; return n end

FName = function(s) return { _s = s } end
local hooks = {}
function RegisterHook(path, fn) hooks[path] = fn; return 1, 2 end
function NotifyOnNewObject() end

local ue = { ROLE_SIMULATED = 1, ROLE_AUTONOMOUS = 2, ROLE_AUTHORITY = 3 }
function ue.try(fn, ...) local ok, v = pcall(fn, ...); if ok then return v end end
function ue.valid(o) return type(o) == "table" and o.__valid ~= false end
function ue.short(o) return ue.valid(o) and (o.__name or "obj") or "<none>" end
function ue.path(o) return "/Game/" .. ue.short(o) end
function ue.class_name(o) return ue.valid(o) and (o.__cls or "") or "" end
function ue.prop() return nil end
function ue.find_all() return {} end
ue.find_all_recent = ue.find_all
function ue.watch_new() return true end
function ue.find_object() return nil end
function ue.pawn_of(p) return p and p.Pawn end
function ue.role() return 2 end
function ue.is_runtime_spawned() return false end
function ue.delay() return true end
package.loaded["sdc_ue"] = ue
package.loaded["sdc_config"] = { get = function() return nil end }
package.loaded["sdc_ctx"] = { addr = function(o) return type(o) == "table" and o.__addr or nil end }
package.loaded["sdc_net"] = { on = function() end, send_to = function() return true end, broadcast = function() end,
  send_to_host = function() return true end }
package.loaded["sdc_notes"] = { show_to = function() end }

local S = { role = "client", remote_pcs = {} }
local containers = require("sdc_containers")
local stations = require("sdc_stations")
containers.init(S)
stations.init(S)
stations.register_handlers()
stations.client_tick()

local ANSWER = "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C:CLIENT_ContainerDataResponse"
check(hooks[ANSWER] ~= nil, "the answer hook is installed")

local function arr(n)
  return { ForEach = function(_, cb) for i = 1, n do cb(i, { get = function() return i end }) end end }
end
local function param(v) return { get = function() return v end } end
local pawn = { __cls = "BP_PlayerCharacter_C", __name = "BP_PlayerCharacter_C_1", __addr = 8 }
local comp = { __cls = "BP_JigComponent_C", __name = "BP_JigMultiplayer", __addr = 16, GetOwner = function() return pawn end }

print("-- 1: the answer for the own character is logged with its size")
hooks[ANSWER]({ get = function() return comp end }, param(arr(3)), param(arr(5)), param(comp))
check(count("^I stations: inventory from the host: 3 container%(s%), 5 item%(s%)") == 1, "one line with both counts")
check(stations.inv_answer_at == T, "the arrival time is kept")

print("-- 2: an answer after the verdict: no warning")
T = T + 1
stations.expect_inventory_answer(T - 1)
T = T + 9
stations.client_tick()
check(count("^W ") == 0, "nothing warned")

print("-- 3: no answer after the verdict: one warning")
T = T + 1
stations.expect_inventory_answer(T)
T = T + 9
stations.client_tick()
check(count("^W stations: no inventory from the host") == 1, "warned after 8 s")
T = T + 9
stations.client_tick()
check(count("^W stations: no inventory from the host") == 1, "and only once")

print(string.format("%d checks, %d failed", checks, fails))
os.exit(fails == 0 and 0 or 1)
