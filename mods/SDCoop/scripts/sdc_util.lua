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

return M
