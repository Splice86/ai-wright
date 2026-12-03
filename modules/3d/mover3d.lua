-- mover3d: a character that walks, falls, jumps, slides along walls and climbs steps.
--
-- Movement is one pure function: a body, what the player (or the AI) wants this tick, the
-- time step, and something to trace against. The same call moves the player, the
-- monsters, a replay and a headless test, and the same inputs always give the same result.
--
--   local Mover = require("modules.3d.mover3d")
--   local body = Mover.new({ x = 2, y = 0, z = 3, radius = 0.35, height = 1.8 })
--
--   -- each fixed tick
--   Mover.step(body, { forward = 1, right = 0, yaw = yaw, jump = pressed }, dt, world)
--
--   camera:set_position(Mover.eye(body))
--   if body.landed > 8 then hurt(body.landed) end        -- how hard it hit the ground this tick
--
-- The body is a plain table of numbers (no methods), so it can be saved, sent to a worker
-- or kept across a reload as it is:
--
--   x, y, z          position of the *feet* (bottom centre of the box)
--   vx, vy, vz       velocity, metres per second
--   on_ground        standing on something walkable
--   landed           impact speed on the tick it lands, otherwise 0
--   eye_lag          how far the eyes still trail the feet after a step (see Mover.eye)
--   crouched, climbing, hanging     what it is doing, for the game and the animation
--   wall_x, wall_z   while climbing: which way the wall it holds faces
--   ground_id        the id of the solid underfoot (and ground_world: which member of a
--                    combined world), so a moving platform knows whom to carry
--   radius, height   the box: 2 * radius wide and deep, `height` tall
--   eye              eye height above the feet
--   speed, accel, friction, stop_speed, air_accel, gravity, jump_speed, step, slope
--
-- The input is a plain table too:
--
--   forward, right   -1..1 each: the wish to move, relative to `yaw`
--   yaw              which way "forward" is (`math3d` conventions: 0 faces -Z)
--   jump             true to jump when standing
--   fly, up          fly = true ignores gravity and moves where it looks; up is -1..1
--   pitch            used only when flying
--   crouch           true to duck: the body is `crouch_height` tall and slower, and it
--                    stays down under anything too low to stand up beneath
--   climb            true to take hold of a wall in front of it: then forward is up, back is
--                    down, right is along the wall, and jump pushes off. At the top it pulls
--                    itself over the edge. What may be climbed is the game's business: pass
--                    climb only when the surface ahead allows it.
--   hang             { x, y, z }: hold on to that point (a rope, a ledge, a hook). The body
--                    hangs below it and goes where it goes; let go and it keeps its swing.
--
-- `world` is anything with `world:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)` returning
-- fraction, nx, ny, nz, id, start_solid: a `modules.3d.collide3d` world, or your own
-- (a height field, a voxel grid). That is the only thing the mover knows about the level.
-- A world may also offer `world:unstick(x, y, z, hx, hy, hz) -> dx, dy, dz`, the push that
-- takes a body out of ground it has sunk into; `modules.3d.voxel` does.
--
-- And `world:revision()`, a number that changes whenever the ground does (`collide3d`,
-- `voxel`, `terrain3d` and `Voxel.combine` all have it). With it, a body standing still on
-- unchanged ground with nothing asked of it sleeps: its step costs nothing until an input
-- arrives, the ground changes or it is moved. Which bodies sleep is kept on the world
-- (`world.resting`), never in the body, so the body is the same data on any world and a
-- saved game continues exactly on a world built afresh.
--
-- What it does, in order: find the ground; apply friction and acceleration (on the ground)
-- or a little air control and gravity (off it); move, sliding along whatever it hits, up
-- to four surfaces a tick; if a wall stopped it, try again from one `step` higher, so
-- stairs and kerbs are walked up; follow the ground down a step or a slope instead of
-- hopping off it. On a slope too steep to stand on, pushing into the slope is ignored, so
-- the body slides down it instead of hanging there. A surface counts as ground when its normal's Y is at least `slope`
-- (0.7: about 45 degrees); anything steeper is a wall to slide down.
--
-- Tuning is per body and is data. The defaults feel like a quick first-person shooter.
--
-- Boundaries: pure Lua, no LÖVE, deterministic. Run it at a fixed step.
local Mover = {}

