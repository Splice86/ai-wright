-- verlet: ropes, chains, rope bridges and anything else made of points joined by links.
--
-- A point has a position and remembers where it was; the difference is its velocity. A link
-- says two points stay a fixed distance apart. Each step moves every point under gravity
-- and then pulls the links back to length a few times. That is all a rope is, and it is
-- stable, cheap, and the same on every run.
--
--   local Verlet = require("modules.3d.verlet")
--   local sim = Verlet.new({ gravity = -22, iterations = 10 })
--
--   -- a rope 8 metres long hanging from a hook, in 16 pieces
--   local rope = sim:rope(4, 9, -2,  4, 1, -2,  16, { pin_start = true })
--   -- or by hand: points and links
--   local a = sim:point(0, 5, 0, { pinned = true })
--   local b = sim:point(0, 4, 0)
--   sim:link(a, b)                                  -- at the distance they are now
--
--   sim:step(dt, world)                             -- world (optional): anything with `trace`; points do not pass through it
--
--   local x, y, z = sim:position(rope.points[#rope.points])
--   sim:push(id, dx, dy, dz)                        -- a shove: wind, a bullet, a hand
--   sim:move(a, x, y, z)                            -- drag a pinned point (the hook moves, a hand carries the end)
--   sim:pin(id); sim:unpin(id)                      -- hold a point where it is; let it go
--   local id, distance = sim:nearest(x, y, z, 0.6)  -- which point is in reach: to grab it
--   local x, y, z = sim:along(rope, 2.5)            -- the place 2.5 metres down a rope: to hang there
--
-- Hanging a weight: `sim:point(x, y, z, { mass = 60 })` is sixty times harder to move than
-- a rope point (mass 1). The heavier the weight against the rope, the more `iterations` it
-- takes to keep the links from stretching. A rope made with `sim:rope` and a held end
-- also knows that no point can be further from that end than the rope is long, so it does
-- not stretch under a load whatever the number of iterations.
--
-- Run it at a fixed step. More `iterations` make links stiffer (10 is a taut rope; 3 is
-- elastic). A long rope of many short pieces needs more than a short one.
--
-- Drawing is not its business: read the positions and build what you like, for example
-- `MeshGen.new():tube(points, 0.03)` each frame.
--
-- Boundaries: pure Lua, no LÖVE, deterministic. State is flat arrays; `sim:snapshot()` is
-- plain data and `Verlet.restore` rebuilds it.
local Verlet = {}
Verlet.__index = Verlet

local sqrt, huge = math.sqrt, math.huge

--- opts.gravity (m/s^2 along Y, default -22), opts.damping (0..1 of velocity lost per
--- second, default 0.4), opts.iterations (default 10), opts.friction (0..1 of sideways
--- speed lost on touching the world, default 0.5).
function Verlet.new(opts)
  opts = opts or {}
  return setmetatable({
    gravity = opts.gravity or -22, damping = opts.damping or 0.4, iterations = opts.iterations or 10,
    friction = opts.friction or 0.5,
    n = 0, x = {}, y = {}, z = {}, px = {}, py = {}, pz = {}, weight = {}, radius = {},      -- weight: 1 / mass, 0 when pinned
    mass = {}, links = 0, la = {}, lb = {}, length = {},
    tethers = 0, troot = {}, tpoint = {}, treach = {},     -- "no further than this from a held end"
  }, Verlet)
end

--- Add a point. opts.pinned (it stays where it is put), opts.mass (default 1), opts.radius
--- (how close it comes to the world, default 0.03). Returns its id.
function Verlet:point(x, y, z, opts)
  local id = self.n + 1
  self.n = id
  self.x[id], self.y[id], self.z[id] = x, y, z
  self.px[id], self.py[id], self.pz[id] = x, y, z
  self.mass[id] = opts and opts.mass or 1
  self.weight[id] = (opts and opts.pinned) and 0 or 1 / self.mass[id]
  self.radius[id] = opts and opts.radius or 0.03
  return id
end

--- Keep two points a fixed distance apart: `length`, or the distance they are at now.
function Verlet:link(a, b, length)
  local index = self.links + 1
  self.links = index
  self.la[index], self.lb[index] = a, b
  if not length then
    local dx, dy, dz = self.x[b] - self.x[a], self.y[b] - self.y[a], self.z[b] - self.z[a]
    length = sqrt(dx * dx + dy * dy + dz * dz)
  end
  self.length[index] = length
  return index
end

--- A rope from one place to another in `segments` pieces. opts.pin_start, opts.pin_end,
--- opts.slack (1.1: ten per cent longer than the gap, so it sags), opts.mass, opts.radius.
--- Returns { points = { ids from start to end }, segment = the length of one piece }.
function Verlet:rope(ax, ay, az, bx, by, bz, segments, opts)
  opts = opts or {}
  local rope = { points = {} }
  for index = 0, segments do
    local t = index / segments
    rope.points[index + 1] = self:point(ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t, {
      pinned = (index == 0 and opts.pin_start) or (index == segments and opts.pin_end) or false, mass = opts.mass, radius = opts.radius })
  end
  local dx, dy, dz = bx - ax, by - ay, bz - az
  rope.segment = sqrt(dx * dx + dy * dy + dz * dz) / segments * (opts.slack or 1)
  for index = 1, segments do self:link(rope.points[index], rope.points[index + 1], rope.segment) end
  -- A point can never be further from a held end than the rope between them is long.
  -- Saying so directly keeps a rope from stretching under a heavy load, which the links
  -- alone only manage with a great many passes.
  local function tether(root, first, last, by)
    local count = 0
    for index = first, last, by do
      count = count + 1
      self:tether(rope.points[root], rope.points[index], count * rope.segment)
    end
  end
  if opts.pin_start then tether(1, 2, segments + 1, 1) end
  if opts.pin_end then tether(segments + 1, segments, 1, -1) end
  return rope
end

--- Say that a point can never be more than `reach` from another while that other is held
--- (pinned). One-sided: it may be nearer. `sim:rope` does this for its own points; use it
--- for a heavy thing hung on a rope (`sim:tether(hook, weight, rope_length)`), which the
--- links alone would let stretch the rope.
function Verlet:tether(root, id, reach)
  local n = self.tethers + 1
  self.tethers = n
  self.troot[n], self.tpoint[n], self.treach[n] = root, id, reach
  return n
end

function Verlet:position(id) return self.x[id], self.y[id], self.z[id] end

--- Hold a point where it is (or at x, y, z).
function Verlet:pin(id, x, y, z)
  if x then self:move(id, x, y, z) end
  self.weight[id] = 0
  return self
end

function Verlet:unpin(id)
  self.weight[id] = 1 / self.mass[id]
  return self
end

--- Is a point held in place?
function Verlet:pinned(id) return self.weight[id] == 0 end

--- Put a point somewhere, at rest there. Use it to carry a pinned point about.
function Verlet:move(id, x, y, z)
  self.x[id], self.y[id], self.z[id], self.px[id], self.py[id], self.pz[id] = x, y, z, x, y, z
  return self
end

--- Shove a point: it gains this much velocity (metres per second).
function Verlet:push(id, vx, vy, vz, dt)
  dt = dt or 1 / 60
  if self.weight[id] > 0 then
    self.px[id], self.py[id], self.pz[id] = self.px[id] - vx * dt, self.py[id] - vy * dt, self.pz[id] - vz * dt
  end
  return self
end

--- The point nearest a place, within `reach` (default: any distance): id, distance.
function Verlet:nearest(x, y, z, reach)
  local best, best_distance = nil, reach or huge
  for id = 1, self.n do
    local dx, dy, dz = self.x[id] - x, self.y[id] - y, self.z[id] - z
    local distance = sqrt(dx * dx + dy * dy + dz * dz)
    if distance <= best_distance then best, best_distance = id, distance end
  end
  return best, best and best_distance or nil
end

--- The place a distance along a rope from its start, following its curve: x, y, z. Past
--- the end it is the end.
function Verlet:along(rope, distance)
  local points = rope.points
  for index = 1, #points - 1 do
    local a, b = points[index], points[index + 1]
    local dx, dy, dz = self.x[b] - self.x[a], self.y[b] - self.y[a], self.z[b] - self.z[a]
    local length = sqrt(dx * dx + dy * dy + dz * dz)
    if distance <= length and length > 0 then
      local t = distance / length
      return self.x[a] + dx * t, self.y[a] + dy * t, self.z[a] + dz * t
    end
    distance = distance - length
  end
  local last = points[#points]
  return self.x[last], self.y[last], self.z[last]
end

--- Advance by dt seconds. `world` is optional: anything with `world:trace(sx, sy, sz, ex,
--- ey, ez, hx, hy, hz)` (`collide3d`, `voxel`, or both combined); points stop at it.
function Verlet:step(dt, world)
  local x, y, z, px, py, pz, weight = self.x, self.y, self.z, self.px, self.py, self.pz, self.weight
  local keep = 1 - self.damping * dt
  if keep < 0 then keep = 0 end
  local fall = self.gravity * dt * dt
  for id = 1, self.n do
    if weight[id] > 0 then
      local vx, vy, vz = (x[id] - px[id]) * keep, (y[id] - py[id]) * keep, (z[id] - pz[id]) * keep
      px[id], py[id], pz[id] = x[id], y[id], z[id]
      x[id], y[id], z[id] = x[id] + vx, y[id] + vy + fall, z[id] + vz
    end
  end
  local la, lb, length = self.la, self.lb, self.length
  local troot, tpoint, treach = self.troot, self.tpoint, self.treach
  for pass = 1, self.iterations do
    -- alternate the order: corrections then travel both ways along a rope, which settles a
    -- heavy weight on the end in far fewer passes
    local first, last, by = 1, self.links, 1
    if pass % 2 == 0 then first, last, by = self.links, 1, -1 end
    for index = first, last, by do
      local a, b = la[index], lb[index]
      local wa, wb = weight[a], weight[b]
      if wa + wb > 0 then
        local dx, dy, dz = x[b] - x[a], y[b] - y[a], z[b] - z[a]
        local distance = sqrt(dx * dx + dy * dy + dz * dz)
        if distance > 1e-9 then
          local correct = (distance - length[index]) / distance / (wa + wb)
          x[a], y[a], z[a] = x[a] + dx * correct * wa, y[a] + dy * correct * wa, z[a] + dz * correct * wa
          x[b], y[b], z[b] = x[b] - dx * correct * wb, y[b] - dy * correct * wb, z[b] - dz * correct * wb
        end
      end
    end
    for index = 1, self.tethers do
      local root, id = troot[index], tpoint[index]
      if weight[root] == 0 and weight[id] > 0 then              -- only while that end is held
        local dx, dy, dz = x[id] - x[root], y[id] - y[root], z[id] - z[root]
        local distance = sqrt(dx * dx + dy * dy + dz * dz)
        if distance > treach[index] then
          local scale = treach[index] / distance
          x[id], y[id], z[id] = x[root] + dx * scale, y[root] + dy * scale, z[root] + dz * scale
        end
      end
    end
  end
  if world then
    local friction, radius = self.friction, self.radius
    for id = 1, self.n do
      if weight[id] > 0 then
        local r = radius[id]
        local fraction, nx, ny, nz = world:trace(px[id], py[id], pz[id], x[id], y[id], z[id], r, r, r)
        if fraction < 1 then
          local mx, my, mz = x[id] - px[id], y[id] - py[id], z[id] - pz[id]
          x[id], y[id], z[id] = px[id] + mx * fraction, py[id] + my * fraction, pz[id] + mz * fraction
          -- what is left of its motion slides along the surface, less some friction
          local into = mx * nx + my * ny + mz * nz
          local sx, sy, sz = (mx - nx * into) * (1 - friction), (my - ny * into) * (1 - friction), (mz - nz * into) * (1 - friction)
          px[id], py[id], pz[id] = x[id] - sx, y[id] - sy, z[id] - sz
        end
      end
    end
  end
  return self
end

--- Plain data for a save or a reload.
function Verlet:snapshot()
  local points, links = {}, {}
  for id = 1, self.n do
    points[id] = { self.x[id], self.y[id], self.z[id], self.px[id], self.py[id], self.pz[id], self.mass[id], self.radius[id], self.weight[id] == 0 }
  end
  for index = 1, self.links do links[index] = { self.la[index], self.lb[index], self.length[index] } end
  local tethers = {}
  for index = 1, self.tethers do tethers[index] = { self.troot[index], self.tpoint[index], self.treach[index] } end
  return { version = 1, gravity = self.gravity, damping = self.damping, iterations = self.iterations, friction = self.friction,
    points = points, links = links, tethers = tethers }
end

function Verlet.restore(data)
  assert(type(data) == "table" and data.version == 1, "Verlet.restore: not a verlet snapshot")
  local sim = Verlet.new(data)
  for _, p in ipairs(data.points) do
    local id = sim:point(p[1], p[2], p[3], { mass = p[7], radius = p[8], pinned = p[9] })
    sim.px[id], sim.py[id], sim.pz[id] = p[4], p[5], p[6]
  end
  for _, link in ipairs(data.links) do sim:link(link[1], link[2], link[3]) end
  for _, tether in ipairs(data.tethers or {}) do sim:tether(tether[1], tether[2], tether[3]) end
  return sim
end

return Verlet
