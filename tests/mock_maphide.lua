-- sdc_maphide: the box "Hide from players" on the big map (fake widgets).
-- usage: lua mock_maphide.lua <scripts dir>
package.path = arg[1] .. "/?.lua;" .. package.path
local fails = 0
local function check(c, what) print((c and "  ok   " or "  FAIL ") .. what); if not c then fails = fails + 1 end end

FText = function(s) return { _text = s } end
FName = function(s) return { _fname = s } end
local n, broken = 0, false
local function widget(class, outer, name)
    n = n + 1
    local w = { _valid = true, _class = class, _name = name or (class .. n), kids = {}, outer = outer }
    function w:GetOuter() return self.outer end
    function w:GetParent() return self.parent end
    function w:GetChildrenCount() return #self.kids end
    function w:GetChildAt(i) return self.kids[i + 1] end
    function w:AddChild(c)
        self.kids[#self.kids + 1], c.parent = c, self
        c.Slot = { _valid = true, _class = "Slot", _name = "slot" }
        return c.Slot
    end
    function w:SetVisibility(v) self.vis = v end
    function w:SetText(t) self.text = t._text end
    function w:SetFont(f) self.Font = f end
    function w:SetSize(s) self.Size = s end
    function w:SetIsChecked(v) self.checked = v end
    function w:IsChecked() return self.checked == true end
    return w
end
StaticConstructObject = function(cls, outer) assert(outer and outer._valid) return widget(cls._short, outer) end

local VALUES, saves, logs = {}, 0, {}
package.preload["sdc_log"] = function()
    local L = {}
    for _, k in ipairs({ "info", "warn", "err", "debug" }) do L[k] = function(f, ...) logs[#logs + 1] = k .. " " .. string.format(f, ...) end end
    return L
end
package.preload["sdc_config"] = function()
    return { get = function(k) return VALUES[k] end, set = function(k, v) VALUES[k] = v end, save = function() saves = saves + 1 end }
end
package.preload["sdc_i18n"] = function() return { T = function(k) return "<" .. k .. ">" end } end
package.preload["sdc_ue"] = function()
    local U = {}
    U.valid = function(o) return type(o) == "table" and o._valid == true end
    U.name = function(o) return U.valid(o) and o._name or "<none>" end
    U.short, U.class_name = U.name, function(o) return U.valid(o) and o._class or "" end
    U.prop = function(o, k) if U.valid(o) then return o[k] end end
    U.try = function(f, ...) local ok, v = pcall(f, ...) if ok then return v end end
    U.find_object = function(p) return { _valid = true, _class = "Class", _name = p, _short = p:match("[^.]+$") } end
    return U
end

local function map(name)
    local mw = widget("MapWidget_C", nil, name)
    local tree = widget("WidgetTree", mw)
    local list = widget("VerticalBox", tree)
    for _, cb in ipairs({ "CheckBox_ToggleSpecialMarkers", "CheckBox_TogglePOIMarkers" }) do
        local row, box, gap, text = widget("HorizontalBox", tree), widget("CheckBox", tree, cb), widget("Spacer", tree), widget("TextBlock", tree)
        gap.Size, text.Font = "gap", "Montserrat"
        row:AddChild(box) row:AddChild(gap) row:AddChild(text) list:AddChild(row)
        mw[cb] = box
    end
    mw.GetWidgetFromName = function(self, f) if not broken then return self[f._fname] end end
    mw.WidgetTree = { RootWidget = broken and tree or list }
    mw.list = list
    return mw
end

local H = require("sdc_maphide")
local changed = 0
local function poll(mw, company) H.poll(mw, company, function() changed = changed + 1 end) end

local a = map("map1")
poll(a, false)
check(#a.list.kids == 2, "nobody else in the world: no row")
poll(a, true) poll(a, true)
local row = a.list.kids[3]
check(#a.list.kids == 3 and row._class == "HorizontalBox", "one row under the game's two")
local box, gap, text = row.kids[1], row.kids[2], row.kids[3]
check(box._class == "CheckBox" and gap.Size == "gap" and text._class == "TextBlock", "box, gap, text as in the game's rows")
check(text.text == "<map_hide_me_box>" and text.Font == "Montserrat", "its text, in the game's font")
check(box.checked == false and changed == 0 and saves == 0 and not H.hidden(), "off at first, nothing written")
box.checked = true poll(a, true)
check(H.hidden() and saves == 1 and changed == 1, "a click hides: saved, passed on")
poll(a, true)
check(saves == 1 and changed == 1, "once")
VALUES.map_hide_me = false poll(a, true)
check(box.checked == false and changed == 1, "changed by the console: the box follows")
box.checked = true poll(a, true)
poll(a, false)
check(row.vis == 1, "alone again: the row is gone")
poll(a, true)
check(row.vis == 0 and box.checked, "somebody joined: it is back, still on")
local b = map("map2")
poll(b, true)
check(#b.list.kids == 3 and b.list.kids[3].kids[1].checked == true, "a new map (respawn): a new row, still on")
H.forget()
broken = true
local c = map("map3")
logs = {}
poll(c, true) poll(c, true)
check(#logs == 1 and logs[1]:find("^warn"), "the game's row is gone (an update): one warning, no error")

print(fails == 0 and "ALL OK" or (fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
