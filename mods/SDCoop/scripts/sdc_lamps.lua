-- SDCoop: the lights players build (lamps, ceiling and wall lights,
-- construction lights) shine the same way for everybody.
--
-- How the game does it (Buildable_CampingLamp / Lamp / ConstructionLight):
--   * LightOn is not replicated. F on the server runs MC_OnInteractBuildable,
--     and every machine flips its OWN on/off switch (a flip-flop inside the
--     Blueprint, not LightOn).
--   * the state from the save reaches the host only (LightOn -> intensity a
--     second after BeginPlay). A client's copy of the lamp starts dark, also
--     when it comes back into range, and from then on every press turns the
--     lamp off for one player and on for the other.
-- Here (under world_sync):
--   host   every second compares its lamps with what it has sent and sends the
--          changed ones, everything to a player who joined, and everything
--          again every FULL_S seconds.
--   client LAMPS|class,x,y,z,on,intensity;... -> its lamp at that place. When
--          it has differed for DIFFER_S (a press runs here before the host's
--          message about it): the game's own OnInteractBuildable on this
--          machine only (its switch flips, so the next press agrees too), at
--          most twice, and the light set directly if that did not do it. The
--          same for a lamp that appears later, and for the first press after a
--          load, which changes nothing on the host (its switch starts "off"
--          under a lit lamp) but turns the client's lamp off.
-- No engine object is kept between calls (names and places only).

local log = require("sdc_log")
local util = require("sdc_util")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local net = require("sdc_net")

local M = { stats = { sent = 0, received = 0, pressed = 0, direct = 0 } }

local DIR = "/Game/Blueprints/BuildingSystem/Actors/Lights/"
-- press: the lamp has its own switch (the others only follow the power)
local LIGHTS = {
    { cls = "Buildable_CampingLamp", comp = "PointLight", press = true },
    { cls = "Buildable_Lamp", comp = "PointLight", press = true },
    { cls = "Buildable_ConstructionLight", comp = "SpotLight", press = true },
    { cls = "Buildable_CeilingLight", comp = "PointLight" },
    { cls = "Buildable_CeilingLight2", comp = "PointLight" },
    { cls = "Buildable_WallLight", comp = "PointLight" },
}
local FULL_S = 20         -- everything again
local DIFFER_S = 2.5      -- client: a lamp that differs this long is corrected
local PER_MESSAGE = 12
local MATCH_SQ = 30 * 30  -- cm: the same lamp

local S
local clock = os.clock
local sent = {}      -- host: [key] = "on,intensity"
local greeted = {}   -- host: [controller name] = true: has had everything
local full_at = -100
local want = {}      -- client: [class index] = { { loc =, on =, int = } }
local differs = {}   -- client: [actor name] = clock when it was first seen to differ

local function on() return cfg.get("world_sync") ~= false end

-- fn(actor, light component, LIGHTS index)
local function each_light(fn)
    for i, L in ipairs(LIGHTS) do
        local list = ue.actors_of(DIR .. L.cls .. "." .. L.cls .. "_C")
        for _, e in ipairs(list or {}) do
            local a = ue.elem(e)
            if ue.valid(a) then
                local c = ue.prop(a, L.comp)
                if ue.valid(c) then fn(a, c, i) end
            end
        end
    end
end

local function state_of(a, c)
    return ue.prop(a, "LightOn") == true, tonumber(ue.prop(c, "Intensity")) or 0
end

local function same(a, c, w)
    local lit, int = state_of(a, c)
    return lit == w.on and math.abs(int - w.int) < 0.05
end

-- ---------------------------------------------------------------------------
-- Host
-- ---------------------------------------------------------------------------

