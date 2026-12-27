-- Mock harness: the version warning (sdc_ui UI.gate_* / VG) and what the
-- host is told. Another version of the mod on the other side is not a toast:
-- the join stops at a warning the player answers. Real sdc_ui / sdc_notice /
-- sdc_uitext / sdc_i18n / sdc_config / sdc_log / sdc_persist; stub UMG
-- widgets, engine and session (the version messages are said the way
-- sdc_session says them on the first HELLO).
--   1. the same version: no warning
--   2. this player's mod is older: on the join cover, both numbers, Update
--      (the download page) / Continue / Disconnect; the cover waits for the
--      answer past "Ready"; nothing is toasted
--   3. the host's mod is older: no Update, Continue / Disconnect
--   4. a version that cannot be compared: "different", Update offered
--   5. the connection ends while it is open
--   6. closed with Esc / the menu key: a major notice that stays
--   7. join_cover = false: the same block as a dialog
--   8. the cover's timeout, a level change (widgets rebuilt), the death screen
--   9. clicks (polled)
--  10. asked before a Steam join (the friends list knows the version)
--  11. the host: a lasting notice for a joining player's other version
--  12. the menu not built; English; every string in both languages
-- usage: lua mock_version_gate.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path
table.insert(package.searchers, 1, function(name)
    if name == "sdc_steamlink" then return function() error("sdc_steamlink: not loaded in this test") end end
end)

local fails, nchecks = 0, 0
local function check(cond, what)
    nchecks = nchecks + 1
    if cond then io.write("  ok   ", what, "\n") else io.write("  FAIL ", what, "\n"); fails = fails + 1 end
end

