-- Static check: a field one script reads from another (local X = require("sdc_y"),
-- X.name) is set somewhere in the scripts. The mocks replace the other modules
-- with their own tables, so a name that is gone from the real one passed them
-- and the mod did not start in the game (30.12.2026, sdc_items.kept_hidden).
-- usage: lua mock_module_refs.lua <scripts dir>
local DIR = arg[1]
local fails, checks = 0, 0
local function check(cond, what)
    checks = checks + 1
    if not cond then fails = fails + 1; io.write("  FAIL " .. what .. "\n") end
end
local src, names = {}, {}
do
    local main = assert(io.open(DIR .. "/main.lua", "rb")):read("a")
    local queue = { "main" }
    src.main = main
    local i = 1
    while queue[i] do
        for m in src[queue[i]]:gmatch("[\"'](sdc_[%w_]+)[\"']") do
            if src[m] == nil then
                local f = io.open(DIR .. "/" .. m .. ".lua", "rb")
                src[m] = f and f:read("a") or false
                if src[m] then queue[#queue + 1] = m; names[#names + 1] = m; f:close() end
            end
        end
        i = i + 1
    end
end
local function code(s)   -- without comments
    return (s:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", ""))
end
for m, s in pairs(src) do if s then src[m] = code(s) end end
-- names set in a module: M.a = / function M.a / M.a, M.b = ...; a table
-- constructor's keys and names other scripts set on it count too (loose on
-- purpose: only a name set nowhere is an error)
local set = {}
local function mark(m, name) set[m] = set[m] or {}; set[m][name] = true end
for m, s in pairs(src) do
    if s then
        for n in s:gmatch("function%s+[%w_]+[%.:]([%a_][%w_]*)") do mark(m, n) end
        for list in s:gmatch("([%w_%.%s,]+)=[^=]") do
            for n in list:gmatch("[%w_]+%.([%a_][%w_]*)") do mark(m, n) end
        end
        for n in s:gmatch("[{,]%s*([%a_][%w_]*)%s*=[^=]") do mark(m, n) end
        for n in s:gmatch("\n%s*([%a_][%w_]*)%s*=[^=]") do mark(m, n) end
    end
end
-- set by another module or a tick at run time (read with a nil check), or a
-- local of the same short name (W, c)
local KNOWN = { ["sdc_vehicles ik.seat_poll"] = true, ["sdc_world ctx.beacon_scope"] = true, ["sdc_notes ctx.beacon_far"] = true,
    ["sdc_ui W.lives"] = true, ["sdc_ui W.toasts"] = true, ["sdc_ui W.err_hint"] = true, ["sdc_ui W.err_box"] = true,
    ["sdc_ui c.byte"] = true }
local refs = 0
for m, s in pairs(src) do
    if s then
        for var, other in s:gmatch("local%s+([%a_][%w_]*)%s*=%s*require%(?%s*[\"'](sdc_[%w_]+)[\"']%s*%)?[^%.%w]") do
            local theirs = set[other]
            if src[other] then
                local seen = {}
                for before, n, after in s:gmatch("([^%w_%.:\"'])" .. var .. "[%.:]([%a_][%w_]*)([^\n]?[^\n]?[^\n]?[^\n]?)") do
                    if not seen[n] then
                        seen[n] = true
                        refs = refs + 1
                        check(KNOWN[m .. " " .. var .. "." .. n] or (theirs and theirs[n]) or after:find("^%s*=[^=]") ~= nil,
                            string.format("%s.lua reads %s.%s: %s.lua has no such name", m, var, n, other))
                    end
                end
            end
        end
    end
end
check(refs > 500, "the check found the references (" .. refs .. ")")
print(string.format("%d checks, %d failed (%d modules, %d references)", checks, fails, #names, refs))
os.exit(fails == 0 and 0 or 1)
