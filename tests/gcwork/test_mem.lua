local dir = arg[1]
package.path = dir .. "/?.lua;" .. package.path
local out = {}
print = function(s) out[#out + 1] = s end
FName = function(s) return s end
local log = require("sdc_log")
local perf = require("sdc_perf")
local ue = require("sdc_ue")
local net = require("sdc_net")
for i = 1, 300 do ue.find_stats["Class" .. i] = { calls = 1, ms = 0, n = 0 } end
for i = 1, 120 do net.handlers["K" .. i] = function() end end
perf.mem_census()
io.write(out[#out] or "no line", "\n")
local ok = (out[#out] or ""):find("sdc_ue.find_stats 300") and (out[#out] or ""):find("sdc_net.handlers 1%d%d")
io.write(ok and "census OK\n" or "census FAIL\n")

-- the Lua-registry count of the same line: references held = slots - free list
local reg = debug.getregistry()
local FREE = 3
-- luaL_ref / luaL_unref as lauxlib does them (Lua 5.4.3+): free list at slot 3
local function ref(v)
    if reg[FREE] == nil then reg[FREE] = 0 end
    local r = reg[FREE]
    if r ~= 0 then
        reg[FREE] = reg[r]
    else
        r = #reg + 1
    end
    reg[r] = v
    return r
end
local function unref(r)
    reg[r] = reg[FREE]
    reg[FREE] = r
end
unref(ref(true))   -- UE4SS has made references long before the mod runs: free list set up
local n0, f0, u0 = perf.registry_refs()
local r = {}
for i = 1, 5 do r[i] = ref({ i }) end
unref(r[2]); unref(r[4])
local n1, f1, u1 = perf.registry_refs()
-- the set-up slot was reused by the first ref; the free list now holds the 2 released ones
local ok2 = type(n0) == "number" and u1 - u0 == 3 and f0 == 1 and f1 == 2 and n1 >= n0
for _, i in ipairs({ 1, 3, 5 }) do unref(r[i]) end
perf.mem_census()
ok2 = ok2 and out[#out]:find("lua registry %d+ slots, %d+ free, %d+ references held") ~= nil
    and out[#out]:find("since the last %[MEM%]") ~= nil
io.write(ok2 and "registry OK\n" or "registry FAIL\n")
ok = ok and ok2
os.exit(ok and 0 or 1)
