-- Mock harness: notices by weight (sdc_notice with the real sdc_log,
-- sdc_i18n, sdc_uitext; no widgets: tests/loadtest/logic_ui_i18n.lua and
-- mock_version_gate.lua cover how sdc_ui draws them).
--   1. an ordinary notice: a toast as before, kept in the history
--   2. a major one: not a toast; stays until acknowledged; said again = one
--   3. while the join cover hides the screen: ordinary ones wait
--   4. a wait ("live"): stays while it lasts
--   5. no usable widget: everything goes the old way, nothing is lost
--   6. the history's size; unanswered ones are never cut
--   7. what was silent before now says something (the texts, both
--      languages; the modules' reporting lines; an old peer ignores the new
--      keys)
-- usage: lua mock_notices.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path

local fails, nchecks = 0, 0
local function check(cond, what)
    nchecks = nchecks + 1
    if cond then io.write("  ok   ", what, "\n") else io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end
local LOGS = {}
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    LOGS[#LOGS + 1] = table.concat(parts, "\t")
end
local CLK = 50.0
os.clock = function() return CLK end

FName = function(s) return { name = s } end
FText = function(s) return s end
local noop = function() return nil end
package.loaded["sdc_ue"] = setmetatable({
    valid = function(o) return type(o) == "table" end,
    try = function(fn, ...) local okk, v = pcall(fn, ...); if okk then return v end end,
    str = function(v) return v == nil and "" or tostring(v) end,
    ksl = function() return { GetDefaultLanguage = function() return "ru-RU" end, IsValid = function() return true end } end,
    find_object = noop,
}, { __index = function() return noop end })

local log = require("sdc_log")
local cfg = require("sdc_config")
local i18n = require("sdc_i18n")
local N = require("sdc_notice")
local uitext = require("sdc_uitext")
cfg.set("language", "ru")

local got = {}
log.toast_sink = function(text, kind, seconds, class) got[#got + 1] = { text = text, kind = kind, seconds = seconds, class = class } end
local cover, usable = false, true
N.cover_up = function() return cover end
N.usable = function() return usable end
check(log.notice_hook == N.take, "sdc_notice hooks into sdc_log when it loads (before any widget)")

-- ---------------------------------------------------------------- 1. ordinary
log.say("player_joined", "ok", 6, "Bob")
check(#got == 1 and got[1].text == "Игрок Bob зашёл в мир." and got[1].kind == "ok", "an ordinary notice: the toast as before")
check(#N.list == 1 and N.list[1].level == "normal" and N.list[1].acked and #N.pending() == 0, "kept in the history, nothing to acknowledge")
log.toast("Задание отмечено на карте", "info", 6, "quest pinned")
check(#got == 2 and #N.history() == 2 and N.history()[1].text == "Задание отмечено на карте", "a literal toast too; the history's newest first")

-- another language: the history is said again in it (it used to stay mixed)
i18n.set("en"); N.retranslate()
check(N.list[1].text == "Bob joined." and N.list[2].text == "Quest marked on the map",
    "English: the history follows: " .. N.list[1].text .. " / " .. N.list[2].text)
i18n.set("ru"); N.retranslate()
check(N.list[1].text == "Игрок Bob зашёл в мир." and N.list[2].text == "Задание отмечено на карте", "and back to Russian")
check(#got == 2, "nothing is shown again")

-- ---------------------------------------------------------------- 2. major
-- (sdc_persist's own catalog entry; that module is not loaded here)
log.TEXT.persist_inv_failed = log.TEXT.persist_inv_failed
    or { "%s: the saved inventory could not be loaded (see UE4SS.log).", "%s: сохранённый инвентарь не загрузился (см. UE4SS.log)." }
local rev0 = N.rev
log.say("persist_inv_failed", "err", 8, "Bob")
check(#got == 2, "a major notice is not a toast")
local p = N.pending()
check(#p == 1 and p[1].level == "major" and p[1].key == "persist_inv_failed" and p[1].kind == "err" and p[1].action == "bug"
    and p[1].text:find("Bob", 1, true), "it waits to be acknowledged, with what can be done: " .. tostring(p[1] and p[1].text))
check(N.rev > rev0, "the renderers are told (rev)")
CLK = CLK + 3600
N.tick()
check(#N.pending() == 1, "an hour later: still there (it never expires)")
log.say("persist_inv_failed", "err", 8, "Bob")
check(#N.pending() == 1 and N.pending()[1].clock == CLK, "said again: one notice, shown afresh")
log.say("persist_inv_failed", "err", 8, "Dana")
check(#N.pending() == 2 and N.pending()[1].text:find("Dana", 1, true), "about another player: its own notice, the newest first")
check(N.ack(N.pending()[1], "read") == true and #N.pending() == 1 and N.pending()[1].text:find("Bob", 1, true), "acknowledged one by one")
check(N.ack_all("read") == 1 and #N.pending() == 0, "or all at once")
local h = N.history(2)
check(h[1].acked and h[1].how == "read" and h[1].level == "major", "the history remembers it was read")
-- a warning the join cover showed itself: the history only
log.notice_hook("Хост не отвечает", "warn", 8, "host_timeout", nil, true)
check(#N.pending() == 0 and N.history(1)[1].text == "Хост не отвечает" and #got == 2, "shown elsewhere (the cover): history only")
log.notice_hook("Подключение…", "info", 4, "connecting", nil, true)
check(N.history(1)[1].text == "Хост не отвечает", "its progress lines are not history")

-- ---------------------------------------------------------------- 3. under the join cover
cover = true
log.say("player_joined", "ok", 6, "Kate")
check(#got == 2 and #N.held == 1, "the cover hides the screen: an ordinary notice waits")
log.say("save_failed", "warn", 12)
check(#N.pending() == 1 and #N.held == 1, "a major one does not wait (drawn above the cover)")
N.tick()
check(#got == 2, "still covered: still waiting")
for n = 1, 12 do log.toast("line " .. n, "info", 6) end
check(#N.held == 8, "at most 8 wait (the newest)")
cover = false
N.tick()
check(#got == 10 and #N.held == 0 and got[#got].text == "line 12", "the cover is gone: they come out, in order")
N.ack_all("test")

-- ---------------------------------------------------------------- 4. a wait
local waiting = true
N.LIVE.test_wait = { check = function() return waiting end }
log.TEXT.test_wait = { "%s wants to join.", "%s хочет войти." }
log.say("test_wait", "info", 15, "Eve")
check(#got == 10 and #N.open("live") == 1 and N.open("live")[1].text == "Eve хочет войти.", "a wait is not a 15 s toast: it stays")
log.say("test_wait", "info", 15, "Gleb")
check(#N.open("live") == 1 and N.open("live")[1].text == "Gleb хочет войти.", "one line per wait: the latest words")
CLK = CLK + 100
N.tick()
check(#N.open("live") == 1, "100 s later, still waiting: still there")
check(#N.pending() == 0, "nothing to acknowledge for it")
waiting = false
N.tick()
check(#N.open("live") == 0 and N.history(1)[1].how == "over", "the wait is over: gone by itself")
N.LIVE.test_wait = nil

-- ---------------------------------------------------------------- 5. no usable widget
usable = false
log.say("save_failed", "warn", 12)
check(#got == 11 and got[11].text:find("НЕ сохранила", 1, true) and #N.pending() == 0, "no widget to hold it: the toast, as before")
usable = true
log.say("save_failed", "warn", 12)
log.say("persist_not_saved", "warn", 12, "Bob")
check(#N.pending() == 2 and #got == 11, "two pending")
usable = false
N.fallback()
check(#N.pending() == 0 and #got == 13 and got[12].seconds == 20, "the widget went away (disabled): what was pending goes out as long toasts")
check(N.history(1)[1].how == "toast", "the history says how it was shown")
usable = true
-- a hook that fails never eats the message
local real_take = N.take
log.notice_hook = function() error("boom") end
log.toast("still shown", "info", 6)
check(got[#got].text == "still shown", "a failing hook: the toast still comes")
log.notice_hook = real_take

-- ---------------------------------------------------------------- 6. the history's size
N.reset()
log.say("save_failed", "warn", 12)
for n = 1, N.HISTORY_MAX + 20 do log.toast("n" .. n, "info", 6) end
check(#N.list == N.HISTORY_MAX and #N.pending() == 1, "the history is bounded (" .. #N.list .. "); the unanswered one is never cut")
check(N.post(nil) == nil and N.post({ text = "" }) == nil and N.ack("nothing") == false, "bad input is refused")
N.reset()
check(#N.list == 0 and #N.held == 0, "reset")

-- ---------------------------------------------------------------- 7. what was silent before
local function count_fmt(s) return select(2, s:gsub("%%[sd]", "")) end
for _, key in ipairs({ "persist_inv_failed_you", "persist_not_saved", "persist_not_saved_you", "save_failed", "autosave_failed",
                       "save_new_slot", "jc_restore_unsure", "jc_timeout_load", "jc_timeout_pawn", "jc_timeout_items",
                       "no_host_channel", "startup_foreign_ue4ss", "ui_disabled" }) do
    local t = log.TEXT[key] or {}
    check(type(t[1]) == "string" and type(t[2]) == "string" and not t[1]:find("[\208\209]")
        and t[2]:find("[\208\209]") ~= nil and count_fmt(t[1]) == count_fmt(t[2]), key .. ": English and Russian, the same arguments")
    check(N.MAJOR[key] ~= nil, key .. ": major")
end
for key, e in pairs(N.MAJOR) do
    check(e.action == nil or e.action == "update" or e.action == "world" or e.action == "bug", key .. ": a known action")
end
cfg.set("language", "en")
log.say("persist_not_saved", "warn", 12, "Bob")
check(N.pending()[1].text:find("Bob's character is NOT being saved", 1, true), "English: " .. N.pending()[1].text)
cfg.set("language", "ru")
N.reset()
local function src(name)
    local f = assert(io.open(SCRIPTS .. "/" .. name, "rb"))
    local s = f:read("a"); f:close()
    return s
end
local persist, save, sess = src("sdc_persist.lua"), src("sdc_savecheck.lua"), src("sdc_session.lua")
check(persist:find('net.send_to(r.pc, "MSG", "persist_inv_failed_you")', 1, true), "sdc_persist: the player whose items failed to load is told too")
check(select(2, persist:gsub('log%.say%("persist_not_saved", "warn", 12', "")) == 2
    and select(2, persist:gsub('net%.send_to%(r%.pc, "MSG", "persist_not_saved_you"%)', "")) == 2,
    "sdc_persist: a character that is not saved is said to the host and to that player (both cases)")
check(persist:find('log.say("save_failed", "warn", 12)', 1, true), "sdc_persist: the game's failed save is said")
check(save:find('log.say("autosave_failed", "warn", 12)', 1, true) and save:find("ws.coop_fail_said", 1, true),
    "sdc_savecheck: a failed co-op autosave is said, once per run of failures")
check(save:find('log.say("save_new_slot", "warn", 10, name)', 1, true), "sdc_savecheck: the new slot's notice has a key (major)")
check(sess:find('log.say("no_host_channel", "warn", 12)', 1, true), "sdc_session: a host that never answers is said")
check(src("main.lua"):find('log.say("startup_foreign_ue4ss", "warn", 10, table.concat(found, ", "))', 1, true),
    "main.lua: the start-up warning goes through the catalog (kept until read)")
check(src("sdc_steam.lua"):find('"startup_restart")', 1, true), "sdc_steam: the restart notice has a key (major)")
-- a 0.12.6 peer gets the new MSG keys: its handler says only what its catalog has
check(sess:find('if f[1] and log.TEXT[f[1]] then log.say(f[1], "info", 6, f[2], f[3]) end', 1, true),
    "the MSG handler ignores a key it has no text for (an older peer is not broken by the new ones)")
-- this side: the host's MSG for this client becomes a major notice
log.say("persist_not_saved_you", "info", 6)
check(#N.pending() == 1 and N.pending()[1].key == "persist_not_saved_you", "a client told by the host: major whatever kind the message has")

io.write(nchecks, " checks, ", fails == 0 and "ALL OK" or (fails .. " FAILED"), "\n")
os.exit(fails == 0 and 0 or 1)