-- log lines (sdc_log prints each one)
local LOGS = {}
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    LOGS[#LOGS + 1] = table.concat(parts, "\t")
end
local function mark() return #LOGS end
local function logged(pat, from)
    for i = (from or 0) + 1, #LOGS do if LOGS[i]:find(pat, 1, true) then return LOGS[i] end end
    return nil
end

-- time: os.clock drives the cover, os.time the session stamps
local CLK, NOW = 100.0, 5000000
os.clock = function() return CLK end
local real_time = os.time
os.time = function(t) if t then return real_time(t) end return NOW end
local function advance(s) CLK = CLK + s; NOW = NOW + math.floor(s) end

-- ------------------------------------------------------------ UMG stubs
FName = function(s) return { name = s, ToString = function() return s end } end
FText = function(s) return s end
local function autostruct()
    return setmetatable({}, { __index = function(t, k) local s = autostruct(); rawset(t, k, s); return s end })
end
local widget_mt
local function make_widget(class)
    return setmetatable({ _class = class, _children = {}, _text = "" }, widget_mt)
end
local STRUCT_PROPS = { Font = true, WidgetStyle = true, Background = true }
widget_mt = {
    __index = function(t, k)
        if STRUCT_PROPS[k] then local s = autostruct(); rawset(t, k, s); return s end
        if k == "IsValid" then return function() return true end end
        if k == "SetText" then return function(self, s) self._text = s end end
        if k == "SetVisibility" then return function(self, v) self._vis = v end end
        if k == "SetRenderOpacity" then return function(self, a) self._alpha = a end end
        if k == "SetBrushColor" then return function(self, c) self._color = c end end
        if k == "IsHovered" then return function(self) return self._hov == true end end
        if k == "IsPressed" then return function(self) return self._press == true end end
        if k == "IsInViewport" then return function() return true end end
        if k:find("^AddChild") or k == "SetContent" then
            return function(self, c) self._children[#self._children + 1] = c; return make_widget("Slot") end
        end
        return function() return nil end
    end,
}
local classes = {}
StaticConstructObject = function(cls) return make_widget(cls and cls.name or "?") end
StaticFindObject = function() return nil end
FindFirstOf = function() return nil end

-- ------------------------------------------------------------ engine stub
local W = { pc = nil, pawn = nil, pending = false, esc = false, enter = false }
local function mkpc(name, role)
    return { _name = name, _role = role, IsValid = function() return true end,
             IsInputKeyDown = function(_, k)
                 return (W.esc and k.KeyName.name == "Escape") or (W.enter and k.KeyName.name == "Enter")
             end }
end
local function mkpawn() return { _name = "BP_PlayerCharacter_C_1", _class = "BP_PlayerCharacter_C", ["PlayerDead?"] = false } end
local noop = function() return nil end
local culture_lib = { GetCurrentCulture = function() return "en" end, IsValid = function() return true end }
local ksl = { GetDefaultLanguage = function() return "ru-RU" end, IsValid = function() return true end,
              ConvertToAbsolutePath = function(_, rel) return "C:/Games/" .. rel end,
              LaunchURL = function(_, u) if W.no_browser then error("no browser") end W.launched[#W.launched + 1] = u end }
W.launched = {}
local ue = setmetatable({
    ROLE_SIMULATED = 1, ROLE_AUTONOMOUS = 2, ROLE_AUTHORITY = 3,
    valid = function(o) return type(o) == "table" end,
    try = function(fn, ...) local okk, v = pcall(fn, ...); if okk then return v end end,
    str = function(v) if v == nil then return "" end return type(v) == "table" and (v.name or "") or tostring(v) end,
    name = function(o) return o and (o._name or "Obj") or "<none>" end,
    short = function(o) return o and (o._name or "Obj") or "<none>" end,
    path = function() return "/Game/Fonts/Test.Test" end,
    class_name = function(o) return o and o._class or "" end,
    prop = function(o, k) return o and rawget(o, k) end,
    set_prop = function(o, k, v) if o then rawset(o, k, v) end return true end,
    role = function(a) return a and a._role end,
    find_object = function(p)
        local short = p:match("^/Script/UMG%.(.+)$")
        if short then classes[short] = classes[short] or { name = short, IsValid = function() return true end }; return classes[short] end
        if p:find("KismetInternationalizationLibrary", 1, true) then return culture_lib end
        return nil
    end,
    find_first = noop, find_all = function() return {} end,
    ksl = function() return ksl end,
    game_instance = function() return { IsValid = function() return true end } end,
    local_pc = function() return W.pc end,
    local_pawn = function() return W.pc and W.pawn or nil end,
    pawn_of = function(pc) if pc ~= nil and pc == W.pc then return W.pawn end return nil end,
    ping_ms = function() return 42 end,
    in_main_menu = function() return W.pawn == nil end,
    map_name = function() return "PersistentLevel" end,
    widget_lib = function() return W.wbl end,
    has_pending_connection = function() return W.pending end,
    pending_connection_live = function() return W.pending end,
    delay = noop, every = noop,
}, { __index = function() return noop end })
package.loaded["sdc_ue"] = ue

local session = {
    VERSION = "0.12.7",
    state = { role = "standalone", remote = {}, remote_pcs = {}, join = { target = nil, started_at = 0, attempts = 0 } },
    world_reset_hooks = {}, ui_hooks = {},
    join = noop, disconnect = function() W.disconnects = (W.disconnects or 0) + 1 end, host_on_next_load = noop, start_fresh_server = noop, request_respawn = noop,
    roster = function() return {} end,
}
package.loaded["sdc_session"] = session
package.loaded["sdc_widgets"] = { child = noop, first_text = noop, game_window_open = function() return false end }

-- the real sdc_persist (client side driven by the host's messages)
local handlers = {}
package.loaded["sdc_net"] = { on = function(k, f) handlers[k] = f end, send_to_host = function() return true end,
    send_to = noop }
package.loaded["sdc_poimarks"] = { install = noop, status = function() return "" end }

local log = require("sdc_log")
local cfg = require("sdc_config")
local i18n = require("sdc_i18n")
local persist = require("sdc_persist")
persist.install(session.state)
local UI = require("sdc_ui")
local JC = UI._jc
local T = i18n.T

local function tick() UI.join_cover_tick(); return UI.join_cover_model() end
local function vis(w) return w and w._vis end
-- a new connection as sdc_session.on_role_change makes it
local function connect()
    session.state.role = "client"
    session.state.client = { connected_at = NOW, host_name = nil }
    persist.tick()   -- sdc_persist binds its client state to this connection (no character yet)
end
local function leave()
    session.state.role = "standalone"
    session.state.client = nil
    W.pawn, W.pending, W.esc = nil, false, false
    W.pc = mkpc("PC_menu_" .. NOW, 3)
    tick()
end
local gen_n = 0
local function verdict(kind)
    gen_n = gen_n + 1
    local g = "g" .. gen_n
    if kind == "restore" then handlers.PSSET({ g, "", "", "", "inv" }) else handlers.PSFRESH({ g, "1" }) end
    return g
end

local notice = require("sdc_notice")
local util = require("sdc_util")
local VG = UI._vg
UI.mod_dir = "ue4ss/Mods/SDCoop"
local game_got = {}
log.toast_sink = function(text) game_got[#game_got + 1] = text end
local errors = {}
local real_err = log.err
log.err = function(msg, ...) errors[#errors + 1] = string.format(tostring(msg), ...); real_err(msg, ...) end
W.wbl = { SetInputMode_GameAndUIEx = function() W.ui_mode = true end, SetInputMode_GameOnly = function() W.ui_mode = false end }
ue.in_main_menu = function() return false end   -- the cursor is the mod's to show (in the menu the game has it)

-- the host's first HELLO as sdc_session handles it on a client
local function hello(theirs, name)
    local cs = session.state.client
    cs.host_version, cs.host_name = theirs, name or "Alice"
    if theirs == session.VERSION then return end
    local c = util.version_cmp(theirs, session.VERSION)
    if c == 1 then log.say("ver_you_old_client", "warn", 14, session.VERSION, theirs)
    elseif c == -1 then log.say("ver_host_old", "warn", 14, theirs, session.VERSION)
    else log.say("host_version", "warn", 10, theirs, session.VERSION) end
end
-- an IP join up to the host's world (this player's controller is there, no character yet)
local function join_world()
    JC.s = nil
    leave()
    notice.reset()
    game_got = {}
    session.state.join.started_at, session.state.join.target, session.state.join.via = NOW + 1, "10.0.0.5:7777", "ip"
    W.pending = true
    tick()
    connect()
    W.pending = false
    W.pc = mkpc("PC_client_" .. NOW, 2)
    return tick()
end
-- the character arrives and the host restores it
local function to_ready()
    W.pawn = mkpawn()
    tick()
    local g = verdict("restore")
    tick()
    handlers.PSDONE({ g, "12", "2" })
    return tick()
end
local function ids(gm)
    local t = {}
    for _, b in ipairs(gm.buttons) do t[#t + 1] = b.id .. (b.primary and "*" or "") end
    return table.concat(t, " ")
end
local gate = UI.version_gate_model

W.pc = mkpc("PC_menu", 3)
check(pcall(UI.build), "UI.build runs")
check(UI.gw ~= nil and UI.gw.root ~= nil and vis(UI.gw.root) == 1, "the warning's widgets built, collapsed")

-- ---------------------------------------------------------------- 1. the same version
local m = join_world()
check(m.visible and m.stage == "pawn", "joined: the cover waits for the character")
hello(session.VERSION)
m = tick()
check(gate() == nil and not m.gate and VG.s == nil and #notice.pending() == 0, "the same version: no warning, no notice")
m = to_ready()
check(JC.s.finished == "done" and m.text == "Готово", "and the join ends as always")

-- ---------------------------------------------------------------- 2. this player's mod is older
m = join_world()
local lm = mark()
hello("0.12.9")
check(#game_got == 0, "no toast for it")
tick()
local gm = gate()
check(gm ~= nil and gm.mode == "cover" and gm.side == "you" and not gm.pre, "the host is newer: the warning, on the join cover")
check(gm.title == "Версии мода не совпадают" and gm.who == "У вас устаревшая версия мода", "it says whose mod is old: " .. tostring(gm.who))
check(gm.mine.label == "У вас" and gm.mine.version == "0.12.7" and gm.mine.old == true and gm.mine.tag == "нужно обновить"
    and gm.theirs.label == "У хоста Alice" and gm.theirs.version == "0.12.9" and not gm.theirs.old and gm.theirs.tag == "новее",
    "both numbers, the old one marked")
check(gm.body:find("возможны ошибки", 1, true) and gm.body:find("пропадают предметы", 1, true), "what can go wrong: " .. gm.body)
check(ids(gm) == "update* continue leave" and gm.buttons[1].text == "Скачать обновление" and gm.buttons[2].text == "Всё равно играть"
    and gm.buttons[3].text == "Отключиться", "Update (the main one), Continue, Disconnect: " .. ids(gm))
check(gm.under == T("vg_under_load") and gm.keys:find("Enter", 1, true) and gm.keys:find("F7", 1, true),
    "what the join does meanwhile, and the keys: " .. tostring(gm.under))
check(gm.world == "Мир игрока Alice" and #gm.steps == 4, "the world's name and the join's steps stay in sight")
check(logged("ui: version warning shown (you: mine 0.12.7, the host's 0.12.9)", lm), "log line")
m = tick()
check(m.visible and m.gate == true, "the cover is the warning's background")
check(vis(UI.gw.root) == 0 and vis(UI.jc_root) == 0 and vis(UI.jc_col) == 1, "widgets: the warning shown, the cover's own lines hidden")
check(UI.gw.title._text == gm.who and UI.gw.vers[1].ver._text == "0.12.7" and UI.gw.vers[2].ver._text == "0.12.9"
    and UI.gw.btns.update.text._text == "Скачать обновление" and UI.gw.btns.continue.text._text == "Всё равно играть"
    and UI.gw.body._text == gm.body, "widgets: texts")
check(vis(UI.gw.btns.update.box) ~= 1 and vis(UI.gw.btns.leave.box) ~= 1, "three buttons shown")
check(W.ui_mode == true and W.pc.bShowMouseCursor == true, "the mouse: cursor on, UI input")
-- the join goes on under it, and the cover does not go away at "Ready"
W.pawn = mkpawn()
tick()
check(gate().under == T("vg_under_pawn") and gate().pawn == true, "the character arrived: the warning says it stands in the world unseen")
m = to_ready()
check(JC.s.finished == "done" and m.visible and m.gate, "Ready under the warning: the cover stays")
check(gate().under == T("vg_under_ready"), "it says the game shows once answered")
advance(5)
UI.frame_tick()
m = tick()
check(m.visible and vis(UI.jc_root) == 0 and (UI.jc_root._alpha or 1) == 1 and vis(UI.gw.root) == 0, "5 s later: no fade, still there")
-- held under the cover: an ordinary notice waits, it is not drawn behind the warning
UI.slow_tick()
log.toast("Задание отмечено на карте", "info", 6, "quest pinned")
check(#game_got == 0 and #notice.held == 2, "ordinary notices meanwhile (the restored inventory, a quest): held")
-- Update: the download page; the choice stays
UI.gate_update()
check(W.launched[#W.launched] == "https://github.com/Chepchek/SurrounDead-Coop/releases/latest", "Update opens the releases page: " .. tostring(W.launched[#W.launched]))
check(gate() ~= nil and gate().note == T("vg_update_opened") and gate().note:find("закрытой игре", 1, true), "the warning stays and says how to install")
W.no_browser = true
UI.gate_update()
check(gate().note == T("vg_update_failed") and gate().note:find("github.com/Chepchek/SurrounDead-Coop/releases", 1, true),
    "no browser: the address in words")
W.no_browser = nil
-- Continue
lm = mark()
UI.gate_continue()
check(gate() == nil and VG.s == nil and W.disconnects == nil, "Continue: the warning is gone, still connected")
check(logged("ui: version warning continue", lm), "log line")
m = tick()
check(vis(UI.gw.root) == 1 and not m.gate, "widgets: collapsed; the cover is its own again")
advance(3)
UI.frame_tick()
m = tick()
check(not m.visible and vis(UI.jc_root) == 1, "the cover fades as after any join")
UI.slow_tick()
check(#notice.pending() == 0, "answered: no notice left to acknowledge")
local hist = notice.history(5)
local in_hist = false
for _, it in ipairs(hist) do if it.key == "ver_you_old_client" and it.text:find("0.12.9", 1, true) then in_hist = true end end
check(in_hist, "but it is in the history")
check(#game_got == 2 and game_got[2] == "Задание отмечено на карте", "the held notices come once the screen is free")
check(W.pc.bShowMouseCursor == false and W.ui_mode == false, "the mouse is the game's again")

-- ---------------------------------------------------------------- 3. the host's mod is older
m = join_world()
hello("0.12.6", "Борис")
gm = gate()
check(gm.side == "host" and gm.who == "У хоста устаревшая версия мода" and gm.theirs.old == true and not gm.mine.old
    and gm.theirs.label == "У хоста Борис" and gm.theirs.tag == "хосту нужно обновить", "the host is older: said so")
check(ids(gm) == "continue* leave", "no Update (nothing for this player to update): " .. ids(gm))
check(gm.body:find("Попросите хоста обновить", 1, true), "what to do: " .. gm.body)
tick()
check(vis(UI.gw.btns.update.box) == 1 and UI.gw.btns.update.rec.on == false, "widgets: no Update button, not polled")
W.disconnects = nil
UI.gate_leave()
check(W.disconnects == 1 and gate() == nil, "Disconnect: leaves the host's world")
check(#notice.pending() == 0, "nothing to acknowledge after leaving")
leave()

-- ---------------------------------------------------------------- 4. a version that cannot be compared
m = join_world()
hello("dev")
gm = gate()
check(gm.side == "diff" and gm.who == "У вас и у хоста разные версии мода" and gm.theirs.version == "dev"
    and gm.mine.tag == "другая" and not gm.mine.old and not gm.theirs.old, "unreadable version: 'different', nobody blamed")
check(ids(gm) == "update continue* leave", "Update offered, Continue the main one: " .. ids(gm))
check(gm.body:find("понять не удалось", 1, true), "the text says it could not tell")
session.state.client.host_version = nil
check(pcall(gate) and pcall(UI.gate_render), "no version at all: still draws")

-- ---------------------------------------------------------------- 5. the connection ends while it is open
lm = mark()
leave()
check(gate() == nil and VG.s == nil, "the connection is over: the warning goes with it")
check(logged("ui: version warning lost", lm), "log line")
check(#notice.pending() == 0, "not kept as something to acknowledge")
check(vis(UI.gw.root) == 1 and W.ui_mode == false, "widgets collapsed, input back")
-- the host refuses / the connection fails while it is open: the cover shows why
m = join_world()
hello("0.12.9")
log.say("connection_lost", "warn", 8)
m = UI.join_cover_model()
check(gate() == nil and JC.s.finished == "failed" and m.visible and not m.gate and m.text ~= "", "a lost connection: the error on the cover, no warning over it")
JC.dismiss("test")
leave()

-- ---------------------------------------------------------------- 6. closed with Esc / the menu key
m = join_world()
hello("0.12.9")
lm = mark()
UI.on_menu_key()
m = tick()
check(gate() == nil and JC.s.finished == "key" and not m.visible, "the menu key: the warning and the cover go (the player is never held)")
local pend = notice.pending()
check(#pend == 1 and pend[1].key == "ver_you_old_client" and pend[1].action == "update" and pend[1].text:find("0.12.9", 1, true),
    "it stays as a major notice with the way to update")
check(UI.open and UI.attention_model().visible and UI.attention_model().action == "update", "the panel that opened shows it, with Update")
UI.set_open(false)
local nm = UI.notice_model()
check(#nm.cards == 1 and nm.cards[1].text == pend[1].text, "and over the game as a card")
advance(notice.CARD_S + 5)
nm = UI.notice_model()
check(#nm.cards == 0 and nm.chip ~= nil, "later: one compact line, never gone by itself")
advance(600)
notice.tick()
check(#notice.pending() == 1, "ten minutes later: still there")
UI.set_open(true)
UI.on_notice_action()
check(W.launched[#W.launched] == "https://github.com/Chepchek/SurrounDead-Coop/releases/latest", "its Update button opens the releases page")
UI.on_ack()
check(#notice.pending() == 0, "«Понятно»: acknowledged")
UI.set_open(false)
leave()
-- Esc (polled each frame); a key held when the warning came up does not count
m = join_world()
W.esc = true
hello("0.12.9")
UI.frame_tick()
check(gate() ~= nil, "Esc held from before: not taken as an answer")
W.esc = false
UI.frame_tick()
W.esc = true
UI.frame_tick()
W.esc = false
m = tick()
check(gate() == nil and #notice.pending() == 1 and not m.visible, "Esc: closed, kept as a notice")
notice.ack_all("test")
leave()

-- ---------------------------------------------------------------- 7. join_cover = false
cfg.set("join_cover", false)
JC.s = nil
leave()
notice.reset()
game_got = {}
connect()
W.pc = mkpc("PC_client_nocover", 2)
W.pawn = mkpawn()
tick()
hello("0.12.9")
gm = gate()
check(JC.s == nil and gm ~= nil and gm.mode == "dialog" and gm.side == "you" and #gm.steps == 0 and gm.world == nil,
    "cover off: the same warning as a dialog (it is not lost)")
check(#game_got == 0 and ids(gm) == "update* continue leave", "no toast; the same buttons")
tick()
check(vis(UI.gw.root) == 0 and vis(UI.jc_root) == 1 and UI.gw.root._color ~= nil, "widgets: the dialog over a shade, no cover")
check(W.pc.bShowMouseCursor == true, "the mouse works")
UI.frame_tick()
W.enter = true
UI.frame_tick()
W.enter = false
check(gate() == nil and W.disconnects == 1, "Enter: Continue")
tick()
check(vis(UI.gw.root) == 1 and W.pc.bShowMouseCursor == false, "closed, the game has its input back")
cfg.set("join_cover", true)
leave()

-- ---------------------------------------------------------------- 8. timeout, level change, death
m = join_world()
hello("0.12.9")
advance(61)
m = tick()
check(JC.s.finished == "timeout" and m.visible and m.gate and gate() ~= nil, "the cover's minute passed: the warning keeps it up")
local tn = 0
for _, it in ipairs(notice.pending()) do if it.key == "jc_timeout_pawn" then tn = tn + 1 end end
check(tn == 1, "what was not ready is a notice of its own")
UI.gate_continue()
m = tick()
check(not m.visible and gate() == nil, "Continue: the game shows")
notice.ack_all("test")
leave()
-- the level changes under it (the widget dies): rebuilt with the warning on
m = join_world()
hello("0.12.9")
tick()
UI.forget_world("loadmap")
check(UI.gw == nil and VG.s ~= nil, "a level change: widget refs dropped, the warning kept")
W.pc = mkpc("PC_client_again", 2)
W.ui_mode = false
UI.frame_tick()
tick()
check(UI.gw ~= nil and vis(UI.gw.root) == 0 and UI.gw.vers[2].ver._text == "0.12.9", "rebuilt: shown again")
UI.slow_tick()
check(W.pc.bShowMouseCursor == true, "the new controller gets the cursor (4 Hz check)")
-- the character died under it: the death screen is not hidden
W.pawn = mkpawn()
W.pawn["PlayerDead?"] = true
m = tick()
m = tick()
check(gate() == nil and not m.visible and #notice.pending() >= 1, "own character dead: the warning steps aside to a notice")
notice.ack_all("test")
W.pawn = nil
leave()

-- ---------------------------------------------------------------- 9. clicks
m = join_world()
hello("0.12.9")
tick()
local function click(rec)
    rec.w._hov, rec.w._press = true, true
    UI.frame_tick()
    rec.w._press = false
    UI.frame_tick()
    rec.w._hov = false
end
local n_l = #W.launched
click(UI.gw.btns.update.rec)
check(#W.launched == n_l + 1 and gate() ~= nil, "a click on Update (the panel closed: polled by the warning itself)")
click(UI.gw.btns.continue.rec)
check(gate() == nil, "a click on Continue")
hello("0.12.9")
W.disconnects = nil
tick()
click(UI.gw.btns.leave.rec)
check(gate() == nil and W.disconnects == 1, "a click on Disconnect")
leave()
for _, b in ipairs(UI.buttons) do
    if b == UI.gw.btns.update.rec or b == UI.gw.btns.continue.rec then check(false, "the warning's buttons are not in the panel's list") end
end

-- ---------------------------------------------------------------- 10. asked before a Steam join
notice.reset()
local went = 0
local go = function() went = went + 1 end
check(UI.gate_ask({ name = "Alice", version = session.VERSION }, go) == false and gate() == nil, "the same version: not asked")
check(UI.gate_ask({ name = "Alice" }, go) == false and UI.gate_ask({ name = "Alice", version = "" }, go) == false,
    "version unknown: not asked (the HELLO will tell)")
UI.set_open(true)
check(UI.gate_ask({ name = "Alice", version = "0.13.0" }, go) == true, "a friend with a newer mod: asked")
gm = gate()
check(gm.pre and gm.mode == "dialog" and gm.side == "you" and gm.theirs.version == "0.13.0" and gm.under == nil,
    "before the join: a dialog, nothing joined yet")
check(ids(gm) == "update* continue leave" and gm.buttons[2].text == "Подключиться всё равно" and gm.buttons[3].text == "Не подключаться"
    and gm.keys == "Esc: не подключаться.", "its buttons: " .. gm.buttons[2].text .. " / " .. gm.buttons[3].text)
check(went == 0 and not UI.open, "the panel steps aside (it draws above the warning)")
UI.gate_leave()
check(gate() == nil and went == 0 and W.disconnects == 1 and UI.open and #notice.pending() == 0,
    "«Не подключаться»: nothing joined, nothing left behind, the panel is back")
UI.gate_ask({ name = "Alice", version = "0.13.0" }, go)
W.enter = true
UI.frame_tick()
W.enter = false
check(gate() ~= nil and went == 0, "Enter does not join by accident before a join")
W.esc = true
UI.frame_tick()
W.esc = false
check(gate() == nil and went == 0, "Esc: don't join")
UI.gate_ask({ name = "Alice", version = "0.13.0" }, go)
UI.gate_continue()
check(gate() == nil and went == 1 and not UI.open, "«Подключиться всё равно»: the join starts")
-- the HELLO of that join does not ask again
JC.s = nil
connect()
W.pc = mkpc("PC_client_steam", 2)
tick()
hello("0.13.0")
check(gate() == nil and #game_got == 0, "answered before the join: the HELLO does not ask again, no toast")
in_hist = false
for _, it in ipairs(notice.history(5)) do if it.key == "ver_you_old_client" then in_hist = true end end
check(in_hist and #notice.pending() == 0, "kept in the history only")
leave()
-- another host than the one answered for: asked
m = join_world()
hello("0.14.0")
check(gate() ~= nil and gate().theirs.version == "0.14.0", "another version than the one answered for: asked")
UI.gate_continue()
leave()
check(UI.gate_ask({ name = "Old", version = "0.12.0" }, go) and gate().side == "host" and ids(gate()) == "continue* leave",
    "a friend with an older mod: no Update")
UI.gate_leave()
UI.set_open(false)

-- ---------------------------------------------------------------- 11. the host
JC.s = nil
notice.reset()
game_got = {}
session.state.role, session.state.client = "host", nil
W.pc = mkpc("PC_host", 3)
W.pawn = mkpawn()
tick()
log.say("ver_peer_old", "warn", 14, "Bob", "0.12.5", session.VERSION)
check(gate() == nil and #game_got == 0, "host: a joining player's old mod is not a toast, and no dialog stops the host")
pend = notice.pending()
check(#pend == 1 and pend[1].text:find("Bob", 1, true) and pend[1].text:find("0.12.5", 1, true) and pend[1].action == nil,
    "a lasting notice names the player and both versions: " .. tostring(pend[1] and pend[1].text))
log.say("ver_peer_old", "warn", 14, "Bob", "0.12.5", session.VERSION)
check(#notice.pending() == 1, "Bob joins again: still one")
log.say("ver_peer_old", "warn", 14, "Dana", "0.12.4", session.VERSION)
check(#notice.pending() == 2, "another player: its own notice")
log.say("ver_you_old_host", "warn", 14, session.VERSION, "Eve", "0.13.0")
pend = notice.pending()
check(#pend == 3 and pend[1].action == "update" and pend[1].text:find("Eve", 1, true), "the host's own mod is the old one: with Update")
log.say("peer_version", "warn", 10, "Gleb", "dev", session.VERSION)
check(#notice.pending() == 4, "a version that cannot be compared: a notice too")
nm = UI.notice_model()
check(#nm.cards == 2 and nm.chip ~= nil and nm.chip.text:find("2", 1, true), "over the game: two cards and a line for the rest")
advance(notice.CARD_S + 1)
UI.set_open(true)
local am = UI.attention_model()
check(am.visible and am.more == 3, "the panel: one at a time, three more")
UI.on_ack_all()
check(#notice.pending() == 0, "«Понятно, все»")
UI.set_open(false)
session.state.role = "standalone"

-- ---------------------------------------------------------------- 12. no menu; English; strings
UI.disabled = true
connect()
hello("0.12.9")
check(gate() == nil and #game_got >= 1 and game_got[#game_got]:find("0.12.9", 1, true), "the menu not built: the old toast, nothing is lost")
UI.disabled = false
leave()
cfg.set("language", "en")
m = join_world()
hello("0.12.9")
gm = gate()
local cyr = {}
for _, sv in ipairs({ gm.title, gm.who, gm.mine.label, gm.mine.tag, gm.theirs.label, gm.theirs.tag, gm.body, gm.under, gm.keys,
                      gm.buttons[1].text, gm.buttons[2].text, gm.buttons[3].text }) do
    if sv:find("[\208\209]") then cyr[#cyr + 1] = sv end
end
check(#cyr == 0 and gm.title == "The mod versions don't match" and gm.buttons[1].text == "Download the update" and gm.buttons[2].text == "Play anyway"
    and gm.buttons[3].text == "Disconnect", "English: " .. table.concat(cyr, " | "))
UI.gate_leave()
leave()
cfg.set("language", "auto")
local missing = {}
for k in pairs(i18n.STR.ru) do
    if (k:find("^vg_") or k:find("^nt_")) and not i18n.STR.en[k] then missing[#missing + 1] = k end
end
for k in pairs(i18n.STR.en) do
    if (k:find("^vg_") or k:find("^nt_")) and not i18n.STR.ru[k] then missing[#missing + 1] = k end
end
check(#missing == 0, "every warning / notice string in RU and EN: " .. table.concat(missing, ","))
for key in pairs(UI.gate_keys) do
    check(log.TEXT[key] ~= nil and notice.MAJOR[key] ~= nil, "the session's message " .. key .. ": a text, and major when the warning is closed")
end
check(#errors == 0, "no log errors: " .. table.concat(errors, " | "))

io.write(nchecks, " checks, ", fails == 0 and "ALL OK" or (fails .. " FAILED"), "\n")
os.exit(fails == 0 and 0 or 1)
