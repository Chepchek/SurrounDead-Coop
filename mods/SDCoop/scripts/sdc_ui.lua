-- SDCoop: everything the mod draws itself, built from plain UMG classes at
-- runtime (no Blueprint assets needed): the co-op panel, the important
-- notices, the join cover with the version warning, the players table.
--
-- Widget tree:
--   UserWidget (outer = GameInstance, survives level changes)
--     CanvasPanel  (self-hit-test-invisible: never blocks the game)
--       Border "join cover" - full screen while this game joins a friend: an
--                             opaque dark screen with one band across it
--       Border "gate"       - the version warning: the same band, on the
--                             cover or over a shaded game
--       VerticalBox "notices" - top centre, under the compass: important
--                             cards, a compact line for the ones not yet
--                             acknowledged, waits; ordinary messages only
--                             where the game's own notifications are not
--                             there (main menu, panel open)
--       Overlay "panel" - a sheet across the top edge, as tall as its
--                         content and at most 65% of the screen (the health
--                         bars and the hotbar stay in sight; the page
--                         scrolls inside):
--         Border (sheet)
--           strip:  the tabs (Играть вместе / Персонаж / Мир / Настройки),
--                   at its right end the state and who is in the world
--           attention: the newest important notice until "Got it"
--           ScrollBox: the active tab's page, in columns
--           footer: what was saved / the mod, its author, its page /
--                   report a bug / Close
--       Border "players table" - top right
--
-- One visual language (C below): graphite surfaces, off-white text, one
-- off-white button for the thing to do next (dark text on it); colour only
-- for state: green = in the game, amber = not yet / not answering, coral =
-- what went wrong or needs reading. Corners are rounded by the engine's
-- RoundedBox brush (no textures).
--
-- Every setting in the panel is applied and saved when it is changed (there
-- is no Save button): a switch at its click, a field once it has stayed the
-- same for a second (read at 4 Hz while its tab shows), and once more when
-- the tab or the panel goes.
--
-- Text comes from sdc_i18n and sdc_uitext (Russian / English); every text is
-- registered with the function that makes it, so a language change relabels
-- the panel in place. Folded parts build their body the first time they
-- open.
--
-- UE4SS cannot bind Lua functions to UMG delegates, so button clicks are
-- detected by polling UButton::IsPressed every frame while the panel is open
-- (press -> release over the button = click); only buttons on the shown tab
-- inside open sections, and not collapsed (show(w, false) on the button or
-- on a row it is gated by), are polled.

local log = require("sdc_log")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local session = require("sdc_session")
local i18n = require("sdc_i18n")
local notice = require("sdc_notice")
local uitext = require("sdc_uitext")
local T = i18n.T

local UI = {
    VERSION = "?",
    widget = nil, tree = nil, canvas = nil, panel = nil,
    status_title = nil, status_body = nil,
    inputs = {}, checks = {}, fields = {}, buttons = {}, active = {}, active_dirty = true,
    ltexts = {}, gtexts = {}, sections = {}, pages = {},
    tab = nil,
    open = false, shown = nil, input_mode_changed = false,
    toasts = {},
    build_failures = 0, builds = 0, last_map = nil,
    -- widgets collapsed by show(w, false) (weak keys: the wrappers this
    -- module holds); a button gated by one of them is not polled
    off = setmetatable({}, { __mode = "k" }),
}

local VIS_VISIBLE, VIS_COLLAPSED, VIS_HIDDEN, VIS_HIT_TEST_INVISIBLE, VIS_SELF_HIT_TEST_INVISIBLE = 0, 1, 2, 3, 4
local HALIGN_FILL, HALIGN_LEFT, HALIGN_CENTER, HALIGN_RIGHT = 0, 1, 2, 3
local VALIGN_FILL, VALIGN_TOP, VALIGN_CENTER = 0, 1, 2
local SIZE_FILL = 1
local JUSTIFY_CENTER = 1

