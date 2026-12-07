-- Mock test: who a player is (sdc_admin). The SteamID and name a client says
-- it has can be made up, so every client keeps a key per host and the host
-- remembers the keys of those it let in. Here: a listed friend proves it once
-- (password or the host's Allow, or Steam itself), a claim with another key is
-- always the host's to decide, a ban holds the key, and the client's side of
-- HOSTID / IDKEY.
-- usage: lua mock_access_keys.lua <scripts dir>
local dir = arg[1] or "."
package.path = dir .. "/?.lua;" .. package.path

local fails, checks = 0, 0
local function check(cond, what)
    checks = checks + 1
    if cond then io.write("  ok   ", what, "\n") else io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end
local real_print = print
print = function() end

FName = function(s) return s end
FText = function(s) return s end
RegisterHook = function() return 1, 2 end
RegisterConsoleCommandHandler = function() end

local NOW = 500000
local real_time = os.time
os.time = function(t) if t then return real_time(t) end return NOW end

local sent, handlers = {}, {}
package.loaded["sdc_net"] = {
    on = function(kind, fn) handlers[kind] = fn end,
    send_to = function(pc, kind, ...) sent[#sent + 1] = { to = pc.key, kind = kind, f = { ... } } return true end,
    send_to_host = function(kind, ...) sent[#sent + 1] = { to = "host", kind = kind, f = { ... } } return true end,
    broadcast = function() end,
}
local function count(kind, to)
    local n = 0
    for _, m in ipairs(sent) do if m.kind == kind and (to == nil or m.to == to) then n = n + 1 end end
    return n
end
local function last(kind, to)
    for i = #sent, 1, -1 do
        local m = sent[i]
        if m.kind == kind and (to == nil or m.to == to) then return m end
    end
    return { f = {} }
end
package.loaded["sdc_ue"] = {
    valid = function(o) return type(o) == "table" and not o.destroyed end,
    delay = function() end,
    exec = function() end,
    pawn_of = function() return nil end,
    prop = function() return nil end,
    find_object = function() return nil end,
}
local SIDS = {}
local id_soon = 0
package.loaded["sdc_persist"] = { steam_of = function(key) return SIDS[key] end, id_soon = function() id_soon = id_soon + 1 end }
local players = {}
package.loaded["sdc_players"] = players

local log = require("sdc_log")
local said = {}
log.say = function(key, kind, secs, ...) said[#said + 1] = { key = key, kind = kind, args = { ... } } end
local lines = {}
log.info = function(fmt, ...) lines[#lines + 1] = string.format(fmt, ...) end
log.warn = log.info
local function said_n(key)
    local n = 0
    for _, s in ipairs(said) do if s.key == key then n = n + 1 end end
    return n
end
local cfg = require("sdc_config")
cfg.save = function() return true end

local admin = require("sdc_admin")
local S = { role = "host", remote = {}, remote_pcs = {} }
admin.install(S)

local function key(c) return string.rep(c, 32) end
local function sid(n) return string.format("765611900000%05d", n) end
local n_idx = 0
-- a connection that shows key `k` (nil: none yet), then says who it is
local function join(conn, k)
    n_idx = n_idx + 1
    local pc = { key = conn, K2_DestroyActor = function() end }
    local r = { key = conn, pc = pc, index = n_idx, name = "Player " .. n_idx, hello = false, joined_at = NOW,
                spawned_once = false }
    S.remote[conn] = r
    if k then handlers.IDKEY({ k }, pc) end
    return r
end
local function fresh(mode, allowed)
    S.remote, sent, said, SIDS = {}, {}, {}, {}
    cfg.set("join_access", mode)
    cfg.set("allowed_players", allowed or "")
    cfg.set("banned_players", "")
    cfg.set("player_keys", "")
    cfg.set("join_password", "Сезам")
    admin._pw_reset()
end
local function keys() return cfg.get("player_keys") end

print("the key is asked for")
fresh("open")
local a = join("a")
check(admin.on_early_id(a, "Ann", sid(1)) == true and last("HOSTID", "a").f[1] == admin.host_id() and a.access == nil,
    "an id with no key: HOSTID, held")
check(#admin.host_id() == 32 and admin.host_id() == cfg.get("host_id"), "the host's number: made once, in config")
handlers.IDKEY({ key("a") }, a.pc)
check(admin.on_early_id(a, "Ann", sid(1)) == false and a.access == "ok", "with the key: open lets it in")
check(keys() == sid(1) .. "=" .. key("a"), "and remembers the key for the SteamID: " .. keys())
local b = join("b")
admin.on_early_id(b, "Ben", sid(2))
NOW = NOW + 6
check(admin.on_early_id(b, "Ben", sid(2)) == false and b.access == "ok" and not keys():find(sid(2), 1, true),
    "6 s without a key: decided without one, nothing remembered")
local junk = join("junk", "not a key")
check(junk.client_key == nil, "an IDKEY that is no key is not taken")

print("someone else's SteamID")
S.remote = {}
sent, said = {}, {}
local fake = join("fake", key("b"))
check(admin.on_early_id(fake, "Ann", sid(1)) == true and fake.access == "wait" and last("ACCESS", "fake").f[1] == "wait",
    "open, Ann's SteamID with another key: the host decides")
check(said_n("access_ask_id") == 1 and admin.waiting()[1].why == "id", "the host is told it is not proven")
check(admin.access_gate(fake) == false, "no character meanwhile")
admin.set_access_mode("open")
check(fake.access == "wait", "'open' again does not let it in by itself")
admin.deny("fake")
check(last("KICK", "fake").f[1] == "3" and not keys():find(key("b"), 1, true), "Deny: turned away, its key not kept")
S.remote = {}
local ann = join("ann", key("a"))
check(admin.on_early_id(ann, "Ann", sid(1)) == false, "Ann with the same key: in at once")
S.remote = {}
local laptop = join("laptop", key("c"))
admin.on_early_id(laptop, "Ann", sid(1))
admin.allow("laptop")
check(laptop.access == "ok" and keys():find(key("a") .. "," .. key("c"), 1, true),
    "Ann on another computer, the host allows: both keys kept: " .. keys())

print("password does not settle someone else's identity")
fresh("password", sid(1) .. ":Ann")
cfg.set("player_keys", sid(1) .. "=" .. key("a"))
local f2 = join("f2", key("b"))
check(admin.on_early_id(f2, "Ann", sid(1)) == true and f2.access == "wait" and count("ACCESS", "f2") == 1
    and last("ACCESS", "f2").f[1] == "wait", "listed Ann with another key: not asked the password, the host decides")
handlers.JPW({ "Сезам" }, f2.pc)
check(f2.access == "wait", "a password it was not asked for changes nothing")
local real = join("real", key("a"))
check(admin.on_early_id(real, "Ann", sid(1)) == false, "Ann herself: in, no password")

print("a friend on the list who never showed a key")
fresh("password", sid(3) .. ":Cat")
local c = join("c", key("c"))
check(admin.on_early_id(c, "Cat", sid(3)) == true and c.access == "pw", "password: asked once")
handlers.JPW({ "Сезам" }, c.pc)
check(c.access == "ok" and keys() == sid(3) .. "=" .. key("c"), "right: in, the key kept")
S.remote = {}
check(admin.on_early_id(join("c2", key("c")), "Cat", sid(3)) == false, "next time: in at once")
fresh("list", sid(4) .. ":Dee")
local d = join("d", key("d"))
check(admin.on_early_id(d, "Dee", sid(4)) == true and d.access == "wait" and admin.waiting()[1].why == "id",
    "invite only: the host is asked once")
admin.allow("d")
S.remote = {}
check(admin.on_early_id(join("d2", key("d")), "Dee", sid(4)) == false and keys() == sid(4) .. "=" .. key("d"),
    "after Allow: in at once")

print("Steam says who it is")
local PEERS = {}
package.loaded["sdc_steamlink"] = { peer_ping = function(s) return PEERS[s] end }
fresh("list", sid(5) .. ":Eli")
PEERS[sid(5)] = 30
local e = join("e", key("e"))
check(admin.on_early_id(e, "Eli", sid(5)) == false and e.access == "ok" and keys() == sid(5) .. "=" .. key("e"),
    "connected through the Steam link: in at once, the key kept")
SIDS.e = sid(5)
local e2 = join("e2", key("f"))
check(admin.on_early_id(e2, "Eli", sid(5)) == true and e2.access == "wait",
    "a second player saying the same SteamID meanwhile: not taken on Steam's word")
fresh("open")
cfg.set("player_keys", sid(5) .. "=" .. key("e"))
check(admin.on_early_id(join("e3", key("9")), "Eli", sid(5)) == false, "a reinstall, back through Steam: no question")
package.loaded["sdc_steamlink"] = nil

print("a name on the list without a SteamID")
fresh("list", "Gus")
cfg.set("player_keys", "n:gus=" .. key("a"))
check(admin.on_early_id(join("g", key("a")), "Gus", nil) == false, "Gus with the key: in")
S.remote = {}
local g2 = join("g2", key("b"))
check(admin.on_early_id(g2, "gus", nil) == true and g2.access == "wait", "someone calling themselves Gus: the host decides")

print("the host adds a refused player")
fresh("list")
local h = join("h", key("8"))
admin.on_early_id(h, "Hal", sid(8))
check(h.access == "refused", "not on the list: refused")
admin.list_add("Hal", sid(8))
check(keys() == sid(8) .. "=" .. key("8"), "Add to list: with the key it showed")
S.remote = {}
check(admin.on_early_id(join("h2", key("8")), "Hal", sid(8)) == false, "next time: in")

print("a ban holds the key")
fresh("open")
local x = join("x", key("1"))
admin.on_early_id(x, "Max", sid(9))
x.hello, x.name = true, "Max"
SIDS.x = sid(9)
admin.kick("x", true, "the host")
check(cfg.get("banned_players") == sid(9) .. ":Max" and keys():find(sid(9) .. "=" .. key("1"), 1, true), "Ban: the entry, the key with it")
S.remote, sent = {}, {}
local y = join("y", key("1"))
check(admin.on_early_id(y, "Newname", sid(10)) == true and last("KICK", "y").f[1] == "1",
    "back under another name and SteamID, the same key: banned")
admin.unban(sid(9))
S.remote = {}
check(admin.on_early_id(join("y2", key("1")), "Newname", sid(10)) == false, "unbanned: in again")

print("an impostor is not banned by the name it took")
fresh("open")
cfg.set("player_keys", sid(11) .. "=" .. key("a"))
local imp = join("imp", key("b"))
admin.on_early_id(imp, "Kim", sid(11))
imp.hello, imp.name = true, "Kim"
admin.kick("imp", true, "the host")
check(cfg.get("banned_players") == "" and imp.kicked and said_n("admin_ban_unproven") == 1 and keys() == sid(11) .. "=" .. key("a"),
    "Ban on an unproven claim: only turned away, Kim stays welcome")

print("keys kept")
fresh("open")
for n = 1, 6 do
    S.remote = {}
    local k = join("k" .. n, key(tostring(n)))
    admin.on_early_id(k, "Lee", sid(12))
    if k.access == "wait" then admin.allow("k" .. n) end
end
local kept = keys():match("=([%x,]+)")
check(kept == table.concat({ key("3"), key("4"), key("5"), key("6") }, ","), "four per player, the oldest dropped")
for _, l in ipairs(lines) do
    if l:find(key("6"), 1, true) then check(false, "a key in the log: " .. l) break end
end
local net_src = io.open(dir .. "/sdc_net.lua", "rb"):read("a")
check(net_src:find("M.SECRET = { JPW = true, IDKEY = true", 1, true) ~= nil, "sdc_net hides IDKEY in its log")

print("client")
S.role, S.client, sent = "client", {}, {}
cfg.set("host_keys", "")
admin.send_key()
check(count("IDKEY") == 0, "no HOSTID yet: nothing to show")
handlers.HOSTID({ key("d") })
check(S.client.host_id == key("d") and id_soon == 1, "HOSTID: noted, the id goes again at once")
admin.send_key()
local k1 = last("IDKEY", "host").f[1]
check(#k1 == 32 and k1:match("^%x+$") and cfg.get("host_keys") == key("d") .. "=" .. k1, "its key for this host: made, kept")
handlers.HOSTID({ key("d") })
check(id_soon == 1, "the same HOSTID again: nothing more")
S.client = {}
handlers.HOSTID({ key("d") })
admin.send_key()
check(last("IDKEY", "host").f[1] == k1, "the same host next time: the same key")
S.client = {}
handlers.HOSTID({ key("e") })
admin.send_key()
local k2 = last("IDKEY", "host").f[1]
check(k2 ~= k1 and #k2 == 32, "another host: another key")
handlers.HOSTID({ "zz" })
check(S.client.host_id == key("e"), "a number that is none is ignored")

print = real_print
print(string.format("access_keys: %d checks, %d failed", checks, fails))
print(fails == 0 and "ALL OK" or "FAILED")
os.exit(fails == 0 and 0 or 1)
