-- Mock test: sdc_pvpbody - weapons hurt players while friendly fire is on.
-- usage: lua mock_pvpbody.lua <scripts dir>
local dir = arg[1] or "."
package.path = dir .. "/?.lua;" .. package.path
local fails, checks = 0, 0
local function check(cond, what)
    checks = checks + 1
    if not cond then io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end

local ROLE = "host"
local HURT = false
local errors = 0
package.loaded["sdc_log"] = { info = function() end, warn = function() end, debug = function() end,
    err_throttled = function() errors = errors + 1 end }
package.loaded["sdc_ffire"] = { players_hurt = function() return HURT end }
local MATS = { ["/Game/Blueprints/Materials/PlayerHeadshot.PlayerHeadshot"] = { n = "H" },
               ["/Game/Blueprints/Materials/PlayerImpact.PlayerImpact"] = { n = "B" } }
local missing = false
local chars = {}
package.loaded["sdc_ue"] = {
    valid = function(o) return type(o) == "table" and not o.dead end,
    name = function(o) return o.n end, short = function(o) return o.n end,
    prop = function(o, k) if type(o) ~= "table" or o.dead then return nil end return o[k] end,
    try = function(fn) local ok, v = pcall(fn) if ok then return v end end,
    load_asset = function(p) if missing then return false end return true, MATS[p] end,
    player_chars = function() return chars end,
}
local function asset(name)
    local pa = { n = name, SkeletalBodySetups = {} }
    for i, b in ipairs({ "Pelvis", "spine_01", "Head", "hand_l" }) do
        pa.SkeletalBodySetups[i] = { n = b, BoneName = { ToString = function() return b end } }
    end
    return pa
end
local function char(name, pa)
    local c = { n = name, refreshed = 0 }
    c.Mesh = { n = name .. "M", SkeletalMesh = { n = "Rig", PhysicsAsset = pa },
               SetPhysMaterialOverride = function(_, m) assert(m == nil); c.refreshed = c.refreshed + 1 end }
    return c
end
local function mats(pa)
    local t = {}
    for i, b in ipairs(pa.SkeletalBodySetups) do t[i] = b.PhysMaterial and b.PhysMaterial.n or "-" end
    return table.concat(t)
end

local M = require("sdc_pvpbody")
local S = { role = ROLE }
M.install(S)
local pa = asset("A")
chars = { char("p1", pa), char("p2", pa) }
M.tick()
check(mats(pa) == "----" and chars[1].refreshed == 0, "friendly fire off: nothing touched")
HURT = true
M.tick()
check(mats(pa) == "BBHB", "on: the head and the rest get the player's surfaces: " .. mats(pa))
check(chars[1].refreshed == 1 and chars[2].refreshed == 1, "each character's bodies refreshed")
M.tick(); M.tick()
check(chars[1].refreshed == 1, "once, not on every tick")
chars[3] = char("p3", pa)
M.tick()
check(chars[3].refreshed == 1 and chars[1].refreshed == 1, "a player who joined later: only that one")
pa = asset("A"); for _, c in ipairs(chars) do c.Mesh.SkeletalMesh.PhysicsAsset = pa end
M.tick()
check(mats(pa) == "BBHB" and chars[1].refreshed == 2, "the asset loaded again: set again, all refreshed")
M.reset(); M.tick()
check(chars[1].refreshed == 3, "after a world change: refreshed again")
chars[2].dead = true
M.tick()
check(errors == 0, "a destroyed character is skipped")
HURT = false
local all = chars
chars = {}
M.tick()
check(mats(pa) == "BBHB", "off with nobody in the world: waits for a character")
chars = all
M.tick()
check(mats(pa) == "----" and chars[1].refreshed == 4, "off: as in the game again")
M.tick()
check(chars[1].refreshed == 4, "off: once")
HURT, missing = true, true
M.tick()
check(mats(pa) == "----" and errors > 0 and chars[1].refreshed == 4, "no such surfaces in the game: an error line, nothing changed")
missing, S.role = false, "standalone"
M.tick()
check(mats(pa) == "----", "single player: not touched")
S.role = "client"
M.tick()
check(mats(pa) == "BBHB", "a client does it for its own shots")
print(string.format("mock_pvpbody: %d checks, %s", checks, fails == 0 and "ALL OK" or fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
