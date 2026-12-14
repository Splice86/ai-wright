-- fx.jitter: the shake a wobbling bass puts on a picture. Guide: docs/FX.md.
--
--   local Jitter = require("modules.fx.jitter")
--   local jitter = Jitter.new(rng)
--   jitter:step(dt, wobble, strength)   -- wobble 0..1 from beat.detector; strength scales the shake (default 1)
--   jitter.shift     -1..1  jumps forward, then back, then forward... along the way the animation advances
--   jitter.x, jitter.y  -1..1  a random kick sideways
--   jitter.flicker   0.25..1  a brightness multiplier that drops in and out
--
-- It re-rolls 30 times a second, so it jumps rather than glides. With no wobble it rests at
-- shift 0, x 0, y 0, flicker 1, so it can always be applied.
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Jitter = {}
Jitter.__index = Jitter

Jitter.RATE = 30    -- re-rolls per second

function Jitter.new(rng)
  return setmetatable({ rng = assert(rng), clock = 0, shift = 0, x = 0, y = 0, flicker = 1, sign = 1 }, Jitter)
end

function Jitter:step(dt, wobble, strength)
  local w = math.max(0, math.min(1, wobble or 0))
  local amp = w * (strength or 1)
  self.clock = self.clock + dt
  local period = 1 / Jitter.RATE
  if self.clock < period then return self end
  self.clock = self.clock % period
  if amp < 0.02 then
    self.shift, self.x, self.y, self.flicker = 0, 0, 0, 1
    return self
  end
  local rng = self.rng
  self.sign = -self.sign
  self.shift = self.sign * rng:range(0.4, 1) * amp
  self.x, self.y = rng:range(-1, 1) * amp, rng:range(-1, 1) * amp
  self.flicker = 1 - math.min(1, amp) * rng:range(0, 0.75)
  return self
end

return Jitter
