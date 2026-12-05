-- sdc_net.raise_partial_bunch: the receiver's cap on one reliable message (net.MaxConstructedPartialBunchSizeBytes)
-- is raised once per session, read back, and never lowered; a failure is retried, then reported.
-- usage: lua mock_partial_bunch.lua <scripts dir>
local dir = arg[1] or "."
package.path = dir .. "/?.lua;" .. package.path

local fails, checks = 0, 0
local function check(cond, what)
    checks = checks + 1
    if cond then io.write("  ok   ", what, "\n") else io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end

local CVAR = "net.MaxConstructedPartialBunchSizeBytes"

local function load_net(opts)
    local env = { cvars = { [CVAR] = opts.cur }, cmds = {}, warns = 0, infos = 0, ksl_ready = opts.ksl_ready ~= false }
    local ksl = { GetConsoleVariableIntValue = function(_, name) return env.cvars[name] end }
    package.loaded["sdc_ue"] = {
        ksl = function() return env.ksl_ready and ksl or nil end,
        try = function(fn, ...) local ok, v = pcall(fn, ...); if ok then return v end end,
        exec = function(cmd)
            env.cmds[#env.cmds + 1] = cmd
            if opts.exec_fails then return false, "no game instance" end
            local name, val = cmd:match("^(%S+)%s+(%d+)$")
            if name and not opts.ignored then env.cvars[name] = tonumber(val) end
            return true
        end,
    }
    package.loaded["sdc_log"] = setmetatable({
        info = function() env.infos = env.infos + 1 end,
        warn = function() env.warns = env.warns + 1 end,
    }, { __index = function() return function() end end })
    package.loaded["sdc_net"] = nil
    env.net = require("sdc_net")
    return env
end

do
    local e = load_net({ cur = 65536 })
    e.net.raise_partial_bunch(1048576)
    check(e.cmds[1] == CVAR .. " 1048576", "a lower cap is raised with the console command")
    check(e.cvars[CVAR] == 1048576 and e.warns == 0, "the value read back matches: no warning")
    e.net.raise_partial_bunch(1048576)
    check(#e.cmds == 1, "once per session: the second call sends nothing")
end

do
    local e = load_net({ cur = 65536 })
    e.net.raise_partial_bunch(0)
    check(#e.cmds == 0, "0 = the engine's value: nothing is set")
end

do
    local e = load_net({ cur = 4194304 })
    e.net.raise_partial_bunch(1048576)
    check(#e.cmds == 0 and e.cvars[CVAR] == 4194304, "a cap already higher is never lowered")
end

do
    local e = load_net({ cur = 65536, ksl_ready = false })
    e.net.raise_partial_bunch(1048576)
    check(#e.cmds == 0, "the engine's console library not found yet: nothing sent")
    e.ksl_ready = true
    e.net.raise_partial_bunch(1048576)
    check(#e.cmds == 1, "retried on the next call once it is there")
end

do
    local e = load_net({ cur = 65536, exec_fails = true })
    for _ = 1, 40 do e.net.raise_partial_bunch(1048576) end
    check(#e.cmds > 1 and #e.cmds < 40, "a failing command is retried, then given up (not every tick)")
    check(e.warns == 1, "and reported once")
end

do
    local e = load_net({ cur = 65536, ignored = true })
    e.net.raise_partial_bunch(1048576)
    e.net.raise_partial_bunch(1048576)
    check(#e.cmds == 1, "a build that ignores the command: sent once only")
    check(e.warns == 1, "the unchanged read-back is warned about")
end

io.write(string.format("%d checks, %d failed\n", checks, fails))
os.exit(fails == 0 and 0 or 1)
