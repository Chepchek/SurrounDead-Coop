-- Mock: sdc_emotes - the wheel's key, playing, the relay, sitting.
-- usage: lua mock_emotes.lua <scripts dir>
local SCRIPTS = arg[1]
package.path = SCRIPTS .. "/?.lua;" .. package.path
local now = 100
os.clock = function() return now end
FName = function(s) return s end
FText = function(s) return s end

local fails, n = 0, 0
local function check(c, what)
    n = n + 1
    print((c and "  ok   " or "  FAIL ") .. what)
    if not c then fails = fails + 1 end
end

local function obj(name, props, m)
    local o = m or {}
    o._n, o._p, o._ok = name, props or {}, true
    return o
end
local function short(path) return path:match("[^.]+$") end

local LOADED, LOADS = {}, 0
local function asset(path)
    LOADED[path] = LOADED[path] or obj(short(path))
    return LOADED[path]
end

local function character(id, is_local)
    local c
    local mesh = obj("mesh" .. id, { ["bOnlyAllowAutonomousTickPose"] = true }, { GetAnimInstance = function() return c.inst end })
    local cmc = obj("cmc", {}, { IsSwimming = function() return c.swim == true end, IsFalling = function() return false end,
        DisableMovement = function() c.mode = 0 end, SetMovementMode = function(_, m) c.mode = m end })
    c = obj("char" .. id, { Mesh = mesh, CharacterMovement = cmc }, {
        IsLocallyControlled = function() return is_local end,
        GetCurrentMontage = function() return c.cur end,
        PlayAnimMontage = function(_, m) c.cur = m c.plays = (c.plays or 0) + 1 return 3.5 end,
        StopAnimMontage = function() c.cur = nil end,
        GetVelocity = function() return { X = c.v or 0, Y = 0, Z = 0 } end,
        AddComponentByClass = function() c.held = (c.held or 0) + 1
            return obj("comp", {}, { SetCollisionEnabled = function() end, SetStaticMesh = function(_, m) c.held_mesh = m end,
                K2_AttachToComponent = function(_, _, s) c.socket = s end, K2_AddLocalTransform = function() end,
                K2_DestroyComponent = function() c.held = c.held - 1 end }) end,
    })
    c.id = id
    c.rate, c.pos = 1, 0
    c.inst = obj("inst", {}, {
        PlaySlotAnimationAsDynamicMontage = function(_, clip, slot, _, _, rate, _, _, from)
            c.cur = obj(clip._n) c.plays = (c.plays or 0) + 1 c.slot, c.rate, c.pos = slot, rate, from
            return c.cur
        end,
        Montage_IsActive = function(_, m) return c.cur == m end,
        Montage_Stop = function(_, _, m) if c.cur == m then c.cur = nil end end,
        Montage_GetPosition = function() return c.pos end,
        Montage_SetPlayRate = function(_, _, v) c.rate = v end })
    local function gun(slot)
        local part = obj("part", { bHiddenInGame = false })
        part.SetHiddenInGame = function(_, v) part._p.bHiddenInGame = v end
        local flash = obj("flash", { bHiddenInGame = true })
        flash.SetHiddenInGame = part.SetHiddenInGame
        local g = obj("gun", {}, { K2_GetComponentsByClass = function() return { part, flash } end,
            GetAllChildActors = function() end, GetAttachedActors = function() end })
        g.part, g.flash = part, flash
        return { slot = slot, actor = g }
    end
    c.guns = { gun("Jig.Primary"), gun("Jig.Sidearm") }
    c._p.BP_JigHelperComp = { ActiveWeapon = { TagName = "Jig.Primary" } }
    return c
end

local KEY_DOWN, WINDOW, chars, me, my_pc = false, false, {}, nil, nil
local CFG = { emote_wheel = true, emote_key = "G", chat_key = "Enter" }
local wheel_index = -1
local shown, modes = {}, {}

