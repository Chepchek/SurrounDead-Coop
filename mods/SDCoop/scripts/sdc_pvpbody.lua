-- SDCoop: weapons hurt other players while friendly fire is on.
--
-- A bullet, a blow and a crossbow bolt do damage by the surface they hit
-- (BP_FirearmPickup.FireSurfaceHit, BP_MeleePickup, BP_ProjectileArrow: 7 / 13
-- head, 8 / 14 body); any other surface is a hole in a wall. The game has the
-- surfaces of a player, PlayerHeadshot (13) and PlayerImpact (14), but the
-- bodies of the player's physics asset have none, so a player counted as a
-- wall. Fire and explosions do not ask for the surface: they always worked.
--
-- While friendly fire is on, every machine (the shooter's own trace decides)
-- gives the asset's bodies these materials: the head and the rest. Bodies that
-- exist already keep the old one until the component applies its materials
-- again: SetPhysMaterialOverride(nil), once per character. All after that is
-- the game's own: blood, damage, armour, hit marker, SERVER_DamageEvent.
-- Friendly fire off: the bodies are as in the game again (no blood, marker or
-- experience for shooting a friend). The AI's weapons use the surface only for
-- sounds and marks.

local log = require("sdc_log")
local ue  = require("sdc_ue")

local M = { stats = { assets = 0, chars = 0, off = 0, failed = 0 } }

local HEAD_MAT = "/Game/Blueprints/Materials/PlayerHeadshot.PlayerHeadshot"
local BODY_MAT = "/Game/Blueprints/Materials/PlayerImpact.PlayerImpact"
local HEAD_BONE = "head"

local S
local done = {}      -- [character name] = true: its bodies have the materials
local assets = {}    -- [asset name] = true: set by this module

local function wanted()
    if not S or (S.role ~= "host" and S.role ~= "client") then return false end
    local ff = package.loaded["sdc_ffire"]
    return type(ff) == "table" and type(ff.players_hurt) == "function" and ff.players_hurt() == true
end

local function asset_of(char)
    local mesh = ue.prop(char, "Mesh")
    if not ue.valid(mesh) then return nil end
    local skel = ue.prop(mesh, "SkeletalMesh")
    if not ue.valid(skel) then return mesh, nil end
    local pa = ue.prop(skel, "PhysicsAsset")
    return mesh, ue.valid(pa) and pa or nil
end

-- the materials of an asset's bodies: the player's surfaces, or none (off)
local function set_asset(pa, head, body)
    local setups = pa.SkeletalBodySetups
    local n = 0
    for i = 1, #setups do
        local b = setups[i]
        if ue.valid(b) then
            local bone = b.BoneName:ToString():lower()
            b.PhysMaterial = bone == HEAD_BONE and head or body
            n = n + 1
        end
    end
    return n
end

-- true when the asset's first body has a material (a reloaded asset has none)
local function has_materials(pa)
    return ue.try(function()
        local b = pa.SkeletalBodySetups[1]
        return ue.valid(b) and ue.valid(b.PhysMaterial)
    end) == true
end

local function refresh(mesh)
    return pcall(function() mesh:SetPhysMaterialOverride(nil) end)
end

local function apply(char)
    local key = ue.name(char)
    local mesh, pa = asset_of(char)
    if not pa then return end
    local name = ue.name(pa)
    if not has_materials(pa) then
        local _, head = ue.load_asset(HEAD_MAT, "pvpbody")
        local _, body = ue.load_asset(BODY_MAT, "pvpbody")
        if not ue.valid(head) or not ue.valid(body) then
            M.stats.failed = M.stats.failed + 1
            log.err_throttled("pvpbody.mat", "pvpbody: the player's surfaces are not in the game: weapons do not hurt players")
            return
        end
        local ok, n = pcall(set_asset, pa, head, body)
        if not ok or not has_materials(pa) then
            M.stats.failed = M.stats.failed + 1
            log.err_throttled("pvpbody.set", "pvpbody: %s: %s", name, tostring(n))
            return
        end
        done = {}
        assets[name] = true
        M.stats.assets = M.stats.assets + 1
        log.info("pvpbody: friendly fire on: %d bodies of %s are a player's head / body for weapons", n, ue.short(pa))
    end
    if done[key] then return end
    local ok, err = refresh(mesh)
    if not ok then
        M.stats.failed = M.stats.failed + 1
        log.err_throttled("pvpbody.refresh", "pvpbody: %s: %s", ue.short(char), tostring(err))
        return
    end
    done[key] = true
    M.stats.chars = M.stats.chars + 1
end

-- Only what was cleaned is forgotten: the body of a player who is not here
-- now is put back when one with it comes.
local function take_off(chars)
    local cleaned = {}
    for _, c in ipairs(chars) do
        if ue.valid(c) then
            local mesh, pa = asset_of(c)
            if pa and assets[ue.name(pa)] then
                if has_materials(pa) then pcall(set_asset, pa, nil, nil) end
                refresh(mesh)
                cleaned[ue.name(pa)] = true
            end
        end
    end
    done = {}
    if next(cleaned) == nil then return end
    for n in pairs(cleaned) do assets[n] = nil end
    M.stats.off = M.stats.off + 1
    log.info("pvpbody: friendly fire off: players' bodies as in the game")
end

-- 1 s (main.lua)
function M.tick()
    local on = wanted()
    if not on and next(assets) == nil then return end
    local chars = ue.player_chars() or {}
    if not on then
        if #chars > 0 then take_off(chars) end   -- nobody in the world yet: later
        return
    end
    for _, c in ipairs(chars) do
        if ue.valid(c) then apply(c) end
    end
end

-- World change: other characters, maybe another copy of the asset.
function M.reset() done = {} end

function M.install(state) S = state end

function M.status_line()
    local s = M.stats
    return string.format("pvpbody: on=%s | assets=%d characters=%d switched off=%d failed=%d",
        tostring(wanted()), s.assets, s.chars, s.off, s.failed)
end

return M
