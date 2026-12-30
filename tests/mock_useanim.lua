-- sdc_useanim: another player's eating / healing animation (fake engine).
-- usage: lua mock_useanim.lua <scripts dir>
package.path = arg[1] .. "/?.lua;" .. package.path
local now, fails = 100, 0
os.clock = function() return now end
FName = function(v) return v end
local function check(c, what) print((c and "  ok   " or "  FAIL ") .. what); if not c then fails = fails + 1 end end
local n = 0
local function obj(class, path)
    n = n + 1
    local id = n
    return { _valid = true, _class = class, _path = path or (class .. n), GetAddress = function() return id end }
end
local function P(v) return { get = function() return v end } end

local MED = obj("JigsawItem_DataAsset_C", "/Game/DA_SmallMedkit.DA_SmallMedkit")
local MONT = obj("AnimMontage", "/Game/Chr_MedKit_Montage.Chr_MedKit_Montage")
local BOOK = obj("StaticMesh", "/Game/SM_Book.SM_Book")
MED.ConsumeMontage = MONT
local KIT = obj("StaticMesh", "/Game/SM_Kit.SM_Kit")
MED.StaticMeshToInspect, MED.HeldItemHand = KIT, "ItemKit_HandL"
MED.OffsetHeldItemWhileUsing = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 1, Y = 2, Z = 3 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
local MEM = { [MED._path] = MED, [MONT._path] = MONT, [BOOK._path] = BOOK }
local hooks, sent, H, pose, by_id = {}, {}, {}, {}, {}
RegisterHook = function(p, fn) hooks[p:match("[^:]+$")] = fn end

package.preload["sdc_log"] = function() local f = function() end return { info = f, warn = f, err = f, err_throttled = function(_, m, ...) print(string.format(m, ...)) fails = fails + 1 end } end
package.preload["sdc_ue"] = function()
    local U = {}
    U.valid = function(o) return type(o) == "table" and o._valid == true end
    U.try = function(f) local ok, v = pcall(f) if ok then return v end end
    U.prop = function(o, k) if U.valid(o) then return o[k] end end
    U.str = function(v) return v or "" end
    U.path = function(o) return o._path end
    U.short, U.class_name = U.path, function(o) return o._class end
    U.find_object = function() return {} end
    U.loaded_asset = function(p) return MEM[p] end
    U.location = function() return {} end
    U.pawn_of = function(pc) return pc.pawn end
    return U
end
package.preload["sdc_net"] = function()
    return { NOW = {}, on = function(k, f) H[k] = f end,
        send_to = function(pc, k, ...) sent[#sent + 1] = { to = pc, k = k, ... } end,
        send_to_host = function(k, ...) sent[#sent + 1] = { to = "host", k = k, ... } end }
end
package.preload["sdc_appearance"] = function() return { player_id = function(p) return p.id end } end
package.preload["sdc_ownsounds"] = function()
    return { pcs_near = function(pcs, _, _, ex) local o = {} for _, p in ipairs(pcs) do if p ~= ex then o[#o + 1] = p end end return o, 0 end }
end
package.preload["sdc_emotes"] = function()
    return { hold = function(p, mesh, e) p.held, p.hand, p.off = mesh, e.hand, e.off return { _valid = true, K2_DestroyComponent = function() p.held = nil end } end,
        free_pose = function(p, why, want) pose[p] = want and why or nil end, other_by_id = function(id) return by_id[id] end }
end

local function character(id, mine)
    local c = obj("BP_PlayerCharacter_C")
    c.id, c.plays, c.uses = id, 0, 0
    c.IsLocallyControlled = function() return mine end
    c.Mesh = obj("Mesh")
    c.Mesh.GetAnimInstance = function() return { Montage_IsActive = function(_, m) return c.cur == m end } end
    c.PlayUsingItemMontage = function(self, item, m, mesh)
        self.uses = self.uses + 1
        hooks.PlayUsingItemMontage(P(self), P(item), P(m), P(mesh))   -- the hook sees this call too
    end
    c.PlayAnimMontage = function(self, m, rate) self.plays, self.cur, self.rate = self.plays + 1, m, rate end
    return c
end

local U = require("sdc_useanim")
local S = { role = "client", remote_pcs = {} }
U.install(S)
U.tick()
check(hooks.PlayUsingItemMontage and hooks.OnConsumeConfirm_Event_0, "both ways of using an item are watched")

print("CLIENT uses")
local me = character(2, true)
me:PlayUsingItemMontage(MED, MONT, nil)
check(#sent == 1 and sent[1].to == "host" and sent[1][1] == MED._path and sent[1][2] == MONT._path and sent[1][3] == "", "told the host once")
local comp, slot = obj("Comp"), obj("Slot")
comp.GetOwner = function() return me end
slot.JigDataAsset = MED
hooks.OnConsumeConfirm_Event_0(P(comp), P(slot))
check(#sent == 2 and sent[2][2] == MONT._path, "an amount picked first: told too")
print("CLIENT sees")
local other = character(1, false)
by_id[1] = other
sent = {}
H.USEANIM({ "1", MED._path, MONT._path, BOOK._path })
check(other.plays == 1 and other.cur == MONT and other.held == BOOK, "the other one's animation with the item")
check(other.uses == 0, "not by the game's function: its sounds are a multicast")
check(#sent == 0, "not told back")
now = now + 1 U.tick()
check(other.held == BOOK, "while it plays the hand stays")
other.cur = nil U.tick()
check(other.held == nil and pose[other] == nil, "over or cut short: the hand is empty")
H.USEANIM({ "1", MED._path, "/Game/Other.Other", "" })
H.USEANIM({ "1", MED._path, MED._path, "" })
H.USEANIM({ "9", MED._path, MONT._path, "" })
check(other.plays == 1, "unknown animation, wrong kind, no such player: nothing")

print("HOST")
local a, b = { pawn = character(2, false) }, { pawn = character(3, false) }
a.GetAddress, b.GetAddress = function() return "a" end, function() return "b" end
S.role, S.remote_pcs, sent = "host", { a, b }, {}
H.USEANIM({ MED._path, MONT._path, "" }, a)
check(a.pawn.held == KIT and a.pawn.hand == "ItemKit_HandL" and a.pawn.off.Z == 3, "no other mesh named: the item's own, where the game holds it")
check(a.pawn.plays == 1 and pose[a.pawn] == "use", "the host sees the client's, its pose runs though it stands")
check(#sent == 1 and sent[1].to == b and sent[1][1] == "2", "passed to the others, not back")
H.USEANIM({ MED._path, MONT._path, "" }, a)
check(a.pawn.plays == 1, "a flood is dropped")
a.pawn["PlayerDead?"] = true now = now + 1
H.USEANIM({ MED._path, MONT._path, "" }, a)
check(a.pawn.plays == 1, "not on a dead one")
sent = {} now = now + 1
H.USEANIM({ "/Game/No.No", MONT._path, "" }, b)
check(#sent == 0 and b.pawn.plays == 0, "what does not play here is not passed on")
now = now + 1 H.USEANIM({ MED._path, MONT._path, "" }, b)
check(b.pawn.plays == 0, "... and nothing more from them for a while")
me:PlayUsingItemMontage(MED, MONT, nil)
check(#sent == 2, "the host's own goes to both clients")
S.role = "standalone" sent = {}
me:PlayUsingItemMontage(MED, MONT, nil)
check(#sent == 0, "single player: nothing")
print(fails == 0 and "ALL OK" or (fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
