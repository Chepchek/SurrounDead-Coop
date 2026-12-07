-- sdc_ue.find_object: a miss by path alone walks every object of the game
-- (~40 ms there), so the lookup names the class where it can - given by the
-- caller, or read from the path (a blueprint class, a function, an actor of a
-- level). An asset whose name ends in _C is not a class. Without the typed
-- lookup (other tests' mocks) the plain one is used.
-- usage: lua mock_find_object.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path

local fails, passed = 0, 0
local function check(cond, what)
    if cond then passed = passed + 1; print("  ok   " .. what) else fails = fails + 1; print("  FAIL " .. what) end
end

local objects = {}
local function add(path, class)
    objects[path] = { path = path, class = class, IsValid = function() return true end }
    return objects[path]
end
local CLASS, FUNC = "/Script/CoreUObject.Class", "/Script/CoreUObject.Function"
local ACTOR, MATERIAL = "/Script/Engine.Actor", "/Script/Engine.MaterialInterface"
add("/Script/CoreUObject.Object", CLASS)
add(CLASS, CLASS)
add(FUNC, CLASS)
add(ACTOR, CLASS)
add(MATERIAL, CLASS)
add("/Script/Engine.KismetSystemLibrary", CLASS)
add("/Script/Engine.KismetSystemLibrary:IsValid", FUNC)
add("/Game/BP/BP_Door.BP_Door_C", CLASS)
add("/Game/BP/BP_Door.BP_Door_C:Open", FUNC)
add("/Game/Mat/Mat_01_C.Mat_01_C", MATERIAL)
add("/Game/Levels/Map.Map:PersistentLevel.BP_Door_C_3", ACTOR)

local calls = {}
local function fresh(typed)
    calls = {}
    _G.StaticFindObject = function(a, outer, path, exact)
        if type(a) == "string" then
            calls[#calls + 1] = { path = a }
            return objects[a]
        end
        if not typed then error("no typed lookup here") end
        calls[#calls + 1] = { path = path, class = a.path }
        local o = objects[path]
        if o and (o.class == a.path or a.path == "/Script/CoreUObject.Object") then return o end
        return nil
    end
    package.loaded["sdc_ue"] = nil
    return require("sdc_ue")
end
package.loaded["sdc_log"] = setmetatable({}, { __index = function() return function() end end })

-- the last lookup of `path`: by which class, or "plain"
local function how(path)
    local out = "none"
    for _, c in ipairs(calls) do
        if c.path == path then out = c.class or "plain" end
    end
    return out
end

local ue = fresh(true)
check(ue.find_object("/Game/BP/BP_Door.BP_Door_C") ~= nil and how("/Game/BP/BP_Door.BP_Door_C") == CLASS,
    "a blueprint class: looked up among classes")
check(ue.find_object("/Game/BP/BP_Gate.BP_Gate_C") == nil and how("/Game/BP/BP_Gate.BP_Gate_C") == CLASS,
    "a missing blueprint class: among classes too (the cheap miss)")
check(ue.find_object("/Game/BP/BP_Door.BP_Door_C:Open") ~= nil and how("/Game/BP/BP_Door.BP_Door_C:Open") == FUNC,
    "a function: among functions")
calls = {}
check(ue.find_object("/Game/BP/BP_Gate.BP_Gate_C:Open") == nil and how("/Game/BP/BP_Gate.BP_Gate_C:Open") == "none",
    "a function of a class not in memory: only the class is asked")
check(ue.find_object("/Script/Engine.KismetSystemLibrary:IsValid") ~= nil, "a native function is found")
check(ue.find_object("/Game/Mat/Mat_01_C.Mat_01_C") ~= nil and how("/Game/Mat/Mat_01_C.Mat_01_C") == "plain",
    "an asset whose name ends in _C is not taken for a class")
check(ue.find_object("/Game/Mat/Mat_01_C.Mat_01_C", MATERIAL) ~= nil and how("/Game/Mat/Mat_01_C.Mat_01_C") == MATERIAL,
    "a class given by the caller is used")
check(ue.find_object("/Game/Mat/Mat_09.Mat_09", MATERIAL) == nil and how("/Game/Mat/Mat_09.Mat_09") == MATERIAL,
    "and a miss with it stays a typed one")
check(ue.find_object("/Game/Levels/Map.Map:PersistentLevel.BP_Door_C_3") ~= nil
    and how("/Game/Levels/Map.Map:PersistentLevel.BP_Door_C_3") == ACTOR, "an actor of a level: among actors")
check(ue.find_object("/Game/Mat/Mat_09.Mat_09") == nil and how("/Game/Mat/Mat_09.Mat_09") == "plain",
    "any other asset: by path")

ue = fresh(false)
check(ue.find_object("/Game/BP/BP_Door.BP_Door_C") ~= nil and ue.find_object("/Game/BP/BP_Door.BP_Door_C:Open") ~= nil
    and ue.find_object("/Game/Mat/Mat_01_C.Mat_01_C", MATERIAL) ~= nil, "no typed lookup: everything by path")
check(ue.find_object("/Game/BP/BP_Gate.BP_Gate_C") == nil, "no typed lookup: a miss is nil")

print(string.format("find_object: %d passed, %d failed", passed, fails))
os.exit(fails == 0 and 0 or 1)