local sqrt, sin, cos, abs = math.sqrt, math.sin, math.cos, math.abs

Mover.DEFAULTS = {
  radius = 0.35, height = 1.8, eye = 1.62,
  speed = 6.5,            -- top walking speed, m/s
  accel = 10,             -- how quickly it reaches that speed (per second, times the speed)
  friction = 8,           -- how quickly it stops with no input
  stop_speed = 1.5,       -- below this, friction acts as if moving this fast: a crisp stop
  air_accel = 1.5,        -- control while airborne
  gravity = 22,           -- m/s^2: heavier than Earth, as games are
  jump_speed = 7.5,       -- m/s upwards: about 1.25 m with this gravity
  step = 0.5,             -- the tallest ledge walked up without jumping
  slope = 0.7,            -- minimum normal Y to stand on
  fly_speed = 9,
  crouch_height = 1.0,    -- how tall it is ducked
  crouch_speed = 0.45,    -- its speed ducked, as a share of walking speed
  climb_speed = 2.2,      -- m/s up, down and along a wall
  climb_reach = 0.45,     -- how far in front of it a wall can be to take hold of
  hang_below = 1.75,      -- how far its feet are below the point it hangs from
}

Mover.EYE_EASE = 14       -- how quickly the eyes catch up with the feet after a step, per second
local PROBE = 0.02        -- how far below the feet "standing on it" reaches
local BOUNCE = 1.001      -- push velocity a touch off a surface so it does not re-enter

--- A body at rest. `opts` sets the position (x, y, z are the feet) and overrides any
--- default (`Mover.DEFAULTS`).
function Mover.new(opts)
  opts = opts or {}
  local body = { x = opts.x or 0, y = opts.y or 0, z = opts.z or 0, vx = 0, vy = 0, vz = 0, on_ground = false, landed = 0, eye_lag = 0 }
  for name, value in pairs(Mover.DEFAULTS) do body[name] = opts[name] ~= nil and opts[name] or value end
  return body
end

--- Where the eyes are: x, y, z. The height follows the body smoothly over steps: when the
--- feet go up a stair in one tick, the eyes take about a fifth of a second to follow.
function Mover.eye(body)
  return body.x, body.y + body.eye - (body.eye_lag or 0), body.z
end

--- The body's box: min x, y, z then max x, y, z.
function Mover.box(body)
  return body.x - body.radius, body.y, body.z - body.radius, body.x + body.radius, body.y + body.height, body.z + body.radius
end

-- Scratch for the surfaces touched during one slide. Not state: it is cleared on every use.
local planes = {}

