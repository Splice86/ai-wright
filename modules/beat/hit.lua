-- beat.hit: a hand-played kick. Tap a key for one extra-hard hit; hold it and it repeats as a strobe. Guide: docs/BEAT.md.
--
--   local Hit = require("modules.beat.hit")
--   local hit = Hit.new()
--   -- each frame, after the detector:
--   local landed = hit:update(dt, down, heard, { power = 1 })   -- down: is the key held now; heard is changed in place
--   hit.burst      1 on a hit, gone in 0.4 s
--   hit.hold       0..1, rises while held past HOLD_AFTER, falls after release
--   hit.held       seconds held past HOLD_AFTER (0 otherwise): the clock for fx.looks
--   hit.count      hits so far (its parity makes a blink)
--
-- A landed hit sets heard.beat and heard.strength = 1, so everything that already reacts to kicks reacts to it. While
-- the hit dies away it also raises heard.energy, heard.level and (held) heard.wobble, scaled by `power` (0 leaves them).
--
-- A held key strobes RATE times a second. Flashing at that rate can trigger seizures in people with photosensitive
-- epilepsy: offer a setting that turns it off (power = 0 does not stop the beats; pass down = false to do that).
--
-- Boundaries: pure Lua.
local Hit = {}
Hit.__index = Hit

Hit.HOLD_AFTER = 0.3      -- seconds down before it starts repeating
Hit.RATE = 9              -- repeats per second

function Hit.new()
  return setmetatable({ burst = 0, hold = 0, held = 0, env = 0, count = 0, down = false, time = 0, gap = 0 }, Hit)
end

function Hit:update(dt, down, heard, opts)
  local power = opts and opts.power or 1
  local landed = false
  if down then
    if not self.down then
      landed, self.time, self.gap = true, 0, 0
    end
    self.time = self.time + dt
    if self.time > Hit.HOLD_AFTER then
      self.gap = self.gap + dt
      if self.gap >= 1 / Hit.RATE then landed, self.gap = true, 0 end
    end
  else
    self.time = 0
  end
  self.down = down and true or false
  local holding = self.down and self.time > Hit.HOLD_AFTER
  self.held = holding and (self.time - Hit.HOLD_AFTER) or 0
  self.hold = holding and math.min(1, self.hold + dt * 4) or math.max(0, self.hold - dt * 3)
  self.burst = math.max(0, self.burst - dt / 0.4)
  self.env = math.max(0, self.env - dt / 0.3)
  if landed then
    self.burst, self.env = 1, 1
    self.count = self.count + 1
    heard.beat, heard.strength = true, 1
  end
  if power > 0 then
    heard.energy = math.max(heard.energy or 0, self.env * math.min(1, 0.6 + 0.4 * power))
    heard.level = math.max(heard.level or 0, self.env * 0.8)
    heard.wobble = math.max(heard.wobble or 0, self.hold * 0.9 * math.min(1, power))
  end
  return landed
end

return Hit
