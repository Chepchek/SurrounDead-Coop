-- SDCoop: "Hide from other players" on the game's big map.
--
-- MapWidget_C has a frame in its lower right corner (Border > VerticalBox_0)
-- with two rows, each a HorizontalBox: CheckBox, Spacer, TextBlock ("Toggle
-- Special Markers Overlay", "Toggle POI Markers Overlay"). A third row made
-- the same way is added under them. The game's CheckBoxes keep UMG's default
-- style, so a fresh one looks the same; the text takes the font of the row
-- above. A click is seen by comparing IsChecked with the last known state
-- (sdc_playermarks.fast_tick, only while the map is open).
--
-- The choice is this player's setting map_hide_me (config.ini: it survives a
-- restart; not in the mod's menu, its place is the map). What it does is in
-- sdc_playermarks: a hidden player is on nobody's map and compass and has
-- nobody on their own.

local log = require("sdc_log")
local ue = require("sdc_ue")
local cfg = require("sdc_config")
local W = require("sdc_widgets")
local i18n = require("sdc_i18n")

local M = {}

local KEY = "map_hide_me"
local ROW_ABOVE = "CheckBox_TogglePOIMarkers"

local cur = nil      -- { map = the map widget's name, row, box, on = last known state, shown }
local failed = nil   -- name of the map widget the row could not be added to

function M.hidden() return cfg.get(KEY) == true end

local function build(mw, key)
    local above = W.child(mw, ROW_ABOVE)
    if not ue.valid(above) then error(ROW_ABOVE .. " not found") end
    local src_row = above:GetParent()
    if not ue.valid(src_row) then error("its row not found") end
    local list = src_row:GetParent()
    if not ue.valid(list) then error("its frame not found") end
    local src_text = W.first_text(src_row)
    if not ue.valid(src_text) then error("its text not found") end
    local outer = above:GetOuter()
    if not ue.valid(outer) then error("its widget tree not found") end

    local row, box = W.new("HorizontalBox", outer), W.new("CheckBox", outer)
    W.append(row, box, above)
    local src_gap = src_row:GetChildAt(1)
    if ue.valid(src_gap) and ue.class_name(src_gap) == "Spacer" then
        local gap = W.new("Spacer", outer)
        pcall(function() gap:SetSize(src_gap.Size) end)
        W.append(row, gap, src_gap)
    end
    W.append(row, W.clone_text(src_text, i18n.T("map_hide_me_box"), outer), src_text)
    local on = M.hidden()
    box:SetIsChecked(on)
    W.append(list, row, src_row)
    log.info("maphide: the row is on the map (%s)", on and "hidden" or "shown to others")
    return { map = key, row = row, box = box, on = on, shown = true }
end

-- The big map is open. `company`: there are other players (without them the
-- row is not shown). `changed` runs after a click.
function M.poll(mw, company, changed)
    if not ue.valid(mw) then return end
    local key = ue.name(mw)
    if cur and (cur.map ~= key or not ue.valid(cur.row) or not ue.valid(cur.box)) then cur = nil end
    if not cur then
        if not company or failed == key then return end
        local ok, res = pcall(build, mw, key)
        if not ok then
            failed = key
            log.warn("maphide: no row on the map: %s", tostring(res))
            return
        end
        cur = res
    end
    if cur.shown ~= company then
        cur.shown = company
        cur.row:SetVisibility(company and W.VISIBLE or W.COLLAPSED)
    end
    if not company then return end
    local on = cur.box:IsChecked() == true
    if on ~= cur.on then
        cur.on = on
        cfg.set(KEY, on)
        cfg.save()
        log.info("maphide: this player is %s", on and "hidden from the others and does not see them" or "shown to the others again")
        if changed then changed() end
    elseif on ~= M.hidden() then   -- changed elsewhere (console)
        cur.on = M.hidden()
        cur.box:SetIsChecked(cur.on)
    end
end

-- A level change: the widgets went with their world.
function M.forget() cur, failed = nil, nil end

return M
