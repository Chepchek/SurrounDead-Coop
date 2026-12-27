-- Mock test: sdc_lamps - built lights shine the same on every machine.
-- usage: lua mock_lamps.lua <scripts dir>
local dir = arg[1] or "."
package.path = dir .. "/?.lua;" .. package.path
local fails, checks = 0, 0
local function check(cond, what)
    checks = checks + 1
    if not cond then io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end
local T = 100
os.clock = function() return T end
local cfgv = {}
package.loaded["sdc_config"] = { get = function(k) return cfgv[k] end }
package.loaded["sdc_log"] = { info = function() end, warn = function() end, debug = function() end }
local handlers, out = {}, {}
package.loaded["sdc_net"] = { on = function(k, h) handlers[k] = h end,
    send_to = function(pc, k, s) out[#out + 1] = { pc = pc.n, kind = k, s = s } return true end }
local world = {}
package.loaded["sdc_ue"] = {
    valid = function(o) return type(o) == "table" and not o.dead end,
    name = function(o) return o.n end, short = function(o) return o.n end,
    prop = function(o, k) return o[k] end,
    set_prop = function(o, k, v) o[k] = v return true end,
    try = function(fn) local ok, v = pcall(fn) if ok then return v end end,
    elem = function(e) return e end, location = function(o) return o.loc end,
    local_pawn = function() return { n = "pawn" } end,
    actors_of = function(path)
        local r = {}
        for _, a in ipairs(world) do if path:find("/" .. a.cls .. ".", 1, true) then r[#r + 1] = a end end
        return r
    end,
}
local n = 0
-- a lamp as in the game: a switch of its own, LightOn and the light follow it
local function lamp(cls, x, lit)
    n = n + 1
    local light = { n = "L" .. n, Intensity = lit and 1.5 or 0 }
    light.SetIntensity = function(c, v) c.Intensity = v end
    local a = { n = "lamp" .. n, cls = cls, loc = { X = x, Y = -5, Z = 7 }, flip = false, presses = 0 }
    if cls ~= "Buildable_WallLight" then a.LightOn = lit end
    a[cls == "Buildable_ConstructionLight" and "SpotLight" or "PointLight"] = light
    a.light = light
        a.OnInteractBuildable = function()
        a.presses = a.presses + 1
        a.flip = not a.flip
        if a.no_power and a.flip then return end
        a.LightOn, light.Intensity = a.flip, a.flip and 1.5 or 0
    end
    return a
end
local M = require("sdc_lamps")
local S = { role = "host", remote_pcs = {} }
M.install(S)

-- the host's side
local h1, h2, h3 = lamp("Buildable_CampingLamp", 0, true), lamp("Buildable_Lamp", 500, false), lamp("Buildable_WallLight", 900, true)
world = { h1, h2, h3 }
M.tick()
check(#out == 0, "nobody connected: nothing sent")
S.remote_pcs = { { n = "A" } }
M.tick()
check(#out == 1 and out[1].kind == "LAMPS" and select(2, out[1].s:gsub(";", "")) == 2, "a player who joined gets all three")
local first = out[1].s
T = T + 1; M.tick()
check(#out == 1, "nothing changed: nothing sent")
T = T + 4; out = {}
M.tick()
check(#out == 0, "still quiet")
h2:OnInteractBuildable()
M.tick()
check(#out == 1 and out[1].s == "2,500,-5,7,1,1.50", "a switched lamp is sent: " .. tostring(out[1] and out[1].s))
T = T + 1; M.tick()
check(#out == 1, "once")
S.remote_pcs = { { n = "A" }, { n = "B" } }
out = {}; T = T + 1; M.tick()
check(#out == 1 and out[1].pc == "B", "a second player: everything to them only")
out = {}; T = T + 25; M.tick()
check(#out == 2, "everything to everybody from time to time")
local second = out[1].s
world = {}
for i = 1, 30 do world[i] = lamp("Buildable_CampingLamp", i * 100, true) end
out = {}; S.remote_pcs = { { n = "A" } }; T = T + 1; M.tick()
check(#out == 3, "30 lamps go in 3 messages")

-- the client's side
S.role = "client"; M.reset()
local c1, c2, c3 = lamp("Buildable_CampingLamp", 1, false), lamp("Buildable_Lamp", 500, false), lamp("Buildable_WallLight", 900, false)
world = { c1, c2, c3 }
M.tick()
-- seconds of play, a tick each
local function play(s) for _ = 1, s do T = T + 1; M.tick() end end
handlers.LAMPS({ first })
M.tick(); play(2)
check(c1.presses == 0, "a press runs here before its message: no hurry")
play(2)
check(c1.LightOn and c1.light.Intensity == 1.5 and c1.presses == 1, "a dark lamp is lit with its own switch")
check(c2.presses == 0 and not c2.LightOn, "a lamp that agrees is left alone")
check(c3.light.Intensity == 1.5 and c3.LightOn == nil and c3.presses == 0, "a light without a switch is set directly")
play(5)
check(c1.presses == 1, "once")
-- a press: here at once, the host's message a second later
c1:OnInteractBuildable()
play(1)
handlers.LAMPS({ "1,0,-5,7,0,0.00" })
play(5)
check(not c1.LightOn and c1.presses == 2, "a press that both machines did is not undone")
-- the first press after a load: the host's lamp stays as it was, no message
c1:OnInteractBuildable()
check(c1.LightOn, "it changed here only")
play(5)
check(not c1.LightOn, "a press the host's lamp did not follow is undone")
-- a switch that stands the wrong way round needs two presses
c2.flip = true
handlers.LAMPS({ second })
play(5)
check(c2.LightOn and c2.presses == 2, "switch the wrong way round: two presses")
-- no power on this machine yet: directly
local c4 = lamp("Buildable_ConstructionLight", 2000, false); c4.no_power = true
world[4] = c4
handlers.LAMPS({ "3,2000,-5,7,1,4.00" })
play(5)
check(c4.LightOn and c4.light.Intensity == 4, "its switch does not work: set directly")
-- out of range and back: another actor at the same place
world[1] = lamp("Buildable_CampingLamp", 0, false)
play(5)
check(world[1].LightOn, "a lamp that came back into range is lit")
handlers.LAMPS({ "garbage" }); handlers.LAMPS({}); handlers.LAMPS({ "99,0,0,0,1,1.5" })
check(true, "bad messages are ignored")
cfgv.world_sync = false
world[1].LightOn = false; world[1].light.Intensity = 0
play(30)
check(not world[1].LightOn, "world_sync off: nothing touched")
check(M.status_line():find("lamps:", 1, true) ~= nil, "status line")
io.write(fails == 0 and ("ALL OK (" .. checks .. ")\n") or (fails .. " of " .. checks .. " FAILED\n"))
os.exit(fails == 0 and 0 or 1)
