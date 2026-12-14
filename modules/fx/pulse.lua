-- fx.pulse: shockwave rings, spin, flash and symmetry steps that dress a bass kick. Guide: docs/FX.md.
--
--   local Pulse = require("modules.fx.pulse")
--   local pulse = Pulse.new(rng)
--   pulse:update(dt, heard)       -- heard: { beat, strength, energy } from beat.detector
--
--   pulse.rings     expanding shockwaves: { r, age, strength }  r in 0..~1.6 (fractions of the screen height), age 0..1
--   pulse.spin      the picture's roll in radians: every kick gives it a push, alternating left and right
--   pulse.flash     0..1, a flash from only the hard kicks (strength over 0.7); dies in about a tenth of a second
--   pulse.symmetry  1, 2 or 4 mirrored copies, stepping on every fourth kick
--   pulse.kicks     kicks counted
--
-- Boundaries: pure Lua. The rng is only used to vary each ring a little.
local Pulse = {}
Pulse.__index = Pulse

Pulse.MAX_RINGS = 8
Pulse.RING_LIFE = 0.9          -- seconds a shockwave lasts
Pulse.SYMMETRIES = { 1, 2, 4 }
Pulse.HARD = 0.7               -- a kick this strong also flashes

function Pulse.new(rng)
  return setmetatable({ rng = assert(rng), rings = {}, spin = 0, turn = 0, flash = 0, kicks = 0, symmetry = 1, side = 1 }, Pulse)
end

function Pulse:update(dt, heard)
  heard = heard or {}
  if heard.beat then
    local strength = math.max(0, math.min(1, heard.strength or 0))
    self.kicks = self.kicks + 1
    if #self.rings >= Pulse.MAX_RINGS then table.remove(self.rings, 1) end
    self.rings[#self.rings + 1] = { r = 0.02, age = 0, strength = strength, speed = (0.9 + 1.3 * strength) * self.rng:range(0.9, 1.1) }
    self.side = -self.side
    self.turn = self.turn + self.side * (0.5 + 1.5 * strength)
    if strength >= Pulse.HARD then self.flash = math.max(self.flash, strength) end
    if self.kicks % 4 == 0 then
      local at = 1
      for i, n in ipairs(Pulse.SYMMETRIES) do if n == self.symmetry then at = i end end
      self.symmetry = Pulse.SYMMETRIES[at % #Pulse.SYMMETRIES + 1]
    end
  end
  local alive = {}
  for _, ring in ipairs(self.rings) do
    ring.age = ring.age + dt / Pulse.RING_LIFE
    ring.r = ring.r + ring.speed * dt
    if ring.age < 1 then alive[#alive + 1] = ring end
  end
  self.rings = alive
  self.spin = self.spin + self.turn * dt
  self.turn = self.turn * math.exp(-dt / 0.9)
  self.flash = self.flash * math.exp(-dt / 0.1)
  return self
end

return Pulse