-- Move by velocity * dt, sliding along up to four surfaces. Returns true if anything was hit.
local function slide(body, dt, world)
  local hx, hy = body.radius, body.height / 2
  local x, y, z = body.x, body.y + hy, body.z
  local vx, vy, vz = body.vx, body.vy, body.vz
  local ox, oy, oz = vx, vy, vz                       -- the velocity it came in with
  local left, count, blocked = dt, 0, false
  for _ = 1, 4 do
    if vx == 0 and vy == 0 and vz == 0 then break end
    local ex, ey, ez = x + vx * left, y + vy * left, z + vz * left
    local fraction, nx, ny, nz, _, start_solid = world:trace(x, y, z, ex, ey, ez, hx, hy, hx)
    if start_solid and fraction == 0 then
      vx, vy, vz = 0, 0, 0                            -- wedged: stay put rather than tunnel
      blocked = true
      break
    end
    x, y, z = x + (ex - x) * fraction, y + (ey - y) * fraction, z + (ez - z) * fraction
    if fraction >= 1 then break end
    blocked = true
    left = left * (1 - fraction)
    count = count + 1
    planes[count * 3 - 2], planes[count * 3 - 1], planes[count * 3] = nx, ny, nz
    -- Find a direction that does not run into any surface touched so far.
    local found = false
    for i = 1, count do
      local ax, ay, az = planes[i * 3 - 2], planes[i * 3 - 1], planes[i * 3]
      local into = (vx * ax + vy * ay + vz * az) * BOUNCE
      local cx, cy, cz = vx - ax * into, vy - ay * into, vz - az * into
      local ok = true
      for j = 1, count do
        if j ~= i and cx * planes[j * 3 - 2] + cy * planes[j * 3 - 1] + cz * planes[j * 3] < 0 then ok = false break end
      end
      if ok then vx, vy, vz, found = cx, cy, cz, true break end
    end
    if not found then
      if count == 2 then
        -- a crease between two surfaces: slide along it
        local ax, ay, az, bx, by, bz = planes[1], planes[2], planes[3], planes[4], planes[5], planes[6]
        local dx, dy, dz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
        local length = sqrt(dx * dx + dy * dy + dz * dz)
        if length < 1e-9 then vx, vy, vz = 0, 0, 0 break end
        dx, dy, dz = dx / length, dy / length, dz / length
        local along = dx * vx + dy * vy + dz * vz
        vx, vy, vz = dx * along, dy * along, dz * along
      else
        vx, vy, vz = 0, 0, 0                          -- a corner: stop
        break
      end
    end
    -- Never turn back on the way it was going: that is how a body jitters in a corner.
    if vx * ox + vy * oy + vz * oz <= 0 then vx, vy, vz = 0, 0, 0 break end
  end
  body.x, body.y, body.z = x, y - hy, z
  body.vx, body.vy, body.vz = vx, vy, vz
  return blocked
end

-- Slide; and if something was in the way, slide again from a step higher and keep
-- whichever got further.
local function step_slide(body, dt, world)
  local sx, sy, sz, svx, svy, svz = body.x, body.y, body.z, body.vx, body.vy, body.vz
  if not slide(body, dt, world) then return end
  if body.step <= 0 then return end
  local dx, dy, dz, dvx, dvy, dvz = body.x, body.y, body.z, body.vx, body.vy, body.vz     -- the plain result

  local hx, hy = body.radius, body.height / 2
  local up = world:trace(sx, sy + hy, sz, sx, sy + hy + body.step, sz, hx, hy, hx)
  if up <= 0 then return end                                                           -- no headroom
  body.x, body.y, body.z, body.vx, body.vy, body.vz = sx, sy + body.step * up, sz, svx, svy, svz
  slide(body, dt, world)
  -- back down onto whatever is there
  local drop = body.step * up
  local fraction, _, ny = world:trace(body.x, body.y + hy, body.z, body.x, body.y + hy - drop, body.z, hx, hy, hx)
  body.y = body.y - drop * fraction
  local plain = (dx - sx) * (dx - sx) + (dz - sz) * (dz - sz)
  local stepped = (body.x - sx) * (body.x - sx) + (body.z - sz) * (body.z - sz)
  if plain >= stepped or (fraction < 1 and ny < body.slope) then
    body.x, body.y, body.z, body.vx, body.vy, body.vz = dx, dy, dz, dvx, dvy, dvz          -- stepping gained nothing
  else
    body.vy = dvy                                                                       -- keep the fall, not the hop
  end
end

