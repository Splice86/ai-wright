-- Steering: where a moving thing wants to go next, as plain arithmetic.
--
-- Each function answers one question ("how do I reach that point?", "how do I keep clear
-- of my neighbours?") with a desired velocity or a push. Add the answers with weights,
-- limit the result, and you have movement that looks intentional without a path search
-- per unit.
--
--   local steer = require("modules.core.steer")
--   local wx, wy = steer.arrive(unit.x, unit.y, goal.x, goal.y, unit.speed, 48)   -- towards the goal, slowing in
--   local sx, sy = steer.separation(unit.x, unit.y, neighbours, 24)              -- away from the crowd
--   unit.vx, unit.vy = steer.apply(unit.vx, unit.vy, wx + sx * 60, wy + sy * 60, unit.accel, unit.speed, dt)
--
-- `neighbours` is a list of `{ x, y }` (and `vx, vy` for alignment): get it from
-- `modules.core.spatial`. For long routes around walls, follow a `pathfind` path or a
-- distance field and use these for the last few steps and for keeping units apart.
--
-- Boundaries: pure functions, no love.*, no state, nothing allocated. Vectors are two
-- numbers. The only randomness (`wander`) comes from the RNG you pass.
local steer = {}

local sqrt = math.sqrt

--- Desired velocity straight at a target, at full speed. Zero when already there.
function steer.seek(x, y, tx, ty, speed)
  local dx, dy = tx - x, ty - y
  local distance = sqrt(dx * dx + dy * dy)
  if distance == 0 then return 0, 0 end
  return dx / distance * speed, dy / distance * speed
end

--- Desired velocity straight away from a point. With `panic`, zero beyond that distance.
function steer.flee(x, y, tx, ty, speed, panic)
  local dx, dy = x - tx, y - ty
  local distance = sqrt(dx * dx + dy * dy)
  if distance == 0 then return speed, 0 end
  if panic and distance > panic then return 0, 0 end
  return dx / distance * speed, dy / distance * speed
end

--- Like `seek`, but slowing down inside `slow_radius` so it stops on the target instead of
--- orbiting it.
function steer.arrive(x, y, tx, ty, speed, slow_radius)
  local dx, dy = tx - x, ty - y
  local distance = sqrt(dx * dx + dy * dy)
  if distance == 0 then return 0, 0 end
  local wanted = speed
  if slow_radius and slow_radius > 0 and distance < slow_radius then wanted = speed * distance / slow_radius end
  return dx / distance * wanted, dy / distance * wanted
end

--- Seek the place a moving target will be. `lead` caps how far ahead to look, in seconds.
function steer.pursue(x, y, tx, ty, tvx, tvy, speed, lead)
  local distance = sqrt((tx - x) ^ 2 + (ty - y) ^ 2)
  local ahead = speed > 0 and distance / speed or 0
  if lead and ahead > lead then ahead = lead end
  return steer.seek(x, y, tx + tvx * ahead, ty + tvy * ahead, speed)
end

--- Flee the place a moving threat will be.
function steer.evade(x, y, tx, ty, tvx, tvy, speed, lead)
  local distance = sqrt((tx - x) ^ 2 + (ty - y) ^ 2)
  local ahead = speed > 0 and distance / speed or 0
  if lead and ahead > lead then ahead = lead end
  return steer.flee(x, y, tx + tvx * ahead, ty + tvy * ahead, speed)
end

--- A push away from neighbours closer than `radius`: stronger the closer they are.
--- Returns a vector of length 0..1 (per neighbour, summed): scale it by a weight.
function steer.separation(x, y, neighbours, radius)
  local px, py = 0, 0
  for index = 1, #neighbours do
    local other = neighbours[index]
    local dx, dy = x - other.x, y - other.y
    local distance = sqrt(dx * dx + dy * dy)
    if distance > 0 and distance < radius then
      local strength = (radius - distance) / radius
      px, py = px + dx / distance * strength, py + dy / distance * strength
    end
  end
  return px, py
end

--- Desired velocity towards the middle of the neighbours within `radius`.
function steer.cohesion(x, y, neighbours, radius, speed)
  local sx, sy, count = 0, 0, 0
  for index = 1, #neighbours do
    local other = neighbours[index]
    if (other.x - x) ^ 2 + (other.y - y) ^ 2 <= radius * radius then
      sx, sy, count = sx + other.x, sy + other.y, count + 1
    end
  end
  if count == 0 then return 0, 0 end
  return steer.seek(x, y, sx / count, sy / count, speed)
end

--- The average velocity of the neighbours within `radius` (they need `vx`, `vy`).
function steer.alignment(x, y, neighbours, radius)
  local sx, sy, count = 0, 0, 0
  for index = 1, #neighbours do
    local other = neighbours[index]
    if (other.x - x) ^ 2 + (other.y - y) ^ 2 <= radius * radius then
      sx, sy, count = sx + (other.vx or 0), sy + (other.vy or 0), count + 1
    end
  end
  if count == 0 then return 0, 0 end
  return sx / count, sy / count
end

--- A push sideways out of the way of round obstacles `{ x, y, radius }` that lie within
--- `look` units along the current heading. Returns a vector of length 0..1.
function steer.avoid(x, y, vx, vy, obstacles, look, body_radius)
  local speed = sqrt(vx * vx + vy * vy)
  if speed == 0 then return 0, 0 end
  local hx, hy = vx / speed, vy / speed
  local best, best_along = nil, look
  for index = 1, #obstacles do
    local obstacle = obstacles[index]
    local dx, dy = obstacle.x - x, obstacle.y - y
    local along = dx * hx + dy * hy
    if along > 0 and along < best_along then
      local side = dx * -hy + dy * hx
      if math.abs(side) < obstacle.radius + (body_radius or 0) then best, best_along = obstacle, along end
    end
  end
  if not best then return 0, 0 end
  local side = (best.x - x) * -hy + (best.y - y) * hx
  local direction = side >= 0 and -1 or 1                    -- steer to the side the obstacle is not on
  local strength = 1 - best_along / look
  return -hy * direction * strength, hx * direction * strength
end

--- A slowly turning heading for idle roaming. `state` is a table you keep per wanderer
--- (it holds one number, `angle`); `rng` is a `modules.core.rng` stream.
function steer.wander(state, rng, speed, jitter, dt)
  state.angle = (state.angle or rng:angle()) + rng:range(-1, 1) * (jitter or 2) * dt
  return math.cos(state.angle) * speed, math.sin(state.angle) * speed
end

--- Turn a desired velocity into the new velocity: accelerate towards it by at most
--- `max_accel * dt`, and never exceed `max_speed`.
function steer.apply(vx, vy, wanted_x, wanted_y, max_accel, max_speed, dt)
  local dx, dy = wanted_x - vx, wanted_y - vy
  local change = sqrt(dx * dx + dy * dy)
  local limit = max_accel * dt
  if change > limit and change > 0 then dx, dy = dx / change * limit, dy / change * limit end
  vx, vy = vx + dx, vy + dy
  local speed = sqrt(vx * vx + vy * vy)
  if max_speed and speed > max_speed then vx, vy = vx / speed * max_speed, vy / speed * max_speed end
  return vx, vy
end

return steer