-- Slate units (DPI-scaled like the game's own UI: 1920 across at 16:9).
local PAD = 44             -- the sheet's side padding
local GAP = 44             -- between the columns of a page
local SHEET_MAX = 0.65     -- the sheet's share of the screen height at most
local TABS = { "play", "char", "world", "settings" }
-- Names the tabs had before (ui_test.txt, a notice's action, old habits):
-- Steam and IP are parts of «Играть вместе», the History a group of the settings.
local TAB_ALIAS = { steam = "play", ip = "play", log = "settings" }
-- Fold chevron: "›" (the engine font has no ▸ / ▾), turned 90° when open.
local CHEVRON = "›"

-- Colour tokens (sRGB hex; Slate colours are linear).
local function srgb(hex, a)
    local function ch(i)
        local c = tonumber(hex:sub(i, i + 1), 16) / 255
        return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
    end
    return { R = ch(1), G = ch(3), B = ch(5), A = a or 1 }
end

local C = {
    sheet       = srgb("1E2023"),         -- the panel (opaque: the world and the game's notices do not show through its text)
    card        = srgb("1E2023"),         -- the same, opaque: bands, notices over the game
    strip       = srgb("16181A"),         -- the tab strip
    cover       = srgb("101113"),         -- the join cover (opaque: nothing of the world shows through)
    shade       = srgb("050A0C", 0.62),   -- behind the version warning when there is no cover
    hud         = srgb("101113", 0.82),   -- the players table over the game
    well        = srgb("101113"),         -- sunk: fields, the track of a choice or a switch
    raise       = srgb("34373C"),         -- raised: quiet buttons, plus / minus
    raise_hover = srgb("42464C"),
    ghost_hover = srgb("2A2D31"),         -- tabs, links, list rows under the cursor
    sel         = srgb("565B63"),         -- the chosen one of several, a switch that is on
    line        = srgb("34373C"),         -- dividers, a step not reached
    text        = srgb("EDEBE5"),
    cap         = srgb("B0B3B8"),         -- captions, help
    off         = srgb("868A91"),         -- a dot with nothing to say, a switch's knob when off
    mint        = srgb("EDE9DF"),         -- the one main button, the chosen tab's line, the step going on
    ink         = srgb("101113"),         -- text on the main button
    green       = srgb("58C777"),         -- in the game
    amber       = srgb("E2B45A"),         -- not yet
    orange      = srgb("E08A4A"),         -- a player who does not answer (between "not yet" and "went wrong")
    coral       = srgb("E5705E"),         -- what went wrong, what has to be read
    clear       = { R = 0, G = 0, B = 0, A = 0 },
    white       = { R = 1, G = 1, B = 1, A = 1 },
}
C.warn = C.amber
-- A notice's dot by its kind.
local KIND = { info = C.cap, ok = C.green, warn = C.amber, err = C.coral }

local COL = {
    primary   = { base = C.mint, hover = C.white, text = C.ink },
    secondary = { base = C.raise, hover = C.raise_hover, text = C.text },
    ghost     = { base = C.clear, hover = C.ghost_hover, text = C.text },
    seg       = { base = C.clear, hover = C.ghost_hover, text = C.cap },
    seg_on    = { base = C.sel, hover = C.sel, text = C.text },
    bare      = { base = C.clear, hover = C.clear, text = C.text },
}
-- The colours a chosen / not chosen button of each kind has (set_chosen).
local PAIR = {
    button = { on = COL.primary, off = COL.secondary },
    seg    = { on = COL.seg_on, off = COL.seg },
}
-- Build context: the tab and the foldable section new buttons belong to
-- (a button is polled only while both are shown).
local CTX = { tab = nil, sec = nil }

-- ---------------------------------------------------------------------------
-- Widget construction helpers
-- ---------------------------------------------------------------------------

local class_cache = {}
local function umg_class(short)
    local c = class_cache[short]
    if ue.valid(c) then return c end
    c = ue.find_object("/Script/UMG." .. short)
    if not c then error("UMG class not found: " .. short) end
    class_cache[short] = c
    return c
end

local function new(short)
    local o = StaticConstructObject(umg_class(short), UI.tree)
    if not ue.valid(o) then error("cannot construct UMG." .. short) end
    return o
end

local function margin(l, t, r, b)
    return { Left = l or 0, Top = t or 0, Right = r or 0, Bottom = b or 0 }
end

local function set_color(tb, color)
    pcall(function() tb:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end)
end

-- Engine font (typefaces "Regular" / "Bold"; it has Cyrillic).
local function set_font(tb, size, bold)
    pcall(function()
        local f = tb.Font
        f.Size = size
        f.TypefaceFontName = FName(bold and "Bold" or "Regular")
        tb:SetFont(f)
    end)
end

-- Remembers that `w` is collapsed (off = true) or shown: the buttons it
-- gates leave / join the polled list.
local function mark_off(w, off)
    if w == nil then return end
    off = off and true or nil
    if UI.off[w] ~= off then
        UI.off[w] = off
        UI.active_dirty = true
    end
end

local function show(w, on, vis)
    if ue.valid(w) then
        pcall(function() w:SetVisibility(on and (vis or VIS_SELF_HIT_TEST_INVISIBLE) or VIS_COLLAPSED) end)
    end
    mark_off(w, not on)
end

-- opts: bold, wrap (wrap at the width the layout gives), justify
local function text(s, size, color, opts)
    opts = opts or {}
    local t = new("TextBlock")
    pcall(function() t:SetText(FText(s or "")) end)
    set_font(t, size or 15, opts.bold)
    set_color(t, color or C.text)
    if opts.wrap then
        pcall(function() t.AutoWrapText = true end)
        pcall(function() t:SetAutoWrapText(true) end)
    end
    if opts.justify then pcall(function() t:SetJustification(opts.justify) end) end
    return t
end

-- A text maker: a catalog key (with arguments) or a function.
local function lfn(key, ...)
    if type(key) == "function" then return key end
    local n, args = select("#", ...), { ... }
    return function() return T(key, table.unpack(args, 1, n)) end
end

-- kind: "text" (SetText) | "tip" (SetToolTipText) | "hint" (SetHintText)
local function bind(w, f, kind)
    UI.ltexts[#UI.ltexts + 1] = { w = w, f = f, kind = kind or "text" }
end

local function ltext(key, size, color, opts)
    local f = lfn(key)
    local t = text(f(), size, color, opts)
    bind(t, f)
    return t
end

-- Texts drawn in the game's own menu font once it is known (apply_game_font).
local function game_font(t, size)
    UI.gtexts[#UI.gtexts + 1] = { w = t, size = size }
end

local function vadd(vb, w, top, bottom, left, right)
    local slot = vb:AddChildToVerticalBox(w)
    pcall(function() slot:SetPadding(margin(left, top, right, bottom)) end)
    return slot
end

local function hadd(hb, w, fill, left, valign)
    local slot = hb:AddChildToHorizontalBox(w)
    pcall(function() slot:SetVerticalAlignment(valign or VALIGN_CENTER) end)
    if fill then pcall(function() slot:SetSize({ Value = type(fill) == "number" and fill or 1.0, SizeRule = SIZE_FILL }) end) end
    if left then pcall(function() slot:SetPadding(margin(left, 0, 0, 0)) end) end
    return slot
end

local function sized(w, width, height)
    local sb = new("SizeBox")
    if width then pcall(function() sb:SetWidthOverride(width) end) end
    if height then pcall(function() sb:SetHeightOverride(height) end) end
    if w then sb:SetContent(w) end
    return sb
end

-- Rounded corners for a Border: the engine's RoundedBox brush (as the chat's
-- plates and the dots; no texture). radius: Slate units, or "pill" (half the
-- height). Set before the colour, which is what makes the brush be drawn
-- again. Where the engine refuses, the box stays square.
local function round(bd, radius)
    pcall(function()
        local br = bd.Background
        br.DrawAs = 4                             -- ESlateBrushDrawType::RoundedBox
        if radius == "pill" then
            br.OutlineSettings.RoundingType = 1   -- HalfHeightRadius
        else
            br.OutlineSettings.RoundingType = 0   -- FixedRadius
            local r = br.OutlineSettings.CornerRadii
            r.X, r.Y, r.Z, r.W = radius, radius, radius, radius
        end
    end)
    return bd
end

-- A filled box around `content`; `radius`: rounded corners.
local function box(content, color, l, t, r, b, radius)
    local bd = new("Border")
    if radius then round(bd, radius) end
    pcall(function() bd:SetBrushColor(color) end)
    pcall(function() bd:SetPadding(margin(l, t, r, b)) end)
    if content then bd:SetContent(content) end
    return bd
end

local function line()
    return sized(box(nil, C.line), nil, 1)
end

-- A small round dot (status, player rows, notices).
local function dot(color, size)
    local d = box(nil, color or C.off, 0, 0, 0, 0, "pill")
    return d, sized(d, size or 10, size or 10)
end

-- A clickable area: Border (its colour is the look) > Button (invisible,
-- not focusable: a click must not take keyboard focus from the game's menu)
-- > content. Returns the border and the polled record. radius: the border's
-- corners (8; false = square).
local function clickable(content, colors, handler, label, radius)
    local bg = new("Border")
    if radius ~= false then round(bg, radius or 8) end
    pcall(function() bg:SetBrushColor(colors.base) end)
    pcall(function() bg:SetPadding(margin()) end)
    local b = new("Button")
    pcall(function() b:SetBackgroundColor(C.clear) end)
    ue.set_prop(b, "IsFocusable", false)
    local s = b:SetContent(content)
    pcall(function() s:SetHorizontalAlignment(HALIGN_FILL) end)
    pcall(function() s:SetVerticalAlignment(VALIGN_FILL) end)
    pcall(function() s:SetPadding(margin()) end)
    bg:SetContent(b)
    local rec = { w = b, bg = bg, was = false, fn = handler, label = label or "?", colors = colors,
                  hovered = false, tab = CTX.tab, sec = CTX.sec, gates = { bg } }
    UI.buttons[#UI.buttons + 1] = rec
    UI.active_dirty = true
    return bg, rec
end

-- More widgets whose collapse hides button record `rec` (a row it is in).
local function gate(rec, ...)
    for i = 1, select("#", ...) do
        local w = select(i, ...)
        if w ~= nil then rec.gates[#rec.gates + 1] = w end
    end
    UI.active_dirty = true
end

-- A record polled by its owner's own loop (the join cover, the version
-- warning: the panel's loop runs only while the panel is open).
local function unpolled(rec)
    for n = #UI.buttons, 1, -1 do
        if UI.buttons[n] == rec then table.remove(UI.buttons, n) break end
    end
    return rec
end

local function tip(w, f)
    pcall(function() w:SetToolTipText(FText(f())) end)
    bind(w, f, "tip")
end

-- A full-width button with a label that wraps instead of overflowing.
-- kind: "primary" (the one main button: off-white, dark text) | nil (quiet).
-- Returns the border, the polled record and the label.
local function button(key, kind, handler, min_h)
    local colors = kind == "primary" and COL.primary or COL.secondary
    local t = ltext(key, 15, colors.text, { bold = true, wrap = true, justify = JUSTIFY_CENTER })
    game_font(t, 15)
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(min_h or 42) end)
    local ss = sb:SetContent(t)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetHorizontalAlignment(HALIGN_FILL) end)
    pcall(function() ss:SetPadding(margin(14, 4, 14, 4)) end)
    local bg, rec = clickable(sb, colors, handler, type(key) == "string" and key or "button")
    rec.text, rec.pair = t, PAIR.button
    return bg, rec, t
end

-- A button that is the chosen one of several: a segment of a choice (the
-- language, who can join), or a button that becomes the main one (the
-- version warning).
local function set_chosen(rec, on)
    local pair = rec.pair or PAIR.button
    local colors = on and pair.on or pair.off
    if rec.colors == colors then return end
    rec.colors, rec.hovered = colors, false
    if ue.valid(rec.bg) then pcall(function() rec.bg:SetBrushColor(colors.base) end) end
    if ue.valid(rec.text) then set_color(rec.text, colors.text) end
end

-- A small button for a row of a list: as wide as its label, one line (an
-- auto-sized slot gives a wrapping text an unstable width).
local function small_button(key, handler, min_h, kind)
    local colors = kind == "primary" and COL.primary or COL.secondary
    local t = ltext(key, 13, colors.text, { bold = true, justify = JUSTIFY_CENTER })
    game_font(t, 13)
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(min_h or 32) end)
    local ss = sb:SetContent(t)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetPadding(margin(12, 1, 12, 1)) end)
    local bg, rec = clickable(sb, colors, handler, type(key) == "string" and key or "button")
    rec.text, rec.pair = t, PAIR.button
    return bg, rec
end

-- A link: underlined by a line of its own colour, no plate until hovered.
local function link(key, handler, label, size, color)
    local t = ltext(key, size or 13, color or C.text, { bold = true })
    local col = new("VerticalBox")
    vadd(col, t, 0, 1)
    vadd(col, sized(box(nil, color or C.cap), nil, 1), 0, 0)
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(30) end)
    local ss = sb:SetContent(col)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetPadding(margin(4, 0, 4, 0)) end)
    local bg, rec = clickable(sb, COL.ghost, handler, label or (type(key) == "string" and key or "link"), 6)
    rec.text = t
    return bg, rec
end

-- One choice of several: a sunk track with the options in it, the chosen
-- one raised. Returns the track, the records by value. `vertical`: the
-- options under each other; `per_row`: that many in a row (the rest wrap).
-- options: { value, label key }...; pick(value) on a click.
local function segments(options, pick, opts)
    opts = opts or {}
    local recs = {}
    local outer = new("VerticalBox")
    local per_row = opts.vertical and 1 or (opts.per_row or #options)
    local row
    for i, o in ipairs(options) do
        if (i - 1) % per_row == 0 then
            row = new("HorizontalBox")
            vadd(outer, row, i > 1 and 3 or 0, 0)
        end
        local t = ltext(o[2], 14, COL.seg.text, { bold = true, justify = JUSTIFY_CENTER })
        game_font(t, 14)
        local sb = new("SizeBox")
        pcall(function() sb:SetMinDesiredHeight(opts.height or 34) end)
        local ss = sb:SetContent(t)
        pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
        pcall(function() ss:SetHorizontalAlignment(HALIGN_FILL) end)
        pcall(function() ss:SetPadding(margin(8, 2, 8, 2)) end)
        local bg, rec = clickable(sb, COL.seg, function() pick(o[1]) end, o[2], 6)
        rec.text, rec.pair = t, PAIR.seg
        if opts.tip then tip(rec.w, opts.tip) end
        hadd(row, bg, true, (i - 1) % per_row > 0 and 3 or nil, VALIGN_FILL)
        recs[o[1]] = rec
    end
    return box(outer, C.well, 4, 4, 4, 4, 9), recs
end

local function caption(key)
    return ltext(key, 14, C.cap, { wrap = true })
end

-- A column's heading (the game's menu font).
local function heading(key)
    local t = ltext(key, 19, C.text, { bold = true, wrap = true })
    game_font(t, 19)
    return t
end

-- A smaller heading inside a column.
local function subhead(key)
    return ltext(key, 15, C.text, { bold = true, wrap = true })
end

-- A small label: who a setting is for, when it starts to work.
local function tag(key, color)
    return ltext(key, 14, color or C.cap)
end

-- Columns of a page: a HorizontalBox of VerticalBoxes with GAP between
-- them. weights: the share of each (1 = equal) or a fixed width ({ w = n }).
local function columns(weights)
    local hb = new("HorizontalBox")
    local cols = {}
    for i, wt in ipairs(weights) do
        local col = new("VerticalBox")
        cols[i] = col
        if type(wt) == "table" then
            hadd(hb, sized(col, wt.w, nil), false, i > 1 and GAP or nil, VALIGN_TOP)
        else
            hadd(hb, col, wt, i > 1 and GAP or nil, VALIGN_TOP)
        end
    end
    return hb, cols
end

local function input_box(value, hint_f)
    local e = new("EditableTextBox")
    pcall(function() e:SetText(FText(value or "")) end)
    if hint_f then
        pcall(function() e:SetHintText(FText(hint_f())) end)
        bind(e, hint_f, "hint")
    end
    pcall(function() e.WidgetStyle.TextStyle.Font.Size = 15 end)
    -- the default style is light text on a light box: a sunk dark field
    pcall(function() e.WidgetStyle.BackgroundColor = { SpecifiedColor = C.well, ColorUseRule = 0 } end)
    pcall(function() e.WidgetStyle.ForegroundColor = { SpecifiedColor = C.text, ColorUseRule = 0 } end)
    pcall(function() e.WidgetStyle.FocusedForegroundColor = { SpecifiedColor = C.white, ColorUseRule = 0 } end)
    pcall(function() e.WidgetStyle.Padding = { Left = 12, Top = 9, Right = 12, Bottom = 9 } end)
    pcall(function() e:SetForegroundColor(C.text) end)
    return e
end
-- An input bound to a config key (a field: applied when it changes).
local function input(key, hint_key)
    local e = input_box(tostring(cfg.get(key) or ""), hint_key and lfn(hint_key) or nil)
    UI.inputs[key] = e
    UI.fields[key] = { kind = "input", w = e, shown = tostring(cfg.get(key) or ""), tab = CTX.tab, sec = CTX.sec }
    return e
end

-- ---------------------------------------------------------------------------
-- Settings <-> widgets. There is no Save button: a box or a field of the
-- shown tab is read at 4 Hz (UMG tells Lua nothing), a change goes to the
-- config and to disk at once. A field being typed in is taken once it has
-- stayed the same for a second, or when its tab or the panel goes.
-- ---------------------------------------------------------------------------

local INPUT_SETTLE_TICKS = 4   -- 4 Hz: one second

local function sec_open(sec)
    while sec do
        if not sec.open then return false end
        sec = sec.parent
    end
    return true
end

local function field_value(f)
    if not ue.valid(f.w) then return nil end
    -- a switch keeps its own state (set by its click); only a real answer
    -- counts: a widget that is going must never untick a setting
    if f.kind == "check" then
        if type(f.sw.on) == "boolean" then return f.sw.on end
        return nil
    end
    local ok, v = pcall(function() return f.w:GetText() end)
    -- no text read (a widget that is going): unknown, never "the field is empty"
    if ok and v ~= nil then return ue.str(v) end
    return nil
end

local function field_show(f, v)
    f.shown, f.wait = v, nil
    if not ue.valid(f.w) then return end
    if f.kind == "check" then
        f.sw.on = v == true
        UI.paint_switch(f.sw)
    else
        pcall(function() f.w:SetText(FText(tostring(v))) end)
    end
end

-- What the footer says about the last save: "saved" | "restart" | "failed".
local function set_save_state(state)
    if state == UI.save_state then return end
    UI.save_state = state
    if not ue.valid(UI.save_note) then return end
    local key = state == "failed" and "ft_failed" or (state == "restart" and "ft_restart"
        or (state == "saved" and "ft_saved" or "ft_hint"))
    pcall(function() UI.save_note:SetText(FText(T(key))) end)
    set_color(UI.save_note, state == "failed" and C.coral or C.cap)
end

-- A switch: a pill track with a knob, left = off, right = on.
function UI.paint_switch(sw)
    if not ue.valid(sw.track) then return end
    pcall(function() sw.track:SetBrushColor(sw.on and C.cap or C.raise) end)
    -- on the slot too: a switch not drawn yet (a group never opened) takes its
    -- alignment from there, and the slot's own is "fill" (the knob stretched)
    local al = sw.on and HALIGN_RIGHT or HALIGN_LEFT
    pcall(function() sw.track:SetHorizontalAlignment(al) end)
    pcall(function() sw.seat.Slot:SetHorizontalAlignment(al) end)
    pcall(function() sw.knob:SetBrushColor(sw.on and C.ink or C.off) end)
end

-- A setting was changed in the panel (already in the config).
local function on_changed(key, v, f)
    log.info("ui: setting %s = %s", key, log.ascii(tostring(v)))
    if f.when == "restart" then UI.restart_pending = true end
    if f.rule then UI.on_world_check(key, v) end
    if key == "players_hud" then
        UI.hud_sig = nil
        pcall(UI.update_players_hud)
    end
end

-- Reads the fields of the shown tab (`final`: every field, and what is
-- being typed is taken now) and saves what changed. Returns true when
-- nothing is left unsaved.
local function apply_fields(final)
    local dirty, bad = false, {}
    for key, f in pairs(UI.fields) do
        if final or (f.tab == UI.tab and sec_open(f.sec)) then
            local v = field_value(f)
            if v ~= nil and f.kind == "check" then
                if v ~= f.shown then
                    f.shown = v
                    cfg.set(key, v)
                    dirty = true
                    on_changed(key, v, f)
                end
            elseif v ~= nil then
                if v ~= f.shown then
                    f.shown, f.wait = v, INPUT_SETTLE_TICKS
                end
                if f.wait then
                    f.wait = f.wait - 1
                    if final or f.wait <= 0 then
                        local before = tostring(cfg.get(key) or "")
                        if cfg.set(key, v) == false then bad[#bad + 1] = uitext.label(key) end
                        local now = tostring(cfg.get(key) or "")
                        -- a number box shows the number kept ("30 %" -> 30;
                        -- no number in it: the value it had)
                        if cfg.kind and cfg.kind(key) == "int" and v ~= now then
                            field_show(f, now)
                        else
                            f.wait = nil
                        end
                        if now ~= before then
                            dirty = true
                            on_changed(key, now, f)
                        end
                    end
                end
            end
        end
    end
    if #bad > 0 then
        table.sort(bad)
        log.say("settings_num_bad", "warn", 8, table.concat(bad, ", "))
    end
    if dirty or UI.unsaved then
        local ok = cfg.save()
        UI.unsaved = not ok
        if not ok and UI.save_state ~= "failed" then log.say("settings_failed", "err") end
        set_save_state(ok and (UI.restart_pending and "restart" or "saved") or "failed")
    end
    return not UI.unsaved
end
UI.apply_fields = apply_fields

-- A switch bound to a config key (a field: applied and saved at its click).
-- UI.checks[key] answers IsChecked / SetIsChecked as a check box would (the
-- test hooks and the tests set a switch through it; the next tick takes it).
local function switch(key, extra)
    local sw = { on = cfg.get(key) == true }
    sw.knob = box(nil, C.off, 0, 0, 0, 0, "pill")
    sw.seat = sized(sw.knob, 18, 18)
    sw.track = box(sw.seat, C.raise, 3, 3, 3, 3, "pill")
    pcall(function() sw.track:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() sw.seat.Slot:SetVerticalAlignment(VALIGN_CENTER) end)
    local f = { kind = "check", w = sw.track, sw = sw, shown = sw.on, tab = CTX.tab, sec = CTX.sec }
    for k, v in pairs(extra or {}) do f[k] = v end
    local bg, rec = clickable(sized(sw.track, 46, 24), COL.bare, function()
        sw.on = not sw.on
        UI.paint_switch(sw)
        pcall(apply_fields)
    end, "switch " .. key, "pill")
    UI.paint_switch(sw)
    UI.fields[key] = f
    UI.checks[key] = {
        w = rec.w,   -- the button: its tooltip
        IsChecked = function() return sw.on end,
        SetIsChecked = function(_, v)
            sw.on = v == true
            UI.paint_switch(sw)
        end,
    }
    return bg, rec
end

-- Minus / plus on a number field: one step (bigger for big numbers), taken
-- at once; the config keeps the number within its limits.
function UI.step_field(key, dir)
    local f = UI.fields[key]
    if not f then return end
    local cur = tonumber(field_value(f)) or tonumber(cfg.get(key)) or 0
    local step = cur >= 100 and 10 or (cur >= 30 and 5 or 1)
    local v = tostring(math.max(0, math.floor(cur + dir * step)))
    pcall(function() f.w:SetText(FText(v)) end)
    f.shown, f.wait = v, 1
    pcall(apply_fields)
end

-- A number: minus, the field (it can be typed in too), plus.
local function stepper(key)
    -- Minus / plus drawn from bars (no glyph the font may lack).
    local function glyph(plus)
        local ov = new("Overlay")
        local function bar(w, h)
            local s = ov:AddChildToOverlay(sized(box(nil, C.text), w, h))
            pcall(function() s:SetHorizontalAlignment(HALIGN_CENTER) end)
            pcall(function() s:SetVerticalAlignment(VALIGN_CENTER) end)
        end
        bar(12, 2)
        if plus then bar(2, 12) end
        return sized(ov, 34, 34)
    end
    local hb = new("HorizontalBox")
    local e = input(key)
    pcall(function() e:SetJustification(JUSTIFY_CENTER) end)
    local mb, mrec = clickable(glyph(false), COL.secondary, function() UI.step_field(key, -1) end, "minus " .. key)
    local pb, prec = clickable(glyph(true), COL.secondary, function() UI.step_field(key, 1) end, "plus " .. key)
    hadd(hb, mb, false)
    hadd(hb, sized(e, 72), false, 6, VALIGN_FILL)
    hadd(hb, pb, false, 6)
    return hb, e, mrec, prec
end

-- The IP tab's password field: the password kept for the address in the
-- settings (sdc_admin.saved_pw). Not a field: its own rules (keep_ip_pw on
-- Join and when the panel closes, JC.enter), so one left as shown is never
-- kept for another address.
local function fill_ip_pw()
    local a = package.loaded["sdc_admin"]
    if not ue.valid(UI.ip_pw) or type(a) ~= "table" or type(a.saved_pw) ~= "function" then return end
    local ok, v = pcall(function() return a.saved_pw(a.pw_target(cfg.get("host_ip"), cfg.get("port"))) end)
    v = ok and type(v) == "string" and v or ""
    UI.ip_pw_shown = v
    pcall(function() UI.ip_pw:SetText(FText(v)) end)
end

-- After the address fields were taken (the address is the one typed now):
-- an edit of the IP tab's password field is kept for that address; one left
-- as shown is not (it was shown for the address before), the password kept
-- for this address shows.
local function keep_ip_pw()
    local a = package.loaded["sdc_admin"]
    if not ue.valid(UI.ip_pw) or type(a) ~= "table" or type(a.save_pw) ~= "function" then return end
    local ok, typed = pcall(function() return a.norm_pw(ue.str(UI.ip_pw:GetText())) end)
    if ok and typed ~= (UI.ip_pw_shown or "") then
        local oks, err = pcall(a.save_pw, a.pw_target(cfg.get("host_ip"), cfg.get("port")), typed)
        if not oks then log.err("ui: the IP tab's password not kept: %s", tostring(err)) end
    end
    fill_ip_pw()
end

-- The World tab's join password field (the host): the saved one.
local function fill_world_pw()
    if not ue.valid(UI.world_pw) then return end
    local a = package.loaded["sdc_admin"]
    local v = type(a) == "table" and type(a.join_password) == "function" and a.join_password()
        or tostring(cfg.get("join_password") or "")
    pcall(function() UI.world_pw:SetText(FText(v)) end)
end

-- Every field shows the config's value (the panel opens; the config was
-- changed elsewhere).
local function fill_widgets()
    for key, f in pairs(UI.fields) do
        local v = cfg.get(key)
        if f.kind == "check" then v = v == true else v = tostring(v or "") end
        field_show(f, v)
    end
    pcall(fill_ip_pw)
    pcall(fill_world_pw)
end

-- Everything typed or ticked so far is in the config and on disk (before a
-- join, before the panel closes).
local function commit_settings()
    local ok = apply_fields(true)
    pcall(keep_ip_pw)    -- not a field: the IP tab's password, its own rules
    return ok
end
UI.commit_settings = commit_settings

-- ---------------------------------------------------------------------------
-- Game font (title, tabs, button labels)
-- ---------------------------------------------------------------------------

-- Plain values, kept across worlds: the font asset path of the game's menu
-- buttons, its typeface and letter spacing.
local GAME_FONT = { path = nil, typeface = nil, spacing = nil }

-- A TextBlock of the game's own menu: the main menu's "Load" button, else
-- the pause screen's "Settings" (both exist only while on screen).
local function game_font_source()
    local W = require("sdc_widgets")
    for _, spec in ipairs({ { "MenuWidget_C", "Load" }, { "PauseScreen_C", "Settings" } }) do
        local w = ue.find_first(spec[1])
        if w then
            local b = W.child(w, spec[2])
            local t = b and W.first_text(b)
            if ue.valid(t) then return t, spec[1] end
        end
    end
    return nil
end

-- Puts the game font on every registered text from index `from` on.
-- Returns the number of texts changed.
local function put_game_font(font_obj, from)
    local n = 0
    for i = from or 1, #UI.gtexts do
        local g = UI.gtexts[i]
        if ue.valid(g.w) then
            local ok = pcall(function()
                local f = g.w.Font
                f.FontObject = font_obj
                if GAME_FONT.typeface and GAME_FONT.typeface ~= "" and GAME_FONT.typeface ~= "None" then
                    f.TypefaceFontName = FName(GAME_FONT.typeface)
                end
                if type(GAME_FONT.spacing) == "number" then f.LetterSpacing = GAME_FONT.spacing end
                f.Size = g.size
                g.w:SetFont(f)
            end)
            if ok then n = n + 1 end
        end
    end
    return n
end

function UI.apply_game_font(force)
    if UI.gfont_done and not force then return end
    local now = os.clock()
    if not force and UI.gfont_next and now < UI.gfont_next then return end
    UI.gfont_next = now + 5
    UI.gfont_tries = (UI.gfont_tries or 0) + 1
    local font_obj, from = nil, nil
    local src, where = game_font_source()
    if src then
        pcall(function()
            local f = src.Font
            font_obj = f.FontObject
            GAME_FONT.typeface = ue.str(f.TypefaceFontName)
            GAME_FONT.spacing = tonumber(f.LetterSpacing)
        end)
        if ue.valid(font_obj) then GAME_FONT.path = ue.path(font_obj) end
        from = where
    end
    if not ue.valid(font_obj) and GAME_FONT.path then
        font_obj = ue.find_object(GAME_FONT.path)
        from = "cached path"
    end
    if not ue.valid(font_obj) then
        if UI.gfont_tries <= 2 then log.info("ui: game menu font not found yet (engine font for now)") end
        return
    end
    local n = put_game_font(font_obj, 1)
    UI.gfont_done = true
    log.info("ui: game font %s typeface %s (from %s) on %d texts", log.ascii(tostring(GAME_FONT.path)),
        log.ascii(tostring(GAME_FONT.typeface)), tostring(from), n)
end

-- Texts made after the font was applied (a section opened later).
local function game_font_new(from)
    if not UI.gfont_done or not GAME_FONT.path then return end
    local font_obj = ue.find_object(GAME_FONT.path)
    if ue.valid(font_obj) then put_game_font(font_obj, from) end
end

-- ---------------------------------------------------------------------------
-- Tabs, sections, relabelling
-- ---------------------------------------------------------------------------

local function gated_off(b)
    for _, w in ipairs(b.gates or {}) do
        if UI.off[w] then return true end
    end
    return false
end

local function refresh_active()
    local list = {}
    for _, b in ipairs(UI.buttons) do
        if (b.tab == nil or b.tab == UI.tab) and sec_open(b.sec) and not gated_off(b) then
            list[#list + 1] = b
        else
            -- a press that began before it was hidden is not a click later
            b.was = false
        end
    end
    UI.active = list
    UI.active_dirty = false
end

local function build_section(sec)
    if sec.built then return end
    sec.built = true
    local first_g = #UI.gtexts + 1
    local saved_tab, saved_sec = CTX.tab, CTX.sec
    CTX.tab, CTX.sec = sec.tab, sec
    local ok, body = pcall(sec.build)
    CTX.tab, CTX.sec = saved_tab, saved_sec
    if not ok or not body then
        log.err("ui: section '%s' failed: %s", sec.name, tostring(body))
        return
    end
    sec.body = body
    vadd(sec.holder, body, 2, (sec.right or 0) > 0 and 14 or 6, sec.indent, sec.right or 0)
    if UI.widget_live then
        log.info("ui: section '%s' built", sec.name)
        game_font_new(first_g)
    end
end

local function set_chevron(arrow, open)
    if arrow == nil then return end
    pcall(function() arrow:SetRenderTransformAngle(open and 90 or 0) end)
end

function UI.toggle_section(sec, open)
    if open == nil then open = not sec.open end
    -- a group of the Settings tab: one shows at a time
    if sec.group then
        if open then UI.select_group(sec.group) end
        return
    end
    sec.open = open
    if open then build_section(sec) end
    if sec.body then show(sec.body, open) end
    set_chevron(sec.arrow, open)
    UI.active_dirty = true
end

-- A foldable part of a page: a header row (title + chevron) that shows /
-- hides its body. The body is built the first time it opens. opts.boxed:
-- drawn as a sunk rounded box (the IP block); opts.sub: a caption function
-- shown under the title.
local function section(title_f, open, build_body, opts)
    opts = opts or {}
    local holder = new("VerticalBox")
    local row = new("HorizontalBox")
    local size = opts.size or 15
    local tcol = new("VerticalBox")
    local title = text(title_f(), size, C.text, { bold = opts.bold ~= false, wrap = true })
    bind(title, title_f)
    vadd(tcol, title, 0, 0)
    if opts.sub then
        local sub = text(opts.sub(), 13, C.cap, { wrap = true })
        bind(sub, opts.sub)
        vadd(tcol, sub, 1, 0)
    end
    hadd(row, tcol, true, 0)
    local arrow = text(CHEVRON, size + 5, C.cap, { bold = true, justify = JUSTIFY_CENTER })
    pcall(function() arrow:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
    set_chevron(arrow, open)
    hadd(row, sized(arrow, 16, nil), false, 10)
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(opts.height or 38) end)
    local ss = sb:SetContent(row)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetPadding(margin(opts.boxed and 14 or 8, 4, opts.boxed and 12 or 8, 4)) end)
    local sec = { open = open, arrow = arrow, holder = holder, build = build_body, built = false,
                  tab = CTX.tab, parent = CTX.sec, indent = opts.indent or (opts.boxed and 14 or 8),
                  right = opts.boxed and 14 or 0, name = opts.name or "?" }
    local bg = clickable(sb, COL.ghost, function() UI.toggle_section(sec) end, "section " .. sec.name)
    vadd(holder, bg, 0, 0)
    UI.sections[#UI.sections + 1] = sec
    if open then build_section(sec) end
    if opts.boxed then return box(holder, srgb("101113", 0.55), 0, 0, 0, 0, 10), sec end
    return holder, sec
end
function UI.select_tab(id)
    local asked = id
    id = TAB_ALIAS[id] or id
    if not UI.pages[id] then return end
    if id == "world" and UI.role() == "client" then id = "settings" end   -- the host's tab
    -- a field typed in within the last second is taken before its tab goes
    if id ~= UI.tab then pcall(apply_fields, true) end
    UI.tab = id
    for tid, page in pairs(UI.pages) do show(page, tid == id) end
    for tid, tu in pairs(UI.tab_ui or {}) do
        set_color(tu.text, tid == id and C.text or C.cap)
        pcall(function() tu.bar:SetBrushColor(tid == id and C.mint or C.clear) end)
    end
    if ue.valid(UI.scroll) then pcall(function() UI.scroll:ScrollToStart() end) end
    UI.active_dirty = true
    if id == "char" then pcall(UI.refresh_char) end
    if id == "world" then
        UI.world_sig = nil
        pcall(UI.refresh_world)
    end
    -- the parts that were tabs of their own before
    if asked == "ip" and UI.ip_section then UI.toggle_section(UI.ip_section, true) end
    if asked == "log" then UI.select_group("log") end
    if id == "settings" then
        UI.log_sig = nil
        pcall(UI.refresh_log)
    end
end

-- The Settings tab shows one group at a time (the list on its left).
function UI.select_group(id, building)
    local g = UI.groups and UI.groups[id]
    if not g then return end
    -- a field typed in within the last second is taken before its group goes
    if id ~= UI.group and not building then pcall(apply_fields, true) end
    UI.group = id
    for gid, o in pairs(UI.groups) do
        local on = gid == id
        o.sec.open = on
        if on then build_section(o.sec) end
        if o.sec.body then show(o.sec.body, on) end
        show(o.sec.holder, on)
        set_chosen(o.rec, on)
    end
    if ue.valid(UI.scroll) then pcall(function() UI.scroll:ScrollToStart() end) end
    UI.active_dirty = true
    if id == "log" then
        UI.log_sig = nil
        pcall(UI.refresh_log)
    end
end
local function update_lang_buttons()
    local cur = i18n.setting()
    for v, rec in pairs(UI.lang_buttons or {}) do set_chosen(rec, v == cur) end
end

-- Every registered text again, in the current language.
function UI.relabel()
    UI.lang_built = i18n.language()
    local n = 0
    for _, e in ipairs(UI.ltexts) do
        if ue.valid(e.w) then
            local ok, s = pcall(e.f)
            if ok and type(s) == "string" then
                if e.kind == "tip" then
                    pcall(function() e.w:SetToolTipText(FText(s)) end)
                elseif e.kind == "hint" then
                    pcall(function() e.w:SetHintText(FText(s)) end)
                else
                    pcall(function() e.w:SetText(FText(s)) end)
                end
                n = n + 1
            end
        end
    end
    update_lang_buttons()
    UI.hud_sig = nil
    UI.status_shown = nil
    UI.notice_sig, UI.attn_sig, UI.log_sig, UI.gate_sig, UI.jc_sig = nil, nil, nil, nil, nil
    local st = UI.save_state
    UI.save_state = false
    set_save_state(st)
    UI.char_sig = nil
    pcall(UI.refresh_char)
    UI.world_sig = nil
    pcall(UI.refresh_world)
    if UI.open then UI.refresh_status() end
    log.info("ui: language %s: %d texts relabelled", UI.lang_built, n)
end

local function set_language(v)
    i18n.set(v)                 -- listeners relabel the panel
    update_lang_buttons()
    -- the co-op buttons in the game's menus too (their language can change
    -- when the panel's does not: "auto" follows the game's language there)
    local lb = package.loaded["sdc_lobby"]
    if type(lb) == "table" and type(lb.relabel) == "function" then pcall(lb.relabel) end
    if cfg.save() then log.info("ui: language setting %s saved", i18n.setting()) end
end

i18n.listeners.ui = function()
    if ue.valid(UI.widget) then UI.relabel() end
end

-- ---------------------------------------------------------------------------
-- Build: pages
-- ---------------------------------------------------------------------------

-- What a setting touches, in one small line: whose it is, when it starts
-- to work (`it`: sdc_uitext S(...)).
local function tags_row(it)
    local hb = new("HorizontalBox")
    local n = 0
    local function add(key, color)
        hadd(hb, tag(key, color), false, n > 0 and 14 or nil)
        n = n + 1
    end
    if it.who then add("tag_" .. it.who, it.who == "host" and C.amber or C.cap) end
    if it.when then add("tag_" .. it.when, it.when == "restart" and C.coral or C.cap) end
    return n > 0 and hb or nil
end

-- A number or a key under / beside its name: minus, the field, plus for a
-- number; a plain field for anything else.
local function value_field(key)
    if cfg.kind and cfg.kind(key) == "int" then return (stepper(key)) end
    return sized(input(key), 150)
end

local function num_row(key, it)
    local hb = new("HorizontalBox")
    local t = text(uitext.label(key), 14, C.cap, { wrap = true })
    bind(t, function() return uitext.label(key) end)
    local e = value_field(key)
    -- the whole story for the curious: the config's own description
    tip(UI.inputs[key], function() return i18n.desc(key) end)
    local f = UI.fields[key]
    f.when, f.rule = it and it.when or nil, it and it.rule or nil
    hadd(hb, t, true)
    hadd(hb, e, false, 14, VALIGN_CENTER)
    return hb
end

-- One setting: its name, a plain sentence under it and what it touches on
-- the left, the switch (or the number) on the right. Registered as a field
-- (applied when changed).
local function setting_row(it)
    local key = it.key
    local row = new("HorizontalBox")
    local col = new("VerticalBox")
    local name = text(uitext.label(key), 15, C.text, { bold = true, wrap = true })
    bind(name, function() return uitext.label(key) end)
    vadd(col, name, 0, 2)
    local bool = not cfg.kind or cfg.kind(key) == "bool"
    if bool then
        local short = text(uitext.short(key), 14, C.cap, { wrap = true })
        bind(short, function() return uitext.short(key) end)
        vadd(col, short, 0, 3)
    end
    local tr = tags_row(it)
    if tr then
        local s = vadd(col, tr, 0, 0)
        pcall(function() s:SetHorizontalAlignment(HALIGN_LEFT) end)
    end
    hadd(row, col, true, nil, VALIGN_TOP)
    local df = function() return i18n.desc(key) end
    if bool then
        local sw, rec = switch(key, { when = it.when, rule = it.rule })
        tip(rec.w, df)
        hadd(row, sw, false, 18, VALIGN_TOP)
    else
        hadd(row, value_field(key), false, 18, VALIGN_TOP)
        tip(UI.inputs[key], df)
        local f = UI.fields[key]
        f.when, f.rule = it.when, it.rule
    end
    local vb = new("VerticalBox")
    vadd(vb, row, 0, 0)
    for _, nk in ipairs(it.nums or {}) do
        if i18n.schema_row(nk) then
            local nr = num_row(nk, it)
            vadd(vb, nr, 8, 0, 18)
            if uitext.HOST_NUMS[nk] then 
                UI.host_nums[#UI.host_nums + 1] = nr
                show(nr, UI.role() ~= "client")   -- built after apply_role ran
            end
        end
    end
    return vb
end
-- A list of settings, a seam between the rows.
local function settings_list(items)
    local b = new("VerticalBox")
    local rows = {}
    for _, it in ipairs(items) do
        if i18n.schema_row(it.key) then
            local holder, seam = new("VerticalBox"), line()
            vadd(holder, seam, 0, 0)
            vadd(holder, setting_row(it), 12, 12)
            vadd(b, holder, 0, 0)
            rows[#rows + 1] = { it = it, holder = holder, seam = seam }
        end
    end
    UI.setting_lists[#UI.setting_lists + 1] = rows
    UI.show_list_for_role(rows)
    return b
end

function UI.role() return UI.test_role or (session.state or {}).role end

-- The rows this player's role has, a seam between those that show.
function UI.show_list_for_role(rows)
    local role, n = UI.role(), 0
    for _, r in ipairs(rows) do
        local on = uitext.for_role(r.it, role)
        show(r.holder, on)
        show(r.seam, on and n > 0)
        if on then n = n + 1 end
    end
    return n
end

local function group_count(items)
    local n = 0
    for _, it in ipairs(items) do if uitext.for_role(it, UI.role()) then n = n + 1 end end
    return n
end

-- A client sees only its own settings: what the host decides (rows, a group
-- with nothing else, the World tab) goes while it is in the host's world
-- and comes back when it leaves. Called by the UI tick; acts on a change.
function UI.apply_role(force)
    local client = UI.role() == "client"
    if client == UI.role_shown and not force then return end
    UI.role_shown = client
    for _, rows in ipairs(UI.setting_lists or {}) do UI.show_list_for_role(rows) end
    for _, w in ipairs(UI.host_nums or {}) do show(w, not client) end
    -- a group with nothing left for this role leaves the list; when it was
    -- the one shown, the first that is left shows
    local first, gone = nil, false
    for _, g in ipairs(UI.group_secs or {}) do
        local on = group_count(g.items) > 0
        show(g.btn, on)
        if g.sec.note then pcall(function() g.sec.note.w:SetText(FText(g.sec.note.f())) end) end
        if on and not first then first = g.id end
        if not on and g.id == UI.group then gone = true end
    end
    if gone and first then UI.select_group(first) end
    local tu = UI.tab_ui and UI.tab_ui.world
    if tu and tu.col then show(tu.col, not client) end
    if client and UI.tab == "world" then UI.select_tab(UI.default_tab()) end
    UI.active_dirty = true
end

local function on_join()
    -- the password field too (keep_ip_pw): an edit is kept for the address
    -- joined now; one left as shown is not, the one kept for it goes instead
    commit_settings()
    session.join(cfg.get("host_ip"), cfg.get("port"), false)
end

-- The real main menu on screen. ue.in_main_menu() means "the menu map and
-- no own character", which is also true while the player is dead in a
-- world; the live MenuWidget (sdc_lobby.live_main_menu, loaded by main.lua)
-- tells them apart. Cached for 0.25 s. Without sdc_lobby (tests):
-- ue.in_main_menu() alone.
function UI.real_menu()
    if not ue.in_main_menu() then return false end
    local lobby = package.loaded["sdc_lobby"]
    if type(lobby) ~= "table" or type(lobby.live_main_menu) ~= "function" then return true end
    local now = os.clock()
    if UI.menu_at and now >= UI.menu_at and now - UI.menu_at < 0.25 then return UI.menu_v end
    local ok, w = pcall(lobby.live_main_menu)
    UI.menu_at, UI.menu_v = now, ok and w ~= nil
    return UI.menu_v
end

local function on_host()
    commit_settings()
    local in_world = not UI.real_menu()
    session.host_on_next_load()
    fill_widgets()
    -- a single-player world reloads open: let the player see it
    if in_world and type(session.reopen_state) == "function" and session.reopen_state() then UI.set_open(false) end
end

-- A text cut to `n` characters (names in the lists).
local function cut(s, n)
    s = tostring(s or "")
    if (utf8.len(s) or #s) <= n then return s end
    local out, i = {}, 0
    for _, c in utf8.codes(s) do
        i = i + 1
        if i > n - 1 then break end
        out[#out + 1] = utf8.char(c)
    end
    return table.concat(out) .. "…"
end

-- ---------------------------------------------------------------------------
-- Players: who is in this world. In the header under the status line (seen
-- on every tab), while someone besides this player is there; live while the
-- panel is open.
-- ---------------------------------------------------------------------------

local PLAYER_ROWS = 8
-- The dot (the panel's list and the players table): green = playing,
-- yellow = not playing for now (joining, loading, its pause menu open),
-- orange = nothing heard from it for seconds, red = dead.
local STATE_COLOR = { host = C.green, game = C.green, loading = C.warn, connecting = C.warn, menu = C.warn,
                      lag = C.orange, down = C.coral, dead = C.coral }
-- A name in the panel's list: its line holds only the dot, the state and
-- the ping (the host's Kick / Ban / «Ещё» are on a line of their own), so a
-- name is cut ("…", its tooltip says it whole) only past this many
-- characters; the own row: this many + " (вы)". A shorter name of wide
-- letters (W, M, Ш, capitals) next to a long state ("подключается", "not
-- responding") can still be wider than its room: the engine ends it with
-- "…" then (build_players), and a name from NAME_TIP_FROM characters on has
-- the tooltip too, cut or not.
local NAME_MAX, NAME_MAX_YOU = 24, 22
local NAME_TIP_FROM = 17
local BAN_CONFIRM_S = 5
-- A press this soon after the row under it moved or got another entry is no
-- click: it was aimed at what was there before (a double-click, a quick
-- second click). The player list and the World tab's lists.
local ROW_SETTLE_S = 0.6

-- Did something change at `at` (os.clock) since just before button `rec`
-- was pressed? Then the click was meant for what was there before.
local function moved_since(at, rec)
    return at ~= nil and at > ((rec and rec.pressed_at) or os.clock()) - ROW_SETTLE_S
end

-- The same for `t` (a row, a list): its changed_at.
local function moved_under(t, rec)
    return moved_since(t and t.changed_at, rec)
end

local function admin()
    local a = package.loaded["sdc_admin"]
    return type(a) == "table" and a or nil
end

-- A small row button whose label can change (Ban -> Sure?).
local function row_button(key, tip_key, handler, label)
    local t = ltext(key, 13, C.text, { bold = true, justify = JUSTIFY_CENTER })
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(28) end)
    pcall(function() sb:SetMinDesiredWidth(56) end)
    local ss = sb:SetContent(t)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetPadding(margin(10, 0, 10, 0)) end)
    local bg, rec = clickable(sb, COL.secondary, handler, label, 7)
    tip(rec.w, lfn(tip_key))
    return bg, t, rec
end

-- The «Ещё ›» button at the end of a player's row (host): it opens a strip
-- under the row with the rarer actions, so they never sit next to Kick /
-- Ban. The arrow is the sections' chevron (the engine font has no ▾),
-- turned down while the strip is open. Returns the border, the polled
-- record and the arrow.
local COL_OPEN = { base = C.raise_hover, hover = C.raise_hover }
local function more_button(handler)
    local hb = new("HorizontalBox")
    hadd(hb, ltext("btn_more", 13, C.text, { bold = true }), false)
    local arrow = text(CHEVRON, 15, C.cap, { bold = true, justify = JUSTIFY_CENTER })
    pcall(function() arrow:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
    hadd(hb, sized(arrow, 10, nil), false, 4)
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(28) end)
    pcall(function() sb:SetMinDesiredWidth(56) end)
    local ss = sb:SetContent(hb)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetHorizontalAlignment(HALIGN_CENTER) end)
    pcall(function() ss:SetPadding(margin(10, 0, 8, 0)) end)
    local bg, rec = clickable(sb, COL.secondary, handler, "more", 7)
    tip(rec.w, lfn("more_tip"))
    return bg, rec, arrow
end

-- Host: «Притянуть к себе» (sdc_players.pull_to_host; it tells the host
-- the result or why not). A second click on the same player within
-- PULL_REPEAT_S of a pull really sent does nothing (the answer takes a few
-- seconds); after a refusal (it said why) the host may try again at once.
-- `name`: the row's name (said if the player has left meanwhile).
local PULL_REPEAT_S = 3
local function pull_player(key, name)
    local now = os.clock()
    local last = UI.pull_last
    if last and last.key == key and now - last.at < PULL_REPEAT_S then
        log.info("ui: players: pull %s again within %d s: ignored", tostring(key), PULL_REPEAT_S)
        return
    end
    local pl = package.loaded["sdc_players"]
    if type(pl) ~= "table" or type(pl.pull_to_host) ~= "function" then
        log.warn("ui: players: no sdc_players.pull_to_host")
        return
    end
    local ok, sent = pcall(pl.pull_to_host, key, name)
    if not ok then
        log.err("ui: players: pull: %s", tostring(sent))
    elseif sent == true then
        UI.pull_last = { key = key, at = now }
    end
end

-- The strip's actions, in order: id, label / tooltip keys, avail(roster
-- entry) = shown in that player's strip, run(session key, the row's full
-- name). Another action
-- (e.g. add to / remove from the allowed list) is one more entry here: each
-- row's strip gets a button for it, and the row's «Ещё» shows while any of
-- them is available.
local EXTRA_ACTIONS = {
    { id = "pull", key = "btn_pull", tip = "pull_tip",
      -- in the world with a character (not connecting, loading, dead, not
      -- responding); "menu" = its pause menu is open, the character is there
      avail = function(e) local s = e.state or "game"; return s == "game" or s == "menu" end,
      run = pull_player },
}
UI.EXTRA_ACTIONS = EXTRA_ACTIONS

-- A player the host has kicked already (in the roster until the connection
-- closes): sdc_admin.is_kicked when it has one, else the session record's
-- `kicked` stamp that sdc_admin.kick sets.
local function kicked(key)
    local a = admin()
    if a and type(a.is_kicked) == "function" then
        local ok, v = pcall(a.is_kicked, key)
        if ok then return v ~= nil and v ~= false end
    end
    local r = ((session.state or {}).remote or {})[key]
    return type(r) == "table" and r.kicked ~= nil
end

-- Was row `i` where it is now, with the same player, when button `rec` was
-- pressed? A strip opening / closing above it moves the row, a player
-- leaving puts the next one in it, its Kick / Ban appear (refresh_players
-- stamps changed_at): a press right after that was aimed at what was there
-- before (after «Притянуть к себе» the strip closes and the next row's Kick /
-- Ban move up under the cursor; the only client's hello puts his line of
-- buttons where the tabs were). With `strip`: also not right after this row's own
-- strip opened / closed (its buttons appeared under the cursor; a
-- double-click on «Ещё»).
local function row_settled(i, rec, what, strip)
    local row = UI.player_rows and UI.player_rows[i]
    if row and (moved_since(row.changed_at, rec) or (strip and moved_since(row.strip_at, rec))) then
        log.info("ui: players: '%s' on row %d not done: the row moved or changed right before the click", tostring(what), i)
        return false
    end
    return true
end

local refresh_players   -- below
local function build_players()
    local vb = new("VerticalBox")
    UI.players_title = text(T("pl_title_none"), 19, C.text, { bold = true })
    game_font(UI.players_title, 19)
    vadd(vb, UI.players_title, 0, 10)
    -- two columns, filled row by row: 1 2 / 3 4 / ...
    local grid, gcols = columns({ 1, 1 })
    vadd(vb, grid, 0, 0)
    UI.player_rows = {}
    for i = 1, PLAYER_ROWS do
        -- A row (a VerticalBox): its line = the dot, the name, the state in
        -- a word, the ping and, in the host's view, «Ещё ›»; the name has the
        -- Fill slot: all the room the rest leaves (Auto slots get their whole
        -- width first, a Fill slot what is left). Under it, while «Ещё» is
        -- open: the strip with Kick / Ban and the rarer actions.
        local rb = new("VerticalBox")
        local hb = new("HorizontalBox")
        local d, ds = dot(C.off, 10)
        hadd(hb, ds, false, 2, VALIGN_CENTER)
        local name = text("", 15, C.text, { bold = true })
        pcall(function() name.Clipping = 1 end)    -- EWidgetClipping::ClipToBounds
        -- wider than its room after all (wide letters, a long state): "…" at
        -- its end, not a letter cut in half (UTextBlock.TextOverflowPolicy,
        -- UE 5.1+, in the game's mappings; ETextOverflowPolicy::Ellipsis)
        pcall(function() name.TextOverflowPolicy = 1 end)
        -- hit-testable: its tooltip (the whole name when it is long) shows
        pcall(function() name:SetVisibility(VIS_VISIBLE) end)
        hadd(hb, name, true, 12)
        local state = text("", 14, C.cap)
        hadd(hb, state, false, 10)
        local ping = text("", 14, C.cap, { justify = 2 })
        hadd(hb, sized(ping, 64), false, 6)
        local recs = {}
        local more, more_rec, more_arrow = more_button(function()
            if row_settled(i, recs.more, "more", true) then UI.on_extra(i) end
        end)
        recs.more = more_rec
        gate(more_rec, rb, vb)
        hadd(hb, more, false, 12)
        show(more, false)
        vadd(rb, sized(hb, nil, 34), 0, 0)
        -- the strip (right-aligned, under «Ещё»): one button per
        -- EXTRA_ACTIONS entry, then Kick, Ban; the former shown while that action is available; a
        -- press the row moved under is no click (row_settled)
        local strip_hb = new("HorizontalBox")
        local strip = box(strip_hb, C.well, 5, 5, 5, 5, 9)
        local kick, _, kick_rec = row_button("btn_kick", "kick_tip", function()
            if row_settled(i, recs.kick, "kick", true) then UI.on_kick(i) end
        end, "kick")
        local ban, ban_text, ban_rec = row_button("btn_ban", "ban_tip", function()
            if row_settled(i, recs.ban, "ban", true) then UI.on_ban(i) end
        end, "ban")
        recs.kick, recs.ban = kick_rec, ban_rec
        gate(kick_rec, strip, rb, vb)
        gate(ban_rec, strip, rb, vb)
        local extra_btns = {}
        for _, a in ipairs(EXTRA_ACTIONS) do
            local rk = "x_" .. a.id
            local bg, _, rec = row_button(a.key, a.tip, function()
                if row_settled(i, recs[rk], a.id, true) then UI.on_extra_action(i, a.id) end
            end, a.id)
            recs[rk] = rec
            hadd(strip_hb, bg, false)
            gate(rec, strip, rb, vb)
            extra_btns[a.id] = bg
        end
        -- apart from the harmless ones: a slip of the mouse must not kick
        hadd(strip_hb, kick, false, 16)
        hadd(strip_hb, ban, false, 5)
        local sslot = vadd(rb, strip, 2, 4)
        pcall(function() sslot:SetHorizontalAlignment(HALIGN_RIGHT) end)
        show(strip, false)
        vadd(gcols[(i - 1) % 2 + 1], rb, 0, 2)
        show(rb, false)
        UI.player_rows[i] = { row = rb, line1 = hb, dot = d, name = name, state = state, ping = ping,
                              ban_text = ban_text, more = more, more_rec = more_rec, more_arrow = more_arrow,
                              strip = strip, extra_btns = extra_btns, extra = {} }
    end
    -- more players than rows: this line shows the next ones (a host has to
    -- reach everyone: Kick / Ban), after the last ones the first again
    UI.players_more = text("", 14, C.text, { bold = true })
    local mrec
    UI.players_next, mrec = clickable(UI.players_more, COL.ghost, function()
        UI.players_from = UI.players_next_from or 0
        UI.players_sig = nil
        refresh_players()
    end, "players next", 6)
    gate(mrec, vb)
    vadd(vb, UI.players_next, 4, 2)
    show(UI.players_more, false)
    show(UI.players_next, false)
    UI.players_empty = text("", 14, C.cap, { wrap = true })
    vadd(vb, UI.players_empty, 0, 0)
    show(UI.players_empty, false)
    UI.players_sig = nil
    UI.players_box = vb
    show(vb, false)
    return vb
end
-- The player list: sdc_session.roster() (host: live; client: the host's
-- ROSTER), in the words of the current language.
function UI.players_model(m)
    local st = session.state or {}
    local role = UI.test_role or st.role
    local list = {}
    if role == "host" or role == "client" then
        local ok, r = pcall(function()
            if UI.test_roster then return UI.test_roster end
            return type(session.roster) == "function" and session.roster() or {}
        end)
        if ok and type(r) == "table" then list = r end
    end
    local out = { rows = {}, title = T("pl_title_none"), empty = nil, more = nil }
    -- shown while someone besides this player is there (the status line says the rest)
    out.visible = (role == "host" and #list >= 2) or (role == "client" and #list >= 1)
    if role == "host" or role == "client" then
        if #list > 0 then out.title = T("pl_title", #list) end
        if role == "host" and #list <= 1 then out.empty = T("pl_waiting") end
        if role == "client" and #list == 0 then out.empty = T("pl_connecting") end
    elseif m and m.pending then
        out.empty = T("pl_connecting")
    elseif role == "standalone" then
        out.empty = ue.in_main_menu() and T("pl_closed_menu") or T("pl_single")
    else
        out.empty = T("pl_loading")
    end
    local from = UI.players_from or 0
    if from >= #list then from = 0 end
    UI.players_from = from
    if #list > PLAYER_ROWS then
        local after = #list - from - PLAYER_ROWS
        out.next_from = after > 0 and from + PLAYER_ROWS or 0
        out.more = after > 0 and T("pl_more", after) or T("pl_first")
    end
    for n = from + 1, math.min(#list, from + PLAYER_ROWS) do
        local e = list[n]
        local state = e.state or "game"
        -- Kick / Ban: not for a player still connecting (no hello yet: no
        -- SteamID, a placeholder name - a ban would be useless) or already kicked
        local acts = role == "host" and not e.host and e.key ~= nil and admin() ~= nil
            and state ~= "connecting" and not kicked(e.key)
        -- the «Ещё» strip's actions available for this player (ids)
        local extra = {}
        if acts then
            for _, a in ipairs(EXTRA_ACTIONS) do
                local okv, v = pcall(a.avail, e)
                if okv and v then extra[#extra + 1] = a.id end
            end
        end
        local full = e.name ~= nil and tostring(e.name) or nil   -- uncut, for the strip's actions
        local shown = cut(full, e.me and NAME_MAX_YOU or NAME_MAX)
        -- whole on hovering it: a cut name, and a long one the engine may end
        -- with "…" (too wide for its room)
        local long = full ~= nil and (shown ~= full or (utf8.len(full) or #full) >= NAME_TIP_FROM)
        out.rows[#out.rows + 1] = {
            name = e.me and T("pl_you", shown) or shown,
            tip = long and full or "",
            -- the host has no ping: its word stands in that column (as in the F8 table)
            state = state == "host" and "" or T("pl_state_" .. state),
            ping = state == "host" and T("pl_state_host") or (e.ping and not e.host) and T("pl_ping", math.floor(e.ping)) or "",
            color = STATE_COLOR[state] or C.off,
            -- the state in a word: plain while all is well, in the dot's colour otherwise
            state_color = (state == "game" or state == "host") and C.cap or (STATE_COLOR[state] or C.cap),
            key = e.key, acts = acts, me = e.me == true,
            full = full,
            ban_sure = acts and UI.ban_confirm ~= nil and UI.ban_confirm.key == e.key
                and os.clock() - UI.ban_confirm.at <= BAN_CONFIRM_S or false,
            extra = extra,
            extra_open = acts and UI.extra_open ~= nil and UI.extra_open == e.key,
        }
    end
    -- The host's view: «Ещё» at the end of a player's line. A row without
    -- it (the own one, connecting, kicked) keeps its room while another row
    -- has it, so the pings stay in one column; a client's whole list: none.
    local any_acts = false
    for _, r in ipairs(out.rows) do if r.acts then any_acts = true end end
    for _, r in ipairs(out.rows) do r.more_room = any_acts end
    return out
end

function refresh_players(m)
    if not UI.player_rows then return end
    local pm = UI.players_model(m)
    local sig = { tostring(pm.visible), pm.title, pm.empty or "", pm.more or "" }
    local open_seen = false
    for _, r in ipairs(pm.rows) do
        sig[#sig + 1] = r.name .. "|" .. r.state .. "|" .. r.ping .. "|" .. tostring(r.key) .. tostring(r.acts) .. tostring(r.ban_sure)
            .. "|" .. table.concat(r.extra or {}, ",") .. tostring(r.extra_open) .. "|" .. tostring(r.full)
            .. "|" .. tostring(r.more_room)
        if r.extra_open then open_seen = true end
    end
    -- the strip's player is gone, or can not be acted on any more: closed
    if UI.extra_open ~= nil and not open_seen then UI.extra_open = nil end
    sig = table.concat(sig, "\1")
    if sig == UI.players_sig then return end
    UI.players_sig = sig
    pcall(function() UI.players_title:SetText(FText(pm.title)) end)
    -- the row whose strip is open: the rows under it in its column (every
    -- second row) sit lower by the strip's height
    local now, open_row = os.clock(), nil
    for i, r in ipairs(pm.rows) do if r.extra_open then open_row = i end end
    for i, row in ipairs(UI.player_rows) do
        local r = pm.rows[i]
        -- for row_settled: the row moved (a strip above it in its column
        -- opened / closed) or holds another player now; its own «Ещё»
        -- appeared (its player's hello came): where it is, nothing was a
        -- moment ago; its own strip opened / closed
        local pos = (open_row ~= nil and open_row < i and (i - open_row) % 2 == 0) and "+strip" or ""
        local strip_open = r ~= nil and r.extra_open == true
        if r and r.key ~= nil and row.key ~= nil and (r.key ~= row.key or pos ~= row.pos) then
            row.changed_at = now
        end
        if r and r.acts == true and not row.can_act then row.changed_at = now end
        if strip_open ~= (row.strip_open == true) then row.strip_at = now end
        row.pos, row.strip_open = pos, strip_open
        row.extra = {}
        if r then
            pcall(function() row.name:SetText(FText(r.name)) end)
            pcall(function() row.name:SetToolTipText(FText(r.tip or "")) end)
            pcall(function() row.state:SetText(FText(r.state)) end)
            set_color(row.state, r.state_color)
            pcall(function() row.ping:SetText(FText(r.ping)) end)
            pcall(function() row.dot:SetBrushColor(r.color) end)
            row.key, row.can_act, row.full = r.key, r.acts == true, r.full
            pcall(function() row.ban_text:SetText(FText(T(r.ban_sure and "btn_ban_sure" or "btn_ban"))) end)
            set_color(row.ban_text, r.ban_sure and C.coral or C.text)
            if r.acts then
                for _, id in ipairs(r.extra or {}) do row.extra[id] = true end
            end
        else
            row.key, row.can_act, row.full = nil, false, nil
        end
        -- «Ещё»: for a player the host can act on; a row without it keeps
        -- its room while another row has it (the pings line up)
        if r and r.acts then
            show(row.more, true)
        elseif r and r.more_room then
            pcall(function() row.more:SetVisibility(VIS_HIDDEN) end)
            mark_off(row.more, true)
        else
            show(row.more, false)
        end
        set_chevron(row.more_arrow, strip_open)
        local rec = row.more_rec
        local colors = strip_open and COL_OPEN or COL.secondary
        if rec and rec.colors ~= colors then
            rec.colors, rec.hovered = colors, false
            if ue.valid(rec.bg) then pcall(function() rec.bg:SetBrushColor(colors.base) end) end
        end
        for id, bg in pairs(row.extra_btns or {}) do show(bg, row.extra[id] == true) end
        show(row.strip, strip_open)
        show(row.row, r ~= nil)
    end
    UI.players_next_from = pm.next_from
    show(UI.players_next, pm.more ~= nil)
    if pm.more then pcall(function() UI.players_more:SetText(FText(pm.more)) end) end
    show(UI.players_more, pm.more ~= nil, VIS_HIT_TEST_INVISIBLE)
    if pm.empty then pcall(function() UI.players_empty:SetText(FText(pm.empty)) end) end
    show(UI.players_empty, pm.visible and pm.empty ~= nil, VIS_HIT_TEST_INVISIBLE)
    show(UI.players_box, pm.visible == true)
end
-- Host: Kick / Ban on a player's row (the row's session key at click time).
-- The rows are drawn again at once: the Ban button says "Sure?" (or the
-- kicked player's buttons go) before a second click can come.
function UI.on_kick(i)
    local row = UI.player_rows and UI.player_rows[i]
    local a = admin()
    if not row or not row.key or not row.can_act or not a then return end
    a.kick(row.key, false)
    UI.players_sig = nil
    refresh_players()
end

function UI.on_ban(i)
    local row = UI.player_rows and UI.player_rows[i]
    local a = admin()
    if not row or not row.key or not row.can_act or not a then return end
    local now = os.clock()
    if UI.ban_confirm and UI.ban_confirm.key == row.key and now - UI.ban_confirm.at <= BAN_CONFIRM_S then
        UI.ban_confirm = nil
        a.kick(row.key, true)
    else
        UI.ban_confirm = { key = row.key, at = now }
        log.info("ui: ban %s? (a second click within %d s confirms)", tostring(row.key), BAN_CONFIRM_S)
    end
    UI.players_sig = nil
    refresh_players()
end

-- Host: «Ещё ›» on a player's row opens its strip (one strip at a time: it
-- closes on a second click, another row's «Ещё», an action in it, and when
-- the panel closes). The strip belongs to the player (session key), not to
-- the row number: the rows can move under it.
function UI.on_extra(i)
    local row = UI.player_rows and UI.player_rows[i]
    if not row or not row.key or not row.can_act then return end
    UI.extra_open = UI.extra_open ~= row.key and row.key or nil
    UI.players_sig = nil
    refresh_players()
end

local function run_extra(row, id)
    if not row or not row.key or not row.can_act or not (row.extra or {})[id] then
        log.info("ui: players: '%s' not available for that row (any more)", tostring(id))
        return
    end
    for _, a in ipairs(EXTRA_ACTIONS) do
        if a.id == id then
            local ok, err = pcall(a.run, row.key, row.full)
            if not ok then log.err("ui: players: '%s': %s", id, tostring(err)) end
            return
        end
    end
end

-- A button in the strip of row `i`: only for the player the strip was
-- opened for; the strip closes.
function UI.on_extra_action(i, id)
    local row = UI.player_rows and UI.player_rows[i]
    if not row or not row.key or row.key ~= UI.extra_open then
        log.info("ui: players: '%s' on row %s not done: its strip is not open for that player any more", tostring(id), tostring(i))
        return
    end
    UI.extra_open = nil
    run_extra(row, id)
    UI.players_sig = nil
    refresh_players()
end

-- «Притянуть к себе» for row `i` (also the ui_test hook pull=<row>).
function UI.on_pull(i)
    local row = UI.player_rows and UI.player_rows[i]
    if not row then return end
    if row.key ~= nil and UI.extra_open == row.key then UI.extra_open = nil end
    run_extra(row, "pull")
    UI.players_sig = nil
    refresh_players()
end

-- ---------------------------------------------------------------------------
-- Steam (sdc_steamlink: a helper that carries the game's UDP over Steam P2P)
-- ---------------------------------------------------------------------------
-- Used only through pcall(require, "sdc_steamlink") and its interface:
--   status() -> { state = off|no_steam|starting|ready|hosting|joining|connected|error,
--                 detail = the module's own sentence, friends_only = bool }
--   friends() -> { { id, name, joinable, status }, ... }
--   join(id) -> ok, why          invite() -> ok, why
-- main.lua always loads it; a broken module shows as a Steam link error.

local FRIEND_ROWS = 6
local STEAM_DOT = { ready = C.green, hosting = C.green, connected = C.green, starting = C.warn, joining = C.warn,
                    off = C.cap, no_steam = C.warn, error = C.coral }

local function steamlink()
    if package.loaded["sdc_steamlink"] == nil then
        local now = os.clock()
        if UI.steam_missing_at and now - UI.steam_missing_at < 30 then return nil end
        local ok, m = pcall(require, "sdc_steamlink")
        if not ok or type(m) ~= "table" then
            if not UI.steam_missing_at then log.info("ui: no Steam link module (sdc_steamlink): %s", tostring(m):sub(1, 120)) end
            UI.steam_missing_at = now
            return nil
        end
        UI.steam_missing_at = nil
        return m
    end
    local m = package.loaded["sdc_steamlink"]
    return type(m) == "table" and m or nil
end

local function on_steam_invite()
    local sl = steamlink()
    if not sl or type(sl.invite) ~= "function" then return end
    local ok, done, why, why_key = pcall(sl.invite)
    if not ok then
        log.toast(function() return T("steam_invite_failed", tostring(done)) end, "warn", 8, "steam link invite: " .. tostring(done), "steam_invite")
    elseif done == false then
        -- `why` is the module's sentence in the player's language
        log.toast(function() return tostring(why or T("steam_error_plain")) end, "warn", 8,
            "steam link invite refused: " .. tostring(why_key), "steam_invite")
    end
end

local on_steam_join
on_steam_join = function(i, sure)
    -- `sure`: the friend asked about (the list may have been sorted anew since)
    local f = sure or UI.steam_friends and UI.steam_friends[i]
    local sl = steamlink()
    if not f or not sl or type(sl.join) ~= "function" then return end
    -- the friend hosts another version of the mod: asked before anything is
    -- joined (UI.gate_ask; its "Join anyway" comes back here with `sure`)
    if not sure and UI.gate_ask and UI.gate_ask(f, function() on_steam_join(i, f) end) then return end
    log.info("ui: steam: join %s", log.ascii(tostring(f.name)))
    -- a started join: its progress and failures are the module's own
    -- notifications (sl_*); a refusal (ok = false) is shown here
    local ok, done, why, why_key = pcall(sl.join, f.id)
    if not ok then
        log.toast(function() return T("steam_join_failed", tostring(done)) end, "err", 8, "steam link join: " .. tostring(done), "steam_join")
    elseif done == false then
        log.toast(function() return tostring(why or T("steam_error_plain")) end, "warn", 8,
            "steam link join refused: " .. tostring(why_key), "steam_join")
    end
end

-- Host: Invite on a friend's row - a Steam invite to that friend, who goes
-- on the allowed list (join_access "invite only" lets them in).
local function on_steam_invite_friend(i)
    local f = UI.steam_friends and UI.steam_friends[i]
    local sl = steamlink()
    if not f or not sl or type(sl.invite_friend) ~= "function" then return end
    log.info("ui: steam: invite %s", log.ascii(tostring(f.name)))
    local ok, done, why, why_key = pcall(sl.invite_friend, f.id)
    if not ok or done == false then
        log.toast(function() return ok and tostring(why or T("steam_error_plain")) or T("steam_invite_failed", tostring(done)) end, "warn", 8,
            "steam link invite of a friend: " .. tostring(ok and why_key or done), "steam_invite")
        return
    end
    local a = admin()
    if a and type(a.invited) == "function" then
        local oka, err = pcall(a.invited, f.name, f.id)
        if not oka then log.err("ui: steam: invited: %s", tostring(err)) end
    end
    UI.world_sig = nil
end

-- The friends column: the Steam link's state in a sentence, then the
-- friends who are in SurrounDead now (Join on a friend whose world is open;
-- while this player hosts: Invite on every row).
local function build_steam()
    local vb = new("VerticalBox")
    local hb = new("HorizontalBox")
    local d, ds = dot(C.off, 10)
    UI.steam_dot = d
    local dslot = hadd(hb, ds, false, 2, VALIGN_TOP)
    pcall(function() dslot:SetPadding(margin(2, 6, 0, 0)) end)
    UI.steam_status = text("", 14, C.cap, { wrap = true })
    hadd(hb, UI.steam_status, true, 10, VALIGN_TOP)
    UI.steam_status_row = hb
    vadd(vb, hb, 0, 2)
    UI.steam_detail = text("", 14, C.amber, { wrap = true })
    vadd(vb, UI.steam_detail, 0, 4, 22, 0)
    UI.steam_friends_title = subhead("steam_friends")
    vadd(vb, UI.steam_friends_title, 10, 6)
    UI.friend_rows = {}
    for i = 1, FRIEND_ROWS do
        local row = new("HorizontalBox")
        local col = new("VerticalBox")
        local name = text("", 15, C.text, { bold = true })
        pcall(function() name.Clipping = 1 end)
        pcall(function() name.TextOverflowPolicy = 1 end)
        vadd(col, name, 0, 0)
        local status = text("", 13, C.cap)
        pcall(function() status.Clipping = 1 end)
        pcall(function() status.TextOverflowPolicy = 1 end)
        vadd(col, status, 0, 0)
        hadd(row, col, true, 2)
        -- the list is sorted anew as friends come and go: a click on a row
        -- that has just got another friend was meant for the one before
        local jrec, irec
        local function same_friend(rec)
            if not moved_under(UI.friend_rows and UI.friend_rows[i], rec) then return true end
            log.info("ui: steam: a click on row %d not done: another friend is there since right before it", i)
            return false
        end
        local jb, ib
        jb, jrec = small_button("btn_steam_join", function() if same_friend(jrec) then on_steam_join(i) end end, 34)
        gate(jrec, row)
        hadd(row, jb, false, 10, VALIGN_CENTER)
        -- the host: invite this friend (and put them on the allowed list)
        ib, irec = small_button("btn_steam_invite_one", function()
            if same_friend(irec) then on_steam_invite_friend(i) end
        end, 34)
        gate(irec, row)
        hadd(row, ib, false, 10, VALIGN_CENTER)
        show(ib, false)
        vadd(vb, row, 3, 3)
        show(row, false)
        UI.friend_rows[i] = { row = row, name = name, status = status, join = jb, invite = ib }
    end
    UI.steam_more = text("", 13, C.cap)
    vadd(vb, UI.steam_more, 2, 2)
    UI.steam_none = ltext("steam_no_friends", 14, C.cap, { wrap = true })
    vadd(vb, UI.steam_none, 0, 0)
    UI.steam_sig = nil
    for _, w in ipairs({ UI.steam_detail, UI.steam_friends_title, UI.steam_more, UI.steam_none }) do show(w, false) end
    return vb
end
-- What the Steam block shows now.
function UI.steam_model()
    local sl = steamlink()
    if not sl or type(sl.status) ~= "function" then
        -- no usable module (a broken install): an error line and the way to the IP tab
        return { available = false, state = "error", text = T("steam_error_plain"), color = C.coral, friends = {} }
    end
    local ok, s = pcall(sl.status)
    if not ok or type(s) ~= "table" then
        return { available = true, state = "error", text = T("steam_error_plain"), color = C.coral, friends = {} }
    end
    local state = tostring(s.state or "off")
    local m = { available = true, state = state, color = STEAM_DOT[state] or C.cap, friends = {} }
    local detail = type(s.detail) == "string" and s.detail ~= "" and s.detail or nil
    if state == "error" then
        -- missing helper, crashed helper, restart needed: the sentence says what to do
        m.text = detail or T("steam_error_plain")
        if s.restart_needed or s.detail_key == "sl_st_restart" then m.color = C.warn end
    else
        -- every state comes with the module's own sentence
        m.text = detail or ""
    end
    -- the mod changed Engine.ini at this start: one restart before Steam co-op
    if s.restart_needed and state ~= "error" then
        local okr, line = pcall(function() return sl.tr and sl.tr("sl_st_restart") end)
        m.detail = (okr and type(line) == "string" and line ~= "sl_st_restart") and line or T("steam_restart")
    end
    m.ready = state == "ready" or state == "hosting" or state == "connected"
    m.friends_only = state == "hosting" and s.friends_only == true
    if m.ready and type(sl.friends) == "function" then
        local okf, list = pcall(sl.friends)
        if okf and type(list) == "table" then m.friends = list end
    end
    -- joinable friends first, then by name
    table.sort(m.friends, function(a, b)
        if (a.joinable == true) ~= (b.joinable == true) then return a.joinable == true end
        return tostring(a.name or "") < tostring(b.name or "")
    end)
    return m
end

-- Join through Steam: a friend hosting a co-op world. Another version of
-- the mod does not hide Join any more: the version warning asks first
-- (UI.gate_ask).
function UI.can_join_friend(f)
    return type(f) == "table" and f.joinable == true
end

-- The friend hosts another version of the mod (known from the friends list).
function UI.friend_other_version(f)
    if type(f) ~= "table" then return false end
    local mine = tostring(session.VERSION or UI.VERSION or "")
    return not (f.version == nil or f.version == "" or mine == "" or mine == "?" or tostring(f.version) == mine)
end

local function refresh_steam()
    if not UI.friend_rows then return end
    local m = UI.steam_model()
    UI.steam_ready = m.ready == true
    -- hosting through Steam: Invite on each friend's row (Join is no use then)
    local inviting = m.state == "hosting"
    local sig = { tostring(m.available), tostring(m.state), m.text or "", m.detail or "", tostring(m.friends_only),
                  UI.lang_built or "", tostring(UI.role()) }
    for _, f in ipairs(m.friends or {}) do
        sig[#sig + 1] = tostring(f.id) .. "|" .. tostring(f.name) .. "|" .. tostring(f.joinable) .. "|" .. tostring(f.status)
    end
    sig = table.concat(sig, "\1")
    if sig == UI.steam_sig then return end
    UI.steam_sig = sig
    pcall(function() UI.steam_status:SetText(FText(m.text or "")) end)
    pcall(function() UI.steam_dot:SetBrushColor(m.color or C.cap) end)
    if m.detail then pcall(function() UI.steam_detail:SetText(FText(m.detail)) end) end
    show(UI.steam_detail, m.detail ~= nil, VIS_HIT_TEST_INVISIBLE)
    show(UI.steam_note, m.friends_only == true, VIS_HIT_TEST_INVISIBLE)
    -- (not in a friend's world: whom to call there is its host's to decide)
    show(UI.steam_invite, m.ready == true and UI.role() ~= "client")
    -- while hosting, inviting is the thing to do next: the main button
    if UI.steam_invite_rec then set_chosen(UI.steam_invite_rec, inviting) end
    show(UI.steam_friends_title, m.ready == true, VIS_HIT_TEST_INVISIBLE)
    local friends = m.friends or {}
    UI.steam_friends = {}
    for i, row in ipairs(UI.friend_rows) do
        local f = m.ready and friends[i] or nil
        UI.steam_friends[i] = f
        local id = f and tostring(f.id) or nil
        if row.friend ~= nil and id ~= nil and id ~= row.friend then row.changed_at = os.clock() end
        row.friend = id or row.friend
        if f then
            local can_join = not inviting and UI.can_join_friend(f)
            -- the name has a line of its own, the status the one under it
            pcall(function() row.name:SetText(FText(cut(f.name, 28))) end)
            local st = f.status ~= nil and tostring(f.status) or ""   -- the module's own words
            -- beside a Join button there is no room for them: the version is what matters
            if can_join and UI.friend_other_version(f) then st = T("steam_other_ver", tostring(f.version)) end
            pcall(function() row.status:SetText(FText(cut(st, 40))) end)
            set_color(row.status, (f.joinable and UI.friend_other_version(f)) and C.warn or C.cap)
            show(row.join, can_join)
            show(row.invite, inviting)
        end
        show(row.row, f ~= nil)
    end
    local more = m.ready and #friends > FRIEND_ROWS
    if more then pcall(function() UI.steam_more:SetText(FText(T("steam_more", #friends - FRIEND_ROWS))) end) end
    show(UI.steam_more, more, VIS_HIT_TEST_INVISIBLE)
    show(UI.steam_none, m.ready == true and #friends == 0, VIS_HIT_TEST_INVISIBLE)
    -- no usable Steam link: the way to the IP tab; usable: how Steam joining goes
    local blocked = not m.available or m.state == "off" or m.state == "no_steam" or m.state == "error"
    show(UI.steam_to_ip, blocked)
    show(UI.steam_help, m.ready == true and not inviting, VIS_HIT_TEST_INVISIBLE)
end

-- The tab the player picked last (kept while the game runs); before that,
-- «Играть вместе». A host with players waiting for its answer: the World
-- tab (its notice says so).
UI.user_tab = nil
function UI.pick_tab(id)
    UI.user_tab = TAB_ALIAS[id] or id
    UI.select_tab(id)
end

function UI.default_tab()
    if UI.pages.world and (session.state or {}).role == "host" then
        local a = admin()
        local okw, list = pcall(function() return a and type(a.waiting) == "function" and a.waiting() or {} end)
        if okw and type(list) == "table" and #list > 0 then return "world" end
    end
    if UI.user_tab and UI.pages[UI.user_tab] and not (UI.user_tab == "world" and UI.role() == "client") then
        return UI.user_tab
    end
    return "play"
end

-- Joining by IP, folded under what Steam does by itself: the host's IP and
-- its password (kept per IP), the how-to (Radmin VPN / ZeroTier / port
-- forwarding) and a quick connection test on a fresh map.
local function build_ip_box()
    local box_, sec = section(lfn("ip_fold"), false, function()
        local vb = new("VerticalBox")
        local caps = new("HorizontalBox")
        hadd(caps, ltext("f_ip", 13, C.cap), true)
        hadd(caps, sized(ltext("f_port", 13, C.cap), 96), false, 8)
        vadd(vb, caps, 2, 4)
        local addr = new("HorizontalBox")
        hadd(addr, input("host_ip", "f_ip_hint"), true, nil, VALIGN_FILL)
        hadd(addr, sized(input("port"), 96), false, 8, VALIGN_FILL)
        vadd(vb, addr, 0, 8)
        vadd(vb, ltext("f_host_pw", 13, C.cap), 0, 4)
        UI.ip_pw = input_box("", lfn("f_host_pw_hint"))
        pcall(function() UI.ip_pw:SetIsPassword(true) end)
        vadd(vb, UI.ip_pw, 0, 10)
        fill_ip_pw()
        vadd(vb, (button("btn_join", nil, on_join)), 0, 10)
        local help = section(lfn("sec_help"), false, function()
            local b = new("VerticalBox")
            vadd(b, ltext("help_text", 14, C.cap, { wrap = true }), 0, 0)
            return b
        end, { name = "help", indent = 8 })
        vadd(vb, help, 0, 0)
        local test = section(lfn("sec_test"), false, function()
            local b = new("VerticalBox")
            vadd(b, (button("btn_fresh", nil, function() session.start_fresh_server() end)), 0, 6)
            vadd(b, caption("fresh_caption"), 0, 0)
            return b
        end, { name = "test", indent = 8 })
        vadd(vb, test, 0, 0)
        return vb
    end, { name = "ip", boxed = true })
    UI.ip_section = sec
    -- built at once: the fields exist while folded (the panel's Join, the
    -- automatic join and the tests read them), and a fold opens instantly
    UI.toggle_section(sec, true)
    UI.toggle_section(sec, false)
    return box_
end

-- «Играть вместе»: in columns, by what this player is doing now.
--   not in a friend's world, nobody in its own: call friends over (open the
--     world, invite) | join a friend (Steam friends) | joining by IP, folded
--   hosting: the world is open (invite, how a friend joins by IP) | friends
--     to invite one by one | who is in the world, in two columns
--   in a friend's world: whose world, Disconnect | who is in the world
function UI.paint_disconnect()
    local sure = UI.leave_at ~= nil and os.clock() - UI.leave_at <= BAN_CONFIRM_S
    if not sure then UI.leave_at = nil end
    if sure == UI.leave_shown or not ue.valid(UI.disconnect_text) then return end
    UI.leave_shown = sure
    pcall(function() UI.disconnect_text:SetText(FText(T(sure and "btn_leave_sure" or "btn_disconnect"))) end)
    set_color(UI.disconnect_text, sure and C.coral or C.text)
end

function UI.on_disconnect()
    if UI.role() == "client" and not (UI.leave_at and os.clock() - UI.leave_at <= BAN_CONFIRM_S) then
        UI.leave_at = os.clock()
        UI.paint_disconnect()
        return
    end
    UI.leave_at = nil
    UI.paint_disconnect()
    session.disconnect()
end

local function build_play()
    local hb = new("HorizontalBox")
    -- column 1: this player's own side
    local a = new("VerticalBox")
    UI.play_head = text("", 19, C.text, { bold = true, wrap = true })
    game_font(UI.play_head, 19)
    vadd(a, UI.play_head, 0, 6)
    UI.status_body = text("", 14, C.cap, { wrap = true })
    vadd(a, UI.status_body, 0, 10)
    UI.update_btn = button("btn_get_update", "primary", UI.on_get_update)
    vadd(a, UI.update_btn, 0, 10)
    show(UI.update_btn, UI.mod_outdated())
    UI.update_btn_shown = nil
    UI.host_row = new("VerticalBox")
    local hbtn, hrec = button("btn_host", "primary", on_host)
    gate(hrec, UI.host_row)
    vadd(UI.host_row, hbtn, 0, 6)
    UI.host_caption_menu = caption("host_caption")
    vadd(UI.host_row, UI.host_caption_menu, 0, 0)
    UI.host_caption_world = caption("host_caption_world")
    vadd(UI.host_row, UI.host_caption_world, 0, 0)
    show(UI.host_caption_world, false)
    vadd(a, UI.host_row, 0, 10)
    show(UI.host_row, false)
    local irec
    UI.steam_invite, irec = button("btn_steam_invite", nil, on_steam_invite)
    UI.steam_invite_rec = irec
    vadd(a, UI.steam_invite, 0, 8)
    UI.steam_note = caption("steam_friends_only")
    vadd(a, UI.steam_note, 0, 8)
    -- in the host's world a second click confirms (it is a way back through the
    -- loading screen); while still connecting the first one cancels
    local lrow, _, ltxt = button("btn_disconnect", nil, function() UI.on_disconnect() end)
    UI.disconnect_row, UI.disconnect_text = lrow, ltxt
    vadd(a, UI.disconnect_row, 16, 6)
    UI.disconnect_cap = caption("disconnect_cap")
    vadd(a, UI.disconnect_cap, 0, 10)
    show(UI.disconnect_cap, false)
    show(UI.disconnect_row, false)
    -- the host's side of joining by IP: what to tell a friend. The mod does
    -- not know this machine's IP (it is the VPN's, or the router's), so it
    -- says where to look instead of showing one
    UI.ip_host_box = section(lfn("ip_host_fold"), false, function()
        local b = new("VerticalBox")
        vadd(b, ltext("ip_host_steps", 14, C.cap, { wrap = true }), 0, 0)
        return b
    end, { name = "ip host", boxed = true })
    vadd(a, UI.ip_host_box, 4, 0)
    show(UI.ip_host_box, false)
    for _, w in ipairs({ UI.steam_invite, UI.steam_note }) do show(w, false) end
    hadd(hb, a, 1, nil, VALIGN_TOP)
    -- column 2: friends in Steam
    local b = new("VerticalBox")
    UI.play_friends = b
    UI.play_join_head = heading("play_h_join")
    vadd(b, UI.play_join_head, 0, 8)
    vadd(b, build_steam(), 0, 6)
    UI.steam_to_ip = button("btn_go_ip", nil, function()
        if UI.ip_section then UI.toggle_section(UI.ip_section, true) end
    end)
    vadd(b, UI.steam_to_ip, 6, 8)
    UI.steam_help = caption("help_steam")
    vadd(b, UI.steam_help, 8, 0)
    show(UI.steam_help, false)
    hadd(hb, b, 1, GAP, VALIGN_TOP)
    -- column 3: joining by IP (not while in a world with others) ...
    UI.ip_box = build_ip_box()
    hadd(hb, UI.ip_box, 1, GAP, VALIGN_TOP)
    -- ... or who is in the world: twice as wide, its rows in two columns
    hadd(hb, build_players(), 2, GAP, VALIGN_TOP)
    return hb
end
-- The co-op character for the «Персонаж» tab (no widgets: tests read it):
-- { known, made, text, button }. sdc_charcreate (loaded by main.lua) keeps
-- it in its public field `stored` (Mods/SDCoop/character.txt: sex, first /
-- forename, last / surname, ...); only that field is read.
function UI.char_model()
    local cc = package.loaded["sdc_charcreate"]
    if type(cc) ~= "table" then return { known = false, button = "btn_looks" } end
    if cfg.get("char_create") == false then return { known = true, made = false, text = T("char_off"), button = "btn_looks" } end
    local sel = rawget(cc, "stored")
    if type(sel) ~= "table" then
        return { known = true, made = false, text = T("char_none"), button = "btn_looks_new" }
    end
    local sex = T(sel.sex == "Female" and "char_sex_female" or "char_sex_male")
    local first = tostring(sel.first or sel.forename or "")
    local last = tostring(sel.last or sel.surname or "")
    local name = (first .. " " .. last):gsub("^%s+", ""):gsub("%s+$", "")
    local text = name ~= "" and T("char_made_named", sex, cut(name, 40)) or T("char_made", sex)
    return { known = true, made = true, text = text, button = "btn_looks" }
end

-- The line under «Внешность» and its button's label (the panel opens, the
-- tab is shown, the 1 s refresh while open; only when they change).
function UI.refresh_char()
    if not ue.valid(UI.char_info) then return end
    local m = UI.char_model()
    local sig = tostring(m.text) .. "\1" .. m.button
    if sig == UI.char_sig then return end
    UI.char_sig = sig
    UI.char_button_key = m.button
    if m.text then pcall(function() UI.char_info:SetText(FText(m.text)) end) end
    show(UI.char_info, m.text ~= nil, VIS_HIT_TEST_INVISIBLE)
    if ue.valid(UI.looks_text) then pcall(function() UI.looks_text:SetText(FText(T(m.button))) end) end
end

local function build_char()
    local hb, cols = columns({ 1, 1, 1 })
    -- the name
    vadd(cols[1], heading("sec_name"), 0, 4)
    vadd(cols[1], caption("char_name_cap"), 0, 10)
    vadd(cols[1], input("player_name", "f_name_hint"), 0, 0)

    -- whether a co-op character exists (sdc_charcreate.stored)
    vadd(cols[2], heading("sec_looks"), 0, 4)
    UI.char_info = text("", 14, C.cap, { wrap = true })
    vadd(cols[2], UI.char_info, 0, 8)
    show(UI.char_info, false)
    UI.char_sig = nil
    -- the co-op character in the game's own creator (main menu, sdc_charcreate)
    UI.char_row = new("VerticalBox")
    local lb, lrec, lt = button(function() return T(UI.char_button_key or "btn_looks") end, nil, function()
        UI.set_open(false)
        local cc = package.loaded["sdc_charcreate"]
        if type(cc) == "table" and type(cc.open_from_menu) == "function" then cc.open_from_menu("panel") end
    end)
    lrec.label = "looks"
    UI.looks_text = lt
    gate(lrec, UI.char_row)
    vadd(UI.char_row, lb, 2, 6)
    vadd(UI.char_row, caption("looks_caption"), 0, 0)
    vadd(cols[2], UI.char_row, 0, 0)
    UI.looks_off = ltext("looks_menu_only", 14, C.cap, { wrap = true })
    vadd(cols[2], UI.looks_off, 0, 0)
    show(UI.looks_off, false)

    -- Client with a character: stuck in a wall, fell through the world, can't
    -- move -> the host puts the character next to itself or on a game start
    -- point (sdc_players.request_unstuck; alive, not in a vehicle, cooldown).
    UI.rescue_title = heading("sec_rescue")
    vadd(cols[3], UI.rescue_title, 0, 4)
    UI.unstuck_row = new("VerticalBox")
    vadd(UI.unstuck_row, ltext("unstuck_caption", 14, C.cap, { wrap = true }), 0, 10)
    local ub, urec = button("btn_unstuck_host", "primary", function()
        UI.set_open(false)
        require("sdc_players").request_unstuck("host")
    end)
    gate(urec, UI.unstuck_row)
    vadd(UI.unstuck_row, ub, 0, 8)
    local sb, srec = button("btn_unstuck_start", nil, function()
        UI.set_open(false)
        require("sdc_players").request_unstuck("start")
    end)
    gate(srec, UI.unstuck_row)
    vadd(UI.unstuck_row, sb, 0, 0)
    vadd(cols[3], UI.unstuck_row, 0, 0)
    UI.char_offline = ltext("char_ingame_only", 14, C.cap, { wrap = true })
    vadd(cols[3], UI.char_offline, 0, 0)
    show(UI.unstuck_row, false)
    show(UI.rescue_title, false)
    show(UI.char_offline, true)
    UI.char_state = nil
    return hb
end
-- ---------------------------------------------------------------------------
-- Bug reports: the GitHub issue form (prefilled) and the UE4SS.log folder
-- ---------------------------------------------------------------------------

local ISSUE_URL = "https://github.com/Chepchek/SurrounDead-Coop/issues/new?template=bug_report.yml"

local function url_encode(s)
    return (tostring(s):gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

-- The issue form with the mod version and this machine's role filled in
-- (field ids and role options of .github/ISSUE_TEMPLATE/bug_report.yml).
function UI.issue_url()
    local url = ISSUE_URL .. "&version=" .. url_encode(UI.VERSION or "?")
    local role = (session.state or {}).role
    local r = (role == "host" and "У хоста") or (role == "client" and "У клиента") or nil
    if r then url = url .. "&role=" .. url_encode(r) end
    return url
end

-- Absolute path of the folder with UE4SS.log (<game>\Binaries\Win64\ue4ss).
-- The mod folder is relative to the process directory (Binaries\Win64);
-- KismetSystemLibrary makes it absolute (game thread).
function UI.log_dir()
    if UI.log_dir_cache then return UI.log_dir_cache end
    local rel = (UI.mod_dir or "ue4ss/Mods/SDCoop"):gsub("[/\\]+Mods[/\\]+[^/\\]+[/\\]*$", "")
    local abs = nil
    if not rel:match("^%a:[/\\]") then
        local ksl = ue.ksl()
        if ksl then
            abs = ue.fstring(ue.try(function() return ksl:ConvertToAbsolutePath(rel) end))
            if abs == "" or abs == rel then abs = nil end
            if not abs then
                local proj = ue.fstring(ue.try(function() return ksl:GetProjectDirectory() end))
                if proj:match("^%a:[/\\]") then
                    abs = proj:gsub("[/\\]*$", "/") .. "Binaries/Win64/" .. rel
                end
            end
        end
    end
    local out = (abs or rel):gsub("/", "\\"):gsub("\\+$", "")
    if out:match("^%a:\\") then UI.log_dir_cache = out end
    return out
end

-- The folder as a file:/// URL. KismetSystemLibrary.LaunchURL gives a
-- plain path to the default WEB BROWSER (tested 0.6.68: the folder opened
-- as a page in the browser); a file:// URL goes to the shell's file
-- protocol handler, i.e. Explorer. Spaces / '#' / '%' are escaped; other
-- characters (Cyrillic user names) stay as they are (ShellExecuteW).
function UI.log_dir_url()
    local p = UI.log_dir():gsub("\\", "/"):gsub("%%", "%%25"):gsub(" ", "%%20"):gsub("#", "%%23")
    return "file:///" .. p
end

-- KismetSystemLibrary.LaunchURL: https -> the default browser, file:// ->
-- Explorer. UI.test_dry_run: only logged.
local function launch(target, what)
    if UI.test_dry_run then
        log.info("ui: bug: would open the %s: %s", what, log.ascii(target))
        return true
    end
    local ksl = ue.ksl()
    local ok, err = false, "KismetSystemLibrary not found"
    if ksl then ok, err = pcall(function() ksl:LaunchURL(target) end) end
    log.info("ui: bug: open the %s (%s): %s", what, log.ascii(target), ok and "ok" or tostring(err))
    return ok, err
end

local function on_bug_form()
    local url = UI.issue_url()
    local ok, err = launch(url, "issue form")
    log.toast(function() return ok and T("bug_opening_web") or T("bug_open_failed", url) end, ok and "info" or "warn", 8,
        "bug report: issue form " .. (ok and "opened" or ("failed: " .. tostring(err))), "bug_open")
end

local function on_bug_logs()
    local dir = UI.log_dir()
    local ok, err = launch(UI.log_dir_url(), "log folder")
    log.toast(function() return ok and T("bug_opening_folder") or T("bug_open_failed", dir) end, ok and "info" or "warn", 8,
        "bug report: log folder " .. (ok and "opened" or ("failed: " .. tostring(err))), "bug_open")
end
UI.on_bug_form, UI.on_bug_logs = on_bug_form, on_bug_logs

-- This player's mod is older than another player's: the download page.
local RELEASES_URL = "https://github.com/Chepchek/SurrounDead-Coop/releases/latest"
function UI.open_update_page()
    local ok, err = launch(RELEASES_URL, "download page")
    log.info("update: download page %s", ok and "opened" or ("failed: " .. tostring(err)))
    return ok == true
end

function UI.on_get_update()
    local ok = UI.open_update_page()
    log.toast(function() return ok and T("get_update_opening") or T("bug_open_failed", RELEASES_URL) end, ok and "info" or "warn", 8,
        "update: download page " .. (ok and "opened" or "failed"), "get_update")
end

-- The author's line under the footer: the mod's page.
UI.PAGE_URL = "https://github.com/Chepchek/SurrounDead-Coop"
function UI.on_mod_page()
    local ok = launch(UI.PAGE_URL, "mod page")
    log.toast(function() return ok and T("credit_opening") or T("bug_open_failed", UI.PAGE_URL) end, ok and "info" or "warn", 8,
        "mod page " .. (ok and "opened" or "failed"), "mod_page")
end

-- True when someone in this world runs a newer version than this player.
function UI.mod_outdated()
    local st = session.state or {}
    local cmp = require("sdc_util").version_cmp
    if st.role == "client" then
        local cs = st.client
        return cs ~= nil and cmp(cs.host_version, session.VERSION) == 1
    end
    if st.role == "host" then
        for _, r in pairs(st.remote or {}) do
            if ue.valid(r.pc) and cmp(r.version, session.VERSION) == 1 then return true end
        end
    end
    return false
end

local function build_bug()
    local b = new("VerticalBox")
    vadd(b, ltext(function() return T("bug_text", tostring(UI.VERSION)) end, 15, C.text, { wrap = true }), 0, 8)
    vadd(b, ltext("bug_template", 14, C.cap, { wrap = true }), 0, 12)
    local btns = new("HorizontalBox")
    hadd(btns, (button("btn_bug_form", "primary", on_bug_form)), 1, nil, VALIGN_FILL)
    hadd(btns, (button("btn_bug_logs", nil, on_bug_logs)), 1, 10, VALIGN_FILL)
    vadd(b, btns, 0, 12)
    vadd(b, caption("bug_path"), 0, 4)
    -- the path as selectable text (when Explorer does not open)
    UI.bug_path_box = input_box(UI.log_dir(), nil)
    pcall(function() UI.bug_path_box:SetIsReadOnly(true) end)
    pcall(function() UI.bug_path_box.WidgetStyle.TextStyle.Font.Size = 13 end)
    vadd(b, UI.bug_path_box, 0, 0)
    return b
end

-- Footer link / error notice: the Settings tab with this group shown.
function UI.open_bug()
    UI.select_tab("settings")
    UI.select_group("bug")
end

-- The mod's folder (config.ini) in Explorer.
local function on_open_cfg()
    local dir = tostring(UI.mod_dir or "")
    local ok, err = false, "no mod folder"
    if dir ~= "" then ok, err = launch(dir, "mod folder") end
    log.toast(function() return ok and T("cfg_opening") or T("bug_open_failed", dir) end, ok and "info" or "warn", 8,
        "settings: mod folder " .. (ok and "opened" or ("failed: " .. tostring(err))), "cfg_open")
end

-- ---------------------------------------------------------------------------
-- The History: what the mod said since the game started (sdc_notice), the
-- newest first. A group of the Settings tab; a fixed pool of rows, filled
-- only when something changed.
-- ---------------------------------------------------------------------------

local LOG_ROWS = 30

local function build_log()
    local vb = new("VerticalBox")
    vadd(vb, caption("lg_caption"), 0, 8)
    UI.log_empty = ltext("lg_empty", 14, C.cap, { wrap = true })
    vadd(vb, UI.log_empty, 0, 0)
    UI.log_rows = {}
    for n = 1, LOG_ROWS do
        local col = new("VerticalBox")
        local t = text("", 14, C.text, { wrap = true })
        vadd(col, t, 0, 0)
        local sub = text("", 12, C.cap, { wrap = true })
        vadd(col, sub, 1, 0)
        local row = new("HorizontalBox")
        local time = text("", 13, C.cap)
        hadd(row, sized(time, 48), false, nil, VALIGN_TOP)
        -- the dot: the message's kind (coral: an important one)
        local d, ds = dot(C.line, 8)
        local dslot = hadd(row, ds, false, 4, VALIGN_TOP)
        pcall(function() dslot:SetPadding(margin(4, 6, 0, 0)) end)
        hadd(row, col, true, 12, VALIGN_TOP)
        local holder = new("VerticalBox")
        vadd(holder, line(), 0, 8)
        vadd(holder, row, 0, 8)
        vadd(vb, holder, 0, 0)
        show(holder, false)
        UI.log_rows[n] = { holder = holder, time = time, text = t, sub = sub, edge = d }
    end
    UI.log_sig = nil
    return vb
end

-- What the History lists (no widgets; tests read it): { time, text, sub,
-- kind, major, open }.
function UI.log_model()
    local out = {}
    for _, it in ipairs(notice.history(LOG_ROWS)) do
        local sub = ""
        if it.level == "major" then
            sub = it.acked and T(it.how == "toast" and "lg_toast" or "lg_read") or T("lg_waiting")
        elseif it.level == "live" then
            sub = it.acked and T("lg_over") or T("lg_live")
        end
        out[#out + 1] = { time = os.date("%H:%M", it.at), text = it.text, sub = sub, kind = it.kind,
                          major = it.level == "major", open = not it.acked }
    end
    return out
end

function UI.refresh_log()
    if not UI.log_rows or UI.tab ~= "settings" or UI.group ~= "log" then return end
    local sig = tostring(notice.rev) .. i18n.language()
    if sig == UI.log_sig then return end
    UI.log_sig = sig
    local m = UI.log_model()
    show(UI.log_empty, #m == 0, VIS_HIT_TEST_INVISIBLE)
    for n, row in ipairs(UI.log_rows) do
        local e = m[n]
        show(row.holder, e ~= nil)
        if e then
            pcall(function() row.time:SetText(FText(e.time)) end)
            pcall(function() row.text:SetText(FText(e.text)) end)
            pcall(function() row.sub:SetText(FText(e.sub)) end)
            show(row.sub, e.sub ~= "", VIS_HIT_TEST_INVISIBLE)
            local c = e.major and C.coral or (e.kind == "info" and C.line or KIND[e.kind] or C.line)
            pcall(function() row.edge:SetBrushColor(c) end)
        end
    end
end

-- The Settings tab: on the left the list of groups (sdc_uitext.GROUPS: the
-- settings a player has a reason to change, by what they are about; then
-- the History and the bug report), in the middle the chosen group, built
-- when first shown; on the right the language and where the other switches
-- (the ones that only undo a fix) are.
local function build_settings()
    local hb = new("HorizontalBox")
    local list, mid, right = new("VerticalBox"), new("VerticalBox"), new("VerticalBox")
    UI.groups = {}
    local order = {}
    local function group(id, title_f, build_body, items)
        local t = text(title_f(), 15, COL.seg.text, { bold = true })
        bind(t, title_f)
        local row = new("HorizontalBox")
        hadd(row, t, true)
        local note
        if items then
            -- how many settings the group has for this player's role
            local nf = function() return tostring(group_count(items)) end
            local nt = text(nf(), 13, C.cap)
            bind(nt, nf)
            hadd(row, nt, false, 8)
            note = { w = nt, f = nf }
        end
        local sb = new("SizeBox")
        pcall(function() sb:SetMinDesiredHeight(38) end)
        local ss = sb:SetContent(row)
        pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
        pcall(function() ss:SetPadding(margin(14, 2, 12, 2)) end)
        local bg, rec = clickable(sb, COL.seg, function() UI.select_group(id) end, "group " .. id)
        rec.text, rec.pair = t, PAIR.seg
        vadd(list, bg, 0, 3)
        local holder = new("VerticalBox")
        vadd(mid, holder, 0, 0)
        show(holder, false)
        local sec = { open = false, holder = holder, build = build_body, built = false, tab = CTX.tab,
                      parent = nil, indent = 0, right = 0, name = "group " .. id, group = id, note = note }
        UI.sections[#UI.sections + 1] = sec
        UI.groups[id] = { sec = sec, rec = rec, btn = bg }
        order[#order + 1] = id
        if items then UI.group_secs[#UI.group_secs + 1] = { sec = sec, items = items, btn = bg, id = id } end
        return sec
    end
    for _, g in ipairs(uitext.GROUPS) do
        local items = g.items
        group(g.id, lfn("set_sec_" .. g.id), function() return settings_list(items) end, items)
    end
    vadd(list, line(), 6, 9)
    local lf = function()
        local n = #notice.pending()
        return n > 0 and T("tab_log_n", n) or T("tab_log")
    end
    group("log", lf, build_log)
    UI.log_title, UI.log_title_f = UI.groups.log.rec.text, lf
    UI.bug_section = group("bug", lfn("sec_bug"), build_bug)

    vadd(right, subhead("sec_lang"), 0, 8)
    local seg, recs = segments({ { "auto", "lang_auto" }, { "ru", "lang_ru" }, { "en", "lang_en" } }, set_language,
        { vertical = true, tip = lfn("lang_tip") })
    UI.lang_buttons = recs
    vadd(right, seg, 0, 6)
    vadd(right, caption("lang_caption"), 0, 16)
    vadd(right, line(), 0, 14)
    vadd(right, caption("set_cfg_caption"), 0, 10)
    vadd(right, (button("btn_open_cfg", nil, on_open_cfg)), 0, 0)

    hadd(hb, sized(list, 300, nil), false, nil, VALIGN_TOP)
    hadd(hb, mid, 1, GAP, VALIGN_TOP)
    hadd(hb, sized(right, 300, nil), false, GAP, VALIGN_TOP)
    update_lang_buttons()
    local first = UI.groups[UI.group or ""] and UI.group or order[1]
    UI.group = nil
    UI.select_group(first, true)
    return hb
end

-- ---------------------------------------------------------------------------
-- World tab (host; sdc_admin): who can join (join_access, saved at once;
-- with «По паролю» the join password and its own Save) and
-- the client_cheats checkbox, the players waiting for the host's answer,
-- the players turned away lately, the allowed list, the bans, and the
-- game's own save of this world. A client or a single player: one line.
-- ---------------------------------------------------------------------------

local WORLD_ROWS = { wait = 4, recent = 4, allowed = 6, bans = 6 }   -- built at first; more when needed
local WORLD_ROWS_MAX = 40   -- a list builds at most this many rows ("…and N more" past it)
-- one choice, two buttons a row: Все / По паролю, По одобрению / Только приглашённые
local ACCESS_MODES = { "open", "password", "approve", "list" }
local IS_MODE = { open = true, password = true, approve = true, list = true }

local function update_mode_buttons(mode)
    for v, rec in pairs(UI.mode_buttons or {}) do set_chosen(rec, v == mode) end
end

-- Row `i` of a World tab list (into L.box, after the rows built so far).
local function world_row(L, i)
    local hb = new("HorizontalBox")
    local name = text("", 15, C.text, { bold = true })
    pcall(function() name.Clipping = 1 end)    -- EWidgetClipping::ClipToBounds
    pcall(function() name.TextOverflowPolicy = 1 end)
    hadd(hb, name, true, 2)
    local info = text("", 13, C.cap)
    hadd(hb, info, false, 8)
    local acts = new("HorizontalBox")
    for j, b in ipairs(L.btns) do
        local rec
        local bg, _, brec = row_button(b[1], b[2], function()
            if moved_under(L.rows[i], rec) then
                log.info("ui: world: '%s' on row %d not done: the row got another entry right before the click", b[4], i)
                return
            end
            b[3](i)
        end, b[4])
        rec = brec
        gate(rec, acts, hb, L.vb, L.outer)
        hadd(acts, bg, false, j > 1 and 4 or nil)
    end
    hadd(hb, acts, false, 8)
    show(acts, false)
    vadd(L.box, hb, 2, 2)
    show(hb, false)
    L.rows[i] = { row = hb, name = name, info = info, acts = acts }
end

-- More rows for a list that outgrew them (at most WORLD_ROWS_MAX), in the
-- tab / section the list was built in.
local function grow_rows(L, n)
    n = math.min(n, WORLD_ROWS_MAX)
    if #L.rows >= n then return end
    local saved_tab, saved_sec = CTX.tab, CTX.sec
    CTX.tab, CTX.sec = L.tab, L.sec
    local from = #L.rows + 1
    local ok, err = pcall(function() for i = from, n do world_row(L, i) end end)
    CTX.tab, CTX.sec = saved_tab, saved_sec
    if not ok then log.err("ui: world: more rows: %s", tostring(err)) end
end

-- A list of the World tab: `n` rows at first (name | dim info | row
-- buttons, each { key, tip key, fn(i), label }; more are built when
-- needed), the "…and N more" line, and the line shown when it is empty
-- (empty_key; none = no line). `outer`: the box whose collapse also hides
-- its buttons.
local function world_list(vb, n, btns, empty_key, outer)
    local L = { rows = {}, btns = btns, vb = vb, outer = outer, tab = CTX.tab, sec = CTX.sec }
    L.box = new("VerticalBox")
    vadd(vb, L.box, 0, 0)
    for i = 1, n do world_row(L, i) end
    L.more = text("", 13, C.cap)
    vadd(vb, L.more, 0, 2)
    show(L.more, false)
    if empty_key then
        L.empty = ltext(empty_key, 14, C.cap, { wrap = true })
        vadd(vb, L.empty, 0, 0)
        show(L.empty, false)
    end
    return L
end

-- What a model row stands for (its key / entry id / name + SteamID).
local function item_id(it)
    if not it then return nil end
    return tostring(it.key or it.id or (tostring(it.raw or it.name) .. "|" .. tostring(it.sid)))
end

-- Puts model rows ({ name, info, act }) into a list; rows without buttons
-- keep their place when others have them (the columns line up). A row that
-- gets another entry is stamped (changed_at: a press right after it is no
-- click), so is the list when any row does.
local function fill_rows(L, items)
    if #items > #L.rows then grow_rows(L, #items) end
    local any = false
    for i = 1, math.min(#items, #L.rows) do
        if items[i].act then any = true end
    end
    local now = os.clock()
    for i, row in ipairs(L.rows) do
        local it = items[i]
        row.item = it
        local id = item_id(it)
        if id ~= row.item_id then
            row.item_id, row.changed_at, L.changed_at = id, now, now
        end
        -- a hidden row keeps no text (a language change would leave it stale)
        pcall(function() row.name:SetText(FText(it and it.name or "")) end)
        pcall(function() row.info:SetText(FText(it and it.info or "")) end)
        if it then
            if it.act or not any then
                show(row.acts, it.act == true)
            else
                pcall(function() row.acts:SetVisibility(VIS_HIDDEN) end)
                mark_off(row.acts, true)
            end
        end
        show(row.row, it ~= nil)
    end
    local more = #items - #L.rows
    pcall(function() L.more:SetText(FText(more > 0 and T("pl_more", more) or "")) end)
    show(L.more, more > 0, VIS_HIT_TEST_INVISIBLE)
    if L.empty then show(L.empty, #items == 0, VIS_HIT_TEST_INVISIBLE) end
end

local function build_world()
    local vb = new("VerticalBox")
    UI.world_guest = ltext("wa_guest", 14, C.cap, { wrap = true })
    vadd(vb, UI.world_guest, 0, 0)
    -- not hosting yet: the rules can be set up beforehand
    UI.world_note = ltext("wa_edit_note", 14, C.amber, { wrap = true })
    vadd(vb, UI.world_note, 0, 14)
    show(UI.world_note, false)
    -- three columns: who can join | the rules | the rest of them, the lists
    local host, cols = columns({ 1, 1, 1 })
    local c1, c2, c3 = cols[1], cols[2], cols[3]
    UI.world_host = host
    UI.world_rows = {}
    -- who can join: four exclusive options, two a row (saved at once), the
    -- mode's caption
    vadd(c1, heading("wa_sec_access"), 0, 10)
    local modes = {}
    for i, v in ipairs(ACCESS_MODES) do modes[i] = { v, "wa_mode_" .. v } end
    local seg, recs = segments(modes, function(v) UI.on_world_mode(v) end,
        { per_row = 2, tip = lfn("wa_mode_tip"), height = 38 })
    for _, rec in pairs(recs) do gate(rec, host) end
    UI.mode_buttons = recs
    vadd(c1, seg, 0, 8)
    UI.world_caption = text("", 14, C.cap, { wrap = true })
    vadd(c1, UI.world_caption, 0, 2)
    UI.world_limit = text("", 14, C.cap, { wrap = true })
    vadd(c1, UI.world_limit, 0, 2)
    show(UI.world_limit, false)
    -- the join password (only with «По паролю»): its own Save (opening the
    -- panel refills fields)
    UI.world_pw_box = new("VerticalBox")
    vadd(UI.world_pw_box, ltext("wa_pw_title", 13, C.cap), 0, 4)
    local prow = new("HorizontalBox")
    UI.world_pw = input_box("", lfn("wa_pw_hint"))
    hadd(prow, UI.world_pw, true, nil, VALIGN_FILL)
    local pb, prec = button("wa_pw_save", "primary", function() UI.on_world_pw_save() end, 38)
    gate(prec, host, UI.world_pw_box)
    hadd(prow, sized(pb, 140), false, 8, VALIGN_FILL)
    vadd(UI.world_pw_box, prow, 0, 4)
    UI.world_pw_state = text("", 13, C.cap, { wrap = true })
    vadd(UI.world_pw_box, UI.world_pw_state, 0, 2)
    vadd(UI.world_pw_box, caption("wa_pw_cap"), 0, 0)
    vadd(c1, UI.world_pw_box, 10, 2)
    show(UI.world_pw_box, false)
    fill_world_pw()
    -- how many players, you included (applied at once, as every field)
    local lim = new("HorizontalBox")
    local lcol = new("VerticalBox")
    vadd(lcol, ltext(function() return uitext.label("max_players") end, 15, C.text, { bold = true, wrap = true }), 0, 2)
    vadd(lcol, ltext(function() return uitext.short("max_players") end, 14, C.cap, { wrap = true }), 0, 0)
    hadd(lim, lcol, true, nil, VALIGN_TOP)
    hadd(lim, (stepper("max_players")), false, 14, VALIGN_TOP)
    UI.fields.max_players.rule = true
    vadd(c1, line(), 14, 0)
    vadd(c1, lim, 12, 0)
    -- the game's own save of this world
    UI.world_save_row = new("VerticalBox")
    vadd(UI.world_save_row, line(), 14, 12)
    local sb, srec = button("wa_btn_save", nil, function() UI.on_world_save() end)
    gate(srec, host, UI.world_save_row)
    vadd(UI.world_save_row, sb, 0, 6)
    vadd(UI.world_save_row, caption("wa_save_cap"), 0, 0)
    vadd(c1, UI.world_save_row, 0, 0)
    show(UI.world_save_row, false)
    -- things taken out of the world (sdc_clear): back again
    UI.world_clear_row = new("VerticalBox")
    vadd(UI.world_clear_row, line(), 14, 12)
    UI.world_clear_title = text("", 15, C.text, { bold = true, wrap = true })
    vadd(UI.world_clear_row, UI.world_clear_title, 0, 6)
    for _, b in ipairs({ { "wa_btn_clear_last", "restore_last" }, { "wa_btn_clear_near", "restore_near" } }) do
        local cb, crec = button(b[1], nil, function() UI.on_world_clear(b[2]) end)
        gate(crec, host, UI.world_clear_row)
        vadd(UI.world_clear_row, cb, 0, 6)
    end
    vadd(c1, UI.world_clear_row, 0, 0)
    show(UI.world_clear_row, false)

    -- the world's rules for the players (sdc_uitext.RULES; applied at once):
    -- friendly fire, knockdown, sleep, moving to each other, the game's cheats
    vadd(c2, heading("wa_sec_rules"), 0, 4)
    vadd(c2, caption("wa_rules_cap"), 0, 2)
    -- in two columns: all of them in sight without scrolling
    local rules, half = { {}, {} }, math.ceil(#uitext.RULES / 2)
    for n, it in ipairs(uitext.RULES) do
        local part = rules[n <= half and 1 or 2]
        part[#part + 1] = { key = it.key, who = nil, when = it.when, nums = it.nums, rule = true }
    end
    vadd(c2, settings_list(rules[1]), 0, 0)
    vadd(c3, settings_list(rules[2]), 0, 20)

    -- waiting for the host's answer
    UI.world_wait_box = new("VerticalBox")
    vadd(UI.world_wait_box, heading("wa_sec_waiting"), 0, 8)
    UI.world_rows.wait = world_list(UI.world_wait_box, WORLD_ROWS.wait, {
        { "wa_btn_allow", "wa_allow_tip", function(i) UI.on_world_allow(i) end, "allow" },
        { "wa_btn_deny", "wa_deny_tip", function(i) UI.on_world_deny(i) end, "deny" },
    }, "wa_waiting_none", host)
    vadd(c3, UI.world_wait_box, 0, 16)
    show(UI.world_wait_box, false)
    -- turned away lately
    UI.world_recent_box = new("VerticalBox")
    vadd(UI.world_recent_box, heading("wa_sec_recent"), 0, 8)
    UI.world_rows.recent = world_list(UI.world_recent_box, WORLD_ROWS.recent, {
        { "wa_btn_add", "wa_add_tip", function(i) UI.on_world_add(i) end, "add to list" },
    }, nil, host)
    vadd(c3, UI.world_recent_box, 0, 16)
    show(UI.world_recent_box, false)
    -- the allowed list
    local ab = new("VerticalBox")
    vadd(ab, heading("wa_sec_allowed"), 0, 8)
    UI.world_rows.allowed = world_list(ab, WORLD_ROWS.allowed, {
        { "wa_btn_remove", "wa_remove_tip", function(i) UI.on_world_remove(i) end, "remove from list" },
    }, "wa_allowed_none", host)
    UI.world_allowed_box = ab
    vadd(c3, ab, 0, 16)
    -- bans
    local bb = new("VerticalBox")
    vadd(bb, heading("sec_bans"), 0, 8)
    UI.world_rows.bans = world_list(bb, WORLD_ROWS.bans, {
        { "wa_btn_unban", "wa_unban_tip", function(i) UI.on_world_unban(i) end, "unban" },
    }, "bans_none", host)
    -- Clear all: a second click confirms; not a press right after a row
    -- went (it slides up under the cursor)
    local urec
    local ub, brec, utext = button("btn_unban", nil, function()
        if moved_under(UI.world_rows.bans, urec) then
            log.info("ui: world: 'clear all bans' not done: the ban list changed right before the click")
            return
        end
        UI.on_world_unban_all()
    end, 36)
    urec = brec
    gate(urec, host)
    UI.world_unban_all, UI.world_unban_all_text = ub, utext
    vadd(bb, ub, 6, 0)
    show(ub, false)
    UI.world_bans_box = bb
    vadd(c3, bb, 0, 0)
    vadd(vb, host, 0, 0)
    show(host, false)
    UI.world_sig = nil
    return vb
end

local PAGES = { play = build_play, char = build_char, world = build_world, settings = build_settings }
-- What the World tab shows (no widgets; tests read it):
--   { host, guest (not the host: one line), mode, caption, limit,
--     show_pw (the password field: mode "password"), pw_set, pw_state,
--     waiting, recent, allowed, bans (rows: { name, info, act } and the
--     row's key / raw name + sid / entry id), show_waiting, show_recent,
--     can_save, saving }.
function UI.world_model()
    local st = session.state or {}
    local role = UI.test_role or st.role
    local a = admin()
    local m = { host = role == "host" and a ~= nil, waiting = {}, recent = {}, allowed = {}, bans = {} }
    -- the owner of a world, open or not yet: who can join and the rules are
    -- its settings (a client sees one line)
    m.edit = (m.host or role == "standalone") and a ~= nil
    if not m.edit then
        m.guest = T("wa_guest")
        return m
    end
    local function call(fn, ...)
        if type(a[fn]) ~= "function" then return nil end
        local ok, v = pcall(a[fn], ...)
        if ok then return v end
        return nil
    end
    local mode = call("access_mode")
    m.mode = IS_MODE[mode] and mode or "open"
    m.caption = T("wa_cap_" .. m.mode)
    local max = tonumber(call("max_players")) or 0
    if max > 0 then m.limit = T("wa_limit", max) end
    m.show_pw = m.mode == "password"
    if m.show_pw then
        m.pw_set = (call("join_password") or "") ~= ""
        m.pw_state = T(m.pw_set and "wa_pw_set" or "wa_pw_unset")
    end
    for _, w in ipairs(call("waiting") or {}) do
        -- why "id": claims to be a known player and has not proven it
        local info = T("wa_secs", math.floor(tonumber(w.secs) or 0))
        if w.why == "id" then info = T("wa_unproven") .. ", " .. info end
        m.waiting[#m.waiting + 1] = { key = w.key, name = cut(w.name, 18), act = true, info = info }
    end
    m.show_waiting = m.mode == "approve" or #m.waiting > 0
    for _, e in ipairs(call("recent") or {}) do
        -- guess: refused before it said who it is (a placeholder name): not for the list
        m.recent[#m.recent + 1] = { raw = e.name, sid = e.sid, name = cut(e.name, 16),
                                    info = T("wa_why_" .. tostring(e.reason or "denied")),
                                    act = not e.guess and call("is_allowed", e.name, e.sid) ~= true }
    end
    m.show_recent = #m.recent > 0
    local id_of = type(a.entry_id) == "function" and a.entry_id or function(e) return tostring(e.sid or e.name) end
    -- the list and the bans: the newest (the end of the config value) first
    local allowed, bans = call("allowed") or {}, call("bans") or {}
    for n = #allowed, 1, -1 do
        local e = allowed[n]
        m.allowed[#m.allowed + 1] = { id = id_of(e), name = cut(e.name or e.sid, 26), info = "", act = true }
    end
    for n = #bans, 1, -1 do
        local e = bans[n]
        m.bans[#m.bans + 1] = { id = id_of(e), name = cut(e.name or e.sid, 26), info = "", act = true }
    end
    m.unban_sure = #m.bans > 0 and UI.unban_all_at ~= nil and os.clock() - UI.unban_all_at <= BAN_CONFIRM_S
    m.saving = call("saving") == true
    local cl = package.loaded["sdc_clear"]
    m.cleared = type(cl) == "table" and cl.count and not UI.real_menu() and cl.count() or 0
    m.can_save = m.host and type(a.save_world) == "function" and not UI.real_menu()
    return m
end

-- The World tab from its model: only when something changed (it is on
-- screen: the 4 Hz tick, the tab shown, a click, a language change).
function UI.refresh_world()
    if not UI.world_rows or not ue.valid(UI.world_host) then return end
    local m = UI.world_model()
    local parts = { tostring(m.host), tostring(m.edit), m.guest or "", m.mode or "", m.caption or "", m.limit or "",
                    tostring(m.show_waiting), tostring(m.show_recent), tostring(m.can_save), tostring(m.saving),
                    tostring(m.unban_sure), tostring(m.show_pw), m.pw_state or "", tostring(m.cleared) }
    for _, list in ipairs({ m.waiting, m.recent, m.allowed, m.bans }) do
        parts[#parts + 1] = "#" .. #list
        for _, r in ipairs(list) do
            parts[#parts + 1] = r.name .. "|" .. r.info .. "|" .. tostring(r.act) .. "|" .. tostring(r.key or r.id or r.sid)
        end
    end
    local sig = table.concat(parts, "\1")
    if sig == UI.world_sig then return end
    UI.world_sig = sig
    show(UI.world_guest, not m.edit, VIS_HIT_TEST_INVISIBLE)
    show(UI.world_note, m.edit and not m.host, VIS_HIT_TEST_INVISIBLE)
    show(UI.world_host, m.edit)
    if not m.edit then return end
    update_mode_buttons(m.mode)
    pcall(function() UI.world_caption:SetText(FText(m.caption)) end)
    pcall(function() UI.world_limit:SetText(FText(m.limit or "")) end)
    show(UI.world_limit, m.limit ~= nil, VIS_HIT_TEST_INVISIBLE)
    show(UI.world_pw_box, m.show_pw == true)
    if m.show_pw then
        pcall(function() UI.world_pw_state:SetText(FText(m.pw_state or "")) end)
        set_color(UI.world_pw_state, m.pw_set and C.green or C.amber)
    end
    show(UI.world_wait_box, m.show_waiting)
    fill_rows(UI.world_rows.wait, m.waiting)
    show(UI.world_recent_box, m.show_recent)
    fill_rows(UI.world_rows.recent, m.recent)
    fill_rows(UI.world_rows.allowed, m.allowed)
    fill_rows(UI.world_rows.bans, m.bans)
    -- an empty list takes no room; the allowed one stays where the mode uses it
    show(UI.world_allowed_box, #m.allowed > 0 or m.mode ~= "open")
    show(UI.world_bans_box, #m.bans > 0)
    show(UI.world_unban_all, #m.bans > 0)
    pcall(function() UI.world_unban_all_text:SetText(FText(T(m.unban_sure and "btn_ban_sure" or "btn_unban"))) end)
    show(UI.world_save_row, m.can_save)
    pcall(function() UI.world_clear_title:SetText(FText(T("wa_clear_title", m.cleared))) end)
    show(UI.world_clear_row, m.cleared > 0)
end

-- The World tab's buttons: the row's item at click time; drawn again at once.
local function world_item(list, i)
    local L = UI.world_rows and UI.world_rows[list]
    local row = L and L.rows[i]
    return row and row.item or nil
end

local function world_act(fn, ...)
    local a = admin()
    if not a or type(a[fn]) ~= "function" then return end
    local ok, err = pcall(a[fn], ...)
    if not ok then log.err("ui: world: %s: %s", fn, tostring(err)) end
    UI.world_sig, UI.players_sig = nil, nil
    pcall(UI.refresh_world)
end

function UI.on_world_mode(v) world_act("set_access_mode", v) end

-- The join password's Save: as typed (trimmed), saved at once; the field
-- shows what was saved.
function UI.on_world_pw_save()
    if not ue.valid(UI.world_pw) then return end
    local ok, v = pcall(function() return ue.str(UI.world_pw:GetText()) end)
    if not ok then return end
    world_act("set_join_password", v)
    fill_world_pw()
end

function UI.on_world_allow(i)
    local it = world_item("wait", i)
    if it then world_act("allow", it.key) end
end

function UI.on_world_deny(i)
    local it = world_item("wait", i)
    if it then world_act("deny", it.key) end
end

function UI.on_world_add(i)
    local it = world_item("recent", i)
    if it and it.act then world_act("list_add", it.raw, it.sid) end
end

function UI.on_world_remove(i)
    local it = world_item("allowed", i)
    if it then world_act("list_remove", it.id) end
end

function UI.on_world_unban(i)
    local it = world_item("bans", i)
    if it then world_act("unban", it.id) end
end

-- Clear all bans: the first click asks (the button says "Sure?"), a second
-- one within BAN_CONFIRM_S clears them (as Ban on a player's row).
function UI.on_world_unban_all()
    local now = os.clock()
    if UI.unban_all_at and now - UI.unban_all_at <= BAN_CONFIRM_S then
        UI.unban_all_at = nil
        world_act("unban_all")
        return
    end
    UI.unban_all_at = now
    log.info("ui: world: clear all bans? (a second click within %d s confirms)", BAN_CONFIRM_S)
    UI.world_sig = nil
    pcall(UI.refresh_world)
end

function UI.on_world_save() world_act("save_world") end

function UI.on_world_clear(fn)
    local cl = package.loaded["sdc_clear"]
    local ok, err = pcall(function() cl[fn]() end)
    if not ok then log.err("ui: world: %s: %s", fn, tostring(err)) end
    UI.world_sig = nil
    pcall(UI.refresh_world)
end

-- A world rule was changed (already in the config and saved, as every
-- field): the players hear of a friendly fire or knockdown switch from
-- sdc_admin's RULES within a second; the host gets a notice.
function UI.on_world_check(key, v)
    UI.world_sig = nil
    -- A rule answers at once, so nobody wonders whether the tick counted.
    -- The host's own sentences where there are some (players are told by
    -- sdc_ffire / sdc_down); with no world open yet there is nobody to tell.
    local hosting = session.state.role == "host"
    if hosting and key == "friendly_fire" then
        log.say(v and "ff_on_host" or "ff_off_host", "info", 6)
    elseif hosting and key == "down_enabled" then
        log.say(v and "down_on_host" or "down_off_host", "info", 6)
    elseif type(v) == "boolean" then
        log.toast(function() return T(v and "wa_rule_on" or "wa_rule_off", uitext.label(key)) end, "info", 5,
            "world rule " .. key .. " = " .. tostring(v), "world_rule")
    else
        log.toast(function() return T("wa_rule_num", uitext.label(key), tostring(v)) end, "info", 5,
            "world rule " .. key .. " = " .. log.ascii(tostring(v)), "world_rule")
    end
end

-- ---------------------------------------------------------------------------
-- Build: frame
-- ---------------------------------------------------------------------------

local function step(what)
    if UI.builds <= 1 then log.info("ui: build: %s", what) else log.debug("ui: build: %s", what) end
end

-- The strip at the sheet's top: the tabs, and at its right end the state in
-- one sentence with who is in the world (UI.status_model).
local function build_strip()
    local row = new("HorizontalBox")
    UI.tab_ui = {}
    for i, id in ipairs(TABS) do
        local col = new("VerticalBox")
        local t = ltext("tab_" .. id, 18, C.cap, { bold = true, justify = JUSTIFY_CENTER })
        game_font(t, 18)
        local sb = new("SizeBox")
        pcall(function() sb:SetMinDesiredHeight(49) end)
        local ss = sb:SetContent(t)
        pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
        pcall(function() ss:SetPadding(margin(6, 0, 6, 0)) end)
        local tb, trec = clickable(sb, COL.ghost, function() UI.pick_tab(id) end, "tab " .. id, false)
        -- the button's own side padding (12) is not the tab's
        pcall(function()
            local style = trec.w.WidgetStyle
            style.NormalPadding.Left, style.NormalPadding.Right = 4, 4
            style.PressedPadding.Left, style.PressedPadding.Right = 4, 4
        end)
        vadd(col, tb, 0, 0)
        -- the chosen tab's line
        local bar = box(nil, C.clear)
        vadd(col, sized(bar, nil, 3), 0, 0, 10, 10)
        hadd(row, col, false, i > 1 and 14 or nil, VALIGN_FILL)
        gate(trec, col)
        UI.tab_ui[id] = { text = t, bar = bar, col = col }
    end
    local st = new("HorizontalBox")
    local d, ds = dot(C.off, 10)
    UI.status_dot = d
    hadd(st, ds, false)
    UI.status_title = text("", 15, C.text)
    pcall(function() UI.status_title.Clipping = 1 end)
    pcall(function() UI.status_title.TextOverflowPolicy = 1 end)
    hadd(st, UI.status_title, false, 12)
    UI.status_players = text("", 15, C.cap)
    hadd(st, UI.status_players, false, 8)
    local s = hadd(row, st, true, 24)
    pcall(function() s:SetHorizontalAlignment(HALIGN_RIGHT) end)
    return box(row, C.strip, PAD - 10, 0, PAD, 0)
end

-- ---------------------------------------------------------------------------
-- Notices (sdc_notice keeps them; here they are drawn).
--   Over the game, top centre under the compass: an important notice is a
--   card with a coral dot for notice.CARD_S, then one compact line counts
--   the ones not yet acknowledged; a wait (a join request) is a line while
--   it lasts. Ordinary messages are the game's own notifications
--   (sdc_lobby); only where those are not there (main menu, panel open)
--   they are short lines here, the dot in the colour of their kind.
--   In the panel, under the tabs: the newest important notice in full with
--   "Got it" (and what can be done about it), until none is left.
-- ---------------------------------------------------------------------------

local NOTICE_W = 620
local NOTICE_Y = 92        -- under the compass (the game's notifications are on the right)
local CARDS, LIVES, TOASTS = 2, 2, 4

local function menu_key() return tostring(cfg.get("menu_key") or "F7") end

local function notice_line(size, wrap_at, bold, color)
    local t = text("", size, color or C.text, { bold = bold })
    pcall(function() t.WrapTextAt = wrap_at end)
    return t
end

local function build_notices()
    local vb = new("VerticalBox")
    local N = { cards = {}, lives = {}, toasts = {} }
    local function centre(slot) pcall(function() slot:SetHorizontalAlignment(HALIGN_CENTER) end) end
    -- an important notice: a card with a coral dot, its text, how to answer it
    for n = 1, CARDS do
        local col = new("VerticalBox")
        local t = notice_line(16, NOTICE_W - 84, true)
        vadd(col, t, 0, 6)
        local hint = notice_line(13, NOTICE_W - 84, false, C.cap)
        vadd(col, hint, 0, 0)
        local hb = new("HorizontalBox")
        local _, ds = dot(C.coral, 12)
        local s = hadd(hb, ds, false, nil, VALIGN_TOP)
        pcall(function() s:SetPadding(margin(0, 5, 0, 0)) end)
        hadd(hb, col, true, 16, VALIGN_TOP)
        local card = sized(box(hb, C.card, 22, 16, 22, 18, 12), NOTICE_W)
        vadd(vb, card, 0, 8)
        show(card, false)
        N.cards[n] = { box = card, text = t, hint = hint }
    end
    -- one line: a dot, what it says, what to press
    local function chip(color, wrap_at)
        local hb = new("HorizontalBox")
        local d, ds = dot(color, 10)
        hadd(hb, ds, false)
        local t = notice_line(15, wrap_at or (NOTICE_W - 60), true)
        hadd(hb, t, false, 12)
        local hint = text("", 14, C.cap)
        hadd(hb, hint, false, 14)
        local row = box(hb, C.card, 18, 9, 20, 10, 10)
        local s = vadd(vb, row, 0, 8)
        centre(s)
        show(row, false)
        return { box = row, text = t, hint = hint, edge = d }
    end
    N.chip = chip(C.coral)
    for n = 1, LIVES do N.lives[n] = chip(C.amber) end
    -- ordinary messages where the game's own notifications are not there
    for n = 1, TOASTS do N.toasts[n] = chip(C.cap, 700) end
    -- a mod error: where to report it
    N.err_hint = text("", 13, C.cap, { justify = JUSTIFY_CENTER })
    N.err_box = box(N.err_hint, C.card, 14, 6, 14, 7, 8)
    centre(vadd(vb, N.err_box, 0, 0))
    show(N.err_box, false)
    UI.nw = N
    UI.notice_sig = nil
    pcall(function() vb:SetVisibility(VIS_HIT_TEST_INVISIBLE) end)
    return vb
end

-- The same messages while the panel is open: lines inside it, right above
-- the footer (the page above them does not move when one comes or goes).
function UI.build_panel_notices()
    local vb = new("VerticalBox")
    local N = { lives = {}, toasts = {} }
    local function row(color)
        local hb = new("HorizontalBox")
        local d, ds = dot(color, 10)
        hadd(hb, ds, false)
        local t = text("", 15, C.text, { bold = true, wrap = true })
        hadd(hb, t, true, 12)
        local r = box(hb, C.well, PAD, 9, PAD, 10)
        vadd(vb, r, 0, 0)
        show(r, false)
        return { box = r, text = t, edge = d }
    end
    for n = 1, LIVES do N.lives[n] = row(C.amber) end
    for n = 1, TOASTS do N.toasts[n] = row(C.cap) end
    N.err_hint = text("", 13, C.cap, { wrap = true })
    N.err_box = box(N.err_hint, C.well, PAD, 0, PAD, 10)
    vadd(vb, N.err_box, 0, 0)
    show(N.err_box, false)
    UI.pn = N
    pcall(function() vb:SetVisibility(VIS_HIT_TEST_INVISIBLE) end)
    return vb
end
-- Called from anywhere (sdc_lobby's fallback, log.mod_sink); drawn on the UI
-- tick. `class` "mod": the mod's own message; nil: a gameplay message shown
-- here because the game's HUD is not there (main menu, panel open).
function UI.toast(msg, kind, seconds, class)
    UI.toasts[#UI.toasts + 1] = { text = msg, kind = kind or "info", class = class, at = os.clock(),
                                  expires = os.time() + (seconds or 6) }
    while #UI.toasts > TOASTS do table.remove(UI.toasts, 1) end
    UI.notice_sig = nil
end

-- sdc_log: "mod" notifications (the mod's own errors, sdc_i18n.classify)
-- come here instead of the game's notification widget. Without a usable
-- menu they go the game's way after all.
log.mod_sink = function(text, kind, seconds)
    if UI.disabled or UI.build_failures >= 3 then
        if log.toast_sink then log.toast_sink(text, kind, seconds) end
        return
    end
    if kind == "err" or kind == "warn" then seconds = math.max(seconds or 6, 8) end
    UI.toast(text, kind, seconds, "mod")
end

-- sdc_notice: major notices need this widget; ordinary toasts wait while the
-- join cover (or the version warning on it) hides the screen.
notice.usable = function() return not UI.disabled and UI.build_failures < 3 end
notice.cover_up = function() return UI.jc_up == true or UI.gate_up == true end
i18n.listeners.notices = notice.retranslate
-- A join request (the host) and the wait for the host's answer (a client
-- that closed the cover) stay on screen while they last.
notice.LIVE.access_ask = { id = "access_ask", check = function()
    local a = package.loaded["sdc_admin"]
    return type(a) == "table" and type(a.waiting) == "function" and #a.waiting() > 0
end }
notice.LIVE.access_ask_id = notice.LIVE.access_ask
notice.LIVE.access_wait_you = { check = function()
    local st = session.state or {}
    return st.role == "client" and type(st.client) == "table" and st.client.access == "wait"
end }

-- What is drawn over the game (no widgets; tests read it):
--   { cards = { { text, hint } }, chip = { text, hint } | nil,
--     lives = { { text, hint } }, toasts = { { text, kind } }, err_hint }
function UI.notice_model(now)
    now = now or os.clock()
    local m = { cards = {}, lives = {}, toasts = {} }
    local key = menu_key()
    -- `inside`: the open panel shows the messages itself (UI.build_panel_notices),
    -- the major ones in its attention block
    m.inside = UI.open == true
    if not UI.open then
        local pending = notice.pending()
        for _, it in ipairs(pending) do
            if #m.cards < CARDS and now - (it.clock or now) < notice.CARD_S then
                m.cards[#m.cards + 1] = { text = it.text, hint = T("nt_card_hint", key) }
            end
        end
        local rest = #pending - #m.cards
        if rest > 0 then m.chip = { text = T("nt_chip", rest), hint = T("nt_chip_hint", key) } end
    end
    for _, it in ipairs(notice.open("live")) do
        if #m.lives < LIVES then
            m.lives[#m.lives + 1] = { text = it.text, hint = "" }
        end
    end
    local t = os.time()
    for _, e in ipairs(UI.toasts) do
        if e.expires > t then
            m.toasts[#m.toasts + 1] = { text = e.text, kind = e.kind }
            if e.class == "mod" and e.kind == "err" then m.err_hint = T("nt_err_hint", key) end
        end
    end
    return m
end

local function render_notices()
    local t = os.time()
    for n = #UI.toasts, 1, -1 do
        if UI.toasts[n].expires <= t then
            table.remove(UI.toasts, n)
            UI.notice_sig = nil
        end
    end
    local N = UI.nw
    if not N or not ue.valid(UI.notice_box) then return end
    local m = UI.notice_model()
    local parts = { tostring(notice.rev), tostring(UI.open), tostring(#m.cards), tostring(m.chip and m.chip.text),
                    tostring(#m.lives), tostring(m.err_hint) }
    for _, e in ipairs(m.toasts) do parts[#parts + 1] = e.kind .. e.text end
    local sig = table.concat(parts, "\1")
    if sig == UI.notice_sig then return end
    UI.notice_sig = sig
    local function fill(w, e)
        show(w.box, e ~= nil, VIS_HIT_TEST_INVISIBLE)
        if not e then return end
        pcall(function() w.text:SetText(FText(e.text)) end)
        if w.hint then
            pcall(function() w.hint:SetText(FText(e.hint or "")) end)
            show(w.hint, (e.hint or "") ~= "", VIS_HIT_TEST_INVISIBLE)
        end
        if e.kind and w.edge then pcall(function() w.edge:SetBrushColor(KIND[e.kind] or C.cap) end) end
    end
    for n, w in ipairs(N.cards) do fill(w, m.cards[n]) end
    fill(N.chip, m.chip)
    -- lives, toasts and the hint: in the panel while it is open, else over the game
    for _, W in ipairs({ N, UI.pn }) do
        local here = (W == UI.pn) == m.inside
        for n, w in ipairs(W.lives) do fill(w, here and m.lives[n] or nil) end
        for n, w in ipairs(W.toasts) do fill(w, here and m.toasts[n] or nil) end
        if ue.valid(W.err_hint) then
            local hint = here and m.err_hint or nil
            if hint then pcall(function() W.err_hint:SetText(FText(hint)) end) end
            show(W.err_box, hint ~= nil, VIS_HIT_TEST_INVISIBLE)
        end
    end
end

-- The panel is closing: its messages were read there. One that has only just
-- come (the click that closed the panel) goes on as an ordinary notification.
function UI.hand_over_toasts()
    local list = UI.toasts
    UI.toasts = {}
    for _, e in ipairs(list) do
        if e.class == "mod" then
            UI.toasts[#UI.toasts + 1] = e
        elseif os.clock() - (e.at or 0) < 1.5 then
            pcall(log.deliver, e.text, e.kind, math.max(2, e.expires - os.time()), e.class)
        end
    end
end

-- The panel's attention block (no widgets; tests read it):
--   { visible, text, action ("update" | "world" | "bug" | nil), more }
function UI.attention_model()
    local pending = notice.pending()
    local it = pending[1]
    if not it then return { visible = false, more = 0 } end
    return { visible = true, text = it.text, action = it.action, more = #pending - 1, id = it.seq }
end

function UI.on_ack()
    local it = notice.pending()[1]
    if it then
        log.info("ui: notice acknowledged: %s", log.ascii(tostring(it.key or it.id)))
        notice.ack(it, "read")
    end
    UI.refresh_attention()
end

function UI.on_ack_all()
    log.info("ui: %d notices acknowledged at once", notice.ack_all("read"))
    UI.refresh_attention()
end

-- The button beside "Got it": what can be done about the notice.
function UI.on_notice_action()
    local a = UI.attention_model().action
    if a == "update" then
        UI.on_get_update()
    elseif a == "world" then
        UI.pick_tab("world")
    elseif a == "bug" then
        UI.open_bug()
    end
end

-- The attention band, under the tabs on every tab: the newest important
-- notice in full, "Got it", what can be done about it.
local function build_attention()
    local row = new("HorizontalBox")
    local outer = box(row, C.well, PAD, 12, PAD, 12)
    local _, ds = dot(C.coral, 12)
    hadd(row, ds, false)
    local col = new("VerticalBox")
    UI.attn_text = text("", 15, C.text, { bold = true, wrap = true })
    vadd(col, UI.attn_text, 0, 0)
    UI.attn_more = text("", 13, C.cap, { wrap = true })
    vadd(col, UI.attn_more, 3, 0)
    hadd(row, col, true, 16)
    local xb, xrec = small_button(function() return T("nt_act_" .. (UI.attn_action or "update")) end,
        function() UI.on_notice_action() end, 36)
    UI.attn_act, UI.attn_act_text = xb, xrec.text
    gate(xrec, outer, xb)
    hadd(row, xb, false, 16)
    local lb, lrec = small_button(function() return T("nt_ack_all", UI.attn_count or 0) end,
        function() UI.on_ack_all() end, 36)
    UI.attn_all, UI.attn_all_text = lb, lrec.text
    gate(lrec, outer, lb)
    hadd(row, lb, false, 8)
    local ab, arec = small_button("nt_ack", function() UI.on_ack() end, 36, "primary")
    gate(arec, outer)
    hadd(row, ab, false, 8)
    UI.attn = outer
    UI.attn_sig = nil
    show(outer, false)
    return outer
end
-- The attention block and the History tab's label from sdc_notice: only when
-- something changed.
function UI.refresh_attention()
    if not ue.valid(UI.attn) then return end
    local sig = tostring(notice.rev) .. i18n.language()
    if sig == UI.attn_sig then return end
    UI.attn_sig = sig
    local m = UI.attention_model()
    show(UI.attn, m.visible)
    if m.visible then
        UI.attn_action, UI.attn_count = m.action, m.more + 1
        pcall(function() UI.attn_text:SetText(FText(m.text)) end)
        pcall(function() UI.attn_more:SetText(FText(m.more > 0 and T("nt_more", m.more) or "")) end)
        show(UI.attn_more, m.more > 0, VIS_HIT_TEST_INVISIBLE)
        show(UI.attn_act, m.action ~= nil)
        if m.action then pcall(function() UI.attn_act_text:SetText(FText(T("nt_act_" .. m.action))) end) end
        show(UI.attn_all, m.more > 0)
        pcall(function() UI.attn_all_text:SetText(FText(T("nt_ack_all", m.more + 1))) end)
    end
    -- the History's name in the Settings tab counts the unread ones
    if ue.valid(UI.log_title) and UI.log_title_f then
        pcall(function() UI.log_title:SetText(FText(UI.log_title_f())) end)
    end
    UI.active_dirty = true
    pcall(UI.refresh_log)
end

-- The footer: what happened to the last change (there is no Save button:
-- changes are applied and saved as they are made), the mod with its version
-- and author and the link to its page, the bug report link, Close with the
-- panel's key.
local function build_footer()
    local row = new("HorizontalBox")
    UI.save_note = text(T("ft_hint"), 14, C.cap, { wrap = true })
    hadd(row, UI.save_note, true, nil, VALIGN_CENTER)
    hadd(row, ltext(function() return T("credit") .. ", " .. T("version", UI.VERSION) end, 13, C.cap), false, 24)
    hadd(row, (link("credit_link", function() UI.on_mod_page() end, "mod page", 13, C.cap)), false, 8)
    hadd(row, (link("bug_link", function() UI.open_bug() end, "bug link", 14)), false, 24)
    local cb, crec = small_button(function() return T("btn_close_key", menu_key()) end,
        function() UI.set_open(false) end, 38)
    crec.label = "btn_close"
    hadd(row, cb, false, 28)
    local st = UI.save_state
    UI.save_state = false
    set_save_state(st)
    return row
end

-- The sheet: an Overlay over the top SHEET_MAX of the screen with the panel
-- at its top, as tall as its content; taller than that room, the page
-- scrolls inside (the strip and the footer stay).
local function build_panel()
    local root = new("Overlay")
    local panel = box(nil, C.sheet)
    local os_ = root:AddChildToOverlay(panel)
    pcall(function() os_:SetVerticalAlignment(VALIGN_TOP) end)
    pcall(function() os_:SetHorizontalAlignment(HALIGN_FILL) end)
    -- the panel itself blocks clicks (no shots into the world through it)
    pcall(function() panel:SetVisibility(VIS_VISIBLE) end)
    local col = new("VerticalBox")
    panel:SetContent(col)

    step("strip")
    vadd(col, build_strip(), 0, 0)
    step("attention")
    vadd(col, build_attention(), 0, 0)

    step("scroll box")
    local scroll = new("ScrollBox")
    UI.scroll = scroll
    pcall(function() scroll:SetVisibility(VIS_VISIBLE) end)
    pcall(function() scroll:SetScrollbarThickness({ X = 10, Y = 10 }) end)
    pcall(function() scroll:SetAlwaysShowScrollbar(false) end)
    local ss = vadd(col, scroll, 0, 0)
    pcall(function() ss:SetSize({ Value = 1.0, SizeRule = SIZE_FILL }) end)
    local pages = new("VerticalBox")
    local ps = scroll:AddChild(pages)
    pcall(function() ps:SetPadding(margin(PAD, 26, PAD, 24)) end)
    for _, id in ipairs(TABS) do
        step("page " .. id)
        CTX.tab, CTX.sec = id, nil
        local ok, page = pcall(PAGES[id])
        CTX.tab, CTX.sec = nil, nil
        if not ok then error("page " .. id .. ": " .. tostring(page)) end
        UI.pages[id] = page
        vadd(pages, page, 0, 0)
    end

    step("messages")
    vadd(col, UI.build_panel_notices(), 0, 0)
    vadd(col, line(), 0, 0, PAD, PAD)
    step("footer")
    vadd(col, build_footer(), 10, 12, PAD, PAD)
    UI.select_tab(UI.pages[UI.tab or ""] and UI.tab or UI.default_tab())
    return root
end

-- ---------------------------------------------------------------------------
-- Player table, top right, in game: who is in this world, nick and ping (the
-- dot's colour: in game / loading / dead), the host first. A row's ping is
-- the delay between this machine and that player: the host sees every
-- client's ping, a client sees its own ping to the host on the host's row
-- (clients are not connected to each other). Host: its own list; client:
-- the host's ROSTER. Shown while
-- someone besides this player is there and the panel is closed; config
-- players_hud, the players_hud_key key (F8) shows / hides it (main.lua sets
-- KEYS.players, the frame loop calls UI.on_players_key).
-- ---------------------------------------------------------------------------

local HUD_ROWS = 12
local HUD_COLS = { "name", "ping" }
-- Slate units; "112 мс" fits in 62
local HUD_W = { name = 176, ping = 62 }

local function hud_key()
    local k = tostring(cfg.get("players_hud_key") or ""):upper()
    return k ~= "" and k or "F8"
end

-- One cell: a clipped text in a fixed-width box (the columns line up).
local function hud_cell(width, size, color, bold, justify)
    local t = text("", size, color, { bold = bold, justify = justify })
    pcall(function() t.Clipping = 1 end)    -- EWidgetClipping::ClipToBounds
    pcall(function() t.TextOverflowPolicy = 1 end)
    return t, sized(t, width, nil)
end

local function build_players_hud()
    local vb = new("VerticalBox")
    -- title + key hint
    local top = new("HorizontalBox")
    UI.hud_title = text("", 15, C.text, { bold = true })
    hadd(top, UI.hud_title, true)
    UI.hud_hint = text("", 13, C.cap)
    hadd(top, UI.hud_hint, false, 16)
    vadd(vb, top, 0, 8)
    -- rows: the dot (its colour: the state), the name, the ping ("host" on the host's row)
    UI.hud_rows = {}
    for i = 1, HUD_ROWS do
        local row = new("HorizontalBox")
        local d, ds = dot(C.off, 9)
        hadd(row, ds, false)
        local r = { row = row, dot = d }
        for _, col in ipairs(HUD_COLS) do
            local t, s = hud_cell(HUD_W[col], 14, col == "name" and C.text or C.cap, col == "name",
                col == "ping" and 2 or nil)
            hadd(row, s, false, 10)
            r[col] = t
        end
        vadd(vb, row, 2, 2)
        show(row, false)
        UI.hud_rows[i] = r
    end
    UI.hud_more = text("", 13, C.cap)
    vadd(vb, UI.hud_more, 4, 0)
    show(UI.hud_more, false)
    UI.hud_sig = nil
    return box(vb, C.hud, 18, 12, 18, 14, 12)
end

-- What the table shows (no widgets; tests read it):
--   { visible, why, title, hint,
--     rows = { { name, ping, color } }, more }
-- why: the reason it is hidden ("off" | "menu" | "panel" | "alone").
function UI.players_hud_model()
    local st = session.state or {}
    local role = UI.test_role or st.role
    local out = { visible = false, rows = {} }
    if cfg.get("players_hud") == false then out.why = "off" return out end
    if UI.open then out.why = "panel" return out end   -- the panel lists the players itself
    -- not over the join cover or the version warning (both take the whole screen)
    if notice.cover_up() then out.why = "cover" return out end
    if role ~= "host" and role ~= "client" then out.why = "alone" return out end
    if role == "host" and not UI.test_roster and #(st.remote_pcs or {}) == 0 then out.why = "alone" return out end
    -- the real main menu (sdc_lobby.live_main_menu): not while dead in a world
    if not UI.test_role and UI.real_menu() then out.why = "menu" return out end
    local ok, list = pcall(function()
        if UI.test_roster then return UI.test_roster end
        return type(session.roster) == "function" and session.roster() or {}
    end)
    if not ok or type(list) ~= "table" or #list == 0 then out.why = "alone" return out end
    out.visible = true
    out.title = T("hud_title", #list)
    out.hint = T("hud_hint", hud_key())
    -- a client: its own ping to the host (its own measure, else the host's)
    local my_ping = role == "client" and st.client and st.client.ping or nil
    for i, e in ipairs(list) do
        if i > HUD_ROWS then
            out.more = T("hud_more", #list - HUD_ROWS)
            break
        end
        local state = e.state or "game"
        -- the ping column: every player's delay to the host; the host's row
        -- says "host" there (it has none)
        local ping = e.ping
        if e.me and my_ping then ping = my_ping end
        out.rows[#out.rows + 1] = {
            name = e.me and T("pl_you", cut(e.name, 14)) or cut(e.name, 19),
            ping = e.host and T("pl_state_host") or (ping and T("pl_ping", math.floor(ping)) or ""),
            color = STATE_COLOR[state] or C.off,
        }
    end
    return out
end

-- 1 s (and right after the key): the table follows the session.
function UI.update_players_hud()
    if not ue.valid(UI.players_hud) or not UI.hud_rows then return end
    local m = UI.players_hud_model()
    local sig = { tostring(m.visible) }
    if m.visible then
        sig[#sig + 1] = m.title .. "|" .. m.hint .. "|" .. (m.more or "")
        for _, r in ipairs(m.rows) do
            sig[#sig + 1] = r.name .. "|" .. r.ping .. "|"
                .. string.format("%.3f", r.color.R + r.color.G * 2)
        end
    end
    sig = table.concat(sig, "\1")
    if sig == UI.hud_sig then return end
    UI.hud_sig = sig
    if m.visible then
        pcall(function() UI.hud_title:SetText(FText(m.title)) end)
        pcall(function() UI.hud_hint:SetText(FText(m.hint)) end)
        for i, row in ipairs(UI.hud_rows) do
            local r = m.rows[i]
            if r then
                for _, col in ipairs(HUD_COLS) do
                    local t = row[col]
                    pcall(function() t:SetText(FText(r[col])) end)
                end
                pcall(function() row.dot:SetBrushColor(r.color) end)
            end
            show(row.row, r ~= nil)
        end
        if m.more then pcall(function() UI.hud_more:SetText(FText(m.more)) end) end
        show(UI.hud_more, m.more ~= nil)
    end
    pcall(function() UI.players_hud:SetVisibility(m.visible and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED) end)
end
-- The players table key: show / hide it and keep that in config.ini.
function UI.on_players_key()
    local on = cfg.get("players_hud") == false
    cfg.set("players_hud", on)
    if UI.fields.players_hud then field_show(UI.fields.players_hud, on) end
    local saved = cfg.save()
    UI.hud_sig = nil
    pcall(UI.update_players_hud)
    local m = UI.players_hud_model()
    local key = on and ((m.visible or m.why == "panel") and "hud_shown" or "hud_shown_later") or "hud_hidden"
    log.toast(function() return T(key, hud_key()) end, "info", 5,
        string.format("ui: players table %s by key %s (saved: %s)", on and "shown" or "hidden", hud_key(), tostring(saved)),
        "players_hud")
end

-- ---------------------------------------------------------------------------
-- Join cover (client; config join_cover). From the moment this game starts
-- joining a friend (sdc_session.join / join_tunnel stamp join.started_at,
-- or the role turns "client") until its own character stands where the host
-- put it, a dark full-screen cover with one status line and four steps
-- hides the screen. What it hides (client logs): ~20 s in the host's world
-- with no character of its own (the camera stays at the bare controller,
-- under the landscape) while the host's sdc_persist waits for this player's
-- id; then, for a returning player, the character first stands next to the
-- host and is moved to its saved spot ~8 s later (UNSTUCKTO "saved", right
-- before PSDONE).
-- Stages: arming (a join was asked; nothing running yet: not shown) ->
-- connect (PendingNetGame / the Steam tunnel) -> load (role "client", the
-- controller is still the menu world's) -> pawn (the host's world, no own
-- character; "wait" while the host has to let this player in: ACCESS|wait,
-- sdc_admin) -> verdict / restore / fresh (own character;
-- sdc_persist.client_join_state) -> "Ready", then a fade. Never traps the
-- player: 60 s in the host's world (then a dim note over the game; the wait
-- for the host's answer does not count, up to WAIT_MAX_S), the menu
-- key or Esc. A host or single player never arms it (no join, never
-- "client"); a respawn later in the same connection does not either.
-- A failed join, or a connection that ended against the player's will (a
-- kick, the host gone), shows on the same cover: what went wrong, what to
-- do, "Try again" / "Close" (JC.FAIL; the session's message comes here
-- through sdc_log.join_sink instead of a toast), until Esc, the menu key,
-- a button or the next attempt. The join's own progress messages are not
-- toasted while the cover shows that progress (JC.QUIET).
-- UI.join_cover_tick (4 Hz) runs the logic, UI.join_cover_model builds what
-- is shown (no widgets: tests read it), JC.render only shows the model. The
-- cover is the canvas's first child: the toast, the panel and the players
-- table draw above it. It takes clicks while up (the game's hidden menu
-- buttons under it get none), not while it fades; collapsed when off.
-- ---------------------------------------------------------------------------

local JC = {
    TIMEOUT_S = 60,       -- in the host's world: the game is shown after this long anyway
    STEAM_TIMEOUT_S = 90, -- a Steam join waits for the tunnel itself (OPEN_TIMEOUT_S) longer
    LOAD_MAX_S = 120,     -- from the join's start to the host's world
    GRACE_S = 3,          -- a join just asked: its connection attempt shows up within this
    FRESH_MAX_S = 10,     -- a new character: set up here (sdc_progress, 6 s after it came) or this long
    RESTORE_MAX_S = 30,   -- a saved character: the host's PSDONE or this long after it came
    VERDICT_MAX_S = 15,   -- no answer from the host's sdc_persist (an older mod): this long after it came
    SETTLE_S = 1.0,       -- done: "Ready" this long (a move to the saved spot settles) ...
    FADE_S = 0.6,         -- ... then a fade
    FAIL_GRACE_S = 3,     -- a failure said this soon after the cover went ("left" / "cancel") still shows on it
    WAIT_HINT_S = 5,      -- connect: no answer from the host this long -> the hint says so
    WAIT_MAX_S = 150,     -- the host's yes awaited at most this long (it refuses after 120 s)
    STEP = { connect = 1, load = 2, pawn = 3, wait = 3, verdict = 4, restore = 4, fresh = 4, done = 5 },
    STEPS = { "jc_step_connect", "jc_step_world", "jc_step_char", "jc_step_items" },
    TEXT = { connect = "pl_connecting", load = "jc_load", pawn = "jc_pawn", wait = "jc_access_wait",
             verdict = "jc_verdict", restore = "jc_restore", fresh = "jc_fresh", done = "jc_done" },
    HINT = { load = "jc_hint_load", pawn = "jc_hint_pawn", wait = "jc_hint_access_wait", verdict = "jc_hint_verdict",
             restore = "jc_hint_restore", fresh = "jc_hint_fresh" },
    s = nil,              -- the current join (nil: none yet)
    join_seen = nil,      -- session.state.join.started_at already acted on
    conn_seen = nil,      -- session.state.client already acted on
    esc_key = nil, esc_was = false, frame_build_at = 0,
}
UI._jc = JC   -- tests

-- Why a join failed: the message key -> the cover's texts (no text: the
-- message itself). A later message replaces the shown one only when its prio
-- is higher (a kick comes first, then its "connection lost"). `step`: the
-- step it failed at whatever the cover saw (no answer = the connection);
-- `left`: it ended a connection (the title says so).
JC.FAIL = {
    admin_banned_you     = { prio = 9, text = "jc_err_banned", hint = "jc_err_banned_hint", no_retry = true, nosteps = true },
    admin_kicked_you     = { prio = 8, text = "jc_err_kicked", hint = "jc_err_kicked_hint", nosteps = true },
    -- not let in (sdc_admin: KICK|2..5); door: no "disconnected" title
    -- unless a character had come
    access_list_you      = { prio = 9, text = "jc_err_list", hint = "jc_err_list_hint", no_retry = true, nosteps = true,
                             door = true },
    access_denied_you    = { prio = 8, text = "jc_err_denied", hint = "jc_err_denied_hint", nosteps = true, door = true },
    access_timeout_you   = { prio = 8, text = "jc_err_no_reply", hint = "jc_err_no_reply_hint", nosteps = true, door = true },
    access_full_you      = { prio = 8, text = "jc_err_full", hint = "jc_err_full_hint", nosteps = true, door = true },
    -- KICK|7: the host lets in no mod older than its own; both versions
    -- show, with the way to the download page
    access_old_you       = { prio = 9, text = "jc_err_old", hint = "jc_err_old_hint", no_retry = true, nosteps = true,
                             door = true, update = true },
    -- the join password (KICK|6): a field and Join in place of Try again
    -- (shown with join_cover off too: the password has to be typed somewhere)
    access_pw_need_you   = { prio = 8, text = "jc_err_pw_need", hint = "jc_err_pw_hint", nosteps = true, door = true,
                             password = true },
    access_pw_wrong_you  = { prio = 8, text = "jc_err_pw_wrong", hint = "jc_err_pw_hint", nosteps = true, door = true,
                             password = true },
    access_pw_locked_you = { prio = 9, hint = "jc_err_pw_locked_hint", no_retry = true, nosteps = true, door = true },
    -- KICK|6|3: «По паролю» but no password saved by the host: nothing to
    -- type (any password is refused the same way), no retry
    access_pw_unset_you  = { prio = 9, text = "jc_err_pw_unset", hint = "jc_err_pw_unset_hint", no_retry = true,
                             nosteps = true, door = true },
    sl_rejected          = { prio = 7, hint = "jc_err_rejected_hint", step = 1 },
    sl_join_failed       = { prio = 6, hint = "jc_err_steam_hint", step = 1 },
    sl_no_helper         = { prio = 6, no_retry = true, step = 1 },
    sl_st_off            = { prio = 6, no_retry = true, step = 1 },
    host_no_answer       = { prio = 5, text = "jc_err_no_answer", hint = "jc_err_no_answer_hint", step = 1 },
    host_no_answer_steam = { prio = 5, text = "jc_err_no_answer_steam", hint = "jc_err_no_answer_steam_hint", step = 1 },
    sl_tunnel_lost       = { prio = 4, text = "jc_err_lost", hint = "jc_err_lost_hint", left = true },
    connection_lost      = { prio = 4, text = "jc_err_lost", hint = "jc_err_lost_hint", left = true },
    -- the host went to its main menu (sdc_session HOSTMENU): above the
    -- "connection lost" / "tunnel lost" its leaving brings
    host_menu_you        = { prio = 6, text = "jc_err_host_menu", hint = "jc_err_host_menu_hint", left = true },
}
-- Its texts (here with the entry; sdc_i18n's own, if it ever has them, win).
for lang, t in pairs({
    ru = { jc_err_host_menu = "Хост вышел в главное меню",
           jc_err_host_menu_hint = "Мир хоста закрыт. Подключитесь снова, когда хост загрузит сохранение." },
    en = { jc_err_host_menu = "The host went to the main menu",
           jc_err_host_menu_hint = "The host's world is closed. Join again once the host has loaded a save." },
}) do
    local into = type(i18n.STR) == "table" and i18n.STR[lang] or nil
    if type(into) == "table" then
        for k, v in pairs(t) do if into[k] == nil then into[k] = v end end
    end
end
-- What the cover's own steps already say: not toasted while it is up.
JC.QUIET = { connecting = true, sl_joining = true, connected = true, connected_to = true, sl_wait_host = true,
             persist_fresh_client = true, persist_restored_client = true, access_ok_you = true,
             -- the cover's line says it (sdc_steamlink.status: sl_st_silent / sl_st_silent_left)
             sl_host_silent = true, sl_host_silent_left = true,
             sl_host_no_answer = true, sl_st_no_answer = true }
-- Said on the cover only while it shows (or is about to show) the wait for the
-- host's answer: before this player's character exists.
JC.BEFORE_CHAR = { connect = true, load = true, pawn = true, wait = true }

function JC.on() return cfg.get("join_cover") ~= false end

-- What the stages are made of (engine reads in one place).
function JC.inputs()
    local st = session.state or {}
    local i = { role = st.role, client = st.client, join = st.join or {}, ps = {} }
    -- the host's access answer for this connection (sdc_admin's ACCESS: "wait" | "ok")
    i.access = type(st.client) == "table" and st.client.access or nil
    local pc = ue.local_pc()
    if pc then
        i.pc_name = ue.name(pc)
        i.pc_role = ue.role and ue.try(ue.role, pc) or nil
        local pawn = ue.pawn_of(pc)
        if pawn and ue.class_name(pawn) == "BP_PlayerCharacter_C" then
            i.pawn = true
            i.dead = ue.prop(pawn, "PlayerDead?") == true
        end
    end
    local persist = package.loaded["sdc_persist"]
    if type(persist) == "table" and type(persist.client_join_state) == "function" then
        local ok, v = pcall(persist.client_join_state)
        if ok and type(v) == "table" then i.ps = v end
    end
    return i
end

-- Before the role is "client": is a connection attempt running? (the Steam
-- tunnel being built: its own status line becomes the hint)
function JC.connecting(s)
    local joining = false
    local sl = package.loaded["sdc_steamlink"]
    if type(sl) == "table" and type(sl.status) == "function" then
        local ok, v = pcall(sl.status)
        joining = ok and type(v) == "table" and v.state == "joining"
        s.detail = joining and type(v.detail) == "string" and v.detail ~= "" and v.detail or nil
    end
    return joining or ue.has_pending_connection()
end

function JC.start(now, why, i)
    -- first: the join as asked (a Steam code stays one after the tunnel is up)
    JC.s = { at = now, seen_at = now, why = why, pc0 = i.pc_name, target = i.join.target, via = i.join.via,
             first = i.join.code or i.join.target }
    JC.esc_was = false
    log.info("ui: join cover: armed (%s; target %s)", why, tostring(i.join.target))
end

-- how: done | timeout | key | cancel | left | dead | off
function JC.finish(now, how, why)
    local s = JC.s
    if not s or s.finished then return end
    s.finished, s.done_at = how, now
    local stage, took = tostring(s.stage or "-"), now - s.at
    if how == "done" then
        log.info("ui: join cover: done at stage %s after %.1f s (%s): Ready, fading out", stage, took, why)
    elseif how == "timeout" then
        log.warn("ui: join cover: timeout at stage %s (%s; %.0f s since the join started): the game is shown, with a notice",
            stage, why, took)
        -- what was not ready, as a notice that stays (sdc_notice: major)
        local key = (s.stage == "load" or s.stage == "connect") and "jc_timeout_load"
            or ((s.stage == "pawn" or s.stage == "wait") and "jc_timeout_pawn" or "jc_timeout_items")
        log.say(key, "warn", 12, tostring(cfg.get("menu_key") or "F7"))
    elseif how == "key" then
        log.info("ui: join cover: hidden by %s at stage %s after %.1f s", why, stage, took)
        -- hidden while the host's answer is awaited: a notice says it now
        -- (the cover is gone) and stays until the answer comes (notice.LIVE)
        if s.stage == "wait" then log.say("access_wait_you", "info", 12) end
    else
        log.info("ui: join cover: %s at stage %s after %.1f s (%s)", how, stage, took, why)
    end
end

-- A join failed (see JC.FAIL). With no cover up (a kick or the host gone
-- while playing) a new one comes up, showing only the error.
function JC.fail(now, key, text)
    local s = JC.s
    -- the host did answer (its world was loading): the connection broke, it
    -- is not "no answer"
    if s and s.answered and (key == "host_no_answer" or key == "host_no_answer_steam") then key = "connection_lost" end
    local e = JC.FAIL[key]
    if s and s.finished == "failed" and s.err then
        local cur = JC.FAIL[s.err.key]
        if cur and cur.prio >= e.prio then return end
    end
    local live = s and (not s.finished or s.finished == "failed"
        or ((s.finished == "left" or s.finished == "cancel") and now - (s.done_at or now) <= JC.FAIL_GRACE_S))
    if not live then
        local st = session.state or {}
        local j, old = st.join or {}, s
        -- first: the join as asked (a Steam code, not the tunnel's loopback address)
        s = { at = now, seen_at = now, late = true, target = j.target, via = j.via, first = j.code or j.target }
        if old and old.conn ~= nil and old.conn == st.client then
            -- this connection's cover, hidden by a key: what it knew
            s.conn, s.first, s.via, s.pawn_at = old.conn, old.first or s.first, old.via or s.via, old.pawn_at
        end
        if not s.pawn_at then
            local oki, i = pcall(JC.inputs)
            if oki and i.pawn then s.pawn_at = now end
        end
        JC.s = s
    end
    s.finished, s.done_at = "failed", now
    s.err = { key = key, text = text }
    -- what the message was made of (sdc_log.say keeps the last one's): the versions of a version refusal
    local said = log.said
    if type(said) == "table" and said.key == key then s.err.args = said.args end
    s.updated = nil
    -- the connection the version warning was about is over
    UI.gate_close("lost")
    -- the connection it failed on (nil: none yet): a later one takes it down (JC.update)
    s.err_conn = (session.state or {}).client
    JC.esc_was = true   -- an Esc already held does not close it at once
    log.info("ui: join cover: failed at stage %s after %.1f s (%s): shown with what to do", tostring(s.stage or "-"),
        now - s.at, key)
end

-- Error shown -> gone (Esc, the menu key, Close, Try again).
function JC.dismiss(why)
    local s = JC.s
    if not s or s.finished ~= "failed" then return end
    s.finished, s.closed_by = "closed", why
    log.info("ui: join cover: error closed (%s)", tostring(why))
end

-- "Try again": the same join as the failed one (a Steam code or ip:port).
function JC.retry()
    local s = JC.s
    if not s or s.finished ~= "failed" then return end
    local t = tostring(s.first or s.target or "")
    JC.dismiss("Try again")
    local sid = t:match("^steam:(%d+)$")
    local ip, port = t:match("^(.+):(%d+)$")
    if sid then
        session.join(sid, cfg.get("port"), false)
    elseif ip and s.via ~= "steam" then
        session.join(ip, tonumber(port), false)
    else
        session.join(cfg.get("host_ip"), cfg.get("port"), false)
    end
end

-- "Join" (a password refusal): the typed password is kept for the failed
-- join's target (sdc_admin.save_pw: an IP or a Steam friend), then the same
-- join again; its mod answers the host with it.
function JC.enter()
    local s = JC.s
    if not s or s.finished ~= "failed" then return end
    local target = tostring(s.first or s.target or "")
    if target == "" then
        -- no join recorded (a console "open"): never kept for a guessed
        -- host, nor joined (the IP tab's host may be another one; JC.error_model
        -- shows no Join then)
        log.info("ui: join cover: Join: the failed join recorded no target, the password is not kept, no join")
        return
    end
    local okt, typed = pcall(function() return ue.str(UI.jc_pw:GetText()) end)
    local a = package.loaded["sdc_admin"]
    if type(a) == "table" and type(a.save_pw) == "function" then
        local ok, err = pcall(a.save_pw, target, okt and typed or "")
        if not ok then log.err("ui: join cover: the password not kept: %s", tostring(err)) end
    end
    -- the IP tab's field shows what is kept now (a Join there does not undo it)
    pcall(fill_ip_pw)
    log.info("ui: join cover: Join with the typed password (%s)", target)
    JC.retry()
end

-- sdc_log.join_sink: true = shown on the cover (no toast).
function JC.on_say(key, text)
    if type(key) ~= "string" then return false end
    -- the host runs another version of the mod: the warning the player has
    -- to answer (UI.gate_*), with join_cover off too
    if UI.gate_keys[key] then return UI.gate_on_say(key, text) end
    -- the error on the cover says why: not "you left" as well
    if key == "disconnected" then return JC.s ~= nil and JC.s.finished == "failed" end
    local e = JC.FAIL[key]
    -- join_cover off: only a password refusal comes up (its field is the one
    -- place to type the password for a Steam join)
    if not JC.on() and not (e and e.password) then return false end
    if e then
        if (session.state or {}).role == "host" then return false end
        local now = os.clock()
        JC.fail(now, key, text)
        pcall(JC.render, now)
        return true
    end
    -- the host has to let this player in: the cover's wait stage says it
    if key == "access_wait_you" then
        local s = JC.s
        return s ~= nil and not s.finished and JC.BEFORE_CHAR[s.stage] == true
    end
    if JC.QUIET[key] then
        -- "connecting" comes right before the cover arms: it shows the address
        if key == "connecting" or key == "sl_joining" then return true end
        local s = JC.s
        return s ~= nil and not s.finished and s.stage ~= nil and s.stage ~= "arming"
    end
    return false
end
log.join_sink = function(key, text) return JC.on_say(key, text) end

-- sdc_session's world reset on LoadMap (UI.forget_world): a level load
-- while the connection attempt still runs is the host's world loading, so
-- the host answered (a failed attempt is cancelled before the menu loads).
function JC.on_load_map()
    local s = JC.s
    if s and not s.finished and not s.answered and ue.pending_connection_live() then
        s.answered = os.clock()
        log.info("ui: join cover: the host answered (its world is loading) %.1f s after the join started", s.answered - s.at)
    end
end

function JC.update(now)
    local i = JC.inputs()
    -- a join asked here (sdc_session.join; join_tunnel stamps it again when
    -- the Steam tunnel is up: the same join, its next step)
    local started = i.join.started_at or 0
    if JC.join_seen == nil then JC.join_seen = started end
    if started ~= JC.join_seen then
        JC.join_seen = started
        local s = JC.s
        if i.role ~= "client" and started ~= 0 then
            if s and not s.finished and not s.conn then
                s.seen_at, s.target, s.via = now, i.join.target, i.join.via
            else
                -- a new join (the IP / Steam tab, sdcoop_join, a Steam
                -- invite): an earlier join's error goes, with join_cover off
                -- too (its password prompt shows then as well)
                if s and s.finished == "failed" then JC.dismiss("a new join") end
                if JC.on() then JC.start(now, "join asked", i) end
            end
        end
    end
    -- a new connection (sdc_session.on_role_change makes a new client state)
    if i.role == "client" and i.client ~= nil and i.client ~= JC.conn_seen then
        JC.conn_seen = i.client
        local s = JC.s
        -- an error of an earlier connection or join still shown (a console
        -- "open" stamps no join): it goes, with join_cover off too
        if s and s.finished == "failed" and s.err_conn ~= i.client then
            JC.dismiss("a new connection")
            s = nil
        end
        -- (not when sdc_session's bind_join forgot the join's address at
        -- this connection's start: then it is not that join's)
        if s and not s.conn and s.finished ~= "cancel" and now - s.at < JC.LOAD_MAX_S
            and (i.join.code or i.join.target) ~= nil then
            s.conn = i.client   -- the join asked here became this connection
        else
            -- joined some other way (console "open"): a connection that just
            -- began and no character yet (not a mod reload in the middle of a game)
            local t0 = type(i.client) == "table" and tonumber(i.client.connected_at) or nil
            if t0 and os.time() - t0 <= 120 and not i.pawn and JC.on() then
                JC.start(now, "connected", i)
                JC.s.conn = i.client
            end
        end
    end
    local s = JC.s
    if not s then return end
    if s.finished then return end
    if not JC.on() then return JC.finish(now, "off", "join_cover turned off") end
    if type(i.client) == "table" and i.client.host_name then s.host = i.client.host_name end
    local stage
    if i.role ~= "client" then
        if s.conn then return JC.finish(now, "left", "no longer a client") end
        if JC.connecting(s) then
            s.seen_at, s.live = now, true
        elseif now - s.seen_at > JC.GRACE_S then
            return JC.finish(now, "cancel", "no connection attempt running")
        end
        stage = s.live and "connect" or "arming"
    else
        s.conn = s.conn or i.client
        -- the host's world: this game's controller came from the host (a
        -- client's own one), or at least is not the menu world's any more
        -- (not a new controller of the menu world: a failed connection loads
        -- the menu again, its controller is this game's own, Authority)
        local loaded = i.pc_name ~= nil and (i.pc_role == (ue.ROLE_AUTONOMOUS or 2)
            or (s.pc0 ~= nil and i.pc_name ~= s.pc0 and i.pc_role ~= (ue.ROLE_AUTHORITY or 3)))
        if not loaded then
            -- the role is "client" from the first packet sent: until the
            -- host answers (its world starts loading) this is still the connection
            if not s.answered and ue.has_pending_connection() then
                stage = "connect"
            else
                stage = "load"
                s.answered = s.answered or now
            end
            if now - s.at >= JC.LOAD_MAX_S then
                return JC.finish(now, "timeout", string.format("the host's world not loaded in %d s", JC.LOAD_MAX_S))
            end
        else
            s.loaded_at = s.loaded_at or now
            if i.pawn and i.dead then return JC.finish(now, "dead", "own character is dead") end
            if not i.pawn then
                stage = "pawn"
                -- the host has to let this player in (join_access approve):
                -- no timeout while it waits, the minute starts after it
                if i.access == "wait" then
                    s.wait_at = s.wait_at or now
                    if now - s.wait_at < JC.WAIT_MAX_S then
                        stage = "wait"
                        s.loaded_at = now
                    end
                end
            else
                s.pawn_at = s.pawn_at or now
                local ps, since = i.ps, now - s.pawn_at
                if ps.verdict == "restore" then
                    stage = "restore"
                    if ps.done then return JC.finish(now, "done", "the host restored the saved character") end
                    if since >= JC.RESTORE_MAX_S then
                        -- not "Ready" as after a restore that did end: the
                        -- cover says so and a notice stays
                        s.unsure = true
                        log.say("jc_restore_unsure", "warn", 12)
                        return JC.finish(now, "done", string.format("no PSDONE from the host in %d s", JC.RESTORE_MAX_S))
                    end
                elseif ps.verdict == "fresh" then
                    stage = "fresh"
                    if ps.applied then return JC.finish(now, "done", "a new character, set up here") end
                    if since >= JC.FRESH_MAX_S then
                        return JC.finish(now, "done", string.format("a new character, not set up here in %d s", JC.FRESH_MAX_S))
                    end
                else
                    stage = "verdict"
                    if since >= JC.VERDICT_MAX_S then
                        return JC.finish(now, "done", string.format("no answer from the host's save module in %d s",
                            JC.VERDICT_MAX_S))
                    end
                end
            end
            local limit = (s.via == "steam" and JC.STEAM_TIMEOUT_S) or JC.TIMEOUT_S
            if now - s.loaded_at >= limit then
                return JC.finish(now, "timeout", string.format("%d s in the host's world", limit))
            end
        end
    end
    if stage ~= s.stage then
        log.info("ui: join cover: stage %s -> %s (%.1f s since the join started)", tostring(s.stage or "-"), stage, now - s.at)
        s.stage = stage
    end
end

-- ---------------------------------------------------------------------------
-- The version warning. Another version of the mod on the other side is not
-- a toast: the join stops at a warning the player has to answer.
--   Whose mod is older, both numbers, what can go wrong, and the buttons:
--   "Update" (the download page; only when this player's mod is the older
--   one), "Continue", "Disconnect".
-- When it comes:
--   * a Steam friend's version is known before the join (the friends list):
--     asked first, nothing is joined until "Join anyway" (UI.gate_ask);
--   * otherwise with the host's first HELLO, a few seconds into the host's
--     world (sdc_session says ver_you_old_client / ver_host_old /
--     host_version; JC.on_say hands them here instead of a toast).
-- Where it shows: on the join cover (the cover keeps its dark background and
-- stays up, also past "Ready" or its timeout, until the answer); with
-- join_cover off, or before a join, the same block as a dialog over a shade.
-- Nothing of the join waits for the answer: the host's world goes on loading
-- under the cover, the host's handshake is done, the character may already
-- stand in the world - the warning says which. So the player is never held:
--   Esc / the menu key   the warning goes with the cover and becomes a major
--                        notice (stays on screen and in the panel until
--                        "Got it"), so it is not lost;
--   own character died   the same (the death screen has to be seen);
--   connection ended     the warning goes (the cover shows why), history only.
-- The mouse: the gate asks for the cursor while it is up (the host's world
-- takes it away when it loads); Enter = Continue works without it.
-- ---------------------------------------------------------------------------

local VG = {
    s = nil,            -- the open warning
    ok = nil,           -- { theirs, at }: "Join anyway" was said for this version (the HELLO does not ask again)
    OK_S = 300,
    W = 860,
}
UI._vg = VG
UI.gate_keys = { ver_you_old_client = "you", ver_host_old = "host", host_version = "diff" }

local function gate_log(s, how)
    log.info("ui: version warning %s (%s: mine %s, the host's %s%s)", how, s.side, tostring(session.VERSION),
        tostring(s.theirs), s.pre and "; before the join" or "")
end

-- o: { side ("you" | "host" | "diff"), theirs, host, text (the notice it
-- becomes when closed unanswered), key, pre, go (pre: the join itself) }
function UI.gate_open(o)
    local st = session.state or {}
    VG.s = { side = o.side, theirs = o.theirs, host = o.host, text = o.text, key = o.key, pre = o.pre == true,
             go = o.go, again = o.again, conn = not o.pre and st.client or nil, at = os.clock(),
             enter_was = true, esc_was = true }
    UI.gate_up = true
    UI.gate_sig = nil
    gate_log(VG.s, "shown")
    -- asked from the panel (the Steam tab): the panel draws above the
    -- warning, so it steps aside and comes back on "Don't join"
    if o.pre and UI.open then
        VG.s.reopen = true
        pcall(UI.set_open, false)
    end
    pcall(UI.gate_render)
    return true
end

-- How it ended: "continue" | "leave" | "dismiss" (unanswered: a major
-- notice) | "lost" (the connection is over).
function UI.gate_close(how)
    local s = VG.s
    if not s then return end
    VG.s, UI.gate_up = nil, false
    UI.gate_sig = nil
    gate_log(s, how)
    if s.text then
        if how == "dismiss" then
            local e = s.key and notice.MAJOR[s.key] or {}
            notice.post({ text = s.text, kind = "warn", level = "major", key = s.key, action = e.action, again = s.again })
        end   -- else: the history has it already (sdc_log.toast)
    end
    pcall(UI.gate_render)
    if s.reopen and how ~= "continue" and not UI.open then pcall(UI.set_open, true) end
end

-- The Steam tab's Join on a friend who hosts another version: asked before
-- the join. true = a warning is up (`go` joins when the player says so).
function UI.gate_ask(friend, go)
    local theirs = type(friend) == "table" and friend.version or nil
    if type(theirs) ~= "string" or theirs == "" or theirs == session.VERSION then return false end
    if UI.disabled or not ue.valid(UI.widget) then return false end
    local c = require("sdc_util").version_cmp(theirs, session.VERSION)
    return UI.gate_open({ side = c == 1 and "you" or (c == -1 and "host" or "diff"), theirs = theirs,
                          host = friend.name, pre = true, go = go })
end

-- sdc_log.join_sink: the session's version message. true = the warning
-- shows it (no toast).
function UI.gate_on_say(key, text)
    local st = session.state or {}
    if st.role ~= "client" or UI.disabled then return false end
    local cs = st.client or {}
    local theirs = tostring(cs.host_version or "?")
    -- answered a minute ago, before the join (the friends list knew it)
    if VG.ok and VG.ok.theirs == theirs and os.clock() - VG.ok.at <= VG.OK_S then
        VG.ok = nil   -- (the history has it: sdc_log.toast)
        log.info("ui: version warning not repeated: answered before the join (%s)", theirs)
        return true
    end
    return UI.gate_open({ side = UI.gate_keys[key], theirs = theirs, host = cs.host_name, text = text, key = key,
                          again = log.again })
end

function UI.gate_continue()
    local s = VG.s
    if not s then return end
    UI.gate_close("continue")
    if s.pre then
        VG.ok = { theirs = s.theirs, at = os.clock() }
        if s.go then
            local ok, err = pcall(s.go)
            if not ok then log.err("ui: version warning: join: %s", tostring(err)) end
        end
    end
end

function UI.gate_leave()
    local s = VG.s
    if not s then return end
    UI.gate_close("leave")
    if not s.pre then session.disconnect() end
end

-- The download page; the warning stays (the mod is updated with the game
-- closed: the player still chooses to go on or to leave).
function UI.gate_update()
    local s = VG.s
    if not s then return end
    s.updated = UI.open_update_page() and "ok" or "failed"
    UI.gate_sig = nil
end

-- Esc / the menu key: gone with the cover, kept as a major notice. Before a
-- join it is simply "don't join".
function UI.gate_dismiss(why)
    local s = VG.s
    if not s then return end
    if s.pre then return UI.gate_close("leave") end
    UI.gate_close("dismiss")
    local js = JC.s
    if js and not js.finished and js.stage and js.stage ~= "arming" then
        JC.finish(os.clock(), "key", tostring(why))
    end
end

-- The cover keeps up for the warning: this join's cover, not closed by the
-- player and not showing an error.
function UI.gate_on_cover(js)
    local s = VG.s
    if not s or s.pre or not js or not JC.on() then return false end
    if js.conn == nil or js.conn ~= s.conn then return false end
    return not js.finished or js.finished == "done" or js.finished == "timeout"
end

-- 4 Hz: the warning ends with its connection; the death screen is not hidden.
function VG.update()
    local s = VG.s
    if not s or s.pre then return end
    local st = session.state or {}
    if st.role ~= "client" or st.client ~= s.conn then return UI.gate_close("lost") end
    local js = JC.s
    if js and js.conn == s.conn and js.finished == "dead" then return UI.gate_dismiss("own character died") end
end

-- What the warning shows (no widgets; tests read it). nil: none.
--   { mode ("cover" | "dialog"), pre, side, title, who, world,
--     mine = { label, version, tag, old }, theirs = { ... }, body,
--     buttons = { { id ("update" | "continue" | "leave"), text, primary } },
--     note (after Update), under (what the join does meanwhile), keys,
--     steps (cover: the join's steps) }
function UI.version_gate_model(now)
    local s = VG.s
    if not s then return nil end
    local js = JC.s
    local m = { mode = UI.gate_on_cover(js) and "cover" or "dialog", pre = s.pre, side = s.side,
                title = T("vg_title"), who = T("vg_who_" .. s.side), buttons = {}, steps = {} }
    local host_label = s.host and s.host ~= "" and T("vg_host", s.host) or T("vg_host_noname")
    m.mine = { label = T("vg_you"), version = tostring(session.VERSION), old = s.side == "you",
               tag = T(s.side == "you" and "vg_tag_old_you" or (s.side == "host" and "vg_tag_new" or "vg_tag_diff")) }
    m.theirs = { label = host_label, version = tostring(s.theirs), old = s.side == "host",
                 tag = T(s.side == "host" and "vg_tag_old_host" or (s.side == "you" and "vg_tag_new" or "vg_tag_diff")) }
    m.body = T("vg_body_" .. s.side)
    -- "Update" only where this player can: the host's old mod is the host's to update
    if s.side ~= "host" then
        m.buttons[#m.buttons + 1] = { id = "update", text = T("vg_btn_update"), primary = s.side == "you" }
    end
    m.buttons[#m.buttons + 1] = { id = "continue", text = T(s.pre and "vg_btn_join_anyway" or "vg_btn_continue"),
                                  primary = s.side ~= "you" }
    m.buttons[#m.buttons + 1] = { id = "leave", text = T(s.pre and "vg_btn_no_join" or "vg_btn_leave") }
    if s.updated then m.note = T(s.updated == "ok" and "vg_update_opened" or "vg_update_failed") end
    if s.pre then
        m.keys = T("vg_keys_pre")
    else
        m.keys = T("vg_keys", menu_key())
        local i = JC.inputs()
        local ready = js ~= nil and js.finished == "done"
        m.under = T(ready and "vg_under_ready" or (i.pawn and "vg_under_pawn" or "vg_under_load"))
        m.pawn = i.pawn == true
    end
    if m.mode == "cover" then
        m.world = js.host and T("jc_title_host", js.host) or T("jc_title")
        m.steps = UI.join_cover_model(now).steps
    end
    return m
end

-- The band: one strip of the card colour across the middle of a full-screen
-- Border (`color`: the opaque cover, a shade over the game, or clear), its
-- content B.W wide and centred, and one dim line at the screen's bottom
-- edge. The join cover and the version warning are both drawn in it.
-- Returns the root, the content row (a HorizontalBox) and the bottom line.
local B = { W = 1320, LEFT = 430 }
function B.root(color)
    local root = box(nil, color)
    local ov = new("Overlay")
    root:SetContent(ov)
    local inner = new("HorizontalBox")
    local mid = sized(inner, B.W)
    local band = box(mid, C.card, 24, 62, 24, 62)
    pcall(function() band:SetHorizontalAlignment(HALIGN_CENTER) end)
    pcall(function() mid.Slot:SetHorizontalAlignment(HALIGN_CENTER) end)   -- not drawn yet: see UI.paint_switch
    local bs = ov:AddChildToOverlay(band)
    pcall(function() bs:SetHorizontalAlignment(HALIGN_FILL) end)
    pcall(function() bs:SetVerticalAlignment(VALIGN_CENTER) end)
    local foot = text("", 14, C.cap, { justify = JUSTIFY_CENTER })
    local fs = ov:AddChildToOverlay(foot)
    pcall(function() fs:SetHorizontalAlignment(HALIGN_CENTER) end)
    pcall(function() fs:SetVerticalAlignment(3) end)   -- VAlign_Bottom
    pcall(function() fs:SetPadding(margin(0, 0, 0, 54)) end)
    return root, inner, foot, band
end

-- A band's button: as wide as its label (one line), polled by its owner.
function B.button(key, kind, fn, label)
    local colors = kind == "primary" and COL.primary or COL.secondary
    local t = ltext(key, 15, colors.text, { bold = true, justify = JUSTIFY_CENTER })
    game_font(t, 15)
    local sb = new("SizeBox")
    pcall(function() sb:SetMinDesiredHeight(46) end)
    local ss = sb:SetContent(t)
    pcall(function() ss:SetVerticalAlignment(VALIGN_CENTER) end)
    pcall(function() ss:SetPadding(margin(24, 2, 24, 2)) end)
    local bg, rec = clickable(sb, colors, fn, label)
    rec.text, rec.pair = t, PAIR.button
    return bg, unpolled(rec), t
end

-- Both versions, one under the other: whose it is, the number, a word
-- beside it. The outdated one is coral.
function B.versions()
    local col = new("VerticalBox")
    local V = {}
    for n = 1, 2 do
        local label = text("", 15, C.cap)
        vadd(col, label, n > 1 and 20 or 0, 0)
        local row = new("HorizontalBox")
        local ver = text("", 40, C.text, { bold = true })
        game_font(ver, 40)
        hadd(row, ver, false, nil, 3)
        local tg = text("", 14, C.cap, { bold = true })
        local ts = hadd(row, tg, false, nil, 3)
        pcall(function() ts:SetPadding(margin(14, 0, 0, 9)) end)
        vadd(col, row, 0, 0)
        V[n] = { label = label, ver = ver, tag = tg }
    end
    return sized(col, B.LEFT), V
end

-- list: { { label, version, tag, old } x 2 }
function B.fill(V, list)
    for n, v in ipairs(list) do
        local w = V[n]
        pcall(function() w.label:SetText(FText(v.label or "")) end)
        pcall(function() w.ver:SetText(FText(v.version or "")) end)
        pcall(function() w.tag:SetText(FText(v.tag or "")) end)
        set_color(w.ver, v.old and C.coral or C.text)
        set_color(w.tag, v.old and C.coral or C.cap)
    end
end

-- The warning's widgets: the band with both versions on its left; on its
-- right what it means, the buttons, what happened to "Download".
function VG.build()
    local root, inner, foot = B.root(C.clear)
    local G = { root = root, btns = {}, foot = foot }
    local vers
    vers, G.vers = B.versions()
    hadd(inner, vers, false, nil, VALIGN_CENTER)
    local col = new("VerticalBox")
    G.world = text("", 14, C.cap, { bold = true })
    vadd(col, G.world, 0, 6)
    G.title = text("", 28, C.text, { bold = true })
    game_font(G.title, 28)
    pcall(function() G.title.WrapTextAt = B.W - B.LEFT end)
    vadd(col, G.title, 0, 10)
    G.body = text("", 16, C.text)
    pcall(function() G.body.WrapTextAt = B.W - B.LEFT - 40 end)
    vadd(col, G.body, 0, 22)
    -- polled by VG.frame (the panel's loop runs only while the panel is open)
    local row = new("HorizontalBox")
    for n, id in ipairs({ "update", "continue", "leave" }) do
        local fn = id == "update" and UI.gate_update or (id == "continue" and UI.gate_continue or UI.gate_leave)
        local bg, rec, t = B.button(function() return "" end, nil, function() fn() end, "gate " .. id)
        hadd(row, bg, false, n > 1 and 12 or nil, VALIGN_FILL)
        G.btns[id] = { box = bg, rec = rec, text = t }
    end
    local rs = vadd(col, row, 0, 0)
    pcall(function() rs:SetHorizontalAlignment(HALIGN_LEFT) end)
    G.note = text("", 14, C.amber)
    pcall(function() G.note.WrapTextAt = B.W - B.LEFT - 40 end)
    vadd(col, G.note, 14, 0)
    G.keys = text("", 13, C.cap)
    vadd(col, G.keys, 14, 0)
    hadd(inner, col, true, nil, VALIGN_CENTER)
    return root, G
end

function UI.gate_render(now)
    local G = UI.gw
    if not G or not ue.valid(G.root) then return end
    local m = UI.version_gate_model(now)
    local parts = { tostring(m ~= nil) }
    if m then
        parts = { m.mode, m.side, m.who, m.world or "", m.mine.version, m.theirs.version, m.theirs.label, m.body,
                  m.note or "", m.under or "", m.keys or "", i18n.language() }
        for _, b in ipairs(m.buttons) do parts[#parts + 1] = b.id .. b.text end
    end
    local sig = table.concat(parts, "\1")
    if sig == UI.gate_sig then return end
    UI.gate_sig = sig
    if not m then
        pcall(function() G.root:SetVisibility(VIS_COLLAPSED) end)
        UI.gate_input(false)
        return
    end
    local function set(w, s) pcall(function() w:SetText(FText(s or "")) end) end
    set(G.world, m.world)
    show(G.world, m.world ~= nil, VIS_HIT_TEST_INVISIBLE)
    set(G.title, m.who)
    B.fill(G.vers, { m.mine, m.theirs })
    set(G.body, m.body)
    local shown = {}
    for _, b in ipairs(m.buttons) do
        local w = G.btns[b.id]
        shown[b.id] = true
        set(w.text, b.text)
        set_chosen(w.rec, b.primary == true)
    end
    for id, w in pairs(G.btns) do
        show(w.box, shown[id] == true)
        w.rec.on = shown[id] == true
    end
    set(G.note, m.note)
    show(G.note, m.note ~= nil, VIS_HIT_TEST_INVISIBLE)
    set(G.keys, m.keys)
    -- at the screen's bottom edge: what goes on under this screen
    set(G.foot, m.under)
    set_color(G.foot, m.pawn and C.amber or C.cap)
    -- over the game it shades it and takes its clicks; on the cover the cover does
    pcall(function() G.root:SetBrushColor(m.mode == "dialog" and C.shade or C.clear) end)
    pcall(function() G.root:SetVisibility(VIS_VISIBLE) end)
    UI.gate_input(true)
end
-- What the cover shows (no widgets):
--   { visible, stage, title, text, hint, key, steps = { { text, state } },
--     alpha (the fade), gate (the version warning is up: the cover is only
--     its dark background, UI.version_gate_model has the rest) }
-- step state: "done" | "now" | "todo".
function UI.join_cover_model(now)
    now = now or os.clock()
    local s = JC.s
    local m = { visible = false, stage = s and (s.finished or s.stage) or "off", title = "", text = "", hint = "",
                key = "", steps = {}, alpha = 1 }
    if not s then return m end
    local key = tostring(cfg.get("menu_key") or "F7")
    -- the version warning stops the cover where it is: it stays up (also
    -- past "Ready" or a timeout) until the player has answered
    if UI.gate_on_cover(s) then
        m.visible, m.gate = true, true
        if s.finished then m.stage = s.finished == "done" and "done" or (s.stage or "load") end
        local cur = JC.STEP[m.stage] or 1
        for n, k in ipairs(JC.STEPS) do
            m.steps[n] = { text = T(k), state = n < cur and "done" or (n == cur and "now" or "todo") }
        end
        return m
    end
    if s.finished == "done" then
        local t = now - s.done_at
        if t >= JC.SETTLE_S + JC.FADE_S then return m end
        m.visible, m.stage = true, "done"
        m.alpha = t <= JC.SETTLE_S and 1 or math.max(0, 1 - (t - JC.SETTLE_S) / JC.FADE_S)
    elseif s.finished == "failed" then
        return JC.error_model(m, s, now, key)
    elseif s.finished then
        return m
    elseif not s.stage or s.stage == "arming" then
        return m
    else
        m.visible = true
    end
    local stage = m.stage
    m.title = s.host and T("jc_title_host", s.host) or T("jc_title")
    m.text = T((stage == "done" and s.unsure) and "jc_done_unsure" or JC.TEXT[stage] or "jc_load")
    if stage == "connect" then
        local steam = s.via == "steam" or tostring(s.target or ""):find("^steam") ~= nil
        m.hint = s.detail or (steam and T("jc_hint_steam") or T("jc_hint_ip", tostring(s.target or "?")))
        if not s.detail and not steam and now - s.at >= JC.WAIT_HINT_S then
            m.hint = T("jc_hint_wait", tostring(s.target or "?"))
        end
    elseif JC.HINT[stage] then
        m.hint = T(JC.HINT[stage])
    end
    if stage ~= "done" then m.key = T("jc_key", math.max(0, math.floor(now - s.at)), key) end
    local cur = JC.STEP[stage] or 1
    for n, k in ipairs(JC.STEPS) do
        m.steps[n] = { text = T(k), state = n < cur and "done" or (n == cur and "now" or "todo") }
    end
    return m
end

-- A failed join: what went wrong (title, the reason, what to do), the step
-- it stopped at, the automatic join's next try or how to close it.
function JC.error_model(m, s, now, key)
    local e = JC.FAIL[s.err.key] or {}
    m.visible, m.stage, m.error = true, "failed", true
    local left = s.pawn_at ~= nil or (not e.door and (s.late or e.left))
    m.title = T(left and "jc_err_title_left" or "jc_err_title")
    m.text = e.text and T(e.text) or tostring(s.err.text or "")
    m.hint = e.hint and T(e.hint, tostring(s.target or s.first or "?")) or ""
    if not s.late and not e.nosteps then
        local cur = e.step or JC.STEP[s.stage] or 1
        for n, k in ipairs(JC.STEPS) do
            m.steps[n] = { text = T(k), state = n < cur and "done" or (n == cur and "fail" or "todo") }
        end
    end
    local nxt = type(session.auto_join_next) == "function" and session.auto_join_next() or nil
    m.key = nxt and T("jc_err_retry_in", math.floor(nxt)) or T("jc_err_close", key)
    local target = s.first or s.target or cfg.get("host_ip")
    m.retry = not e.no_retry and type(target) == "string" and target ~= ""
    -- a password refusal of a connection no join here led to (a console
    -- "open"): a typed password could be kept for no address and no join
    -- reaches that host (the IP tab's may be another one): no field, no
    -- Join, the hint says where to join it from
    if e.password and tostring(s.first or s.target or "") == "" then
        m.hint, m.retry = T("jc_err_pw_hint_where"), false
    end
    -- a password refusal: the field and Join (the same join with it)
    m.password = e.password == true and m.retry
    m.close = true
    -- turned away for an older mod: both versions, "Download the update"
    if e.update then
        m.update = true
        local a = s.err.args
        if type(a) == "table" and a[1] and a[2] then
            m.versions = { { label = T("vg_you"), version = tostring(a[1]), tag = T("vg_tag_old_you"), old = true },
                           { label = T("vg_host_noname"), version = tostring(a[2]), tag = T("vg_tag_new") } }
        end
        if s.updated then m.hint = T(s.updated == "ok" and "vg_update_opened" or "vg_update_failed") end
    end
    return m
end

-- The cover's widgets: an opaque full-screen Border with the band: the
-- title, the four steps as bars, the line of what goes on now and a hint;
-- for a failed join the reason as the title, the password field, the
-- buttons; for a refusal over the mod's version both versions on the left.
-- The elapsed time and the keys are the line at the screen's bottom edge.
function JC.build()
    local root, inner, foot = B.root(C.cover)
    local vers
    vers, UI.jc_vers = B.versions()
    UI.jc_vers_box = vers
    hadd(inner, vers, false, nil, VALIGN_CENTER)
    show(vers, false)
    local col = new("VerticalBox")
    UI.jc_over = text("", 14, C.cap, { bold = true })
    vadd(col, UI.jc_over, 0, 6)
    UI.jc_title = text("", 32, C.text, { bold = true })
    game_font(UI.jc_title, 32)
    pcall(function() UI.jc_title.WrapTextAt = B.W - B.LEFT end)
    vadd(col, UI.jc_title, 0, 22)
    -- the steps: a bar and a word each (done: grey, going on: off-white,
    -- failed: coral, not reached: sunk)
    local steps = new("HorizontalBox")
    UI.jc_steps = {}
    for n = 1, #JC.STEPS do
        local cell = new("VerticalBox")
        local bar = box(nil, C.well, 0, 0, 0, 0, "pill")
        vadd(cell, sized(bar, nil, 6), 0, 8)
        local t = text("", 14, C.off, { bold = true })
        vadd(cell, t, 0, 0)
        hadd(steps, cell, 1, n > 1 and 14 or nil, VALIGN_TOP)
        UI.jc_steps[n] = { dot = bar, text = t, cell = cell }
    end
    UI.jc_steps_row = steps
    vadd(col, steps, 0, 26)
    UI.jc_text = text("", 17, C.text, { bold = true })
    pcall(function() UI.jc_text.WrapTextAt = B.W - B.LEFT end)   -- engine font: it has "…" and Cyrillic
    vadd(col, UI.jc_text, 0, 6)
    UI.jc_hint = text("", 15, C.cap)
    pcall(function() UI.jc_hint.WrapTextAt = B.W - B.LEFT end)
    vadd(col, UI.jc_hint, 0, 0)
    -- a failed join: the password field (a password refusal; masked) with
    -- Join, or Try again; Download for an outdated mod; Close. Polled by
    -- JC.frame (the panel's own button loop runs only while the panel is open).
    local btns = new("HorizontalBox")
    UI.jc_pw = input_box("", lfn("f_host_pw_hint"))
    pcall(function() UI.jc_pw:SetIsPassword(true) end)
    UI.jc_pw_row = sized(UI.jc_pw, 440, nil)
    local ps = hadd(btns, UI.jc_pw_row, false, nil, VALIGN_FILL)
    pcall(function() ps:SetPadding(margin(0, 0, 12, 0)) end)
    show(UI.jc_pw_row, false)
    local retry_rec, close_rec, enter_rec, update_rec
    UI.jc_enter, enter_rec = B.button("jc_btn_enter", "primary", function() JC.enter() end, "jc_btn_enter")
    UI.jc_update, update_rec = B.button("vg_btn_update", "primary", function() JC.get_update() end, "jc_btn_update")
    UI.jc_retry, retry_rec = B.button("jc_btn_retry", "primary", function() JC.retry() end, "jc_btn_retry")
    UI.jc_close, close_rec = B.button("jc_btn_close", nil, function() JC.dismiss("Close") end, "jc_btn_close")
    UI.jc_recs = { enter = enter_rec, retry = retry_rec, close = close_rec, update = update_rec }
    -- (the gap belongs to the button before Close: a hidden one takes it along,
    -- so a lone Close stands in line with the text above)
    for _, w in ipairs({ UI.jc_enter, UI.jc_update, UI.jc_retry }) do
        local s = hadd(btns, w, false, nil, VALIGN_FILL)
        pcall(function() s:SetPadding(margin(0, 0, 12, 0)) end)
    end
    show(UI.jc_enter, false)
    show(UI.jc_update, false)
    hadd(btns, UI.jc_close, false, nil, VALIGN_FILL)
    UI.jc_btns = btns
    local bs = vadd(col, btns, 24, 0)
    pcall(function() bs:SetHorizontalAlignment(HALIGN_LEFT) end)
    show(btns, false)
    hadd(inner, col, true, nil, VALIGN_CENTER)
    UI.jc_key = foot
    UI.jc_col = inner
    return root
end

-- The download page for an outdated mod (the host turned this player away).
function JC.get_update()
    local s = JC.s
    if not s or s.finished ~= "failed" then return end
    s.updated = UI.open_update_page() and "ok" or "failed"
    UI.jc_sig = nil
end

-- Shows the model: texts only when they change, the opacity on every call
-- while it fades.
function JC.render(now)
    if not ue.valid(UI.jc_root) then return end
    local m = UI.join_cover_model(now)
    -- a join asked from the panel: the panel draws above the cover and would
    -- hide its steps and the reason of a failure
    if m.visible and not JC.was_visible and UI.open then pcall(UI.set_open, false) end
    JC.was_visible = m.visible == true
    -- while up it takes the clicks (none reach the game's hidden menu
    -- buttons under it; the panel above it still gets them); not while it
    -- fades; collapsed when off
    local vis = not m.visible and VIS_COLLAPSED
        or ((m.stage == "done" and not m.gate) and VIS_HIT_TEST_INVISIBLE or VIS_VISIBLE)
    local parts = { tostring(vis), m.title, m.text, m.hint, m.key, tostring(m.gate), tostring(m.error),
                    tostring(m.retry), tostring(m.close), tostring(m.password), tostring(m.update),
                    tostring(m.versions ~= nil), i18n.language() }
    for _, st in ipairs(m.steps) do parts[#parts + 1] = st.text .. st.state end
    local sig = table.concat(parts, "\1")
    if sig ~= UI.jc_sig then
        UI.jc_sig = sig
        -- the version warning is up: only the dark background is the cover's
        show(UI.jc_col, not m.gate)
        if m.visible and not m.gate then
            -- a join going on: the world's name is the title, under the
            -- steps the line of what happens now. A failed one: the reason
            -- is the title, over it whether it was a join or a connection
            local big, over, now_line = m.title, "", m.text
            if m.error then big, over, now_line = m.text, m.title, "" end
            pcall(function() UI.jc_title:SetText(FText(big)) end)
            pcall(function() UI.jc_over:SetText(FText(over)) end)
            show(UI.jc_over, over ~= "", VIS_HIT_TEST_INVISIBLE)
            pcall(function() UI.jc_text:SetText(FText(now_line)) end)
            show(UI.jc_text, now_line ~= "", VIS_HIT_TEST_INVISIBLE)
            pcall(function() UI.jc_hint:SetText(FText(m.hint)) end)
            pcall(function() UI.jc_key:SetText(FText(m.key)) end)
            show(UI.jc_hint, m.hint ~= "", VIS_HIT_TEST_INVISIBLE)
            show(UI.jc_btns, m.close == true, VIS_SELF_HIT_TEST_INVISIBLE)
            -- a password refusal: the field and Join in place of Try again
            local pw = m.password == true
            show(UI.jc_pw_row, pw)
            show(UI.jc_enter, pw, VIS_VISIBLE)
            JC.enter_shown = pw
            show(UI.jc_retry, m.retry == true and not pw, VIS_VISIBLE)
            JC.retry_shown = m.retry == true and not pw
            show(UI.jc_update, m.update == true, VIS_VISIBLE)
            JC.update_shown = m.update == true
            show(UI.jc_close, m.close == true, VIS_VISIBLE)
            show(UI.jc_vers_box, m.versions ~= nil, VIS_HIT_TEST_INVISIBLE)
            if m.versions then B.fill(UI.jc_vers, m.versions) end
            show(UI.jc_steps_row, #m.steps > 0, VIS_HIT_TEST_INVISIBLE)
            for n, row in ipairs(UI.jc_steps or {}) do
                local st = m.steps[n]
                if st then
                    pcall(function() row.text:SetText(FText(st.text)) end)
                    set_color(row.text, st.state == "fail" and C.coral or (st.state == "todo" and C.off or C.text))
                    local c = st.state == "done" and C.sel or (st.state == "now" and C.mint
                        or (st.state == "fail" and C.coral or C.well))
                    pcall(function() row.dot:SetBrushColor(c) end)
                end
            end
        end
        pcall(function() UI.jc_root:SetVisibility(vis) end)
    end
    UI.jc_up = m.visible
    -- each new password refusal: an empty field (not the password just refused)
    local err = m.password and JC.s and JC.s.err or nil
    if err and err ~= UI.jc_pw_err then
        UI.jc_pw_err = err
        pcall(function() UI.jc_pw:SetText(FText("")) end)
    end
    local a = m.visible and m.alpha or 1
    if a ~= UI.jc_alpha then
        UI.jc_alpha = a
        pcall(function() UI.jc_root:SetRenderOpacity(a) end)
    end
end
-- 4 Hz (UI.slow_tick); tests pass `now` (os.clock seconds).
function UI.join_cover_tick(now)
    now = now or os.clock()
    JC.update(now)
    VG.update()
    JC.render(now)
    UI.gate_render(now)
end

-- Every frame while a cover is up: the fade, Esc, and a widget the level
-- change took is built again at once (the 4 Hz tick may come 250 ms after
-- the host's world is first drawn).
function JC.frame()
    local s = JC.s
    if not s then return end
    local now = os.clock()
    local failed = s.finished == "failed"
    if not s.finished or failed then
        if not failed and (not s.stage or s.stage == "arming") then return end
        if not ue.valid(UI.widget) and now - JC.frame_build_at >= 0.05 then
            JC.frame_build_at = now
            UI.ensure()
            JC.render(now)
        end
        -- Esc: read on the game thread (as the vehicles' Tab), no key bind
        local pc = ue.local_pc()
        if pc then
            JC.esc_key = JC.esc_key or { KeyName = FName("Escape") }
            local down = ue.try(function() return pc:IsInputKeyDown(JC.esc_key) end) == true
            if down and not JC.esc_was and not UI.gate_up then
                if failed then JC.dismiss("Esc") else JC.finish(now, "key", "Esc") end
                JC.render(now)
            end
            JC.esc_was = down
        end
        if failed and JC.s == s and s.finished == "failed" and JC.poll_buttons then
            JC.poll_buttons()
            if s.finished ~= "failed" then JC.render(os.clock()) end
        end
    elseif s.finished == "done" and now - s.done_at <= JC.SETTLE_S + JC.FADE_S + 0.25 then
        JC.render(now)
    end
end

local function drop_refs()
    UI.widget, UI.tree, UI.canvas, UI.panel = nil, nil, nil, nil
    UI.players_hud, UI.hud_title, UI.hud_hint, UI.hud_heads, UI.hud_rows, UI.hud_more, UI.hud_sig =
        nil, nil, nil, nil, nil, nil, nil
    UI.status_title, UI.status_body, UI.status_dot = nil, nil, nil
    UI.bug_section, UI.bug_path_box, UI.dot_color = nil, nil, nil
    -- the notices, the attention block, the History tab, the version warning (their state outlives them)
    UI.notice_box, UI.nw, UI.notice_sig, UI.gw, UI.gate_sig = nil, nil, nil, nil, nil
    UI.attn, UI.attn_text, UI.attn_more, UI.attn_act, UI.attn_act_text = nil, nil, nil, nil, nil
    UI.attn_all, UI.attn_all_text, UI.attn_sig, UI.log_rows, UI.log_empty, UI.log_sig = nil, nil, nil, nil, nil, nil
    UI.save_note, UI.update_btn, UI.update_btn_shown = nil, nil, nil
    UI.unstuck_row, UI.char_row, UI.looks_off, UI.rescue_title, UI.char_offline = nil, nil, nil, nil, nil
    UI.char_info, UI.looks_text, UI.char_sig = nil, nil, nil
    UI.players_title, UI.player_rows, UI.players_more, UI.players_empty, UI.players_sig = nil, nil, nil, nil, nil
    UI.extra_open = nil
    UI.steam_dot, UI.steam_status, UI.steam_status_row, UI.steam_note = nil, nil, nil, nil
    UI.steam_invite, UI.steam_friends_title, UI.friend_rows, UI.steam_more, UI.steam_none = nil, nil, nil, nil, nil
    UI.steam_sig, UI.steam_friends, UI.steam_ready, UI.steam_detail = nil, nil, nil, nil
    UI.disconnect_row, UI.disconnect_shown, UI.char_state = nil, nil, nil
    UI.disconnect_text, UI.disconnect_cap, UI.leave_at, UI.leave_shown = nil, nil, nil, nil
    UI.players_next, UI.players_next_from, UI.players_from, UI.pn = nil, nil, nil, nil
    UI.host_row, UI.host_shown, UI.players_box, UI.steam_to_ip, UI.steam_help = nil, nil, nil, nil, nil
    UI.host_caption_menu, UI.host_caption_world = nil, nil
    UI.world_guest, UI.world_host, UI.world_rows, UI.world_sig, UI.mode_buttons = nil, nil, nil, nil, nil
    UI.world_caption, UI.world_limit, UI.world_note, UI.world_wait_box, UI.world_recent_box = nil, nil, nil, nil, nil
    UI.world_unban_all, UI.world_unban_all_text, UI.world_save_row = nil, nil, nil
    -- the join cover's widgets (its state, JC.s, outlives them)
    UI.jc_root, UI.jc_title, UI.jc_text, UI.jc_steps, UI.jc_hint, UI.jc_key = nil, nil, nil, nil, nil, nil
    UI.jc_col, UI.jc_sig, UI.jc_alpha, UI.jc_up = nil, nil, nil, nil
    UI.jc_btns, UI.jc_retry, UI.jc_close, UI.jc_recs, UI.jc_update = nil, nil, nil, nil, nil
    UI.jc_over, UI.jc_vers, UI.jc_vers_box, UI.jc_steps_row = nil, nil, nil, nil
    UI.play_head, UI.play_friends, UI.play_join_head, UI.ip_box, UI.ip_host_box, UI.ip_section = nil, nil, nil, nil, nil, nil
    UI.steam_invite_rec, UI.status_players, UI.play_shown = nil, nil, nil
    UI.groups, UI.log_title, UI.log_title_f = nil, nil, nil
    UI.jc_pw, UI.jc_pw_row, UI.jc_enter, UI.jc_pw_err = nil, nil, nil, nil
    UI.ip_pw, UI.ip_pw_shown, UI.world_pw, UI.world_pw_box, UI.world_pw_state = nil, nil, nil, nil, nil
    UI.scroll, UI.tab_ui, UI.lang_buttons = nil, nil, nil
    UI.buttons, UI.active, UI.active_dirty = {}, {}, true
    UI.off = setmetatable({}, { __mode = "k" })
    UI.menu_at, UI.menu_v = nil, nil
    UI.inputs, UI.checks, UI.fields = {}, {}, {}
    UI.ltexts, UI.gtexts, UI.sections, UI.pages = {}, {}, {}, {}
    UI.setting_lists, UI.host_nums, UI.group_secs, UI.role_shown = {}, {}, {}, nil
    UI.gfont_done, UI.gfont_next, UI.gfont_tries = false, nil, 0
    UI.widget_live = false
    UI.status_shown = nil
end

function UI.build()
    local gi = ue.game_instance()
    if not gi then error("GameInstance not found") end
    drop_refs()
    UI.builds = UI.builds + 1
    CTX.tab, CTX.sec = nil, nil

    step("widget")
    local w = StaticConstructObject(umg_class("UserWidget"), gi)
    if not ue.valid(w) then error("cannot construct UMG.UserWidget") end
    local tree = StaticConstructObject(umg_class("WidgetTree"), w)
    if not ue.valid(tree) then error("cannot construct UMG.WidgetTree") end
    w.WidgetTree = tree
    UI.tree = tree
    local canvas = new("CanvasPanel")
    tree.RootWidget = canvas

    -- first: everything after it draws above it (toast, panel, players table)
    step("join cover")
    local okj, errj = pcall(function()
        local root = JC.build()
        local js = canvas:AddChildToCanvas(root)
        pcall(function()
            js:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 1.0 } })
            js:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        pcall(function() root:SetVisibility(VIS_COLLAPSED) end)
        UI.jc_root = root
    end)
    if not okj then
        UI.jc_root = nil
        log.err("ui: join cover not built: %s", tostring(errj))
    end

    -- the version warning: above the cover, under the notices and the panel
    step("version warning")
    local okg, errg = pcall(function()
        local root, G = VG.build()
        local gs = canvas:AddChildToCanvas(root)
        pcall(function()
            gs:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 1.0 } })
            gs:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        pcall(function() root:SetVisibility(VIS_COLLAPSED) end)
        UI.gw = G
    end)
    if not okg then
        UI.gw = nil
        log.err("ui: version warning not built: %s", tostring(errg))
    end

    step("notices")
    UI.notice_box = build_notices()
    local ts = canvas:AddChildToCanvas(UI.notice_box)
    pcall(function()
        ts:SetAnchors({ Minimum = { X = 0.5, Y = 0.0 }, Maximum = { X = 0.5, Y = 0.0 } })
        ts:SetAlignment({ X = 0.5, Y = 0.0 })
        ts:SetPosition({ X = 0, Y = NOTICE_Y })
        ts:SetAutoSize(true)
    end)

    UI.panel = build_panel()
    step("panel slot")
    local ps = canvas:AddChildToCanvas(UI.panel)
    -- the whole width, from the top edge down to SHEET_MAX of the screen
    -- height: the sheet (at the top of this room) can never be taller than
    -- that, at any resolution or DPI scale; the health bars and the hotbar
    -- stay in sight under it
    pcall(function() ps:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 1.0, Y = SHEET_MAX } }) end)
    pcall(function() ps:SetAlignment({ X = 0.0, Y = 0.0 }) end)
    pcall(function() ps:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 }) end)
    pcall(function() ps:SetAutoSize(false) end)

    pcall(function() canvas:SetVisibility(VIS_SELF_HIT_TEST_INVISIBLE) end)
    pcall(function() UI.panel:SetVisibility(VIS_COLLAPSED) end)

    step("players table")
    -- player table, top right (in game, while someone else is there)
    UI.players_hud = build_players_hud()
    local cs = canvas:AddChildToCanvas(UI.players_hud)
    pcall(function()
        cs:SetAnchors({ Minimum = { X = 1.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 0.0 } })
        cs:SetAlignment({ X = 1.0, Y = 0.0 })
        cs:SetPosition({ X = -20, Y = 16 })
        cs:SetAutoSize(true)
    end)
    pcall(function() UI.players_hud:SetVisibility(VIS_COLLAPSED) end)

    step("viewport")
    w:AddToViewport(900)
    UI.widget, UI.canvas = w, canvas
    UI.widget_live = true
    UI.built_epoch = UI.world_epoch
    UI.built_pc = ue.name(ue.local_pc())
    UI.shown = nil
    UI.notice_sig = nil
    UI.lang_built = i18n.language()
    log.info("ui: menu built (%d buttons, %d texts, language %s)", #UI.buttons, #UI.ltexts, UI.lang_built)
    -- a join in progress: the new widget shows the cover in its first frame
    local okr, errr = pcall(JC.render, os.clock())
    if not okr then log.err_throttled("ui-cover", "ui: join cover: %s", tostring(errr)) end
    pcall(UI.gate_render)
    pcall(UI.refresh_attention)
end

-- Level change (sdc_session.reset_world). The engine takes the widget off
-- screen with the old world, and the load's garbage collection frees the
-- whole tree, so every reference is dropped; UI.ensure builds a new one.
--   why == "loadmap": called before the old world is torn down, everything
--     is still alive, so the widget is taken off screen here (if the load
--     stopped early, an unreachable menu would stay on screen otherwise).
--   otherwise (a new controller seen by the 1 s tick): nothing is touched,
--     and a menu already rebuilt for the new controller is kept.
--   A new controller in the SAME world (no LoadMap since the widget was
--   built: a client getting its replicated controller after the travel)
--   leaves the old widget alive, so it is taken off screen too - otherwise
--   it stayed there orphaned, with its last toast frozen on screen.
UI.world_epoch, UI.built_epoch = 0, nil
function UI.forget_world(why, pc_key)
    if why ~= "loadmap" and UI.built_pc ~= nil and UI.built_pc == pc_key then return end
    local same_world = why ~= "loadmap" and UI.built_epoch == UI.world_epoch
    if (why == "loadmap" or same_world) and ue.valid(UI.widget) then
        pcall(function() UI.widget:RemoveFromParent() end)
    end
    if why == "loadmap" then
        UI.world_epoch = UI.world_epoch + 1
        pcall(JC.on_load_map)
    end
    drop_refs()
    UI.built_pc = nil
    UI.shown = nil
    UI.notice_sig = nil
    UI.last_map = nil
end
session.world_reset_hooks.ui = function(why, pc_key) UI.forget_world(why, pc_key) end

-- Crash guard: a marker file exists while the widget is being built (and
-- 6 s after, while Slate paints it). It holds the number of earlier starts
-- in a row that ended inside a build. The menu is kept off only when two
-- starts in a row did (as sdc_lobby): one crash - also during a rebuild
-- after a world load - only warns. A build that did not crash ends the
-- chain. Console commands work either way.
UI.marker_path = nil
UI.marker_hits = 0
UI.mod_dir = nil
UI.disabled = false

function UI.check_crash_marker(dir)
    UI.mod_dir = dir
    UI.marker_path = dir .. "/ui_build.marker"
    local f = io.open(UI.marker_path, "r")
    if not f then return end
    local line = f:read("*l")
    f:close()
    os.remove(UI.marker_path)
    local hits = (tonumber(line or "") or 0) + 1
    if hits >= 2 then
        UI.disabled = true
        UI.marker_hits = 0
        log.err("ui: %d starts in a row crashed while building the menu; menu disabled for this session. "
            .. "Console still works: sdcoop_help", hits)
        -- told on screen too (sdc_notice hands it to the game's own toast: no widget of ours)
        log.say("ui_disabled", "warn", 20)
    else
        UI.marker_hits = hits
        log.warn("ui: the previous start crashed while building the menu (%d/2); the menu stays on", hits)
    end
end

local function marker(on)
    if not UI.marker_path then return end
    if on then
        local f = io.open(UI.marker_path, "w")
        if f then f:write(tostring(UI.marker_hits), "\n"); f:close() end
    else
        UI.marker_hits = 0
        os.remove(UI.marker_path)
    end
end

-- Keeps the widget alive and on screen across level changes.
function UI.ensure()
    if UI.disabled or UI.build_failures >= 3 then return end
    if not ue.local_pc() then return end
    if ue.valid(UI.widget) then
        local ok, inv = pcall(function() return UI.widget:IsInViewport() end)
        if ok and inv then return end
        if pcall(function() UI.widget:AddToViewport(900) end) then
            UI.shown = nil
            UI.notice_sig = nil
            log.debug("ui: re-added to viewport")
            return
        end
    end
    marker(true)
    local ok, err = pcall(UI.build)
    if ok then
        -- Slate paints the new widget on the next frames; keep the marker a
        -- little longer so a paint-time crash is caught as well.
        ue.delay("ui-marker", 6000, function() marker(false) end)
    else
        marker(false)
    end
    if not ok then
        UI.build_failures = UI.build_failures + 1
        UI.widget = nil
        UI.widget_live = false
        log.err("ui: build failed (%d/3): %s", UI.build_failures, tostring(err))
        if UI.build_failures >= 3 then
            log.err("ui: menu disabled; use console commands sdcoop_join / sdcoop_host / sdcoop_status")
            log.say("ui_disabled", "warn", 20)
        end
    end
end

-- ---------------------------------------------------------------------------
-- Open / close
-- ---------------------------------------------------------------------------

local function set_game_input(menu_open)
    UI.input_wanted = menu_open
    if ue.in_main_menu() then return end
    -- the pause menu owns input (UI only, focus on it for its Esc handling)
    if UI.pause_menu_shown and UI.pause_menu_shown() then return end
    local pc, wbl = ue.local_pc(), ue.widget_lib()
    if not pc or not wbl then return end
    if menu_open then
        pcall(function() wbl:SetInputMode_GameAndUIEx(pc, nil, 0, false, false) end)
        pcall(function() pc.bShowMouseCursor = true end)
        UI.input_mode_changed = true
    elseif UI.input_mode_changed then
        -- a game window (inventory, trade, container) under the panel keeps its UI input
        local okw, open = pcall(function() return require("sdc_widgets").game_window_open() end)
        if okw and open then
            log.info("ui: menu closed over %s: its UI input stays (game controls not forced)", tostring(open))
        else
            pcall(function() wbl:SetInputMode_GameOnly(pc, false) end)
            pcall(function() pc.bShowMouseCursor = false end)
        end
        UI.input_mode_changed = false
    end
end

UI.set_game_input = set_game_input

function UI.apply_visibility()
    if not ue.valid(UI.panel) then return end
    if UI.shown == UI.open then return end
    UI.shown = UI.open
    -- the column itself is click-through; the panel inside blocks clicks
    pcall(function() UI.panel:SetVisibility(UI.open and VIS_SELF_HIT_TEST_INVISIBLE or VIS_COLLAPSED) end)
end

function UI.set_open(open)
    if open == UI.open then return end
    -- the chat's input line (sdc_chat) gives the keyboard to the panel at once
    if open then
        local chat = package.loaded["sdc_chat"]
        if type(chat) == "table" and type(chat.close) == "function" then pcall(chat.close, "panel") end
    end
    -- closing: what was ticked or typed within the last second is taken and
    -- saved first (the next open refills the fields from the config)
    if not open then pcall(commit_settings) end
    UI.open = open
    if not open then UI.hand_over_toasts() end
    log.info("ui: menu %s", open and "opened" or "closed")
    -- a player's «Ещё» strip does not outlive the panel
    if not open and UI.extra_open ~= nil then
        UI.extra_open, UI.players_sig = nil, nil
        pcall(refresh_players)
    end
    if open then
        pcall(i18n.detect)
        if ue.valid(UI.widget) and UI.lang_built ~= i18n.language() then UI.relabel() end
        fill_widgets()
        if UI.pages.play then
            local okt, tab = pcall(UI.default_tab)
            if okt and tab and tab ~= UI.tab then UI.select_tab(tab) end
            -- no usable Steam link: joining by IP is the way, so it is unfolded
            local oks, sm = pcall(UI.steam_model)
            if UI.ip_section and not (oks and type(sm) == "table" and sm.ready) then
                UI.toggle_section(UI.ip_section, true)
            end
        end
    end
    for _, b in ipairs(UI.buttons) do b.was = false end
    UI.apply_visibility()
    pcall(UI.update_players_hud)   -- the open panel lists the players: no table beside it
    set_game_input(open or UI.gate_up == true)
    UI.notice_sig = nil
    if open then
        UI.attn_sig = nil
        pcall(UI.refresh_attention)
        UI.refresh_status()
        pcall(UI.apply_game_font)
    end
end

function UI.toggle()
    UI.set_open(not UI.open)
end

-- Menu hotkey. Note: UE4SS treats every "UnrealWindow" as focused, so with
-- two copies of the game on one PC the key toggles the menu in both. That is
-- harmless (the menu only shows/hides); every action needs a mouse click
-- inside the specific window.
function UI.on_menu_key()
    -- the join cover goes first (never traps the player), then the panel as always
    local s = JC.s
    -- the version warning goes with the cover, to a notice that stays
    if UI.gate_up then UI.gate_dismiss(tostring(cfg.get("menu_key") or "F7")) end
    if s and not s.finished and s.stage and s.stage ~= "arming" then
        local now = os.clock()
        JC.finish(now, "key", tostring(cfg.get("menu_key") or "F7"))
        pcall(JC.render, now)
    elseif s and s.finished == "failed" then
        JC.dismiss(tostring(cfg.get("menu_key") or "F7"))
        pcall(JC.render, os.clock())
    end
    if UI.disabled or not ue.valid(UI.widget) then
        log.warn("ui: menu key pressed but the menu is not available (disabled=%s)", tostring(UI.disabled))
        return
    end
    UI.toggle()
end

-- ---------------------------------------------------------------------------
-- Status, polling
-- ---------------------------------------------------------------------------

-- { color, title, body } for the status line.
function UI.status_model()
    local st = session.state or {}
    local role = st.role
    local in_menu = ue.in_main_menu()
    local m = { color = C.off, title = "", body = "" }
    -- the first column's heading on «Играть вместе»
    m.head = T(role == "host" and "play_h_open" or (role == "client" and "play_h_client" or "play_h_host"))
    -- how many are in the world, at the strip's right end (the names: «Играть вместе», F8)
    if role == "host" or role == "client" then
        local okl, list = pcall(function()
            if UI.test_roster then return UI.test_roster end
            return type(session.roster) == "function" and session.roster() or {}
        end)
        if okl and type(list) == "table" and #list > 1 then
            m.players = T("st_players", #list)
        end
    end
    if role == "host" then
        m.color = C.green
        m.title = T("st_host", #(st.remote_pcs or {}))
        -- who is there: the «Игроки» section; here only what to do next
        if in_menu then
            m.body = T("st_host_menu_hint")
        elseif #(st.remote_pcs or {}) == 0 then
            m.body = T(UI.steam_ready and "st_host_wait_steam" or "st_host_wait")
        end
    elseif role == "client" then
        local cs = st.client or {}
        m.color = C.green
        m.title = cs.host_name and T("st_client", cs.host_name) or T("st_client_noname")
        local parts = {}
        if cs.ping then parts[#parts + 1] = T("st_ping", math.floor(cs.ping)) end
        if cs.host_version and cs.host_version ~= session.VERSION then
            m.color = C.warn
            parts[#parts + 1] = T("st_version", tostring(cs.host_version), tostring(session.VERSION))
            local c = require("sdc_util").version_cmp(cs.host_version, session.VERSION)
            if c == 1 then parts[#parts + 1] = T("st_version_you") elseif c == -1 then parts[#parts + 1] = T("st_version_host") end
        end
        m.body = table.concat(parts, " ")
    elseif ue.has_pending_connection() then
        m.color = C.warn
        m.pending = true
        m.title = T("st_connecting", tostring((st.join and st.join.target) or cfg.get("host_ip")))
    elseif role == "standalone" then
        if in_menu then
            if cfg.get("auto_join") == true then
                m.color = C.warn
                m.title = T("st_autojoin", tostring(cfg.get("host_ip")), tonumber(cfg.get("port")) or 7777,
                    (st.join and st.join.attempts) or 0)
            elseif cfg.get("listen_on_load") == true and not st.listen_warned then
                m.color = C.warn
                m.title = T("st_opening")
                m.body = T("st_opening_hint")
            else
                m.title = T("st_closed")
                m.body = T("st_closed_hint")
            end
        else
            m.title = T("st_single")
            m.body = T("st_single_hint")
        end
    else
        m.title = T("st_loading")
    end
    return m
end

-- Rows that depend on the session: players, Steam, disconnect, appearance,
-- rescue.
local function refresh_rows(m)
    local st = session.state or {}
    local role = st.role
    -- the real main menu, not "no own character" (dead in a world: opening
    -- the menu as a server there would drop the unsaved world)
    local in_menu = UI.real_menu()
    local okr, errr = pcall(UI.apply_role)
    if not okr then log.err_throttled("ui-role", "ui: role: %s", tostring(errr)) end
    local okp, errp = pcall(refresh_players, m)
    if not okp then log.err_throttled("ui-players", "ui: players: %s", tostring(errp)) end
    local oks, errs = pcall(refresh_steam)
    if not oks then log.err_throttled("ui-steam", "ui: steam: %s", tostring(errs)) end
    -- «Играть вместе» by what this player is doing: in a friend's world no
    -- friends list and no joining by IP; hosting: how a friend joins by IP
    -- in place of joining by IP
    local play = tostring(role)
    if play ~= UI.play_shown then
        UI.play_shown = play
        show(UI.play_friends, role ~= "client")
        show(UI.play_join_head, role ~= "host", VIS_HIT_TEST_INVISIBLE)
        show(UI.ip_box, role ~= "client" and role ~= "host")
        show(UI.ip_host_box, role == "host")
    end
    local disc = role == "client" or m.pending == true
    if disc ~= UI.disconnect_shown then
        UI.disconnect_shown = disc
        show(UI.disconnect_row, disc)
    end
    show(UI.disconnect_cap, role == "client", VIS_HIT_TEST_INVISIBLE)
    UI.paint_disconnect()
    -- in the menu (it reopens as a server) or in a single-player world (saved
    -- and loaded again open, sdc_session.open_world_now)
    local reopening = type(session.reopen_state) == "function" and session.reopen_state() ~= nil
    local can_host = role == "standalone" and not m.pending and m.color ~= C.warn and not reopening
        and (in_menu or ue.local_pawn() ~= nil)
    local host_key = can_host and (in_menu and "menu" or "world") or "none"
    if host_key ~= UI.host_shown then
        UI.host_shown = host_key
        show(UI.host_row, can_host)
        show(UI.host_caption_menu, host_key == "menu")
        show(UI.host_caption_world, host_key == "world")
    end
    local looks = in_menu and role ~= "client"
    local pawn = role == "client" and ue.local_pawn() or nil
    local unstuck = pawn ~= nil and ue.prop(pawn, "PlayerDead?") ~= true
    local key = tostring(looks) .. tostring(unstuck)
    if key ~= UI.char_state then
        UI.char_state = key
        show(UI.char_row, looks)
        show(UI.looks_off, not looks)
        show(UI.unstuck_row, unstuck)
        show(UI.rescue_title, unstuck)
        show(UI.char_offline, not unstuck)
    end
    UI.refresh_char()
end

function UI.refresh_status()
    if not ue.valid(UI.status_title) then return end
    local old = UI.mod_outdated()
    if old ~= UI.update_btn_shown and ue.valid(UI.update_btn) then
        UI.update_btn_shown = old
        show(UI.update_btn, old)
    end
    local m = UI.status_model()
    local okr, err = pcall(refresh_rows, m)
    if not okr then log.err_throttled("ui-rows", "ui: rows: %s", tostring(err)) end
    local sig = m.title .. "\1" .. m.body .. "\1" .. (m.players or "") .. "\1" .. (m.head or "")
    if sig ~= UI.status_shown then
        UI.status_shown = sig
        pcall(function() UI.status_title:SetText(FText(m.title)) end)
        pcall(function() UI.status_body:SetText(FText(m.body)) end)
        show(UI.status_body, m.body ~= "", VIS_HIT_TEST_INVISIBLE)
        if ue.valid(UI.status_players) then
            pcall(function() UI.status_players:SetText(FText(m.players or "")) end)
            show(UI.status_players, (m.players or "") ~= "", VIS_HIT_TEST_INVISIBLE)
        end
        if ue.valid(UI.play_head) then pcall(function() UI.play_head:SetText(FText(m.head or "")) end) end
    end
    if m.color ~= UI.dot_color then
        UI.dot_color = m.color
        if ue.valid(UI.status_dot) then pcall(function() UI.status_dot:SetBrushColor(m.color) end) end
    end
end

-- ---------------------------------------------------------------------------
-- Test mode (config ui_open_at_menu): the panel opens by itself in the main
-- menu, and Mods/SDCoop/ui_test.txt (key=value lines, re-read when changed)
-- drives it for screenshots: tab=play|char|world|settings (steam, ip, log: the parts
-- that were tabs before), group=<settings group>|log|bug, lang=auto|ru|en,
-- expand=<section>[,<section>...] / collapse=... (help, bug, groups,
-- group <id>: screen, connect, together, map, zombies, saves, quests, keys,
-- debug), scroll=start|end|<px>, open=1|0, gate=you|host|diff|off (the
-- version warning; say=ver_peer_old,warn etc. for the notices),
-- steammock=<steamlink state>|none, roster=host|client|off, hud=key (the
-- players table key), anykey=1 (past PRESS ANY KEY: MainMenu_C.Event_KeyDown),
-- continue=1 (the menu's Continue), host=1 (the panel's Open my world),
-- bug=open|form|logs[-dry], say=<catalog key>,<kind>, toast=<text>,
-- kick / ban / more / pull=<players row> (more: its «Ещё» strip).
-- ---------------------------------------------------------------------------

local function apply_test(k, v)
    local function sections_named(name)
        local out = {}
        for _, sec in ipairs(UI.sections) do
            if sec.name == name or (name == "groups" and sec.name:find("^group ")) or name == "*" then
                out[#out + 1] = sec
            end
        end
        return out
    end
    log.info("ui: test: %s=%s", k, log.ascii(v))
    if k == "open" then
        UI.set_open(v == "1")
    elseif k == "tab" then
        UI.select_tab(v)
    elseif k == "group" then
        UI.select_tab("settings")
        UI.select_group(v)
    elseif k == "lang" then
        i18n.set(v)
        update_lang_buttons()
    elseif k == "expand" or k == "collapse" then
        for name in v:gmatch("[^,]+") do
            for _, sec in ipairs(sections_named(name)) do UI.toggle_section(sec, k == "expand") end
        end
    elseif k == "scroll" and ue.valid(UI.scroll) then
        if v == "start" then
            pcall(function() UI.scroll:ScrollToStart() end)
        elseif v == "end" then
            pcall(function() UI.scroll:ScrollToEnd() end)
        elseif tonumber(v) then
            pcall(function() UI.scroll:SetScrollOffset(tonumber(v)) end)
        end
    elseif k == "steammock" then
        -- a stand-in sdc_steamlink in a given state (none = no module)
        if v == "none" then
            package.loaded["sdc_steamlink"] = nil
        else
            local friends = {
                { id = "1", name = "Alice", joinable = true, status = "мир открыт, 0.7.0", version = "0.7.0" },
                { id = "3", name = "Very-Long-Steam-Nickname-Of-A-Friend", joinable = true, status = "другая версия" },
                { id = "2", name = "Борис", joinable = false, status = "в игре" },
            }
            package.loaded["sdc_steamlink"] = {
                status = function()
                    local en = i18n.language() == "en"
                    local detail = (en and { error = "The Steam helper is missing (antivirus?)", no_steam = "Steam isn't running.",
                                             hosting = "Connected through Steam: 1", joining = "Waiting for the host to load the world…" }
                                    or { error = "Steam-помощник не найден (антивирус?)", no_steam = "Steam не запущен.",
                                         hosting = "Подключено через Steam: 1", joining = "Жду, пока хост загрузит мир…" })[v]
                    return { state = v, detail = detail, friends_only = true, helper = true, peers = 1 }
                end,
                friends = function() return friends end,
                join = function(id) log.info("ui: test: steam mock join %s", tostring(id)) return true end,
                invite = function() log.info("ui: test: steam mock invite") return true end,
            }
        end
        UI.steam_missing_at = nil
        UI.refresh_status()
    elseif k == "roster" then
        -- a stand-in player list: host | client | off
        if v == "host" or v == "client" then
            UI.test_role = v
            UI.test_roster = {
                { name = v == "host" and cfg.player_name() or "Alice", state = "host", host = true, me = v == "host" },
                { name = "Борис", state = "game", ping = 48, me = false, key = "test_boris" },
                { name = v == "client" and cfg.player_name() or "Vasya", state = v == "client" and "game" or "loading",
                  ping = 112, me = v == "client", key = "test_vasya" },
                { name = "Gleb", state = "connecting", me = false, key = "test_gleb" },
            }
        else
            UI.test_role, UI.test_roster = nil, nil
        end
        UI.refresh_status()
        UI.hud_sig = nil
        pcall(UI.update_players_hud)
    elseif k == "hud" then
        UI.on_players_key()
    elseif k == "bug" then
        -- open: the section; form / logs: the buttons; "-dry": only logged
        local what, dry = v:match("^(%a+)(%-?%a*)$")
        UI.test_dry_run = dry == "-dry"
        if what == "open" then UI.open_bug()
        elseif what == "form" then UI.on_bug_form()
        elseif what == "logs" then UI.on_bug_logs() end
        UI.test_dry_run = false
    elseif k == "say" then
        -- a catalog notification: say=<key>,<kind>
        local key, kind = v:match("^([%w_]+),?(%a*)$")
        if key then log.say(key, kind ~= "" and kind or "info", 12, "Bob", "0.6.1", "0.6.2") end
    elseif k == "gate" then
        -- the version warning as a dialog, for a look at it: gate=you|host|diff
        -- (as before a Steam join: "Join anyway" joins nothing), gate=off
        if v == "off" then
            UI.gate_close("leave")
        elseif v == "you" or v == "host" or v == "diff" then
            UI.gate_open({ side = v, theirs = v == "you" and "9.9.9" or (v == "host" and "0.1.0" or "dev"),
                           host = "Alice", pre = true })
        end
    elseif k == "anykey" then
        local mm = nil
        for _, o in ipairs(ue.find_all("MainMenu_C")) do
            if ue.valid(o) and not ue.short(o):find("^Default__") then mm = o end
        end
        local ok, err = pcall(function() mm:Event_KeyDown() end)
        log.info("ui: test: MainMenu_C.Event_KeyDown %s%s", ok and "ok" or "FAILED", ok and "" or (": " .. tostring(err)))
    elseif k == "continue" then
        local lobby = package.loaded["sdc_lobby"]
        local menu = lobby and lobby.live_main_menu and lobby.live_main_menu() or nil
        local ok, err = pcall(function()
            menu:BndEvt__MenuWidget_ContinueGame_K2Node_ComponentBoundEvent_25_OnButtonClickedEvent__DelegateSignature()
        end)
        log.info("ui: test: the menu's Continue %s%s", ok and "ok" or "FAILED", ok and "" or (": " .. tostring(err)))
    elseif k == "host" then
        on_host()
    elseif k == "kick" then
        UI.on_kick(tonumber(v))
    elseif k == "ban" then
        -- the second click inside the confirmation window bans
        UI.on_ban(tonumber(v))
        UI.on_ban(tonumber(v))
    elseif k == "more" then
        UI.on_extra(tonumber(v))
    elseif k == "pull" then
        UI.on_pull(tonumber(v))
    elseif k == "toast" then
        log.toast(v, "info", 12, "ui test toast")
    elseif k == "tod" then
        -- screenshots: the time of day on this machine's sky (the host's
        -- reaches the clients through ENV)
        local sky = ue.find_first("Ultra_Dynamic_Sky_C")
        local t = tonumber(v)
        local ok = sky and t and (ue.call(sky, "Transition Time of Day", t, 0.5, 0, 2, false)
            or ue.set_prop(sky, "Time of Day", t))
        log.info("ui: test: time of day -> %s (ok=%s)", tostring(t), tostring(ok))
    elseif k == "journal" then
        -- screenshots: press a tab of the game's open journal (J)
        local fns = {
            quests = "BndEvt__JournalUI_Test_QuestsButton_K2Node_ComponentBoundEvent_6_OnButtonClickedEvent__DelegateSignature",
            skills = "BndEvt__JournalUI_Test_SkillsButton_K2Node_ComponentBoundEvent_4_OnButtonClickedEvent__DelegateSignature",
            info = "BndEvt__InfoSkillQuestUI_Button_56_K2Node_ComponentBoundEvent_1_OnButtonClickedEvent__DelegateSignature",
        }
        local cls = ue.find_object("/Game/UI/Widgets/Journal/JournalUI.JournalUI_C")
        local wbl, wc = ue.widget_lib(), ue.local_pc()
        local arr, okj = {}, false
        if cls and wbl and wc and fns[v] then
            pcall(function() wbl:GetAllWidgetsOfClass(wc, arr, cls, false) end)
            for _, w in ipairs(arr) do
                local j = ue.valid(w) and w or ue.try(function() return w:get() end)
                if ue.valid(j) then okj = ue.call(j, fns[v]) or okj end
            end
        end
        log.info("ui: test: journal tab %s (%d journal widget(s), ok=%s)", tostring(v), #arr, tostring(okj))
    elseif k == "emote" then
        -- the emote wheel without a mouse: a name plays it, "wheel" shows the wheel, "close" hides it
        local em = package.loaded["sdc_emotes"]
        log.info("ui: test: emote=%s -> %s", log.ascii(v), tostring(em and em.command(tostring(v))))
    elseif k == "clear" then
        -- taking things away without the key: aim, take, last, near (sdc_clear)
        local cl = package.loaded["sdc_clear"]
        log.info("ui: test: clear=%s -> %s", log.ascii(v), log.ascii(tostring(cl and cl.command(tostring(v)))))
    elseif k == "qol" then
        local q = package.loaded["sdc_qol"]
        log.info("ui: test: qol=%s -> %s", log.ascii(v), log.ascii(tostring(q and q.command(tostring(v)))))
    elseif k == "selftest" then
        -- the in-game self test (sdc_selftest, config selftest): 1 = start on this client, 0 = stop
        local st = package.loaded["sdc_selftest"]
        log.info("ui: test: selftest=%s (%s)", log.ascii(v), st and "module loaded" or "module missing")
        if st then st.command(v) end
    elseif k == "weather" then
        local okw = require("sdc_sync").test_weather(v)
        log.info("ui: test: weather channels %s (ok=%s)", log.ascii(v), tostring(okw))
    end
end

local function test_tick()
    if cfg.get("ui_open_at_menu") ~= true or not ue.valid(UI.widget) then return end
    if not UI.test_opened and UI.real_menu() then
        UI.test_opened = true
        UI.set_open(true)
        log.info("ui: test: panel opened in the main menu (ui_open_at_menu)")
    end
    local path = UI.mod_dir and (UI.mod_dir .. "/ui_test.txt") or nil
    local f = path and io.open(path, "r") or nil
    if not f then return end
    local s = f:read("a") or ""
    f:close()
    if s == UI.test_seen then return end
    UI.test_seen = s
    for row in s:gmatch("[^\r\n]+") do
        local k, v = row:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k then
            local ok, err = pcall(apply_test, k, v)
            if not ok then log.err("ui: test: %s: %s", k, tostring(err)) end
        end
    end
end

-- 4 Hz: keep alive, follow level changes, refresh texts.
function UI.slow_tick()
    pcall(i18n.detect)
    UI.ensure()
    local okc, errc = pcall(UI.join_cover_tick)
    if not okc then log.err_throttled("ui-cover", "ui: join cover: %s", tostring(errc)) end
    -- toasts held under the cover come out, waits end (sdc_notice); with the
    -- widget disabled, what it would have kept on screen goes out as toasts
    pcall(notice.tick)
    if UI.disabled or UI.build_failures >= 3 then pcall(notice.fallback) end
    if not ue.valid(UI.widget) then return end
    -- the version warning needs the mouse: a level that finished loading
    -- under it took the cursor away again (4 Hz, one property read); the open
    -- panel too (Esc on the pause menu it was opened from hides the cursor)
    if (UI.gate_up or UI.open) and not ue.in_main_menu() then
        local pc = ue.local_pc()
        if pc and ue.try(function() return pc.bShowMouseCursor end) ~= true then set_game_input(true) end
    end
    -- Menu and game share one world here, so follow "main menu vs in game"
    -- (and world reloads), not just the level name.
    local map = ue.map_name()
    if map then
        local in_menu = ue.in_main_menu()
        local state = map .. "|" .. tostring(in_menu) .. "|" .. ue.name(ue.local_pc())
        if state ~= UI.last_map then
            UI.last_map = state
            UI.test_opened = false
            if in_menu then
                UI.input_mode_changed = false
                -- (a dead player has no character either: the panel closes then,
                -- it would cover the death screen's respawn buttons)
                UI.set_open(cfg.get("menu_in_main_menu") == true and not UI.lobby_active and not JC.was_visible
                    and UI.real_menu())
            else
                UI.set_open(false)
            end
        end
    end
    UI.apply_visibility()
    local okn, errn = pcall(render_notices)
    if not okn then log.err_throttled("ui-notices", "ui: notices: %s", tostring(errn)) end
    UI.status_ticks = (UI.status_ticks or 0) + 1
    if UI.open then
        if UI.status_ticks % 4 == 0 then UI.refresh_status() end
        local okf, errf = pcall(apply_fields)
        if not okf then log.err_throttled("ui-fields", "ui: settings: %s", tostring(errf)) end
        pcall(UI.refresh_attention)
        if UI.tab == "settings" then pcall(UI.refresh_log) end
        if UI.tab == "world" then pcall(UI.refresh_world) end
        if not UI.gfont_done and (UI.gfont_tries or 0) < 12 then pcall(UI.apply_game_font) end
    end
    if UI.status_ticks % 4 == 0 then
        pcall(UI.update_players_hud)
        local ok, err = pcall(test_tick)
        if not ok then log.err_throttled("ui-test", "ui: test tick: %s", tostring(err)) end
    end
end

local function m_hovered(w) return w:IsHovered() end
local function m_pressed(w) return w:IsPressed() end

-- Buttons outside the panel's own loop (the cover's error buttons, the
-- version warning's): hover colours and clicks of `recs`, the ones with
-- on == false skipped. true = one was clicked (its handler may have taken
-- the others down: stop).
local function poll_recs(recs, what)
    for _, b in ipairs(recs) do
        if b and b.on ~= false and ue.valid(b.w) then
            local okh, hov = pcall(m_hovered, b.w)
            hov = okh and hov == true
            if hov ~= b.hovered then
                b.hovered = hov
                pcall(function() b.bg:SetBrushColor(hov and b.colors.hover or b.colors.base) end)
            end
            local ok, pressed = pcall(m_pressed, b.w)
            pressed = ok and pressed == true
            if b.was and not pressed and hov then
                b.was = false
                log.debug("ui: click '%s' (%s)", b.label, what)
                local okc, err = pcall(b.fn)
                if not okc then log.err("ui: %s button '%s': %s", what, b.label, tostring(err)) end
                return true
            end
            b.was = pressed
        end
    end
    return false
end

-- The join cover's error buttons (JC.frame, every frame while it shows one).
function JC.poll_buttons()
    local recs = UI.jc_recs
    if not recs then return end
    recs.retry.on, recs.enter.on, recs.update.on = JC.retry_shown == true, JC.enter_shown == true, JC.update_shown == true
    poll_recs({ recs.enter, recs.update, recs.retry, recs.close }, "join cover")
end

-- The version warning asks for the mouse while it is up (in a world the
-- game hides the cursor); given back when it goes, unless the panel is open.
function UI.gate_input(on)
    if on == (UI.gate_cursor == true) then return end
    UI.gate_cursor = on
    UI.set_game_input(on or UI.open)
end

-- Every frame while the version warning is up: its buttons, Enter
-- (Continue) and Esc (close; the warning is kept as a notice). Keys held
-- when it came up do not count.
function VG.frame()
    local s, G = VG.s, UI.gw
    if not s then return end
    if G and ue.valid(G.root) then
        G.poll = G.poll or { G.btns.update.rec, G.btns.continue.rec, G.btns.leave.rec }
        if poll_recs(G.poll, "version warning") then return end
    end
    local pc = ue.local_pc()
    if not pc then return end
    VG.enter_key = VG.enter_key or { KeyName = FName("Enter") }
    JC.esc_key = JC.esc_key or { KeyName = FName("Escape") }
    local enter = ue.try(function() return pc:IsInputKeyDown(VG.enter_key) end) == true
    local esc = ue.try(function() return pc:IsInputKeyDown(JC.esc_key) end) == true
    local enter_hit, esc_hit = enter and not s.enter_was, esc and not s.esc_was
    s.enter_was, s.esc_was = enter, esc
    if esc_hit then
        JC.esc_was = true   -- not the cover's Esc as well
        UI.gate_dismiss("Esc")
    elseif enter_hit and not s.pre then
        UI.gate_continue()
    end
    if VG.s ~= s then
        local now = os.clock()
        pcall(JC.render, now)
        pcall(UI.gate_render, now)
    end
end

-- Every frame while open: hover colours and clicks of the shown buttons.
function UI.frame_tick()
    if VG.s then
        local okg, errg = pcall(VG.frame)
        if not okg then log.err_throttled("ui-gate-frame", "ui: version warning (frame): %s", tostring(errg)) end
    end
    if JC.s then
        local okc, errc = pcall(JC.frame)
        if not okc then log.err_throttled("ui-cover-frame", "ui: join cover (frame): %s", tostring(errc)) end
    end
    if not UI.open or not ue.valid(UI.panel) then return end
    if UI.active_dirty then refresh_active() end
    local all, list = UI.buttons, UI.active
    for _, b in ipairs(list) do
        if ue.valid(b.w) then
            local okh0, hov = pcall(m_hovered, b.w)
            hov = okh0 and hov == true
            if hov ~= b.hovered then
                b.hovered = hov
                pcall(function() b.bg:SetBrushColor(hov and b.colors.hover or b.colors.base) end)
            end
            local ok, pressed = pcall(m_pressed, b.w)
            pressed = ok and pressed == true
            if b.was and not pressed and hov then
                log.debug("ui: click '%s'", b.label)
                local okc, err = pcall(b.fn)
                if not okc then log.err("ui: button '%s': %s", b.label, tostring(err)) end
                -- the handler rebuilt or dropped the menu: its old buttons are stale
                if UI.buttons ~= all then return end
            end
            -- when the press began (the player list's and the World tab's
            -- rows: a row that moved or changed right before it was not what
            -- the player aimed at)
            if pressed and not b.was then b.pressed_at = os.clock() end
            b.was = pressed
        end
    end
end

return UI