-- Is it standing on something? Also remembers a surface underfoot that is too steep to
-- stand on (`body.steep_x`, `body.steep_z`: the horizontal way that surface faces).
local function find_ground(body, world)
  body.steep_x, body.steep_z = 0, 0
  if body.vy > 3 then return false end                -- on the way up: not standing, whatever is underfoot
  local hx, hy = body.radius, body.height / 2
  local fraction, nx, ny, nz, id, _, which = world:trace(body.x, body.y + hy, body.z, body.x, body.y + hy - PROBE, body.z, hx, hy, hx)
  -- what it is standing on, for whoever moves that thing (a lift carries its passengers)
  body.ground_id, body.ground_world = fraction < 1 and id or nil, fraction < 1 and which or nil
  if fraction < 1 and ny < body.slope and ny > 0 then
    local length = sqrt(nx * nx + nz * nz)
    if length > 1e-6 then body.steep_x, body.steep_z = nx / length, nz / length end
  end
  return fraction < 1 and ny >= body.slope
end

-- Duck or stand up. Standing needs the headroom; without it the body stays down.
local function set_stance(body, want_crouch, world)
  if want_crouch and not body.crouched then
    body.stand_height, body.stand_eye = body.height, body.eye
    body.eye = body.eye * body.crouch_height / body.height
    body.height, body.crouched = body.crouch_height, true
  elseif not want_crouch and body.crouched then
    local hx, hy, rise = body.radius, body.height / 2, body.stand_height - body.height
    if world:trace(body.x, body.y + hy, body.z, body.x, body.y + hy + rise, body.z, hx, hy, hx) >= 1 then
      body.height, body.eye, body.crouched = body.stand_height, body.stand_eye, false
    end
  end
end

-- Hold on to a point: the body hangs below it and takes its motion, so that letting go
-- carries the swing.
local function hang(body, anchor, dt)
  local x, y, z = anchor[1] or anchor.x, (anchor[2] or anchor.y) - body.hang_below, anchor[3] or anchor.z
  if body.hanging and dt > 0 then
    body.vx, body.vy, body.vz = (x - body.x) / dt, (y - body.y) / dt, (z - body.z) / dt
  else
    body.vx, body.vy, body.vz = 0, 0, 0
  end
  body.x, body.y, body.z = x, y, z
  body.hanging, body.climbing, body.on_ground, body.landed = true, false, false, 0
  return body
end

-- On a wall: up, down and along it; over the top when there is no more wall; off it with a
-- jump. Returns false when there is no wall in reach to hold.
local function climb(body, input, dt, world)
  local yaw = input.yaw or 0
  local fx, fz = -sin(yaw), -cos(yaw)
  local hx, hy = body.radius, body.height / 2
  local reach = body.climb_reach
  -- the wall in front (or the one already held): something steep within reach
  local dx, dz = fx, fz
  if body.climbing then dx, dz = -body.wall_x, -body.wall_z end
  local fraction, nx, ny, nz = world:trace(body.x, body.y + hy, body.z, body.x + dx * reach, body.y + hy, body.z + dz * reach, hx, hy, hx)
  local wall = fraction < 1 and ny < body.slope and ny > -0.5
  if not wall then
    if body.climbing then
      -- the wall has run out: at the top, pull up and over the edge
      body.climbing = false
      if (input.forward or 0) > 0 then
        body.vx, body.vy, body.vz = dx * body.speed * 0.6, body.jump_speed * 0.75, dz * body.speed * 0.6
        slide(body, dt, world)
        return true
      end
    end
    return false
  end
  local length = sqrt(nx * nx + nz * nz)
  if length < 1e-6 then return false end
  body.climbing, body.wall_x, body.wall_z = true, nx / length, nz / length
  if input.jump then
    -- push off, away from the wall and up
    body.climbing = false
    body.vx, body.vy, body.vz = body.wall_x * body.speed * 0.7, body.jump_speed * 0.8, body.wall_z * body.speed * 0.7
    slide(body, dt, world)
    return true
  end
  -- along the wall is the horizontal direction square to its normal, to the climber's right
  local sx, sz = -body.wall_z, body.wall_x
  if sx * cos(yaw) + sz * -sin(yaw) < 0 then sx, sz = -sx, -sz end
  local up, along = (input.forward or 0) * body.climb_speed, (input.right or 0) * body.climb_speed
  body.vx, body.vy, body.vz = sx * along - body.wall_x * 0.5, up, sz * along - body.wall_z * 0.5     -- and a little into it, to stay on
  slide(body, dt, world)
  body.vx, body.vy, body.vz = 0, 0, 0
  body.on_ground, body.landed = false, 0
  return true
