-- SDCoop: what the player was told, by weight (no widgets: sdc_ui draws it).
--
-- Every on-screen message of the mod passes here first (sdc_log.notice_hook,
-- set when this file loads, so also the start-up warnings that come before
-- any widget or toast sink exists):
--   major  - the player has to know (other mod versions, a character that
--            was not saved, lost items...). Stays on screen until the player
--            says "Got it" in the co-op panel; drawn above the join cover.
--   live   - true while something waits for the player (a join request):
--            stays until the wait is over, no acknowledging.
--   normal - a short toast as before. One that comes while the join cover
--            hides the screen is held and shown when the cover is gone.
-- All of them go to the history (the panel's «Журнал» tab), newest last.

local log = require("sdc_log")

local N = {
    list = {},            -- the history, oldest first
    held = {},            -- ordinary toasts that came under the join cover
    HISTORY_MAX = 60,
    CARD_S = 20,          -- a major notice is a full card this long, then one compact line
    seq = 0,
    rev = 0,              -- changes with every change (the renderers compare it)
    cover_up = nil,       -- function(): the join cover hides the screen (sdc_ui)
    usable = nil,         -- function(): the mod's own widget can show notices (sdc_ui)
}

-- Catalog keys (sdc_log.say; a literal toast passes its own key) that are
-- major. `action`: a button beside "Got it" in the panel ("update": the
-- download page, "world": the World tab, "bug": the report form).
N.MAJOR = {
    -- versions and pak mods
    ver_you_old_client = { action = "update" }, ver_host_old = {}, host_version = { action = "update" },
    ver_peer_old = {}, ver_you_old_host = { action = "update" }, peer_version = { action = "update" },
    update_available = { action = "update" },
    host_paks = {}, peer_paks = {},
    -- saves and characters
    persist_inv_failed = { action = "bug" }, persist_inv_failed_you = {}, persist_not_saved = {},
    persist_not_saved_you = {}, save_failed = {}, world_save_failed = {}, autosave_failed = {},
    save_new_slot = {}, reopen_save_failed = {}, reopen_continue_hand = {}, listen_failed = { action = "bug" },
    jc_restore_unsure = {}, jc_timeout_load = {}, jc_timeout_pawn = {}, jc_timeout_items = {},
    -- lost items and money
    place_lost = {}, place_hidden_lost = {}, place_hidden_stuck = {}, veh_buy_money = {}, veh_buy_failed = {},
    -- the mod itself
    down_fuse = { action = "bug" }, startup_foreign_ue4ss = {}, startup_restart = {}, sl_st_restart = {},
    ui_disabled = {}, no_host_channel = {}, access_pw_unset = { action = "world" },
}

-- Keys that stay while a wait lasts: check() false = over. Set by the
-- modules that know (sdc_ui: the host's join requests, the client's wait).
N.LIVE = {}

local function bump() N.rev = N.rev + 1 end

local function trim()
    while #N.list > N.HISTORY_MAX do
        -- never an unanswered one
        local cut = nil
        for i, it in ipairs(N.list) do
            if it.acked then cut = i break end
        end
        table.remove(N.list, cut or 1)
    end
end

-- o: { text, kind ("info" | "ok" | "warn" | "err"), level ("major" | "live"
-- | "normal"), id (one unanswered notice per id: a second post renews it),
-- key, action, check (live) }. Returns the item.
function N.post(o)
    if type(o) ~= "table" or type(o.text) ~= "string" or o.text == "" then return nil end
    local level = o.level or "normal"
    local id = o.id or o.key
    if level ~= "normal" and id ~= nil then
        for _, it in ipairs(N.list) do
            -- a wait is one line while it lasts; a major one is repeated only
            -- when it says the same (two players' failures are two notices)
            if it.id == id and it.level == level and not it.acked and (level == "live" or it.text == o.text) then
                it.text, it.kind, it.at, it.clock = o.text, o.kind or it.kind, os.time(), os.clock()
                it.action = o.action or it.action
                it.again = o.again or it.again
                bump()
                return it
            end
        end
    end
    N.seq = N.seq + 1
    local it = { seq = N.seq, id = id or ("n" .. N.seq), key = o.key, text = o.text, kind = o.kind or "info",
                 level = level, action = o.action, check = o.check, at = os.time(), clock = os.clock(),
                 acked = level == "normal" }
    it.again = o.again
    N.list[#N.list + 1] = it
    trim()
    bump()
    return it
end

local function find(id)
    if type(id) == "table" then return id end
    for n = #N.list, 1, -1 do
        local it = N.list[n]
        if (it.id == id or it.seq == id) and not it.acked then return it end
    end
    return nil
end

-- "Got it" (a major notice) / the wait is over (a live one). `how`: what
-- the history says about it.
function N.ack(id, how)
    local it = find(id)
    if not it or it.acked then return false end
    it.acked, it.how = true, how
    bump()
    return true
end

function N.ack_all(how)
    local n = 0
    for _, it in ipairs(N.list) do
        if it.level == "major" and not it.acked then
            it.acked, it.how = true, how
            n = n + 1
        end
    end
    if n > 0 then bump() end
    return n
end

-- The language was changed: what is kept is said again in the new one.
function N.retranslate()
    for _, it in ipairs(N.list) do
        local ok, s = false, nil
        if it.again then ok, s = pcall(it.again) end
        if ok and type(s) == "string" and s ~= "" then it.text = s end
    end
    bump()
end

-- Unanswered notices of a level, the newest first.
function N.open(level)
    local out = {}
    for n = #N.list, 1, -1 do
        local it = N.list[n]
        if it.level == level and not it.acked then out[#out + 1] = it end
    end
    return out
end

function N.pending() return N.open("major") end

-- The newest `n` of the history, the newest first.
function N.history(n)
    local out = {}
    for i = #N.list, math.max(1, #N.list - (n or N.HISTORY_MAX) + 1), -1 do out[#out + 1] = N.list[i] end
    return out
end

local function can_show()
    local f = N.usable
    if not f then return true end
    local ok, v = pcall(f)
    return not ok or v ~= false
end

local function covered()
    local f = N.cover_up
    if not f then return false end
    local ok, v = pcall(f)
    return ok and v == true
end

-- sdc_log.toast asks before it uses its sinks. true = taken here (a major or
-- live notice, or an ordinary one held under the join cover).
-- `elsewhere`: the join cover showed it itself (only the history).
function N.take(text, kind, seconds, key, class, elsewhere)
    kind = kind or "info"
    local again = log.again
    log.again = nil
    if elsewhere then
        if kind == "warn" or kind == "err" then N.post({ text = text, kind = kind, key = key, again = again }) end
        return false
    end
    local major = key and N.MAJOR[key] or nil
    if major and can_show() then
        N.post({ text = text, kind = kind == "err" and "err" or "warn", level = "major", key = key, again = again,
                 action = major.action })
        return true
    end
    local live = key and N.LIVE[key] or nil
    if live and can_show() then
        N.post({ text = text, kind = kind, level = "live", id = live.id or key, key = key, again = again, check = live.check })
        return true
    end
    N.post({ text = text, kind = kind, key = key, again = again })
    if covered() and can_show() then
        N.held[#N.held + 1] = { text = text, kind = kind, seconds = seconds, class = class }
        while #N.held > 8 do table.remove(N.held, 1) end
        return true
    end
    return false
end

-- 4 Hz (sdc_ui): held toasts come out once the cover is gone, live notices
-- end with their wait.
function N.tick()
    if #N.held > 0 and not covered() then
        local q = N.held
        N.held = {}
        for _, t in ipairs(q) do
            if type(log.deliver) == "function" then pcall(log.deliver, t.text, t.kind, t.seconds, t.class) end
        end
    end
    for _, it in ipairs(N.list) do
        if it.level == "live" and not it.acked and it.check then
            local ok, on = pcall(it.check)
            if ok and not on then
                it.acked, it.how = true, "over"
                bump()
            end
        end
    end
end

-- The mod's widget is off (it crashed while being built): what it would
-- have kept on screen goes out as ordinary long toasts, once.
function N.fallback()
    for _, it in ipairs(N.list) do
        if it.level ~= "normal" and not it.acked then
            it.acked, it.how = true, "toast"
            if type(log.deliver) == "function" then pcall(log.deliver, it.text, it.kind, 20, "game") end
            bump()
        end
    end
end

function N.reset()
    N.list, N.held, N.seq = {}, {}, 0
    bump()
end

log.notice_hook = N.take

return N
