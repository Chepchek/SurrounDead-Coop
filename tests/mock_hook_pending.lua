-- Mock harness: sdc_ue.hook_pending (a Blueprint hook that will be tried again):
-- one quiet line at first, one warning only when it keeps failing, no traceback.
-- usage: lua mock_hook_pending.lua <scripts dir>
local dir = arg[1]
package.path = dir .. "/?.lua;" .. package.path

local fails, checks = 0, 0
local function check(cond, what)
  checks = checks + 1
  if cond then print("  ok   " .. what) else print("  FAIL " .. what); fails = fails + 1 end
end

local lines = {}
package.loaded["sdc_log"] = setmetatable({ debug_enabled = true }, { __index = function(_, level)
  return function(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    lines[#lines + 1] = { level = level, text = ok and s or tostring(fmt) }
  end
end })
local T = 100
os.clock = function() return T end
local ue = require("sdc_ue")
local probes = 0
ue.probe_hook = function() probes = probes + 1 end

local function count(level)
  local n = 0
  for _, l in ipairs(lines) do if l.level == level then n = n + 1 end end
  return n
end
local ERR = "x.lua:259: Was unable to register a hook\r\nUFunction::Func: 0x0\r\nstack traceback:\r\n\t[C]: in ?"
local P = "/Game/BP_EnterArea.BP_EnterArea_C:Event_EnteredArea"

lines = {}
ue.hook_pending("zones", P, ERR)
check(count("debug") == 1 and count("warn") == 0 and probes == 0, "first failure: one quiet line, no warning, no probe")
check(not lines[1].text:find("traceback", 1, true) and not lines[1].text:find("\n", 1, true), "no traceback in it")
for _ = 1, 5 do T = T + 2; ue.hook_pending("zones", P, ERR) end
check(#lines == 1, "five more failures in 10 s: nothing new")
for _ = 1, 10 do T = T + 2; ue.hook_pending("zones", P, ERR) end
check(count("warn") == 1 and probes == 1, "still failing after 30 s: one warning with the class probe")
local w
for _, l in ipairs(lines) do if l.level == "warn" then w = l.text end end
check(w:find(P, 1, true) and w:find("Was unable to register", 1, true) and not w:find("\n", 1, true)
  and not w:find("\r", 1, true), "the warning: the function and the first line of the error")
for _ = 1, 40 do T = T + 2; ue.hook_pending("zones", P, ERR) end
check(count("warn") == 1, "no second warning while it goes on")
T = T + 500; lines = {}
ue.hook_pending("zones", P, ERR)
check(count("debug") == 1 and count("warn") == 0, "after a long pause (another world): quiet again")
ue.hook_pending("notes", P .. "2", nil)
check(count("warn") == 0, "another function counts on its own; no error text is fine")

print(string.format("\n%d checks, %d failed", checks, fails))
if fails == 0 then print("ALL OK") end