end

--- Advance a body by one tick. See the top of the file for `input` and `world`.
function Mover.step(body, input, dt, world)
  -- Asleep: standing still on ground that has not changed, with nothing asked of it. Most
  -- creatures in a level are doing exactly that, and it costs nothing. (Only on a world
  -- that can say when it changes: `world:revision()`.)
  -- Which bodies are asleep is the world's to remember, not the body's: the body is game
  -- state (saved, hashed, sent to other machines) and a world's revision means nothing to
  -- any other world. A world rebuilt after a load starts with everyone awake, and a body at
  -- rest then steps once to no effect and sleeps again, so the state is the same either way.
  local resting, revision, idle
  if world.revision then
    revision = world:revision()
    resting = world.resting
    if not resting then
      resting = setmetatable({}, { __mode = "k" })
      world.resting = resting
    end
    idle = (input.forward or 0) == 0 and (input.right or 0) == 0 and not input.jump and not input.fly and not input.climb
      and not input.hang and input.crouch == nil
    if idle and resting[body] == revision and body.on_ground and body.vx == 0 and body.vy == 0 and body.vz == 0
      and body.x == body.sleep_x and body.y == body.sleep_y and body.z == body.sleep_z then
      body.landed = 0
      local lag = (body.eye_lag or 0) * (1 - math.min(1, dt * Mover.EYE_EASE))
      body.eye_lag = math.abs(lag) < 0.0005 and 0 or lag
      return body
    end
    resting[body] = nil
  end
  local y_before = body.y
  if world.unstick then
    -- a world of uneven ground can say how to get a body out of it; flat brushes never need to
    local hy = body.height / 2
    local dx, dy, dz = world:unstick(body.x, body.y + hy, body.z, body.radius, hy, body.radius)
    body.x, body.y, body.z = body.x + dx, body.y + dy, body.z + dz
  end
  local was_falling = body.vy
  local forward, right, yaw = input.forward or 0, input.right or 0, input.yaw or 0
  body.landed = 0

  if input.hang then return hang(body, input.hang, dt) end
  body.hanging = false
  if input.crouch ~= nil or body.crouched then set_stance(body, input.crouch == true, world) end
  if input.climb and not input.fly then
    if climb(body, input, dt, world) then return body end
  else
    body.climbing = false
  end

  if input.fly then
    local pitch = input.pitch or 0
    local cp = cos(pitch)
    local fx, fy, fz = -sin(yaw) * cp, sin(pitch), -cos(yaw) * cp
    local rx, rz = cos(yaw), -sin(yaw)
    local wx, wy, wz = fx * forward + rx * right, fy * forward + (input.up or 0), fz * forward + rz * right
    local length = sqrt(wx * wx + wy * wy + wz * wz)
    if length > 1 then wx, wy, wz = wx / length, wy / length, wz / length end
    body.vx, body.vy, body.vz = wx * body.fly_speed, wy * body.fly_speed, wz * body.fly_speed
    slide(body, dt, world)
    body.on_ground = false
    return body
  end

  local grounded = find_ground(body, world)
  -- Wedged: held in a cleft between surfaces too steep to stand on, falling and going
  -- nowhere. That is standing, as far as the one stuck there is concerned: let it walk
  -- and jump out, and stop the fall from building up.
  local wedged = (body.wedged or 0) >= 6
  if wedged and not grounded then grounded, body.steep_x, body.steep_z = true, 0, 0 end
  local start_x, start_y, start_z = body.x, body.y, body.z

  -- what the input asks for, on the horizontal plane
  local wx = -sin(yaw) * forward + cos(yaw) * right
  local wz = -cos(yaw) * forward - sin(yaw) * right
  -- On a slope too steep to stand on, pushing into it does nothing: otherwise the push
  -- holds the body against the slope, neither climbing nor sliding, unable to jump.
  local sx, sz = body.steep_x or 0, body.steep_z or 0
  if sx ~= 0 or sz ~= 0 then
    local into = wx * sx + wz * sz
    if into < 0 then wx, wz = wx - sx * into, wz - sz * into end
  end
  local wish = sqrt(wx * wx + wz * wz)
  if wish > 1e-9 then wx, wz = wx / wish, wz / wish end
  local wish_speed = (wish > 1 and 1 or wish) * body.speed * (body.crouched and body.crouch_speed or 1)

  local jumped = false
  if grounded then
    -- friction
    local speed = sqrt(body.vx * body.vx + body.vz * body.vz)
    if speed > 0 then
      local control = speed < body.stop_speed and body.stop_speed or speed
      local kept = speed - control * body.friction * dt
      kept = kept < 0 and 0 or kept / speed
      body.vx, body.vz = body.vx * kept, body.vz * kept
    end
    body.vy = 0
    if input.jump then
      body.vy = body.jump_speed
      grounded, jumped = false, true
    end
  end

  -- acceleration towards the wish, never past the wished speed along it
  local accel = grounded and body.accel or body.air_accel
  local add = wish_speed - (body.vx * wx + body.vz * wz)
  if add > 0 then
    local gain = accel * dt * wish_speed
    if gain > add then gain = add end
    body.vx, body.vz = body.vx + wx * gain, body.vz + wz * gain
  end
  if not grounded then body.vy = body.vy - body.gravity * dt end

  if body.vx ~= 0 or body.vy ~= 0 or body.vz ~= 0 then step_slide(body, dt, world) end

  -- Follow the ground down a step or a slope instead of flying off its edge.
  if grounded and not jumped and body.vy <= 0 and body.step > 0 then
    local hx, hy = body.radius, body.height / 2
    local fraction, _, ny = world:trace(body.x, body.y + hy, body.z, body.x, body.y + hy - body.step, body.z, hx, hy, hx)
    if fraction < 1 and ny >= body.slope then body.y = body.y - body.step * fraction end
  end

  local now = find_ground(body, world)
  -- The feet may change height in one tick (a stair, a kerb, uneven ground). The eyes do
  -- not jump with them: the difference is carried in `eye_lag` and eased away.
  local lag = body.eye_lag or 0
  if grounded and now and not jumped then
    lag = lag + (body.y - y_before)
    if lag > body.step then lag = body.step elseif lag < -body.step then lag = -body.step end
  end
  lag = lag * (1 - math.min(1, dt * Mover.EYE_EASE))
  body.eye_lag = math.abs(lag) < 0.0005 and 0 or lag
  if now and not grounded and not jumped and was_falling < 0 then body.landed = -was_falling end
  if now and body.vy < 0 then body.vy = 0 end
  local moved = abs(body.x - start_x) + abs(body.y - start_y) + abs(body.z - start_z)
  if not now and not jumped and moved < 0.001 and (wedged or abs(body.vx) + abs(body.vy) + abs(body.vz) > 1) then
    body.wedged = (body.wedged or 0) + 1
  else
    body.wedged = 0
  end
  body.on_ground = now or body.wedged >= 6
  -- at rest after a full step with nothing asked: it may sleep until the ground changes
  if idle and now and body.vx == 0 and body.vy == 0 and body.vz == 0 and body.x == start_x and body.y == start_y and body.z == start_z then
    resting[body] = revision
    body.sleep_x, body.sleep_y, body.sleep_z = body.x, body.y, body.z
  end
  return body
end

return Mover
