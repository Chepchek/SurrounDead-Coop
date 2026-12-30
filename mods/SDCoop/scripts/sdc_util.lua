-- SDCoop: small pure helpers shared by the modules. No engine state, and
-- nothing is required here: a test that fakes sdc_ue still gets these.

local M = {}

-- ---------------------------------------------------------------------------
-- Hook parameters
-- ---------------------------------------------------------------------------

local function p_get(p) return p:get() end

-- A hook parameter's value, nil when it cannot be read (no closure per call).
function M.param(p)
    if p == nil then return nil end
    local ok, v = pcall(p_get, p)
    if ok then return v end
    return nil
end

-- ---------------------------------------------------------------------------
-- Keys
-- ---------------------------------------------------------------------------

-- Unreal's names of the keys people write by what is printed on them.
local KEY_NAMES = {
    ["0"] = "Zero", ["1"] = "One", ["2"] = "Two", ["3"] = "Three", ["4"] = "Four",
    ["5"] = "Five", ["6"] = "Six", ["7"] = "Seven", ["8"] = "Eight", ["9"] = "Nine",
    ["-"] = "Hyphen", ["="] = "Equals", ["["] = "LeftBracket", ["]"] = "RightBracket", [";"] = "Semicolon",
    ["'"] = "Apostrophe", [","] = "Comma", ["."] = "Period", ["/"] = "Slash", ["\\"] = "Backslash",
    ["`"] = "Tilde", ["~"] = "Tilde", space = "SpaceBar", ctrl = "LeftControl", shift = "LeftShift", alt = "LeftAlt",
    caps = "CapsLock", esc = "Escape", mouse3 = "MiddleMouseButton", mouse4 = "ThumbMouseButton",
    mouse5 = "ThumbMouseButton2",
}
for i, n in ipairs({ "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }) do
    KEY_NAMES["num" .. i] = "NumPad" .. n
end
KEY_NAMES.num0 = "NumPadZero"
-- a letter typed with the Russian layout on: the same physical key
do
    local ru = "йцукенгшщзфывапролдячсмить"
    local en, i = "QWERTYUIOPASDFGHJKLZXCVBNM", 0
    local upper = "ЙЦУКЕНГШЩЗФЫВАПРОЛДЯЧСМИТЬ"
    for _, set in ipairs({ ru, upper }) do
        i = 0
        for c in set:gmatch("[\xD0\xD1][\x80-\xBF]") do i = i + 1 KEY_NAMES[c] = en:sub(i, i) end
    end
end

-- A key setting as an Unreal key name: "5" -> "Five"; a name Unreal knows stays.
function M.key_name(v)
    local s = (tostring(v or ""):gsub("%s+", ""))
    return KEY_NAMES[s] or KEY_NAMES[s:lower()] or s
end

-- ---------------------------------------------------------------------------
-- Distances between { X, Y, Z } points (an FVector or a table)
-- ---------------------------------------------------------------------------

local function dist_sq(a, b)
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return dx * dx + dy * dy + dz * dz
end

-- Squared distance; both points are required.
M.dist_sq = dist_sq

-- Squared distance; math.huge when a point is missing.
function M.dist_sq_or_huge(a, b)
    if not a or not b then return math.huge end
    return dist_sq(a, b)
end

-- Distance; both points are required.
function M.dist(a, b)
    return math.sqrt(dist_sq(a, b))
end

-- Distance; math.huge when a point is missing.
function M.dist_or_huge(a, b)
    if not a or not b then return math.huge end
    return math.sqrt(dist_sq(a, b))
end

-- Distance; nil when a point is missing.
function M.dist_or_nil(a, b)
    if not a or not b then return nil end
    return math.sqrt(dist_sq(a, b))
end

-- ---------------------------------------------------------------------------
-- GUIDs as "A:B:C:D"
-- ---------------------------------------------------------------------------

-- "A:B:C:D" of an FGuid (BP struct); raises on a value that is not a GUID.
function M.guid_str(g)
    return string.format("%d:%d:%d:%d", g.A, g.B, g.C, g.D)
end

-- "A:B:C:D" -> FGuid table (integers), nil when it is not one.
function M.guid_of(s)
    local a, b, c, d = tostring(s or ""):match("^(%-?%d+):(%-?%d+):(%-?%d+):(%-?%d+)$")
    if not a then return nil end
    return { A = math.tointeger(tonumber(a)), B = math.tointeger(tonumber(b)), C = math.tointeger(tonumber(c)),
             D = math.tointeger(tonumber(d)) }
end

-- ---------------------------------------------------------------------------
-- Locations (whole cm)
-- ---------------------------------------------------------------------------

local function loc_str(l)
    return string.format("%.0f,%.0f,%.0f", l.X, l.Y, l.Z)
end

-- "x,y,z": the form locations travel in.
M.loc_str = loc_str

-- "x,y,z", "?" without a location (log lines).
function M.loc_text(l)
    if not l then return "?" end
    return loc_str(l)
end

-- "(x, y, z)" (log lines).
function M.loc_paren(l)
    return string.format("(%.0f, %.0f, %.0f)", l.X, l.Y, l.Z)
end

-- "x,y,z" -> { X, Y, Z }, nil when it is not one.
function M.parse_loc(s)
    local x, y, z = tostring(s or ""):match("^(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)$")
    if not x then return nil end
    return { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }
end

-- Mod versions "0.12.5" against "0.12.6": -1 / 0 / 1; nil when one is not three numbers.
function M.version_cmp(a, b)
    local a1, a2, a3 = tostring(a or ""):match("^v?(%d+)%.(%d+)%.(%d+)$")
    local b1, b2, b3 = tostring(b or ""):match("^v?(%d+)%.(%d+)%.(%d+)$")
    if not a1 or not b1 then return nil end
    for _, p in ipairs({ { a1, b1 }, { a2, b2 }, { a3, b3 } }) do
        local x, y = tonumber(p[1]), tonumber(p[2])
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

return M
