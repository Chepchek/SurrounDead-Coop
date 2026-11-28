-- Mock harness: sdc_swim (a client's own water check): entering and leaving the water, OnRep only on a
-- change (it sends server RPCs on a client), the float, the volume flag, who is left alone.
-- usage: lua mock_swim.lua <scripts dir>
local dir = arg[1]
package.path = dir .. "/?.lua;" .. package.path

local fails, checks = 0, 0
local function check(cond, what)
  checks = checks + 1
  if cond then print("  ok   " .. what) else print("  FAIL " .. what); fails = fails + 1 end
end
local function near(a, b, eps) return a and b and math.abs(a - b) <= (eps or 0.01) end

local logs = {}
local log = setmetatable({}, { __index = function(_, k)
  return function(a, b, ...)
    local ok, s = pcall(string.format, k == "err_throttled" and b or a, ...)
    logs[#logs + 1] = k .. ": " .. tostring(ok and s or a)
  end
end })
local cfgv = {}

-- the world: one water surface and the shared default physics volume
local water = -1000
local volume = { bWaterVolume = false }
local onrep = 0

local function make_pawn(name)
  local p = { name = name, loc = { X = 0, Y = 0, Z = 96 }, ["PlayerDead?"] = false, ["InVehicle?"] = false,
    NoClipEnabled = false, ["ClimbingLadder?"] = false }
  p.CapsuleComponent = { CapsuleHalfHeight = 96 }
  p.CharacterMovement = { MovementMode = 1,
    GetPhysicsVolume = function() return volume end,
    SetMovementMode = function(self, m) self.MovementMode = m end }
  local comp = { ["IsSwimming?"] = false, ["InWater?"] = false }
  comp["OnRep_IsSwimming?"] = function(self)
    onrep = onrep + 1
    local pl = self.Player
    if not pl then return end   -- as in the game: nothing without BaseComponent.Player
    if self["IsSwimming?"] then
      volume.bWaterVolume = true
      pl.CharacterMovement.MovementMode = 4
    else
      volume.bWaterVolume = false
      if pl.CharacterMovement.MovementMode ~= 3 then pl.CharacterMovement.MovementMode = 1 end
    end
  end
  p.SwimmingComponent = comp
  p.K2_SetActorLocation = function(self, v) self.loc = { X = v.X, Y = v.Y, Z = v.Z } end
  return p
end

local pawn = make_pawn("P1")
local traces = {}
local ue
ue = {
  local_pawn = function() return pawn end,
  class_name = function() return "BP_PlayerCharacter_C" end,
  name = function(o) return o.name end,
  valid = function(o) return o ~= nil end,
  prop = function(o, k) return o[k] end,
  set_prop = function(o, k, v) o[k] = v; return true end,
  location = function(o) return { X = o.loc.X, Y = o.loc.Y, Z = o.loc.Z } end,
  vec = function(v) return v end,
  try = function(fn, ...) local ok, r = pcall(fn, ...) if ok then return r end end,
  ksl = function()
    return { LineTraceSingle = function(_, _, from, to, channel, _, _, _, hit)
      traces[#traces + 1] = { from = from, to = to, channel = channel }
      if water < to.Z then return false end
      local at = math.min(water, from.Z)
      hit.Distance = from.Z - at
      hit.ImpactPoint = { X = from.X, Y = from.Y, Z = at }
      return true
    end }
  end,
}
package.loaded["sdc_log"] = log
package.loaded["sdc_ue"] = ue
package.loaded["sdc_config"] = { get = function(k) return cfgv[k] end }

local T = 100
os.clock = function() return T end
local M = require("sdc_swim")
local S = { role = "client" }
M.install(S)

local function frames(n, dt)
  for _ = 1, n do
    T = T + (dt or 0.016)
    if M.frame_wanted() then M.frame_tick() else M.tick() end
  end
end
-- the surface so that the character's depth is `d` (capsule bottom = Z - 96)
local function depth_to(d) water = pawn.loc.Z - 96 + 164 * d end

print("A. dry land:")
frames(5)
check(not M.is_swimming() and not M.frame_wanted() and onrep == 0 and volume.bWaterVolume == false, "A1: nothing happens, no frame work")
check(traces[1].channel == 9 and near(traces[1].from.Z - traces[1].to.Z, 164) and near(traces[1].to.Z, 0), "A2: the game's water trace (channel 9, 164 above the capsule bottom)")

print("B. shallow water:")
depth_to(0.4)
frames(5)
check(M.frame_wanted() and not M.is_swimming() and onrep == 0, "B1: near water: checked every frame, no swimming below 0.65")

print("C. deep water:")
depth_to(0.8)
frames(1)
local comp = pawn.SwimmingComponent
check(M.is_swimming() and comp.Player == pawn and comp["IsSwimming?"] == true, "C1: swimming, BaseComponent.Player filled in")
check(onrep == 1 and pawn.CharacterMovement.MovementMode == 4 and volume.bWaterVolume == true, "C2: the game's OnRep once: mode swimming, water volume")
frames(300)
check(onrep == 1, "C3: 300 more frames: OnRep not called again (it sends server RPCs on a client)")

print("D. float:")
pawn.loc.Z = 96; M.reset(); pawn.CharacterMovement.MovementMode = 1; onrep = 0
water = pawn.loc.Z - 96 + 164 * 0.9           -- surface 51.6 above the centre minus 30 = 21.6 above
frames(1, 0.1)
local z0 = pawn.loc.Z
frames(20, 0.1)
check(near(pawn.loc.Z, z0, 0.01), "D1: below the float height: not lifted")
water = pawn.loc.Z - 96 + 164 * 0.66          -- the character is high above the surface - 30
local target = water - 30
local before = pawn.loc.Z
frames(1, 0.02)
check(near(before - pawn.loc.Z, 5, 0.2), "D2: brought down at 250 per second")
frames(1, 5)
check(before - pawn.loc.Z <= 5 + 25 + 0.2, "D3: one long frame moves at most a tenth of a second worth")

print("E. taken away between changes:")
pawn.loc.Z = 96; depth_to(0.8); frames(2)
local n = onrep
pawn.CharacterMovement.MovementMode = 1; volume.bWaterVolume = false; comp["IsSwimming?"] = false
depth_to(0.8); frames(1)
check(pawn.CharacterMovement.MovementMode == 4 and volume.bWaterVolume == true and comp["IsSwimming?"] == true and onrep == n,
  "E1: walking / dry volume / a late value are put back without OnRep")
pawn.CharacterMovement.MovementMode = 0; depth_to(0.8); frames(1)
check(pawn.CharacterMovement.MovementMode == 0, "E2: a disabled mode (knockdown, hard landing) is left alone")
pawn.CharacterMovement.MovementMode = 5; depth_to(0.8); frames(1)
check(pawn.CharacterMovement.MovementMode == 5, "E3: flying is left alone")
pawn.CharacterMovement.MovementMode = 3; depth_to(0.8); frames(1)
check(pawn.CharacterMovement.MovementMode == 4, "E4: falling in deep water becomes swimming")

print("F. leaving:")
n = onrep
water = -1000
frames(1)
check(not M.is_swimming() and onrep == n + 1 and volume.bWaterVolume == false and pawn.CharacterMovement.MovementMode == 1,
  "F1: OnRep once, volume dry, walking")
frames(3)
check(not M.frame_wanted() and onrep == n + 1, "F2: no frame work on land")
comp["IsSwimming?"] = true; volume.bWaterVolume = true; pawn.CharacterMovement.MovementMode = 4
frames(2)
check(comp["IsSwimming?"] == false and volume.bWaterVolume == false and pawn.CharacterMovement.MovementMode == 1,
  "F3: a late 'swimming' from the host after leaving is undone")

print("G. ladder:")
depth_to(0.9); pawn["ClimbingLadder?"] = true; n = onrep; frames(3)
check(not M.is_swimming() and onrep == n and volume.bWaterVolume == false, "G1: no swimming on a ladder")
pawn["ClimbingLadder?"] = false; depth_to(0.9); frames(1)
check(M.is_swimming(), "G2: off the ladder: swimming")

print("H. dead / seated:")
for _, flag in ipairs({ "PlayerDead?", "InVehicle?", "NoClipEnabled" }) do
  pawn.loc.Z = 96; depth_to(0.9); frames(2)
  check(M.is_swimming(), "H: swimming before " .. flag)
  n = onrep; pawn[flag] = true; frames(1)
  check(not M.is_swimming() and onrep == n and volume.bWaterVolume == false and comp["IsSwimming?"] == false,
    "H: " .. flag .. ": left without OnRep, volume dry")
  frames(5)
  check(not M.is_swimming() and onrep == n, "H: " .. flag .. ": stays out")
  pawn[flag] = false
end

print("I. a new character while in water:")
pawn.loc.Z = 96; depth_to(0.9); frames(2)
check(M.is_swimming() and volume.bWaterVolume, "I1: swimming")
pawn = make_pawn("P2"); water = -1000; frames(2)
check(not M.is_swimming() and volume.bWaterVolume == false, "I2: the shared water volume is dry again")

print("J. off / not a client:")
cfgv.client_swimming = false; depth_to(0.9); n = onrep; frames(10)
check(not M.is_swimming() and onrep == n and volume.bWaterVolume == false, "J1: client_swimming = false: nothing")
cfgv.client_swimming = nil; frames(2)
check(M.is_swimming(), "J2: on again: swimming")
cfgv.client_swimming = false; frames(1)
check(not M.is_swimming() and volume.bWaterVolume == false, "J3: switched off in the water: dropped")
cfgv.client_swimming = true; frames(2); S.role = "none"; frames(2)
check(not M.is_swimming() and volume.bWaterVolume == false and not M.frame_wanted(), "J4: session left in the water: dropped")
S.role = "host"; n = onrep; traces = {}; frames(5)
check(onrep == n and #traces == 0 and volume.bWaterVolume == false and not M.frame_wanted(), "J5: the host: no check of its own, nothing to watch on dry volume")

print("H2. the host while a client's water keeps the world's flag set:")
local hcmc, hcomp = pawn.CharacterMovement, pawn.SwimmingComponent
volume.bWaterVolume = true; hcmc.MovementMode = 1; hcomp["IsSwimming?"] = false; frames(2)
check(M.frame_wanted() and hcmc.MovementMode == 1, "H2a: flag set: watched every frame, a walking host left alone")
hcmc.MovementMode = 4; frames(1)
check(hcmc.MovementMode == 1 and volume.bWaterVolume == true and onrep == n,
  "H2b: landed into swimming on dry ground: walking again, the client's flag left as it is")
hcmc.MovementMode = 3; frames(1)
check(hcmc.MovementMode == 3, "H2c: a jump is left alone")
hcomp["IsSwimming?"] = true; hcmc.MovementMode = 4; frames(3)
check(hcmc.MovementMode == 4, "H2d: the host really swims (its own check says so): left alone")
hcomp["IsSwimming?"] = false; cfgv.client_swimming = false; frames(3)
check(hcmc.MovementMode == 4 and not M.frame_wanted(), "H2e: client_swimming = false: nothing")
cfgv.client_swimming = nil; pawn["PlayerDead?"] = true; frames(3)
check(hcmc.MovementMode == 4, "H2f: a dead host is left alone")
pawn["PlayerDead?"] = false; volume.bWaterVolume = false; frames(3)
check(hcmc.MovementMode == 4 and not M.frame_wanted(), "H2g: no flag: not the mod's case, no frame work")
hcmc.MovementMode = 1

print("K. underwater:")
S.role = "client"; M.reset(); pawn.loc.Z = -500; water = 0; frames(3)
local z = pawn.loc.Z
frames(10)
check(M.is_swimming() and near(pawn.loc.Z, z), "K1: under the surface: swimming, not moved")
check(M.status_line():find("swimming=true", 1, true) ~= nil, "K2: status line")

print(string.format("\n%d checks, %d failed", checks, fails))
if fails == 0 then print("ALL OK") end
