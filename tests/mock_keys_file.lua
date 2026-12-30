-- The player keys live in keys.ini beside config.ini (sdc_config): an archive up
-- to 0.13.0 carries a config.ini, so unpacking one must not lose them. And
-- config.ini itself: defaults are written commented out.
-- usage: lua mock_keys_file.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path

local real_print = print
print = function() end
local fails, passes = 0, 0
local function check(cond, what)
    if cond then passes = passes + 1; real_print("  ok   " .. what) else real_print("  FAIL " .. what); fails = fails + 1 end
end

local tmp = os.tmpname()
os.remove(tmp)
local config, keys = tmp .. "_config.ini", tmp .. "_keys.ini"
os.remove(config)
os.remove(keys)

local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end
local function write(path, s)
    local f = assert(io.open(path, "w"))
    f:write(s)
    f:close()
end
local function has(path, line)
    local s = read(path)
    return s ~= nil and ("\n" .. s):find("\n" .. line .. "\n", 1, true) ~= nil
end

local function fresh()
    package.loaded.sdc_config = nil
    local cfg = require("sdc_config")
    cfg.load(config)
    return cfg
end

local A, B = string.rep("a", 32), string.rep("b", 32)

local cfg = fresh()
check(cfg.keys_path() == keys, "keys.ini sits beside config.ini")
check(read(config) ~= nil and read(keys) == nil, "first start: config.ini written, no keys file without a key")
check(not read(config):find("player_keys", 1, true) and not read(config):find("host_keys", 1, true)
    and not read(config):find("\nhost_id", 1, true), "config.ini has none of the three")

cfg.set("player_keys", "76561190000000001=" .. A)
cfg.set("host_keys", B .. "=" .. A)
cfg.set("host_id", B)
cfg.set("join_access", "list")
check(cfg.save() == true, "saved")
check(has(keys, "player_keys = 76561190000000001=" .. A) and has(keys, "host_keys = " .. B .. "=" .. A)
    and has(keys, "host_id = " .. B), "the three are in keys.ini")
check(not read(config):find(A, 1, true) and has(config, "join_access = list"), "and nowhere in config.ini")
check(not read(keys):find("join_access", 1, true), "keys.ini holds nothing else")

-- only what differs from the default is an active line; the rest follows a
-- newer version's defaults
check(has(config, "; friendly_fire = false") and not has(config, "friendly_fire = false"), "a default is written commented out")
cfg = fresh()
check(cfg.get("join_access") == "list" and cfg.get("friendly_fire") == false, "read back: the change and the default")
cfg.set("friendly_fire", true)
cfg.save()
cfg = fresh()
check(cfg.get("friendly_fire") == true and has(config, "friendly_fire = true"), "a changed switch is an active line")
cfg.set("friendly_fire", false)
cfg.save()
check(has(config, "; friendly_fire = false") and fresh().get("friendly_fire") == false, "set back: commented out again")
cfg = fresh()

-- an update unpacked over the mod: the archive's own config.ini
write(config, "; SDCoop settings\n; debug = true: a detailed log\ndebug = false\n")
cfg = fresh()
check(cfg.get("player_keys") == "76561190000000001=" .. A and cfg.get("host_keys") == B .. "=" .. A
    and cfg.get("host_id") == B, "after an update replaced config.ini: the keys are still there")
check(cfg.get("join_access") == "open", "(the other settings are the archive's)")

-- a newer version of the mod starts on the file of an older one
check(has(config, "; emote_wheel = true"), "the settings the file did not know are in it at once")
cfg.set("join_access", "list") cfg.set("debug", true) cfg.save()
local text = read(config)
fresh()
check(read(config) == text, "nothing new: the file is not touched")
write(config, (text:gsub("\n; emote_wheel = [^\n]*", "")) .. "\n; my note\n")
cfg = fresh()
check(has(config, "; emote_wheel = true") and has(config, "join_access = list") and has(config, "debug = true"),
    "one new setting: added, what the player set stays")
check(cfg.get("join_access") == "list" and cfg.get("debug") == true and cfg.get("emote_wheel") == true, "and it all counts")

-- config.ini deleted by hand: writing the defaults must not empty the keys
os.remove(config)
cfg = fresh()
check(cfg.get("player_keys") == "76561190000000001=" .. A and has(keys, "player_keys = 76561190000000001=" .. A),
    "config.ini gone: the keys survive the defaults")

-- a cleared key is cleared in the file too
cfg.set("player_keys", "")
cfg.set("host_keys", "")
cfg.set("host_id", "")
cfg.save()
check(has(keys, "player_keys = ") and not read(keys):find(A, 1, true), "cleared keys are cleared in keys.ini")

-- a line for them in config.ini counts for nothing
write(config, "player_keys = 1=" .. A .. "\n")
os.remove(keys)
cfg = fresh()
check(cfg.get("player_keys") == "", "a key line in config.ini is not read")

-- a settings file by another name holds everything
local other = tmp .. "_other.cfg"
package.loaded.sdc_config = nil
cfg = require("sdc_config")
cfg.load(other)
cfg.set("player_keys", "n:x=" .. A)
cfg.save()
check(cfg.keys_path() == nil and has(other, "player_keys = n:x=" .. A), "another name: one file for all")

os.remove(config)
os.remove(keys)
os.remove(other)
real_print(string.format("%d passed, %d failed", passes, fails))
os.exit(fails == 0 and 0 or 1)
