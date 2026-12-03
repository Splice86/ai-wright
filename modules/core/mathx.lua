-- Scalar and 2D vector math for program code.
--
-- Vectors are two numbers, not a table: `local x, y = mathx.normalize(dx, dy)`. Nothing here
-- allocates, so it is safe in the hottest loop, and nothing here keeps state.
--
--   local mathx = require("modules.core.mathx")
--   speed = mathx.approach(speed, target, accel * dt)
--   x, y = mathx.move_toward(x, y, tx, ty, speed * dt)
--   zoom = mathx.damp(zoom, wanted, 8, dt)          -- same feel at any frame rate
--   turn = mathx.angle_diff(facing, mathx.angle(tx - x, ty - y))
--
-- Boundaries: pure functions, no love.*, no module state. Angles are radians; 0 points
-- along +x and angles grow towards +y (clockwise on a y-down screen).
local mathx = {}

local floor, sqrt, abs, min, max = math.floor, math.sqrt, math.abs, math.min, math.max
local sin, cos, atan2, exp, pi = math.sin, math.cos, math.atan2, math.exp, math.pi

mathx.TAU = pi * 2

--- `value` kept within low..high.
function mathx.clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

--- -1, 0 or 1.
function mathx.sign(value)
  if value > 0 then return 1 end
  if value < 0 then return -1 end
  return 0
end

--- Round to the nearest integer, or to the nearest multiple of `step`.
function mathx.round(value, step)
  if step and step ~= 0 then return floor(value / step + 0.5) * step end
  return floor(value + 0.5)
end

--- From a to b by t: 0 gives a, 1 gives b. Not clamped.
function mathx.lerp(a, b, t)
  return a + (b - a) * t
end

--- Where `value` sits between a and b: 0 at a, 1 at b. Not clamped.
function mathx.inverse_lerp(a, b, value)
  if a == b then return 0 end
  return (value - a) / (b - a)
end

--- Map `value` from the range a..b to the range c..d. `clamped` keeps it inside c..d.
function mathx.remap(value, a, b, c, d, clamped)
  local t = mathx.inverse_lerp(a, b, value)
  if clamped then t = mathx.clamp(t, 0, 1) end
  return c + (d - c) * t
end

--- 0 below a, 1 above b, a smooth S-curve between.
function mathx.smoothstep(a, b, value)
  local t = mathx.clamp(mathx.inverse_lerp(a, b, value), 0, 1)
  return t * t * (3 - 2 * t)
end

--- Move `current` towards `target` by at most `delta`, without overshooting.
function mathx.approach(current, target, delta)
  if current < target then return min(current + delta, target) end
  return max(current - delta, target)
end

--- Exponential smoothing that does not depend on the frame rate: `rate` is how fast the
--- gap closes per second (8 is snappy, 2 is lazy).
function mathx.damp(current, target, rate, dt)
  return target + (current - target) * exp(-rate * dt)
end

--- Wrap `value` into [low, high): mathx.wrap(370, 0, 360) == 10.
function mathx.wrap(value, low, high)
  local span = high - low
  if span == 0 then return low end
  return low + (value - low) % span
end

-- -- vectors as two numbers --------------------------------------------------

--- Vectors as two loose numbers: length, squared length (cheaper, for comparing), distance,
--- squared distance, dot product, and the cross product (its sign says which side of the
--- first vector the second is on).
function mathx.length(x, y) return sqrt(x * x + y * y) end
function mathx.length2(x, y) return x * x + y * y end
function mathx.distance(x1, y1, x2, y2) return sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) end
function mathx.distance2(x1, y1, x2, y2) return (x2 - x1) ^ 2 + (y2 - y1) ^ 2 end
function mathx.dot(x1, y1, x2, y2) return x1 * x2 + y1 * y2 end
function mathx.cross(x1, y1, x2, y2) return x1 * y2 - y1 * x2 end

--- Unit vector and the original length. A zero vector stays zero.
function mathx.normalize(x, y)
  local length = sqrt(x * x + y * y)
  if length == 0 then return 0, 0, 0 end
  return x / length, y / length, length
end

--- The same direction, no longer than `limit`.
function mathx.limit(x, y, limit)
  local length2 = x * x + y * y
  if length2 <= limit * limit or length2 == 0 then return x, y end
  local scale = limit / sqrt(length2)
  return x * scale, y * scale
end

--- A vector turned by `angle` radians: x, y.
function mathx.rotate(x, y, angle)
  local c, s = cos(angle), sin(angle)
  return x * c - y * s, x * s + y * c
end

--- The vector turned a quarter turn (towards +y from +x).
function mathx.perpendicular(x, y) return -y, x end

--- Direction of a vector, in radians.
function mathx.angle(x, y) return atan2(y, x) end

--- A vector `length` long (default 1) pointing along `angle`: x, y.
function mathx.from_angle(angle, length)
  length = length or 1
  return cos(angle) * length, sin(angle) * length
end

--- The shortest signed turn from angle `a` to angle `b`, in (-pi, pi].
function mathx.angle_diff(a, b)
  local diff = (b - a) % mathx.TAU
  if diff > pi then diff = diff - mathx.TAU end
  return diff
end

--- From angle a to angle b by t, the short way round.
function mathx.angle_lerp(a, b, t)
  return a + mathx.angle_diff(a, b) * t
end

--- Turn from `current` towards `target` by at most `delta` radians, the short way round.
function mathx.angle_approach(current, target, delta)
  local diff = mathx.angle_diff(current, target)
  if abs(diff) <= delta then return target end
  return current + (diff > 0 and delta or -delta)
end

--- Step a point towards a target by at most `delta`. Returns x, y, arrived.
function mathx.move_toward(x, y, tx, ty, delta)
  local dx, dy = tx - x, ty - y
  local distance = sqrt(dx * dx + dy * dy)
  if distance <= delta or distance == 0 then return tx, ty, true end
  return x + dx / distance * delta, y + dy / distance * delta, false
end

return mathx
