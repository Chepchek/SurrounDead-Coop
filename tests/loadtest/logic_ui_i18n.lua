-- SDCoop: co-op panel + RU/EN checks (sdc_ui, sdc_i18n, sdc_log toast path).
--   lua logic_ui_i18n.lua <scripts dir>
-- 1. the i18n string tables cover every panel key in both languages;
-- 2. every SCHEMA key has an English description (and every bool a label);
-- 3. toast translation: real strings from the modules, patterns, log.say;
-- 4. sdc_ui.build runs against stub UMG classes: tabs, sections, every bool
--    setting reachable, relabel to English, open / status / frame tick.
local dir = arg[1] or "."
package.path = dir .. "/?.lua;" .. package.path
-- the panel without the Steam link unless a test puts a stand-in into
-- package.loaded (the real sdc_steamlink needs the game)
table.insert(package.searchers, 1, function(name)
    if name == "sdc_steamlink" then return function() error("sdc_steamlink: not loaded in this test") end end
end)

local pass, fail = 0, 0
local function ok(cond, what)
    if cond then pass = pass + 1 else fail = fail + 1; io.stderr:write("FAIL: " .. what .. "\n") end
end

-- quiet UE4SS print; keep errors
local real_print = print
local log_lines = {}
print = function(s) log_lines[#log_lines + 1] = tostring(s) end

-- ---------------------------------------------------------------------------
-- Engine stubs
-- ---------------------------------------------------------------------------
FName = function(s) return { name = s, ToString = function() return s end } end
FText = function(s) return s end

local function autostruct()
    return setmetatable({}, { __index = function(t, k)
        local s = autostruct(); rawset(t, k, s); return s
    end })
end

local created = {}          -- every widget made
local widget_mt
local function make_widget(class)
    local w = setmetatable({ _class = class, _children = {}, _text = "", _checked = false }, widget_mt)
    created[#created + 1] = w
    return w
end
local function slot() return make_widget("Slot") end
local STRUCT_PROPS = { Font = true, WidgetStyle = true, Background = true }
widget_mt = {
    __index = function(t, k)
        if STRUCT_PROPS[k] then local s = autostruct(); rawset(t, k, s); return s end
        if k == "IsValid" then return function() return true end end
        if k == "SetText" then return function(self, s) self._text = s end end
        if k == "GetText" then return function(self) return self._text end end
        if k == "SetToolTipText" then return function(self, s) self._tip = s end end
        if k == "SetHintText" then return function(self, s) self._hint = s end end
        if k == "SetIsChecked" then return function(self, v) self._checked = v end end
        if k == "IsChecked" then return function(self) return self._checked end end
        if k == "SetVisibility" then return function(self, v) self._vis = v end end
        if k == "IsHovered" or k == "IsPressed" then return function() return false end end
        if k == "IsInViewport" then return function() return true end end
        if k:find("^AddChild") or k == "SetContent" then
            return function(self, c) self._children[#self._children + 1] = c; return slot() end
        end
        return function() return nil end
    end,
}

local classes = {}
StaticConstructObject = function(cls, outer)
    return make_widget(cls and cls.name or "?")
end
StaticFindObject = function() return nil end
FindFirstOf = function() return nil end

local culture_lib = { GetCurrentCulture = function() return "en" end, IsValid = function() return true end }
local launched = {}
local ksl = { GetDefaultLanguage = function() return "ru-RU" end, IsValid = function() return true end,
              ConvertToAbsolutePath = function(_, rel) return "C:/Games/SurrounDead/Binaries/Win64/" .. rel end,
              LaunchURL = function(_, u) launched[#launched + 1] = u end }

local ue = {
    ROLE_AUTHORITY = 3,
    valid = function(o) return type(o) == "table" end,
    try = function(fn, ...) local okk, v = pcall(fn, ...); if okk then return v end end,
    str = function(v) if v == nil then return "" end return type(v) == "table" and (v.name or "") or tostring(v) end,
    fstring = function(v) return v == nil and "" or tostring(v) end,
    name = function(o) return o and "Obj" or "<none>" end,
    short = function() return "Obj" end,
    path = function() return "/Game/Fonts/Test.Test" end,
    class_name = function(o) return o and o._class or "" end,
    prop = function(o, k) return o and rawget(o, k) end,
    set_prop = function(o, k, v) if o then rawset(o, k, v) end return true end,
    find_object = function(path)
        local short = path:match("^/Script/UMG%.(.+)$")
        if short then classes[short] = classes[short] or { name = short, IsValid = function() return true end }; return classes[short] end
        if path:find("KismetInternationalizationLibrary", 1, true) then return culture_lib end
        return nil
    end,
    find_first = function() return nil end,
    ksl = function() return ksl end,
    game_instance = function() return { IsValid = function() return true end } end,
    local_pc = function() return { IsValid = function() return true end } end,
    local_pawn = function() return nil end,
    pawn_of = function() return {} end,
    ping_ms = function() return 42 end,
    in_main_menu = function() return true end,
    map_name = function() return "PersistentLevel" end,
    widget_lib = function() return nil end,
    has_pending_connection = function() return false end,
    delay = function() end,
}
package.loaded["sdc_ue"] = ue

local session = {
    VERSION = "0.6.99",
    state = { role = "standalone", remote = {}, remote_pcs = {}, join = { attempts = 0 } },
    world_reset_hooks = {}, ui_hooks = {},
    join = function() end, disconnect = function() end, host_on_next_load = function() end,
    start_fresh_server = function() end, request_respawn = function() end,
}
-- sdc_session.roster(): host = itself + its remote records, client = the
-- host's last ROSTER (sdc_session's own logic is tested in logic_roster.lua)
session.roster = function()
    local st = session.state
    if st.role == "host" then
        local out = { { name = "Me", state = "host", host = true, me = true } }
        for _, r in pairs(st.remote or {}) do out[#out + 1] = { name = r.name, state = "game", ping = 42 } end
        return out
    elseif st.role == "client" then
        return st.client and st.client.roster or {}
    end
    return {}
end
package.loaded["sdc_session"] = session
package.loaded["sdc_widgets"] = { child = function() return nil end, first_text = function() return nil end }

local log = require("sdc_log")
local errors = {}
local real_err = log.err
log.err = function(msg, ...) errors[#errors + 1] = string.format(tostring(msg), ...); real_err(msg, ...) end
local cfg = require("sdc_config")
local i18n = require("sdc_i18n")
local uitext = require("sdc_uitext")
local notice = require("sdc_notice")

-- ---------------------------------------------------------------------------
-- 1. string tables
-- ---------------------------------------------------------------------------
for k in pairs(i18n.STR.ru) do ok(i18n.STR.en[k] ~= nil, "EN string for panel key " .. k) end
for k in pairs(i18n.STR.en) do ok(i18n.STR.ru[k] ~= nil, "RU string for panel key " .. k) end

-- every literal key the panel asks for
local f = assert(io.open(dir .. "/sdc_ui.lua", "r"))
local src = f:read("a"); f:close()
local used = {}
for _, fn in ipairs({ "T", "ltext", "heading", "caption", "button", "lfn", "small_button", "tag" }) do
    for key in src:gmatch("[^%w_]" .. fn .. "%(%s*\"([%w_]+)\"") do
        if not key:find("_$") then used[key] = true end
    end
end
for _, id in ipairs({ "play", "char", "world", "settings", "log" }) do used["tab_" .. id] = true end
for _, v in ipairs({ "auto", "ru", "en" }) do used["lang_" .. v] = true end
for _, g in ipairs(uitext.GROUPS) do used["set_sec_" .. g.id] = true end
for _, k in ipairs({ "me", "host", "each", "join", "world", "restart" }) do used["tag_" .. k] = true end
for _, k in ipairs({ "update", "world", "bug" }) do used["nt_act_" .. k] = true end
for _, side in ipairs({ "you", "host", "diff" }) do
    used["vg_who_" .. side] = true
    used["vg_body_" .. side] = true
end
local n_used = 0
for key in pairs(used) do
    n_used = n_used + 1
    ok(i18n.STR.ru[key] ~= nil, "RU string used by the panel: " .. key)
    ok(i18n.STR.en[key] ~= nil, "EN string used by the panel: " .. key)
end
ok(n_used >= 60, "the panel uses many catalog keys (" .. n_used .. ")")

-- ---------------------------------------------------------------------------
-- 2. SCHEMA descriptions and labels
-- ---------------------------------------------------------------------------
local schema = i18n.schema()
ok(#schema >= 140, "SCHEMA read through sdc_i18n.schema() (" .. #schema .. " rows)")
local nbool, nolabel = 0, {}
for _, row in ipairs(schema) do
    ok(type(i18n.DESC_EN[row[1]]) == "string" and i18n.DESC_EN[row[1]] ~= "", "EN description for " .. row[1])
    if row[2] == "bool" and not (i18n.HIDDEN or {})[row[1]] then
        nbool = nbool + 1
        if not i18n.LABEL[row[1]] then nolabel[#nolabel + 1] = row[1] end
    end
end
if #nolabel > 0 then
    io.stderr:write("note: bool settings without a hand-written label (cut from the description): "
        .. table.concat(nolabel, ", ") .. "\n")
end
for _, k in ipairs({ "language", "ui_open_at_menu", "persist_early_id" }) do
    ok(i18n.schema_row(k) ~= nil, "SCHEMA key " .. k)
end
ok(cfg.get("language") == "auto" and cfg.get("ui_open_at_menu") == false and cfg.get("persist_early_id") == true,
    "keys default to auto / false / true")
for _, k in ipairs({ "ui_show_steam", "host_by_ip", "steam_p2p" }) do
    ok(i18n.schema_row(k) == nil and i18n.DESC_EN[k] == nil and i18n.LABEL[k] == nil and uitext.where(k) == nil,
        "removed setting " .. k .. ": no SCHEMA row, description, label or row in the panel")
end
ok(cfg.get("ai_kill_log") == false and cfg.get("stealth_trace") == false, "diagnostic logs ai_kill_log / stealth_trace default off")
-- the panel's settings (sdc_uitext): each is a real setting, shown once, with
-- a label and a one-line explanation in both languages, who it is for and a
-- known "when"; the 100+ diagnostic switches are not in the panel
local shown_n, twice = 0, {}
local seen_key = {}
local function check_item(it, where)
    shown_n = shown_n + 1
    if seen_key[it.key] then twice[#twice + 1] = it.key end
    seen_key[it.key] = true
    ok(i18n.schema_row(it.key) ~= nil, "panel setting exists in SCHEMA: " .. it.key)
    ok(it.who == "me" or it.who == "host" or it.who == "each", "who it is for: " .. it.key .. " (" .. tostring(it.who) .. ")")
    ok(it.when == nil or it.when == "join" or it.when == "world" or it.when == "restart", "when it applies: " .. it.key)
    for _, lang in ipairs({ "ru", "en" }) do
        cfg.set("language", lang)
        local label, short = uitext.label(it.key), uitext.short(it.key)
        ok(type(label) == "string" and label ~= "" and (lang == "ru" or not label:find("[\208\209]")), lang .. " label: " .. it.key)
        -- a switch explains itself in a line; a number / key row is its label
        if i18n.schema_row(it.key) and i18n.schema_row(it.key)[2] == "bool" then
            ok(type(short) == "string" and short ~= "" and (lang == "ru" or not short:find("[\208\209]"))
                and (lang == "en" or short:find("[\208\209]") ~= nil), lang .. " explanation: " .. it.key .. " (" .. where .. ")")
            ok(type(short) == "string" and #short <= (lang == "ru" and 360 or 200), lang .. " explanation is short: " .. it.key)
        end
    end
    for _, nk in ipairs(it.nums or {}) do
        local row = i18n.schema_row(nk)
        ok(row ~= nil and row[2] ~= "bool", "a number under a switch is a number setting: " .. nk)
        ok(uitext.LABEL[nk] ~= nil or i18n.LABEL[nk] ~= nil, "number setting has a label: " .. nk)
    end
end
for _, g in ipairs(uitext.GROUPS) do
    ok(#g.items >= 1 and #g.items <= 9, "group " .. g.id .. ": a list one can read (" .. #g.items .. ")")
    for _, it in ipairs(g.items) do check_item(it, g.id) end
end
for _, it in ipairs(uitext.RULES) do
    ok(it.who == "host", "a world rule is the host's: " .. it.key)
    check_item(it, "world")
end
cfg.set("language", "auto")
ok(#twice == 0, "no setting shown twice: " .. table.concat(twice, ", "))
ok(shown_n >= 40 and shown_n <= 70, "the panel shows the settings players change (" .. shown_n .. " of " .. nbool .. " switches and the numbers)")
for _, k in ipairs({ "friendly_fire", "down_enabled", "coop_sleep_all", "client_sleep_skips_night", "client_cheats", "max_players" }) do
    ok(uitext.where(k) == "world", "a world rule lives on the World tab: " .. k)
end
for _, k in ipairs({ "ai_kill_log", "stealth_trace", "selftest", "fix_capsule_replication" }) do
    ok(i18n.schema_row(k) ~= nil and uitext.where(k) == nil, "a diagnostic switch is not in the panel (config.ini): " .. k)
end
-- the label cutter on a description without a label
ok(i18n.short("Хост: любой загруженный мир (сохранение/новая игра) сразу открыт для друзей") ==
    "Любой загруженный мир сразу открыт для друзей", "short label from a description")

-- ---------------------------------------------------------------------------
-- 3. toast translation
-- ---------------------------------------------------------------------------
local shown = nil
log.toast_sink = function(text) shown = text end

-- language detection: the game's culture is "en" (no Russian in the game),
-- Windows is Russian -> auto = ru
ok(i18n.detect() == true and i18n.auto_lang == "ru", "auto language from a Russian Windows: ru")
ok(i18n.language() == "ru", "language auto -> ru")
log.toast("Подключение отменено.", "info")
ok(shown == "Подключение отменено.", "RU toast unchanged in Russian")

cfg.set("language", "en")
ok(i18n.language() == "en", "language en")
-- every literal toast text in the modules translates
local files = {}
local p = io.popen('ls "' .. dir .. '"')
if p then for name in p:lines() do if name:match("%.lua$") then files[#files + 1] = name end end p:close() end
local literals, missing = 0, {}
local function check_literal(s, where)
    if not s:find("[\208\209]") then return end
    literals = literals + 1
    shown = nil
    log.toast(s, "info")
    if not shown or shown:find("[\208\209]") then missing[#missing + 1] = where .. ": " .. s end
end
for _, name in ipairs(files) do if name ~= "sdc_i18n.lua" and name ~= "sdc_uitext.lua" then   -- sdc_uitext: both languages side by side
    local h = io.open(dir .. "/" .. name, "r")
    if h then
        local text = h:read("a"); h:close()
        -- whole literals passed to log.toast / a local toast(ru, ...) helper / dialogue notice(key, ru, en)
        for s in text:gmatch("[^%w_]toast%(%s*\"([^\"]+)\"%s*,") do check_literal(s, name) end
        for s in text:gmatch("notice%(%s*\"[^\"]+\"%s*,%s*\"([^\"]+)\"") do check_literal(s, name) end
        -- QF_TEXT / QN_TEXT style tables: { "Russian", "english log text" }
        for s in text:gmatch("{%s*\"([^\"]*[\208\209][^\"]*)\",%s*\n?%s*\"[%a][^\"]*\"%s*}") do check_literal(s, name) end
    end
end
end
io.stderr:write(string.format("toast literals checked: %d%s", literals, string.char(10)))
ok(literals >= 20, "found the modules' toast literals (" .. literals .. ")")
ok(#missing == 0, "every toast literal has English: " .. table.concat(missing, " | "))

local samples = {
    { "Сохранения: «Продолжить» снова указывает на ваше сохранение Slot_3 (игра была закрыта во время подключения к другу).",
      "Saves: Continue points to your save Slot_3 again (the game was closed while connected to a friend)." },
    { "Задание выполнено: Find the radio (+250 опыта)", "Quest completed: Find the radio (+250 XP)" },
    { "Новое задание: Clear the camp", "New quest: Clear the camp" },
    { "Задания группы: 3", "Group quests: 3" },
}
for _, s in ipairs(samples) do
    shown = nil
    log.toast(s[1], "info")
    ok(shown == s[2], "pattern: " .. s[2] .. " (got " .. tostring(shown) .. ")")
end

-- log.say: the catalog's English, overrides, Russian arguments translated
log.TEXT.unstuck_refused = log.TEXT.unstuck_refused or { "Unstuck: the host refused.", "Хост не перенёс персонажа: %s." }
log.say("unstuck_refused", "warn", 6, "нет места")
ok(shown == "The host didn't move your character: no free spot.", "say + Russian argument: " .. tostring(shown))
log.say("player_joined", "ok", 6, "Вася")
ok(shown == "Вася joined.", "say with a Cyrillic name: " .. tostring(shown))
-- (a failure of this weight is kept by sdc_notice until acknowledged, not handed to the toast sink)
local function last_major()
    local at, text = -1, nil
    for _, it in ipairs(notice.pending()) do if it.seq > at then at, text = it.seq, it.text end end
    return text
end
log.say("listen_failed", "err", 10)
ok(last_major() and last_major():find("New map without a save", 1, true) ~= nil, "listen_failed names the new button (EN)")
ok(log.tr("btn_respawn_random") == "Respawn: random", "log.tr in English")
cfg.set("language", "ru")
log.say("listen_failed", "err", 10)
ok(last_major() and last_major():find("Новая карта без сохранения", 1, true) ~= nil, "listen_failed names the new button (RU)")
notice.reset()
log.say("player_joined", "ok", 6, "Вася")
ok(shown == "Игрок Вася зашёл в мир.", "say in Russian")
ok(i18n.coop_label() == "Кооператив", "lobby label RU")
cfg.set("language", "en")
ok(i18n.coop_label() == "Co-op", "lobby label EN")
cfg.set("language", "auto")

-- ---------------------------------------------------------------------------
-- 4. the panel against stub UMG
-- ---------------------------------------------------------------------------
local UI = require("sdc_ui")
UI.VERSION = "0.6.99"
local okb, errb = pcall(UI.build)
ok(okb, "UI.build runs: " .. tostring(errb))
ok(UI.widget ~= nil and UI.panel ~= nil, "widget and panel made")
ok(UI.pages.play and UI.pages.char and UI.pages.world and UI.pages.settings
    and not UI.pages.steam and not UI.pages.ip and not UI.pages.log, "four tab pages: Steam and IP are one, the History a settings group")
ok(UI.groups.log and UI.groups.bug and UI.groups.screen, "settings groups: the History and the bug report among them")
ok(#UI.buttons >= 15, "buttons registered (" .. #UI.buttons .. ")")
ok(UI.inputs.host_ip and UI.inputs.port and UI.inputs.player_name, "inputs bound to config keys")
ok(UI.tab == "play", "starts on «Играть вместе»")
local function texts_with(pattern)
    local n = 0
    for _, w in ipairs(created) do
        if w._class == "TextBlock" and type(w._text) == "string" and w._text:find(pattern) then n = n + 1 end
    end
    return n
end
ok(texts_with("^Открыть мир для друзей$") == 1, "host button label")
UI.refresh_status()
ok(UI.steam_later == nil and UI.steam_status_row._vis ~= 1 and UI.steam_status._text == "Не получилось связаться со Steam.",
    "without sdc_steamlink: the status row says the Steam link is broken")
-- no text shows a raw catalog key
local raw = {}
for _, w in ipairs(created) do
    if w._class == "TextBlock" and type(w._text) == "string" and w._text:match("^[a-z][a-z0-9]*_[a-z0-9_]+$") then
        raw[#raw + 1] = w._text
    end
end
ok(#raw == 0, "no raw keys on screen: " .. table.concat(raw, ", "))

-- settings: groups by meaning, the first one open, the others built when opened
UI.pick_tab("settings")
ok(UI.tab == "settings", "settings tab")
local sec_by = {}
for _, sec in ipairs(UI.sections) do sec_by[sec.name] = sec end
ok(sec_by.main == nil and sec_by.all == nil, "no «Основное» / «Все функции мода»")
local groups = 0
for n, g in ipairs(uitext.GROUPS) do
    local sec = sec_by["group " .. g.id]
    groups = groups + 1
    ok(sec ~= nil, "a section per group: " .. g.id)
    if sec then
        ok(sec.open == (n == 1) and (sec.built == true) == (n == 1), (n == 1 and "the first group is open" or "collapsed, not built until opened") .. ": " .. g.id)
        if n > 1 then UI.toggle_section(sec, true) end
        ok(sec.built, "built on open: " .. g.id)
    end
end
ok(groups == #uitext.GROUPS and groups <= 9, "setting groups (" .. groups .. ")")
-- every setting of the panel has its one control
local reach, nfields = 0, 0
for k in pairs(uitext.keys()) do
    local row = i18n.schema_row(k)
    if row then
        nfields = nfields + 1
        local has = (row[2] == "bool" and UI.checks[k] ~= nil) or (row[2] ~= "bool" and UI.inputs[k] ~= nil)
        if has and UI.fields[k] then reach = reach + 1 else ok(false, "no control for " .. k) end
    end
end
ok(reach == nfields and reach >= 50, "every panel setting has a control (" .. reach .. "/" .. nfields .. ")")
local nchecks = 0
for _ in pairs(UI.checks) do nchecks = nchecks + 1 end
ok(nchecks < nbool / 2, "the diagnostic switches are not built (" .. nchecks .. " boxes for " .. nbool .. " switches)")
ok(texts_with("config%.ini") >= 1, "the settings say where the rest is (config.ini)")
-- each row: the label, the explanation, who it is for
ok(texts_with("^" .. uitext.label("no_pause"):gsub("%p", "%%%0") .. "$") == 1 and texts_with("^" .. uitext.short("no_pause"):gsub("%p", "%%%0") .. "$") == 1,
    "a row shows its label and its explanation")
ok(texts_with("решает хост") >= 3 and texts_with("только у вас") >= 3, "rows say who a setting is for")
ok(texts_with("после перезапуска игры") >= 1, "and when it needs a restart")
-- number settings right under their switch: a label and a box bound to the key
local nnum = 0
for _, g in ipairs(uitext.GROUPS) do for _, it in ipairs(g.items) do
    for _, nk in ipairs(it.nums or {}) do
        nnum = nnum + 1
        local e = UI.inputs[nk]
        ok(UI.checks[it.key] ~= nil, "a switch with numbers has its checkbox: " .. it.key)
        ok(e ~= nil and tostring(e._text) == tostring(cfg.get(nk)), "its box shows the setting: " .. nk)
        ok(e ~= nil and e._tip == i18n.desc(nk), "its box's tooltip = the full description: " .. nk)
    end
end end
ok(nnum >= 8, "number rows: toughness, the zombie cap, player scaling (" .. nnum .. ")")
-- a client sees only what is its own to change; the host and a lone player, everything
do
    local collapsed = function(w) return (w._vis or 0) == 1 end
    local function shown()
        local on, off = {}, {}
        for _, rows in ipairs(UI.setting_lists) do
            for _, r in ipairs(rows) do (collapsed(r.holder) and off or on)[r.it.key] = r.it end
        end
        return on, off
    end
    local function count(x) local n = 0 for _ in pairs(x) do n = n + 1 end return n end
    local was = session.state.role
    for _, role in ipairs({ "standalone", "host" }) do
        session.state.role = role
        UI.apply_role(true)
        local _, off = shown()
        ok(count(off) == 0 and not collapsed(UI.tab_ui.world.col), role .. ": every setting and the World tab")
    end
    session.state.role = "client"
    UI.select_tab("world")
    ok(UI.tab ~= "world", "a client cannot open the World tab")
    UI.apply_role()
    local on, off = shown()
    local wrong = 0
    for _, it in pairs(on) do if it.who == "host" then wrong = wrong + 1 end end
    -- the World tab's rules have no `who`; the tab itself is gone
    for _, it in pairs(off) do if it.who ~= "host" then wrong = wrong + 1 end end
    ok(wrong == 0 and count(off) >= 15 and on.players_hud and on.chat_key and off.ai_toughness and off.vehicle_seats,
        "a client: only its own settings (" .. count(off) .. " of the host's hidden)")
    ok(collapsed(UI.tab_ui.world.col), "a client: no World tab")
    ok(#UI.host_nums == 1 and collapsed(UI.host_nums[1]), "a client: no number that only the host reads")
    for _, g in ipairs(UI.group_secs) do
        local n = 0
        for _, it in ipairs(g.items) do if it.who ~= "host" then n = n + 1 end end
        ok(collapsed(g.btn) == (n == 0), "a group is in the list only with something in it: " .. g.sec.name)
        if g.sec.note then ok(g.sec.note.w._text == tostring(n), "its count is the client's: " .. g.sec.name) end
    end
    UI.user_tab = "world"
    ok(UI.default_tab() ~= "world", "a client: the panel does not open on the World tab")
    UI.user_tab = nil
    session.state.role = was
    UI.apply_role()
    UI.pick_tab("settings")
    local _, off2 = shown()
    ok(count(off2) == 0 and not collapsed(UI.tab_ui.world.col), "back from the host's world: everything again")
end
-- no Save button: a change is applied and written at once
local save_rec
for _, b in ipairs(UI.buttons) do if b.label == "btn_save" then save_rec = b end end
ok(save_rec == nil and i18n.STR.ru.btn_save == nil, "no footer Save button")
UI.frame_tick()     -- not open: nothing
UI.open = false
UI.set_open(true)
UI.pick_tab("settings")
local cfg_path0 = cfg.path
cfg.path = "../_tmp/ui_i18n_config.ini"
os.remove(cfg.path)
local function file_has(line)
    local h = io.open(cfg.path, "r")
    if not h then return false end
    local t = h:read("a"); h:close()
    return t:find(line, 1, true) ~= nil
end
ok(UI.save_note ~= nil and UI.save_note._text == i18n.T("ft_hint"), "the footer says changes apply at once: " .. tostring(UI.save_note and UI.save_note._text))
UI.select_group("together")   -- a group's fields are read while it is the one shown
local cb = UI.checks.no_pause
local was = cfg.get("no_pause")
cb:SetIsChecked(not was)
UI.slow_tick()
ok(cfg.get("no_pause") == (not was) and file_has("no_pause = " .. tostring(not was)), "a tick: set and written to config.ini on the next 250 ms tick")
ok(UI.save_note._text == i18n.T("ft_saved"), "the footer says it is saved: " .. tostring(UI.save_note._text))
cb:SetIsChecked(was)
UI.slow_tick()
ok(cfg.get("no_pause") == was, "and back")
-- a setting that needs a restart says so in the footer once changed
local rk
for key, fld in pairs(UI.fields) do if fld.when == "restart" and fld.kind == "check" and fld.tab == "settings" then rk = key end end
ok(rk ~= nil, "a restart setting among the rows: " .. tostring(rk))
if rk then
    UI.select_group(UI.fields[rk].sec.group)
    UI.checks[rk]:SetIsChecked(not UI.checks[rk]:IsChecked())
    UI.slow_tick()
    ok(UI.save_note._text == i18n.T("ft_restart"), "changed: the footer says a game restart is needed")
    UI.checks[rk]:SetIsChecked(not UI.checks[rk]:IsChecked())
    UI.slow_tick()
end
-- a typed number: taken once it stayed the same for a second (4 ticks), or when the panel closes
local tough_box, max_box = UI.inputs.ai_toughness_health_pct, UI.inputs.ai_host_cap_max
local dmg_box, per_box = UI.inputs.ai_toughness_damage_pct, UI.inputs.ai_host_cap_per_player
ok(tough_box ~= nil and max_box ~= nil and dmg_box ~= nil and per_box ~= nil, "the number boxes")
UI.select_group("zombies")
cfg.set("ai_host_cap_max", 320)          -- the host's own value before: kept when the box holds no number
max_box._text = "320"
UI.slow_tick()
tough_box._text = "4"
UI.slow_tick()
tough_box._text = "40"
UI.slow_tick()
ok(cfg.get("ai_toughness_health_pct") ~= 40, "while typing: not taken yet")
for _ = 1, 4 do UI.slow_tick() end
ok(cfg.get("ai_toughness_health_pct") == 40 and file_has("ai_toughness_health_pct = 40"), "typed 40, a second later: set and written")
-- a switch: its click sets and writes at once (no tick in between)
do
    local function btn(label) for _, b in ipairs(UI.buttons) do if b.label == label then return b end end end
    UI.select_group("together")
    local sw, before = btn("switch no_pause"), cfg.get("no_pause")
    ok(sw ~= nil and UI.fields.no_pause.sw ~= nil, "a switch per yes / no setting")
    sw.fn()
    ok(cfg.get("no_pause") == (not before) and file_has("no_pause = " .. tostring(not before)) and cb:IsChecked() == (not before),
        "a click on the switch: set and written at once")
    local track_color = UI.fields.no_pause.sw.track._color
    sw.fn()
    ok(cfg.get("no_pause") == before, "and back")
    ok(track_color ~= nil and UI.fields.no_pause.sw.track._color ~= track_color, "the switch is drawn in its state")
    -- plus / minus of a number: one step, taken at once
    UI.select_group("zombies")
    local plus, minus = btn("plus ai_toughness_health_pct"), btn("minus ai_toughness_health_pct")
    ok(plus ~= nil and minus ~= nil, "plus / minus on a number")
    plus.fn()
    ok(cfg.get("ai_toughness_health_pct") == 45 and tough_box._text == "45" and file_has("ai_toughness_health_pct = 45"),
        "plus: 40 -> 45, written at once: " .. tostring(cfg.get("ai_toughness_health_pct")))
    minus.fn()
    ok(cfg.get("ai_toughness_health_pct") == 40 and tough_box._text == "40", "minus: back to 40")
    -- one settings group at a time, picked in the list on the left
    for _, id in ipairs({ "keys", "bug", "screen" }) do   -- (the History group: below)
        UI.groups[id].rec.fn()
        local only = UI.group == id
        for gid, g in pairs(UI.groups) do only = only and ((g.sec.holder._vis ~= 1) == (gid == id)) end
        ok(only, "the group list: only «" .. id .. "» shown")
    end
end
max_box._text = "abc"
dmg_box._text = "30 %"
per_box._text = "1,5"
local n_lines = #log_lines
UI.set_open(false)                       -- closing takes what is typed now: nothing is dropped
ok(cfg.get("ai_host_cap_max") == 320, "not a number: the value it had (320), not the default")
ok(tostring(max_box._text) == "320", "its box shows the value kept: " .. tostring(max_box._text))
ok(cfg.get("ai_toughness_damage_pct") == 30 and tostring(dmg_box._text) == "30", "'30 %' then close: 30, its box shows 30")
ok(cfg.get("ai_host_cap_per_player") == 1 and tostring(per_box._text) == "1", "'1,5' then close: 1, its box shows 1")
local num_note
for i = n_lines + 1, #log_lines do
    if log_lines[i]:find("[TOAST] Not a number: ", 1, true) then num_note = log_lines[i] end
end
ok(num_note ~= nil and num_note:find(log.ascii(uitext.label("ai_host_cap_max")), 1, true) ~= nil
    and not num_note:find(log.ascii(uitext.label("ai_toughness_damage_pct")), 1, true),
    "a notice names the box with no number (only it): " .. tostring(num_note))
ok(cfg.set("ai_host_cap_max", "") == false and cfg.get("ai_host_cap_max") == 320, "an empty box: kept as well")
ok(cfg.set("ai_host_cap_max", "250 zombies") == true and cfg.get("ai_host_cap_max") == 250, "'250 zombies': 250")
ok(cfg.set("ai_host_cap_max", "1e3") == true and cfg.get("ai_host_cap_max") == 1000, "a number as Lua reads it: as before")
-- the file cannot be written: said once, the footer keeps saying it, written on a later try
local real_save = cfg.save
local save_ok, save_calls = false, 0
cfg.save = function() save_calls = save_calls + 1; if save_ok then return real_save() end return false end
UI.set_open(true)
UI.pick_tab("settings")
UI.select_group("together")
n_lines = #log_lines
cb:SetIsChecked(not cb:IsChecked())
UI.slow_tick()
UI.slow_tick()
local said = 0
for i = n_lines + 1, #log_lines do if log_lines[i]:find("[TOAST] Could not save settings", 1, true) then said = said + 1 end end
ok(said == 1 and UI.save_note._text == i18n.T("ft_failed") and save_calls >= 2, "config.ini not writable: said once (" .. said .. "), the footer keeps it, tried again each tick")
save_ok = true
UI.slow_tick()
ok(UI.save_note._text ~= i18n.T("ft_failed") and file_has("no_pause = " .. tostring(cb:IsChecked())), "writable again: saved without another click")
cfg.save = real_save
cb:SetIsChecked(was)
UI.slow_tick()
cfg.path = cfg_path0
cfg.set("ai_toughness_health_pct", 25)
cfg.set("ai_toughness_damage_pct", 15)
cfg.set("ai_host_cap_per_player", 25)
cfg.set("ai_host_cap_max", 300)
tough_box._text, max_box._text, dmg_box._text, per_box._text = "25", "300", "15", "25"
UI.set_open(false)
-- tooltips carry the full description
ok(cb.w._tip == i18n.desc("no_pause"), "tooltip = full description")
-- collapse hides the body; buttons in closed sections are not polled
local grp = sec_by["group saves"]
UI.select_group("saves")
ok(grp.body._vis ~= 1 and UI.groups.together.sec.body._vis == 1, "one group shows at a time")
UI.select_group("screen")
ok(grp.body._vis == 1 and grp.holder._vis == 1, "another group chosen: this one is hidden")
UI.open = false
UI.set_open(true)
ok(UI.open, "opens")
UI.frame_tick()
local polled_in_closed = 0
for _, b in ipairs(UI.active) do if b.sec == grp then polled_in_closed = polled_in_closed + 1 end end
ok(polled_in_closed == 0, "no polling inside a group that is not shown")

-- English relabel in place (a notice keeps the words it was said in: none is up)
notice.reset()
UI.toasts = {}
UI.slow_tick()
-- (a hidden toast row keeps its last words until it is used again)
for _, w in ipairs(UI.nw.toasts) do w.text._text = "" end
for _, w in ipairs(UI.pn.toasts) do w.text._text = "" end
UI.pn.err_hint._text = ""
UI.nw.err_hint._text = ""
i18n.set("en")
ok(texts_with("^Play together$") == 1, "tab relabelled to English")
ok(texts_with("^Open my world to friends$") == 1, "host button relabelled")
ok(cb.w._tip == i18n.DESC_EN.no_pause, "tooltip relabelled")
ok(texts_with("^Играть вместе$") == 0, "no Russian tab name left")
local cyr = {}
for _, w in ipairs(created) do
    if w._class == "TextBlock" and type(w._text) == "string" and w._text:find("[\208\209]")
        and w._text ~= "Русский" then cyr[#cyr + 1] = w._text end
end
ok(#cyr == 0, "no Russian text left in English: " .. table.concat(cyr, " | "))

-- status line for each session state
UI.refresh_status()
ok(UI.status_title._text == "Your world is opening to friends…" or UI.status_title._text:find("world") ~= nil,
    "status (standalone, menu): " .. tostring(UI.status_title._text))
session.state.role = "host"
session.state.remote_pcs = { {} }
session.state.remote = { a = { name = "Bob", pc = {} } }
ue.in_main_menu = function() return false end
UI.refresh_status()
ok(UI.status_title._text == "Your world is open to friends.", "status host: " .. tostring(UI.status_title._text))
ok(UI.status_body._vis == 1, "host with players: no names in the status header")
ok(UI.players_title._text == "Players (2)" and UI.player_rows[1].name._text == "Me (you)"
    and UI.player_rows[2].name._text == "Bob" and UI.player_rows[2].ping._text == "42 ms"
    and UI.player_rows[2].state._text == "in game", "host: players section lists the host and Bob")
ok(UI.disconnect_row._vis == 1 and UI.host_row._vis == 1, "host in game: neither Disconnect nor Open the world")
do   -- the tabs' row: up to 3 players by name, more as a count
    local sm = UI.status_model()
    ok(sm.players == "Players: 2" and UI.status_players._text == sm.players,
        "two players: only their number at the tabs' right end: " .. tostring(sm.players))
    local real_roster = session.roster
    session.roster = function()
        return { { name = "Me", state = "host", host = true, me = true }, { name = "Bob", state = "game" },
                 { name = "Eve", state = "game" }, { name = "Zed", state = "game" } }
    end
    ok(UI.status_model().players == "Players: 4", "four players: «Players: N»: " .. tostring(UI.status_model().players))
    session.roster = real_roster
end
-- the players table (top right): hidden while the panel is open (the panel lists them)
UI.update_players_hud()
ok(UI.players_hud._vis == 1 and UI.players_hud_model().why == "panel", "players table hidden while the panel is open")
UI.set_open(false)
ok(UI.players_hud._vis == 3, "players table shown when the panel closes (hit-test invisible)")
local hm = UI.players_hud_model()
ok(hm.visible and hm.title == "Players: 2" and hm.hint == "F8 to hide", "host table title / hint")
ok(hm.rows[1].name == "Me (you)" and hm.rows[1].ping == "host" and hm.rows[2].name == "Bob" and hm.rows[2].ping == "42 ms"
    and hm.rows[2].state == nil, "host table: «host» in the host's ping column, then Bob with his ping, no state in words")
ok(UI.hud_rows[1].ping._text == "host" and UI.hud_rows[2].name._text == "Bob" and UI.hud_rows[2].state == nil
    and UI.hud_rows[2].ping._text == "42 ms" and UI.hud_rows[3].row._vis == 1, "host table widgets: the host, Bob, no third row")
do   -- the download button: only for the player whose mod is older
    local real = session.VERSION
    session.VERSION = "0.12.6"
    session.state.role = "client"
    for _, c in ipairs({ { "0.12.7", true }, { "0.12.6", false }, { "0.12.5", false }, { "dev", false } }) do
        session.state.client = { host_name = "Alice", host_version = c[1] }
        UI.refresh_status()
        ok(UI.mod_outdated() == c[2], "host " .. c[1] .. ": outdated = " .. tostring(c[2]))
        ok((UI.update_btn._vis ~= 1) == c[2], "host " .. c[1] .. ": download button " .. (c[2] and "shown" or "hidden"))
    end
    session.VERSION = real
end
session.state.role = "client"
session.state.client = { host_name = "Alice", ping = 55, host_version = "0.6.99" }
session.state.client.roster = {
    { name = "Alice", state = "host", host = true },
    { name = "Me", state = "game", me = true, ping = 70 },
    { name = "Bob", state = "dead", ping = 90 },
}
UI.update_players_hud()
hm = UI.players_hud_model()
ok(hm.visible and hm.title == "Players: 3", "client table: three players")
ok(hm.rows[1].name == "Alice" and hm.rows[1].ping == "host",
    "client table: «host» in the host's ping column")
ok(hm.rows[2].name == "Me (you)" and hm.rows[2].ping == "55 ms" and hm.rows[3].name == "Bob" and hm.rows[3].ping == "90 ms"
    and hm.rows[3].color ~= hm.rows[2].color, "client table: its own ping to the host (its own measure), the others' as the host measures them")
ok(UI.hud_rows[2].ping._text == "55 ms" and UI.hud_rows[3].name._text == "Bob"
    and UI.hud_rows[3].row._vis ~= 1, "client table widgets")
session.state.client.ping = nil
hm = UI.players_hud_model()
ok(hm.rows[2].ping == "70 ms", "client table: no own measure yet: the host's measure of this client")
session.state.client.ping = 55
-- the key hides / shows it and keeps the setting
UI.on_players_key()
ok(cfg.get("players_hud") == false and UI.players_hud._vis == 1 and UI.players_hud_model().why == "off",
    "key: table hidden, setting off")
UI.on_players_key()
ok(cfg.get("players_hud") == true and UI.players_hud._vis == 3, "key again: table shown")
-- nobody else: no table
local saved_roster = session.state.client.roster
session.state.role = "standalone"
UI.update_players_hud()
ok(UI.players_hud._vis == 1, "single player: no table")
session.state.role = "client"
session.state.client.roster = saved_roster
UI.set_open(true)
UI.refresh_status()
ok(UI.status_title._text == "You are in Alice's world.", "status client: " .. tostring(UI.status_title._text))
i18n.set("ru")
ok(UI.status_title._text == "Вы в мире хоста Alice.", "status relabelled to Russian: " .. tostring(UI.status_title._text))
UI.set_open(false)
UI.update_players_hud()
ok(UI.hud_title._text == "Игроки: 3" and UI.hud_rows[1].ping._text == "хост" and UI.hud_rows[2].name._text == "Me (вы)",
    "players table relabelled to Russian: " .. tostring(UI.hud_title._text))
-- no "respawn near the host" row any more (the game's own respawn buttons)
ok(UI.set_dead == nil and UI.respawn_row == nil and session.ui_hooks.dead == nil, "no respawn row, no death hook")
UI.set_open(false)
UI.pick_tab("char")
-- a world change drops every reference
UI.forget_world("loadmap")
ok(UI.widget == nil and #UI.buttons == 0 and next(UI.checks) == nil, "forget_world drops references")
local okb2 = pcall(UI.build)
ok(okb2 and UI.tab == "char", "rebuild keeps the last tab")

-- ---------------------------------------------------------------------------
-- 5. notification routing, the menu label, bug reports
-- ---------------------------------------------------------------------------
-- routing (rule of 2026-11-13): everything goes the game's way (toast_sink: its
-- widget in a world; sdc_lobby falls back to the mod's toast with no HUD or the
-- panel open); only the mod's own failures (kind err) -> the panel-style toast
local game_got = {}
log.toast_sink = function(text, kind, seconds, class) game_got[#game_got + 1] = { text = text, class = class } end
local function game_got_n() return game_got end
local function last_route_text()
    local g = game_got[#game_got]
    local m = UI.toasts[#UI.toasts]
    return (m and m.text) or (g and g.text)
end
UI.toasts = {}
notice.reset()
UI.set_open(false)
cfg.set("language", "ru")
log.say("player_joined", "ok", 6, "Bob")
ok(#game_got == 1 and game_got[1].text == "Игрок Bob зашёл в мир." and #UI.toasts == 0, "player joined -> the game's widget")
log.toast("Задание отмечено на карте", "info", 6, "quest pinned")
ok(#game_got == 2 and #UI.toasts == 0, "a quest notice -> the game's widget")
-- a failure that matters stays until acknowledged (sdc_notice): not a toast that goes away
log.say("listen_failed", "err", 10)
ok(#game_got == 2 and #UI.toasts == 0 and #notice.pending() == 1 and notice.pending()[1].key == "listen_failed",
    "listen failed -> a major notice, no toast")
local nm = UI.notice_model()
ok(#nm.cards == 1 and nm.cards[1].text == notice.pending()[1].text and nm.cards[1].hint:find("F7", 1, true) ~= nil,
    "shown as a card over the game, saying where to acknowledge it")
UI.slow_tick()
ok(UI.nw.cards[1].box._vis == 3 and UI.nw.cards[1].text._text == nm.cards[1].text and UI.nw.cards[2].box._vis == 1,
    "the card's widgets (hit-test invisible: no click is taken from the game)")
log.say("listen_failed", "err", 10)
ok(#notice.pending() == 1, "said again: still one notice")
UI.set_open(true)
nm = UI.notice_model()
ok(#nm.cards == 0 and nm.chip == nil, "the open panel shows it itself: no card over it")
local am = UI.attention_model()
ok(am.visible and am.text == notice.pending()[1].text and am.action == "bug" and am.more == 0, "the panel's attention block: the text and what to do")
UI.refresh_attention()
ok(UI.attn._vis ~= 1 and UI.attn_text._text == am.text and UI.log_title._text == i18n.T("tab_log_n", 1),
    "its widgets; the History group counts what is not acknowledged: " .. tostring(UI.log_title._text))
UI.on_notice_action()
ok(UI.tab == "settings" and UI.bug_section and UI.bug_section.open, "its button leads to the bug report")
UI.on_ack()
ok(#notice.pending() == 0 and UI.attn._vis == 1 and UI.log_title._text == i18n.T("tab_log"), "«Понятно»: gone from the panel")
local lm = UI.log_model()
ok(#lm >= 3 and lm[1].text:find("Не удалось открыть мир", 1, true) ~= nil and lm[1].kind == "err" and lm[1].major
    and not lm[1].open and lm[#lm].text == "Игрок Bob зашёл в мир.", "the History tab keeps everything, the newest first (" .. #lm .. ")")
UI.pick_tab("log")   -- the old name: the Settings tab, the History group
ok(UI.tab == "settings" and UI.group == "log", "the History is a group of the Settings tab")
UI.refresh_log()
ok(UI.log_rows[1].text._text == lm[1].text and UI.log_rows[1].holder._vis ~= 1 and UI.log_rows[#lm + 1].holder._vis == 1,
    "history rows drawn")
UI.set_open(false)
log.toast("Мод обновил сетевые настройки игры. Перезапустите игру один раз, чтобы открыть мир для друзей или подключиться.",
    "warn", 12, "steam restart")
ok(#game_got == 3 and #UI.toasts == 0, "a mod warning without a key (not a failure) -> the game's way")
log.toast("Мод обновил сетевые настройки игры. Перезапустите игру один раз, чтобы открыть мир для друзей или подключиться.",
    "warn", 12, "steam restart", "startup_restart")
ok(#game_got == 3 and #notice.pending() == 1, "the same from sdc_steam (key startup_restart): kept until acknowledged")
notice.ack_all("test")
log.toast("Some new mod failure", "err", 6)
ok(#UI.toasts == 1 and UI.toasts[1].class == "mod", "an unlisted error -> the mod's toast")
log.toast("Some new gameplay line", "info", 6)
ok(#game_got == 4, "an unlisted info -> the game's widget")
UI.slow_tick()
ok(UI.nw.toasts[1].box._vis == 3 and UI.nw.err_box._vis == 3, "mod error toast shown with the report hint")
ok(type(UI.nw.err_hint._text) == "string" and UI.nw.err_hint._text:find("Сообщить об ошибке", 1, true) ~= nil,
    "hint names the panel's report section: " .. tostring(UI.nw.err_hint._text))
UI.toasts = {}
-- with the join cover on (the default) a lost connection shows on it (mock_join_cover); off: the game's way
log.say("connection_lost", "warn", 8)
ok(#UI.toasts == 0 and UI._jc.s and UI._jc.s.finished == "failed", "a lost connection with the join cover on: on the cover, no toast")
UI._jc.dismiss("test")
require("sdc_config").set("join_cover", false)
log.say("connection_lost", "warn", 8)
require("sdc_config").set("join_cover", true)
UI.slow_tick()
ok(#UI.toasts == 0 and #game_got == 5 and game_got[5].text == "Соединение с хостом потеряно.",
    "a lost connection (cover off): the game's way, no mod toast")
-- the menu could not be built: nothing can hold a notice, so it goes the game's way
UI.disabled = true
log.say("listen_failed", "err", 10)
ok(#game_got == 6 and #notice.pending() == 0, "menu disabled: even a major notice goes the game's way")
UI.disabled = false
-- the game's fallback (no HUD) shows gameplay toasts without the hint
UI.toasts = {}
UI.toast("Игрок Bob зашёл в мир.", "ok", 6)
UI.slow_tick()
ok(UI.nw.err_box._vis == 1 and UI.nw.toasts[1].text._text == "Игрок Bob зашёл в мир.", "gameplay fallback toast: no report hint")
UI.toasts = {}
-- the open panel shows them inside itself, the overlay shows nothing meanwhile
UI.set_open(true)
UI.toast("Мир сохранён.", "ok", 6)
UI.slow_tick()
ok(UI.pn.toasts[1].box._vis ~= 1 and UI.pn.toasts[1].text._text == "Мир сохранён." and UI.nw.toasts[1].box._vis == 1,
    "panel open: the message is inside the panel, not over the game")
do
    local n = #game_got
    UI.toasts[1].at = os.clock() - 5
    UI.set_open(false)
    UI.slow_tick()
    ok(#UI.toasts == 0 and #game_got == n and UI.pn.toasts[1].box._vis == 1, "panel closed: a message read there is not repeated")
    UI.set_open(true)
    UI.toast("Отключение…", "info", 6)
    UI.set_open(false)
    ok(#game_got == n + 1 and game_got[n + 1].text == "Отключение…" and #UI.toasts == 0,
        "panel closed right after a message: it goes on as the game's notification")
    table.remove(game_got)
end
-- ordinary notices wait while the join cover hides the screen, and come once it is gone
UI.jc_up = true
log.say("player_joined", "ok", 6, "Kate")
ok(#game_got == 6 and #notice.held == 1, "under the cover: held, not shown behind it")
log.say("listen_failed", "err", 10)
ok(#notice.pending() == 1 and #UI.notice_model().cards == 1, "a major one is shown at once, above the cover")
UI.jc_up = false
notice.tick()
ok(#game_got == 7 and game_got[7].text == "Игрок Kate зашёл в мир." and #notice.held == 0, "the cover gone: the held one is shown")
notice.ack_all("test")
UI.set_open(true)

-- the game menu's button follows the GAME's language with auto
cfg.set("language", "auto")
ok(i18n.language() == "ru" and i18n.coop_label() == "Co-op", "auto: panel Russian, menu button like the game (Co-op)")
cfg.set("language", "ru")
ok(i18n.coop_label() == "Кооператив", "explicit ru wins for the menu button")
cfg.set("language", "auto")
ok(i18n.desc("language"):find("Кооператив", 1, true) ~= nil, "the language setting explains the menu button")

-- bug reports
session.state.role = "host"
local url = UI.issue_url()
ok(url == "https://github.com/Chepchek/SurrounDead-Coop/issues/new?template=bug_report.yml&version=0.6.99"
    .. "&role=%D0%A3%20%D1%85%D0%BE%D1%81%D1%82%D0%B0", "issue url (host): " .. url)
session.state.role = "client"
ok(UI.issue_url():find("&role=%D0%A3%20%D0%BA%D0%BB%D0%B8%D0%B5%D0%BD%D1%82%D0%B0", 1, true) ~= nil, "issue url (client)")
session.state.role = "standalone"
ok(not UI.issue_url():find("role=", 1, true), "no role outside a session")
UI.mod_dir, UI.log_dir_cache = "ue4ss/Mods/SDCoop", nil
ok(UI.log_dir() == [[C:\Games\SurrounDead\Binaries\Win64\ue4ss]], "log folder: " .. UI.log_dir())
UI.open_bug()
ok(UI.tab == "settings" and UI.bug_section and UI.bug_section.open and UI.bug_section.built, "the report section opens")
ok(UI.bug_path_box and UI.bug_path_box._text == UI.log_dir(), "the log path as selectable text")
local link = nil
for _, b in ipairs(UI.buttons) do if b.label == "bug link" then link = b end end
ok(link ~= nil and link.tab == nil, "footer link on every tab")
local page = nil
for _, b in ipairs(UI.buttons) do if b.label == "mod page" then page = b end end
ok(page ~= nil and page.tab == nil, "the author's line links to the mod's page on every tab")
UI.on_mod_page()
ok(launched[#launched] == "https://github.com/Chepchek/SurrounDead-Coop", "it launches the GitHub page")
ok(uitext.keys().vehicle_seats_untuned and uitext.keys().world_resource_to_inventory, "untuned seats and resources to the inventory can be changed in the panel")
UI.toasts = {}
UI.on_bug_form()
ok(launched[#launched] == UI.issue_url(), "the form button launches the issue url")
ok(#UI.toasts + #game_got_n() >= 1, "a toast says where it opened (the game's way: the panel's toast while it is open)")
UI.on_bug_logs()
ok(launched[#launched] == "file:///C:/Games/SurrounDead/Binaries/Win64/ue4ss", "the folder button launches a file:// url: "
    .. tostring(launched[#launched]))
local saved_dir = UI.log_dir_cache
UI.log_dir_cache = [[C:\Program Files (x86)\Steam\SurrounDead\ue4ss]]
ok(UI.log_dir_url() == "file:///C:/Program%20Files%20(x86)/Steam/SurrounDead/ue4ss", "file url escapes spaces: " .. UI.log_dir_url())
UI.log_dir_cache = saved_dir
i18n.set("en")
ok(texts_with("^Report a bug$") >= 2, "report section and link relabelled to English")
i18n.set("ru")

-- quest notifications that go straight to the game's HUD get the player's language
local qh = io.open(dir .. "/sdc_quests.lua", "r")
local qsrc = qh and qh:read("a") or ""
if qh then qh:close() end
local nbody = qsrc:match("local function notify%(text, english%)(.-)\nend")
ok(nbody ~= nil and nbody:find("own_lang(text)", 1, true) ~= nil and qsrc:find("pcall(log.screen_text, text)", 1, true) ~= nil and nbody:find("FText(shown)", 1, true) ~= nil,
    "sdc_quests notify translates the HUD text")

-- ---------------------------------------------------------------------------
-- 6. players section (every role) and the Steam block (every state)
-- ---------------------------------------------------------------------------
i18n.set("en")
UI.pick_tab("ip")
local function vis(w) return w ~= nil and w._vis ~= 1 end
local function shown_rows()
    local n = 0
    for _, r in ipairs(UI.player_rows) do if vis(r.row) then n = n + 1 end end
    return n
end
-- main menu, nothing open: no player list (the status line says it), Open the world
session.state.role, session.state.remote, session.state.remote_pcs = "standalone", {}, {}
cfg.set("listen_on_load", false)   -- else the menu is "opening" (no Open button)
ue.in_main_menu = function() return true end
UI.refresh_status()
ok(not vis(UI.players_box) and UI.status_title._text == "Your world is closed to friends.",
    "players: menu, world closed -> no list, the status says it")
ok(vis(UI.host_row) and not vis(UI.disconnect_row), "header: Open the world in the main menu")
-- single player: no list; no Open the world until there is a character
ue.in_main_menu = function() return false end
UI.refresh_status()
ok(not vis(UI.players_box) and not vis(UI.host_row), "players: single player, no character yet")
-- with a character: Open the world (the game saves and loads it again open)
local real_lp = ue.local_pawn
ue.local_pawn = function() return {} end
UI.refresh_status()
ok(vis(UI.host_row) and vis(UI.host_caption_world) and not vis(UI.host_caption_menu),
    "single player world: Open the world with the reload caption")
ok(UI.host_caption_world._text:find("loads this world again", 1, true) ~= nil, "reload caption: " .. tostring(UI.host_caption_world._text))
ue.local_pawn = real_lp
UI.refresh_status()
-- a connection pending: Disconnect in the header
ue.has_pending_connection = function() return true end
UI.refresh_status()
ok(not vis(UI.players_box) and vis(UI.disconnect_row) and not vis(UI.host_row), "players: connecting")
ue.has_pending_connection = function() return false end
-- host alone: the status line says nobody joined
session.state.role = "host"
UI.refresh_status()
ok(not vis(UI.players_box), "players: host alone -> no list")
ok(UI.status_body._text == "Nobody yet. Send your friend your IP: they type it on their Play together tab.",
    "host alone: what to do next in the header")
ok(not vis(UI.host_row) and not vis(UI.disconnect_row), "host: no header action")
-- host with clients in every state
local saved_roster = session.roster
session.roster = function()
    return { { name = "Me", state = "host", host = true, me = true },
             { name = "Bob", state = "game", ping = 42 }, { name = "Vasya", state = "loading", ping = 130 },
             { name = "Gleb", state = "connecting" }, { name = "Dana", state = "dead", ping = 70 } }
end
UI.refresh_status()
ok(vis(UI.players_box) and UI.players_title._text == "Players (5)" and shown_rows() == 5
    and UI.player_rows[1].name._text == "Me (you)" and UI.player_rows[1].ping._text == "host", "players: host + 4")
ok(UI.player_rows[3].state._text == "loading" and UI.player_rows[4].state._text == "connecting"
    and UI.player_rows[4].ping._text == "" and UI.player_rows[5].state._text == "dead"
    and UI.player_rows[5].ping._text == "70 ms", "players: states and pings")
UI.pick_tab("settings")
UI.refresh_status()
ok(vis(UI.players_box), "players: seen on every tab (header)")
UI.pick_tab("ip")
-- more than the rows
session.roster = function()
    local out = { { name = "Me", state = "host", host = true, me = true } }
    for i = 1, 9 do out[#out + 1] = { name = "P" .. i, state = "game", ping = i } end
    return out
end
UI.refresh_status()
ok(shown_rows() == 8 and vis(UI.players_more) and UI.players_more._text == "…and 2 more", "players: overflow line")
do   -- its click: the next ones (a host reaches everyone), then the first again
    local function next_page()
        UI.players_from, UI.players_sig = UI.players_next_from, nil
        UI.refresh_status()
    end
    next_page()
    ok(shown_rows() == 2 and UI.player_rows[1].name._text == "P8" and UI.player_rows[2].name._text == "P9"
        and UI.players_more._text == "Back to the first", "players: the ninth and tenth")
    next_page()
    ok(shown_rows() == 8 and UI.players_more._text == "…and 2 more", "players: the first page again")
end
-- a long name is cut
session.roster = function()
    return { { name = "Me", state = "host", host = true, me = true },
             { name = "An-Extremely-Long-Player-Name-From-Steam", state = "game", ping = 5 } }
end
UI.refresh_status()
ok(UI.player_rows[2].name._text == "An-Extremely-Long-Playe…",
    "players: long names cut past 24 characters: " .. UI.player_rows[2].name._text)
session.roster = saved_roster
-- client: the host's list, Disconnect in the header
session.state.role = "client"
session.state.client = { host_name = "Alice", ping = 55, host_version = "0.6.99", roster = {
    { name = "Alice", state = "host", host = true }, { name = "Me", state = "game", ping = 60, me = true },
    { name = "Gleb", state = "loading", ping = 90 } } }
UI.refresh_status()
ok(vis(UI.players_box) and UI.players_title._text == "Players (3)" and UI.player_rows[1].name._text == "Alice"
    and UI.player_rows[1].ping._text == "host" and UI.player_rows[2].name._text == "Me (you)"
    and UI.player_rows[2].ping._text == "60 ms" and UI.player_rows[3].state._text == "loading", "players: client view")
ok(vis(UI.disconnect_row) and not vis(UI.host_row), "client: Disconnect in the header")
do   -- in a friend's world one click does not throw the player out
    local n, real = 0, session.disconnect
    session.disconnect = function() n = n + 1 end
    UI.on_disconnect()
    ok(n == 0 and UI.disconnect_text._text == "Leave for sure?", "Disconnect: the first click asks")
    UI.on_disconnect()
    ok(n == 1 and UI.disconnect_text._text == "Disconnect", "Disconnect: the second one leaves")
    session.disconnect = real
end
session.state.client.roster = nil
UI.refresh_status()
ok(not vis(UI.players_box), "players: client without any list")
i18n.set("ru")
session.state.client.roster = { { name = "Alice", state = "host", host = true }, { name = "Me", state = "game", me = true } }
UI.refresh_status()
ok(UI.players_title._text == "Игроки (2)" and UI.player_rows[2].name._text == "Me (вы)"
    and UI.player_rows[2].state._text == "в игре", "players: Russian")
i18n.set("en")
session.state.role, session.state.client = "standalone", nil
ue.in_main_menu = function() return true end

-- Steam block without the module (a broken install): an error line
package.loaded["sdc_steamlink"] = nil
UI.steam_missing_at = nil
UI.refresh_status()
ok(vis(UI.steam_status_row) and UI.steam_status._text == "Couldn't reach Steam." and not vis(UI.steam_invite)
    and vis(UI.steam_to_ip) and not vis(UI.steam_help),
    "steam: no module -> an error line and the way to the IP tab: " .. tostring(UI.steam_status_row and UI.steam_status_row._vis)
    .. "/" .. tostring(UI.steam_status and UI.steam_status._text) .. "/" .. tostring(UI.steam_invite and UI.steam_invite._vis)
    .. "/" .. tostring(UI.steam_to_ip and UI.steam_to_ip._vis) .. "/" .. tostring(UI.steam_help and UI.steam_help._vis))
UI.user_tab = nil
UI.set_open(false)
UI.toggle_section(UI.ip_section, false)
UI.set_open(true)
ok(UI.default_tab() == "play" and UI.tab == "play" and UI.ip_section.open, "without the Steam link: «Играть вместе» with joining by IP unfolded")
-- a stand-in module in every state
local sl_calls = {}
local sl_friends = {
    { id = "1", name = "Alice", joinable = true, status = "hosting, 0.7.0" },
    { id = "2", name = "Boris", joinable = false, status = "in the game" },
    { id = "3", name = "Cleo", joinable = true, status = "hosting" },
}
local sl_state, sl_detail, sl_restart, sl_key = "ready", nil, false, nil
local sl_join_result = { true }
package.loaded["sdc_steamlink"] = {
    status = function()
        return { state = sl_state, detail = sl_detail, detail_key = sl_key, friends_only = true, helper = true,
                 restart_needed = sl_restart, peers = 0 }
    end,
    friends = function() return sl_friends end,
    join = function(id) sl_calls[#sl_calls + 1] = "join " .. id return table.unpack(sl_join_result) end,
    invite = function() sl_calls[#sl_calls + 1] = "invite" return false, "The Steam overlay did not open.", "sl_overlay" end,
    tr = function(key) return key == "sl_st_restart" and "Restart the game once: the mod changed its network settings." or key end,
}
local expect = {
    off = "Joining through Steam is off (setting steam_link).", no_steam = "Steam is not running.",
    starting = "Starting the Steam link…", ready = "Steam is ready: join a friend or invite one.",
    hosting = "Open to your Steam friends. Connected: 1", joining = "Joining through Steam…",
    connected = "Connected through Steam.", error = "The Steam helper stopped.",
}
for _, st in ipairs({ "off", "no_steam", "starting", "ready", "hosting", "joining", "connected", "error" }) do
    sl_state = st
    sl_detail = expect[st]   -- the module's own sentence (sdc_steamlink.status gives one for every state)
    UI.refresh_status()
    local usable = st == "ready" or st == "hosting" or st == "connected"
    ok(vis(UI.steam_status_row) and UI.steam_status._text == expect[st] and not vis(UI.steam_later),
        "steam " .. st .. ": " .. tostring(UI.steam_status._text))
    ok(vis(UI.steam_invite) == usable, "steam " .. st .. ": invite button " .. tostring(usable))
    ok(vis(UI.friend_rows[1].row) == usable, "steam " .. st .. ": friends list " .. tostring(usable))
    ok(vis(UI.steam_note) == (st == "hosting"), "steam " .. st .. ": friends-only note")
    ok(not vis(UI.steam_detail), "steam " .. st .. ": no second line without a restart")
end
-- the restart the mod asks for: in error (its own sentence) and as a line under another state
sl_state, sl_detail, sl_key = "error", "Restart the game once: the mod changed its network settings.", "sl_st_restart"
UI.refresh_status()
ok(UI.steam_status._text == "Restart the game once: the mod changed its network settings."
    and not vis(UI.steam_invite) and vis(UI.steam_to_ip), "steam: restart needed (error state)")
sl_state, sl_detail, sl_key, sl_restart = "ready", expect.ready, nil, true
UI.refresh_status()
ok(vis(UI.steam_detail) and UI.steam_detail._text:find("Restart the game once", 1, true) ~= nil,
    "steam: restart needed under another state")
sl_restart = false
sl_state = "ready"
UI.refresh_status()
ok(UI.friend_rows[1].name._text == "Alice" and UI.friend_rows[2].name._text == "Cleo"
    and UI.friend_rows[3].name._text == "Boris", "steam: joinable friends first")
ok(vis(UI.friend_rows[1].join) and vis(UI.friend_rows[2].join) and not vis(UI.friend_rows[3].join),
    "steam: Join only on joinable friends")
ok(UI.friend_rows[1].status._text == "hosting, 0.7.0" and UI.friend_rows[3].status._text == "in the game",
    "steam: the module's status text")
ok(vis(UI.steam_help) and not vis(UI.steam_to_ip), "Steam ready: how it works, no pointer to IP")
sl_friends = {
    { id = "1", name = "Alice", joinable = true, version = session.VERSION, status = "hosting" },
    { id = "4", name = "Dmitry", joinable = true, version = "0.6.1", status = "other mod version: 0.6.1" },
}
UI.refresh_status()
ok(vis(UI.friend_rows[1].join) and vis(UI.friend_rows[2].join)
    and UI.friend_rows[2].status._text == "mod 0.6.1", "steam: another mod version can be joined (the warning asks first); the row names the version")
ok(UI.can_join_friend({ joinable = true }) and not UI.can_join_friend({ joinable = false })
    and UI.can_join_friend({ joinable = true, version = "0.1" }), "can_join_friend")
ok(UI.friend_other_version({ version = "0.1" }) and not UI.friend_other_version({ version = session.VERSION })
    and not UI.friend_other_version({}), "friend_other_version (unknown = the same)")
do  -- Join on that friend: nothing is joined until the warning is answered (tests/mock_version_gate.lua has the rest)
    local jb = {}
    for _, b in ipairs(UI.buttons) do if b.label == "btn_steam_join" then jb[#jb + 1] = b end end
    local n0 = #sl_calls
    -- the row got another friend this very moment: the click was meant for the one before
    UI.friend_rows[2].changed_at = os.clock()
    jb[2].fn()
    ok(#sl_calls == n0 and UI.version_gate_model() == nil, "Join on a row that has just got another friend: nothing")
    for _, r in ipairs(UI.friend_rows) do r.changed_at = nil end
    jb[2].fn()
    local gm = UI.version_gate_model()
    ok(#sl_calls == n0 and gm ~= nil and gm.pre and gm.mode == "dialog" and gm.side == "host" and gm.theirs.version == "0.6.1",
        "Join on a friend with an older mod: the warning first, no join yet")
    UI.gate_leave()
    ok(UI.version_gate_model() == nil and #sl_calls == n0, "«Не подключаться»: nothing joined")
    jb[2].fn()
    UI.gate_continue()
    ok(sl_calls[#sl_calls] == "join 4" and UI.version_gate_model() == nil, "«Всё равно подключиться»: joined")
    jb[1].fn()
    ok(sl_calls[#sl_calls] == "join 1" and UI.version_gate_model() == nil, "the same version: joined at once")
end
sl_friends = {
    { id = "1", name = "Alice", joinable = true, status = "hosting, 0.7.0" },
    { id = "2", name = "Boris", joinable = false, status = "in the game" },
    { id = "3", name = "Cleo", joinable = true, status = "hosting" },
}
UI.refresh_status()
UI.user_tab = nil
ok(UI.default_tab() == "play", "default tab: «Играть вместе»")
UI.set_open(false)
UI.toggle_section(UI.ip_section, false)
UI.set_open(true)
ok(UI.tab == "play" and not UI.ip_section.open, "the Steam link ready: joining by IP stays folded")
UI.pick_tab("char")
UI.set_open(false)
UI.set_open(true)
ok(UI.tab == "char" and UI.default_tab() == "char", "the picked tab is remembered")
local to_ip = nil
for _, b in ipairs(UI.buttons) do if b.label == "btn_go_ip" then to_ip = b end end
UI.pick_tab("steam")
ok(UI.tab == "play" and UI.user_tab == "play", "the old tab name «steam» is «Играть вместе»")
to_ip.fn()
ok(UI.tab == "play" and UI.ip_section.open, "«Join by IP» unfolds joining by IP")
UI.toggle_section(UI.ip_section, false)
UI.pick_tab("ip")
ok(UI.tab == "play" and UI.ip_section.open, "the old tab name «ip» is «Играть вместе» with joining by IP unfolded")
UI.user_tab = nil
local join_btn, invite_btn = nil, nil
for _, b in ipairs(UI.buttons) do
    if b.label == "btn_steam_join" and not join_btn then join_btn = b end
    if b.label == "btn_steam_invite" then invite_btn = b end
end
UI.toasts = {}
join_btn.fn()
ok(sl_calls[#sl_calls] == "join 1" and #UI.toasts == 0, "steam: Join calls join(id) of that row (started: no toast)")
sl_join_result = { false, "You are connected to another server.", "already_client" }
join_btn.fn()
ok(last_route_text() == "You are connected to another server.", "steam: a refused join shows the module's reason")
sl_join_result = { true }
UI.toasts = {}
invite_btn.fn()
ok(sl_calls[#sl_calls] == "invite" and last_route_text() == "The Steam overlay did not open.",
    "steam: Invite calls invite(); its failure is told")
sl_friends = {}
UI.refresh_status()
ok(vis(UI.steam_none) and not vis(UI.friend_rows[1].row), "steam: no friends playing")
session.state.role, session.state.remote_pcs = "host", {}
ue.in_main_menu = function() return false end
UI.refresh_status()
ok(UI.status_body._text == "Nobody yet. Your friend joins through Steam, from the friends list in their panel.",
    "host hint mentions Steam")
package.loaded["sdc_steamlink"] = function() end   -- a broken module value
UI.refresh_status()
ok(UI.steam_status._text == "Couldn't reach Steam." and vis(UI.steam_to_ip), "steam: a broken module counts as missing")
package.loaded["sdc_steamlink"] = nil
session.state.role = "standalone"

log.TEXT.sl_st_hosting = log.TEXT.sl_st_hosting or { "Open to Steam friends · connected: %d", "Открыт для друзей в Steam · подключено: %d" }
cfg.set("language", "ru")
ok(log.tr("sl_st_hosting", 2) == "Мир открыт для друзей в Steam. Подключено: 2", "Steam link texts without '·' (RU)")
cfg.set("language", "en")
ok(log.tr("sl_st_hosting", 2) == "Open to your Steam friends. Connected: 2", "Steam link texts without '·' (EN)")
cfg.set("language", "auto")
for _, k in ipairs({ "steam_link", "steam_link_friends_only", "steam_link_allow", "game_ui_input", "notes_relay",
                     "notes_owner_only" }) do
    if i18n.schema_row(k) then
        local want = nil
        if k == "steam_link" or k == "steam_link_friends_only" then want = "connect" end
        ok(uitext.where(k) == want, "where " .. k .. " is shown: " .. tostring(uitext.where(k)))
    end
end

ok(#errors == 0, "no log errors: " .. table.concat(errors, " | "))
print = real_print
print(string.format("ui_i18n: %d checks, %d failed%s", pass + fail, fail, fail == 0 and ", ALL OK" or ""))
os.exit(fail == 0 and 0 or 1)