package.loaded["sdc_log"] = setmetatable({}, { __index = function() return function() end end })
package.loaded["sdc_config"] = { get = function(k) return CFG[k] end }
package.loaded["sdc_ctx"] = { addr = function(o) return o end }
package.loaded["sdc_i18n"] = { T = function(k) return k end, language = function() return "en" end }
package.loaded["sdc_items"] = { equipped_of = function(p) return p.guns end }
package.loaded["sdc_appearance"] = { player_id = function(p) return p.id end }
local function widget(name)
    return obj(name, {}, setmetatable({}, { __index = function(_, k)
        if k == "Font" then return {} end
        if k:sub(1, 1) == "_" then return nil end
        return function(_, v)
            if k == "SetVisibility" then shown[name] = v end
            if k == "IsInViewport" then return true end
            if k == "AddChildToCanvas" then return widget("slot") end
        end
    end }))
end
package.loaded["sdc_widgets"] = { umg = function(s) return s end, new = widget,
    game_input = function() modes[#modes + 1] = "game" end }
StaticConstructObject = function(c) return widget(c) end
local wheel = widget("wheel")
local LIB = { Create = function() return wheel end, SetInputMode_GameAndUIEx = function() modes[#modes + 1] = "ui" end,
              GetViewportSize = function() return { X = 1920, Y = 1080 } end }
local ue = {
    valid = function(o) return type(o) == "table" and o._ok == true end,
    prop = function(o, k)
        if type(o) ~= "table" or not o._p then return nil end
        if o == wheel and k == "Index" then return wheel_index end
        return o._p[k]
    end,
    set_prop = function(o, k, v) o._p[k] = v return true end,
    try = function(f) local ok, v = pcall(f) return ok and v or nil end,
    short = function(o) return o._n end,
    str = function(s) return s end,
    loaded_asset = function(p) return LOADED[p] end,
    load_asset = function(p) LOADS = LOADS + 1 return true, asset(p) end,
    find_object = function(p) return p:find("WidgetLayout") and LIB or p end,
    widget_lib = function() return LIB end,
    game_instance = function() return obj("gi") end,
    local_pc = function() return my_pc end,
    local_pawn = function() return me end,
    pawn_of = function(pc) return pc.pawn end,
    in_main_menu = function() return false end,
    player_chars = function() return chars end,
    location = function() return { X = 0, Y = 0, Z = 0 } end,
}
package.loaded["sdc_ue"] = ue
local sent, H = {}, {}
package.loaded["sdc_net"] = { NOW = {}, on = function(k, f) H[k] = f end,
    send_to = function(pc, ...) sent[#sent + 1] = { pc, ... } end,
    send_to_host = function(...) sent[#sent + 1] = { "host", ... } end }
package.loaded["sdc_ownsounds"] = { pcs_near = function(pcs, _, _, except)
    local out = {}
    for _, p in ipairs(pcs) do if p ~= except then out[#out + 1] = p end end
    return out, 0
end }
local function last() local s = sent[#sent] return s and table.concat({ tostring(type(s[1]) == "table" and s[1]._n or s[1]), select(2, table.unpack(s)) }, "|") end

local E = require("sdc_emotes")
local function pc_of(name, pawn)
    local pc = obj(name, {}, { IsInputKeyDown = function() return KEY_DOWN end, SetMouseLocation = function() end })
    pc.pawn = pawn
    return pc
end
local function world(role)
    E.reset("test")
    sent, modes = {}, {}
    KEY_DOWN = false
    local a, b, c = character(1, role == "host"), character(2, role == "client"), character(3, false)
    chars = { a, b, c }
    local pa, pb, pc = pc_of("pcA", a), pc_of("pcB", b), pc_of("pcC", c)
    me, my_pc = role == "host" and a or b, role == "host" and pa or pb
    E.install({ role = role, remote_pcs = role == "host" and { pb, pc } or {} })
    now = now + 100
    E.tick() E.frame_tick()
    return a, b, c, pb, pc
end
local function frame(down, idx)
    KEY_DOWN = down
    if idx then wheel_index = idx end
    now = now + 0.02
    E.frame_tick()
end
local function tick() now = now + 0.25 E.tick() end

local cnt0
print("1. the wheel: hold, point, let go (client)")
local a, b, c = world("client")
frame(true, -1)
check(E.is_open() and modes[1] == "ui", "the key opens it, UI input")
frame(true, 3)
frame(false)
check(not E.is_open() and modes[2] == "game", "released: closed, game input back")
check(b.cur and b.cur._n == "Chr_ReadingBook" and b.held == 1 and b.socket == "ItemBook_HandR", "read plays with a book in the hand")
check(last() == "host|EMOTE|read", "the host is told: " .. tostring(last()))
check(b.slot == "UpperBody" and b.guns[1].actor.part._p.bHiddenInGame and not b.guns[2].actor.part._p.bHiddenInGame, "the weapon in hand is not drawn, the one on the back is")
b.pos = 1.2 frame(false) check(b.rate == 0.4, "read: slows down once the book is open")
b.pos = 1.95 frame(false) check(b.rate == -0.4, "... and goes back")
b.pos = 0.95 frame(false) check(b.rate == 0.4, "... and forth")
cnt0 = #sent now = now + 3 tick()
check(#sent == cnt0 + 1 and last() == "host|EMOTE|read", "an emote without an end is told again")
b.cur = nil tick()
check(b.held == 0 and not b.guns[1].actor.part._p.bHiddenInGame, "the book goes and the weapon is back when the animation ends")
local cnt = #sent
frame(true, -1) frame(false, -1)
check(#sent == cnt and not b.cur, "the middle: nothing plays")
frame(true, 3) b._p["InVehicle?"] = true frame(true)
check(not E.is_open() and #sent == cnt, "getting into a vehicle closes it, nothing plays")
frame(false) frame(true)
check(not E.is_open(), "no wheel in a vehicle (G is the seat key there)")
b._p["InVehicle?"] = nil
frame(false) my_pc._p.bShowMouseCursor = true frame(true)
check(not E.is_open(), "no wheel over a window")

print("2. a client shows the others, never loads for a message")
a, b, c = world("client")
LOADS = 0
H.EMOTE({ "3", "read" }, my_pc)
check(c.cur and c.cur._n == "Chr_ReadingBook", "player 3 reads here")
H.EMOTE({ "3", "kneel" }, my_pc)
check(LOADS == 0 and c.cur._n == "Chr_ReadingBook", "an animation not in memory: skipped, no disk")
H.EMOTE({ "2", "read" }, my_pc)
check(not b.cur, "its own character is not played by a message")
H.EMOTE({ "3", "nonsense" }, my_pc) H.EMOTE({ "3", "sit" }, my_pc) H.EMOTE({}, my_pc)
check(c.plays == 1, "unknown words do nothing")
H.EMOTE({ "3", "read" }, my_pc)
check(c.plays == 1, "told again: not started anew")
H.EMOTE({ "3", "stop" }, my_pc)
check(not c.cur, "stop ends it")
H.EMOTE({ "3", "read" }, my_pc) now = now + 9 tick()
check(c.cur ~= nil, "9 s without a word: still there")
now = now + 2 tick()
check(not c.cur and c.held == 0, "nothing heard for 10 s: ended")

print("3. the host relays")
local pb, pc3
a, b, c, pb, pc3 = world("host")
H.EMOTE({ "read" }, pb)
check(b.cur and #sent == 1 and last() == "pcC|EMOTE|2|read", "shown on the host, sent to the other client only: " .. tostring(last()))
check(b._p.Mesh._p.bOnlyAllowAutonomousTickPose == false, "the client's copy moves its pose by itself")
H.EMOTE({ "read" }, pb)
check(#sent == 1, "a second one at once is dropped (flood)")
now = now + 1 H.EMOTE({ "stop" }, pb) H.EMOTE({ "stop" }, pb) H.EMOTE({ "stop" }, pb)
check(#sent == 2, "one stop for one emote")
check(b._p.Mesh._p.bOnlyAllowAutonomousTickPose == true, "the setting back after it")

print("4. sitting (the game's key or the wheel)")
a, b, c = world("client")
b._p["Sitting?"] = true tick()
check(last() == "host|EMOSIT|1", "own sitting announced")
cnt = #sent tick() tick()
check(#sent == cnt, "not every tick")
now = now + 3 tick()
check(#sent == cnt + 1, "again after 3 s")
b._p["Sitting?"] = false tick()
check(last() == "host|EMOSIT|0", "getting up announced")
b.cur = nil
check(E._t.do_emote("sit") and b._p["Sitting?"] == true and b.mode == 0 and b.cur, "sit from the wheel without the game's function: the same steps")
check(E._t.do_emote("read") == false, "no other emote while sitting")
check(E._t.do_emote("sit") and b._p["Sitting?"] == false and b.mode == 1 and not b.cur, "again: gets up, walks")

a, b, c, pb = world("host")
H.EMOSIT({ "1" }, pb) tick()
local mesh = b._p.Mesh
check(b.cur and b.cur._n == "Chr_SittingFloor_Montage" and mesh._p.bOnlyAllowAutonomousTickPose == false, "host: the client's copy sits and moves its pose")
check(last() == "pcC|EMOSIT|2|1", "told to the other client")
now = now + 1 H.EMOSIT({ "0" }, pb) tick()
check(not b.cur and mesh._p.bOnlyAllowAutonomousTickPose == true, "up again, the setting back")
now = now + 1 H.EMOSIT({ "1" }, pb) tick() now = now + 11 tick()
check(not b.cur, "nothing heard for 10 s: up")

print("5. a whole-body emote ends by walking; keys")
a, b, c = world("client")
E._t.do_emote("kneel") tick()
check(b.cur ~= nil and b.slot == "DefaultSlot", "kneel plays standing, the whole body")
b.v = 300 tick()
check(not b.cur and last() == "host|EMOTE|stop", "walking ends it for everyone")
b.v = 0 E._t.do_emote("read") E._t.do_emote("smoke")
check(b.guns[1].actor.part._p.bHiddenInGame and b.held == 1 and b.held_mesh._n == "SM_Prop_Cigarette_01", "one emote after another: the weapon stays hidden, a cigarette instead of the book")
b.v = 300 tick()
check(b.cur ~= nil, "smoking goes on while walking")
b._p["Sprinting?"] = true tick()
check(not b.cur and last() == "host|EMOTE|stop", "sprinting ends it")
check(not b.guns[1].actor.part._p.bHiddenInGame, "the weapon is back")
check(b.guns[1].actor.flash._p.bHiddenInGame, "... a part hidden before stays hidden")
b._p["Sprinting?"] = nil
E._t.do_emote("smoke") E._t.do_emote("smoke")
check(not b.cur and last() == "host|EMOTE|stop", "chosen again: ended")
E._t.do_emote("drink") tick() cnt0 = #sent
b.cur = nil now = now + 3 tick()
check(b.held == 0 and #sent == cnt0, "drink ends by itself, no message, the bottle goes")
b.cur = obj("Chr_Reload_Montage")
check(E._t.do_emote("drink") == false and b.cur, "not over an animation of the game")
b.cur = nil
b.v, b.cur = 0, nil
-- a digit as printed on the key, a letter typed with the Russian layout
do local u = require("sdc_util")
    check(u.key_name("5") == "Five" and u.key_name(" п ") == "G" and u.key_name("П") == "G" and u.key_name("ь") == "M", "5 is Five, Russian letters are their keys")
    check(u.key_name("G") == "G" and u.key_name("F7") == "F7" and u.key_name("Enter") == "Enter" and u.key_name("") == "" and u.key_name(nil) == "", "names stay") end
CFG.chat_key = "g" tick() frame(false) frame(true)
check(not E.is_open(), "chat_key = G: the wheel is off")
CFG.chat_key = "Enter" CFG.emote_wheel = false tick() frame(false) frame(true)
check(not E.is_open() and not E.frame_wanted(), "emote_wheel off")

print(string.format("%d checks, %d failed", n, fails))
os.exit(fails == 0 and 0 or 1)