local function send(pcs, list)
    for from = 1, #list, PER_MESSAGE do
        local part = table.concat(list, ";", from, math.min(#list, from + PER_MESSAGE - 1))
        for _, pc in ipairs(pcs) do net.send_to(pc, "LAMPS", part) end
    end
    M.stats.sent = M.stats.sent + #list
end

local function host_tick(now)
    local pcs = S.remote_pcs or {}
    if #pcs == 0 then
        sent, greeted = {}, {}
        return
    end
    local all, changed, seen = {}, {}, {}
    each_light(function(a, c, i)
        local loc = ue.location(a)
        if not loc then return end
        local lit, int = state_of(a, c)
        local key = i .. "," .. util.loc_str(loc)
        local v = string.format("%d,%.2f", lit and 1 or 0, int)
        local text = key .. "," .. v
        all[#all + 1], seen[key] = text, true
        if sent[key] ~= v then
            sent[key] = v
            changed[#changed + 1] = text
        end
    end)
    for key in pairs(sent) do if not seen[key] then sent[key] = nil end end
    local full = now - full_at >= FULL_S
    if full then full_at = now end
    local old, new, here = {}, {}, {}
    for _, pc in ipairs(pcs) do
        if ue.valid(pc) then
            local n = ue.name(pc)
            here[n] = true
            local list = greeted[n] and old or new
            list[#list + 1] = pc
        end
    end
    greeted = here
    if #new > 0 then send(new, all) end
    if #old > 0 then send(old, full and all or changed) end
end

-- ---------------------------------------------------------------------------
-- Client
-- ---------------------------------------------------------------------------

local function wanted_at(i, loc)
    local best, best_d
    for _, w in ipairs(want[i] or {}) do   -- the nearest: two lamps can stand close together
        local d = util.dist_sq_or_huge(w.loc, loc)
        if d <= MATCH_SQ and (best_d == nil or d < best_d) then best, best_d = w, d end
    end
    return best
end

local function on_lamps(f)
    if not S or S.role ~= "client" or not on() then return end
    for i, x, y, z, lit, int in tostring(f[1] or ""):gmatch(
        "(%d+),(%-?%d+),(%-?%d+),(%-?%d+),([01]),([%d%.]+)") do
        i = tonumber(i)
        if LIGHTS[i] and tonumber(int) then
            local loc = { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }
            local w
            for _, o in ipairs(want[i] or {}) do   -- the same lamp: the same numbers
                if o.loc.X == loc.X and o.loc.Y == loc.Y and o.loc.Z == loc.Z then w = o break end
            end
            if not w then
                w = { loc = loc }
                want[i] = want[i] or {}
                table.insert(want[i], w)
            end
            w.on, w.int = lit == "1", tonumber(int)
            M.stats.received = M.stats.received + 1
        end
    end
end

local function make_same(a, c, w, L)
    local how = "directly"
    if L.press then
        for _ = 1, 2 do
            if not pcall(function() a:OnInteractBuildable(ue.local_pawn()) end) then break end
            if same(a, c, w) then
                how = "with its own switch"
                M.stats.pressed = M.stats.pressed + 1
                break
            end
        end
    end
    if not same(a, c, w) then
        pcall(function() c:SetIntensity(w.int) end)
        if ue.prop(a, "LightOn") ~= nil then ue.set_prop(a, "LightOn", w.on) end
        M.stats.direct = M.stats.direct + 1
    end
    log.debug("lamps: %s is %s now, as on the host (%s)", ue.short(a), w.int > 0 and "lit" or "dark", how)
end

local function client_tick(now)
    if next(want) == nil then return end
    local here = {}
    each_light(function(a, c, i)
        local loc = ue.location(a)
        local w = loc and wanted_at(i, loc)
        if not w or same(a, c, w) then return end
        local name = ue.name(a)
        local since = differs[name] or now
        if now - since < DIFFER_S then
            here[name] = since
        else
            make_same(a, c, w, LIGHTS[i])
        end
    end)
    differs = here
end

-- ---------------------------------------------------------------------------

-- 1 s (main.lua)
function M.tick()
    if not S or not on() then return end
    if S.role == "host" then host_tick(clock())
    elseif S.role == "client" then client_tick(clock()) end
end

function M.reset()
    sent, greeted, want, differs = {}, {}, {}, {}
    full_at = -100
end

function M.install(state)
    S = state
    net.on("LAMPS", on_lamps)
end

function M.status_line()
    local s = M.stats
    return string.format("lamps: on=%s | host: sent=%d | client: received=%d, corrected with the lamp's switch=%d, directly=%d",
        tostring(on()), s.sent, s.received, s.pressed, s.direct)
end

return M
