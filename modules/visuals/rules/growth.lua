-- growth: how fast pipes grow, from the kick envelope.
--
--   local cells = Growth.cells(energy, dt, speed, pace)   -- how many cells to grow this frame
--
-- Growth follows the kick: between kicks the pipes creep slowly (IDLE_RATE), and a kick makes them rush.
-- `energy` is 0..1 from `rules.beat`; the rate is quadratic in it, so a hard kick is much
-- faster than a soft one and not only a little further. `speed` is the player's setting.
-- `pace` (from rules.beat) is how fast the kicks come: the envelope is shorter when they come
-- often, so the rate is multiplied by it to keep the growth per kick the same. Kicks on every beat
-- then rush and stop quickly, and half-time bass grows slowly and smoothly: half the speed, twice as long.
--
-- Boundaries: pure Lua.
local Growth = {}

Growth.MAX_RATE = 44    -- extra cells per second at energy 1 and speed 1
Growth.IDLE_RATE = 1.5  -- cells per second with no kick at all

function Growth.rate(energy, speed, pace)
  local e = math.max(0, math.min(1, energy or 0))
  return (Growth.IDLE_RATE + Growth.MAX_RATE * e * e * (pace or 1)) * (speed or 1)
end

function Growth.cells(energy, dt, speed, pace)
  return Growth.rate(energy, speed, pace) * dt
end

return Growth
