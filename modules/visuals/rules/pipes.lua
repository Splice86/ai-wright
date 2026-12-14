-- pipes: pipes that grow through a cube, one unit at a time, like the old screensaver.
--
--   local sim = Pipes.new({ rng = RNG.new(7), size = 11, pipes = 3, max_segments = 1200, bend = 4 })
--   sim:grow(cells)       -- advance every growing pipe by that many units (fractions are fine)
--   sim:tick(dt)          -- the clock the pipes' ages are measured on
--   sim:expire(seconds)   -- drop the pipes older than that, freeing their room
--
-- What a view reads:
--   sim.segments  finished runs of one unit: { x, y, z, dx, dy, dz, pipe, born }  (from x,y,z along the unit vector d)
--   sim.joints    balls where a pipe starts, turns or ends: { x, y, z, pipe, born }
--   sim.heads     the pipes still growing: { pipe, x, y, z, dx, dy, dz, t }  (t 0..1: how far along its run)
--   sim.time, sim.generation (the number of times the whole thing was cleared)
--
-- Bends. `bend` is n: a pipe may turn by any multiple of 360/n degrees short of a U-turn, about
-- any axis that is also a multiple of 360/n round the pipe. n = 4 is the classic 90 degrees on a
-- cubic grid (the six axis directions); 6 turns by 60 or 120; 8 by 45, 90 or 135; and so on.
-- Positions are not on a grid for other n, so room is kept by distance: no pipe comes closer
-- than MIN_GAP to another (or to a bend of its own) and none leaves the cube 0..size.
--
-- Boundaries: pure Lua, no love.*. All chance comes from the `rng` passed in, so the same seed
-- and the same calls give the same pipes.
local Pipes = {}
Pipes.__index = Pipes

Pipes.MIN_GAP = 0.5
local CELL = 1.5           -- the room hash cell: bigger than any two close segments' midpoints are apart
local MAX_STEP = 8         -- most units one `grow` call will advance a pipe (a stalled frame must not run away)

local sqrt, cos, sin, acos, abs, floor, pi = math.sqrt, math.cos, math.sin, math.acos, math.abs, math.floor, math.pi

-- the unit vectors a pipe may start along for n divisions: yaw and pitch both in multiples of 360/n
local direction_cache = {}
local function directions(n)
  if direction_cache[n] then return direction_cache[n] end
  local list, a = {}, 2 * pi / n
  local top = floor(pi / 2 / a + 1e-9)
  for j = -top, top do
    local pitch = j * a
    local around = (abs(abs(pitch) - pi / 2) < 1e-9) and 1 or n      -- straight up or down has one way round
    for k = 0, around - 1 do
      local yaw = k * a
      list[#list + 1] = { cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw) }
    end
  end
  direction_cache[n] = list
  return list
end
Pipes.directions = directions

local function cross(ax, ay, az, bx, by, bz) return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx end

-- two unit vectors u, v perpendicular to d and to each other. For an axis-aligned d they are axes too.
local function basis(dx, dy, dz)
  local length = sqrt(dx * dx + dy * dy + dz * dz)
  dx, dy, dz = dx / length, dy / length, dz / length
  local hx, hy, hz = 0, 1, 0
  if abs(dy) > 0.9 then hx, hy, hz = 1, 0, 0 end
  local ux, uy, uz = cross(dx, dy, dz, hx, hy, hz)
  local len = sqrt(ux * ux + uy * uy + uz * uz)
  ux, uy, uz = ux / len, uy / len, uz / len
  local vx, vy, vz = cross(dx, dy, dz, ux, uy, uz)
  length = sqrt(vx * vx + vy * vy + vz * vz)
  return ux, uy, uz, vx / length, vy / length, vz / length
end

-- d turned by `angle` about the unit axis k (perpendicular to d)
local function turned(dx, dy, dz, kx, ky, kz, angle)
  local c, s = cos(angle), sin(angle)
  local cx, cy, cz = cross(kx, ky, kz, dx, dy, dz)
  local rx, ry, rz = dx * c + cx * s, dy * c + cy * s, dz * c + cz * s
  local length = sqrt(rx * rx + ry * ry + rz * rz)      -- keep it a unit vector however many times it turns
  return rx / length, ry / length, rz / length
end

-- squared distance between the unit-length segments p + s*d and q + t*e, s and t in 0..1
local function segment_distance2(px, py, pz, dx, dy, dz, qx, qy, qz, ex, ey, ez)
  local rx, ry, rz = px - qx, py - qy, pz - qz
  local b = dx * ex + dy * ey + dz * ez
  local c = dx * rx + dy * ry + dz * rz
  local f = ex * rx + ey * ry + ez * rz
  local denom = 1 - b * b
  local s = 0
  if denom > 1e-9 then s = (b * f - c) / denom; s = s < 0 and 0 or (s > 1 and 1 or s) end
  local t = b * s + f
  if t < 0 then t = 0; s = -c; s = s < 0 and 0 or (s > 1 and 1 or s)
  elseif t > 1 then t = 1; s = b - c; s = s < 0 and 0 or (s > 1 and 1 or s) end
  local x, y, z = rx + s * dx - t * ex, ry + s * dy - t * ey, rz + s * dz - t * ez
  return x * x + y * y + z * z
end

function Pipes.new(opts)
  opts = opts or {}
  local self = setmetatable({
    rng = assert(opts.rng, "Pipes.new needs opts.rng"),
    size = opts.size or 11,
    wanted = opts.pipes or 3,
    max_segments = opts.max_segments or 1200,
    turn_chance = opts.turn_chance or 0.3,
    bend = opts.bend or 4,
    generation = 1,
    next_pipe = 1,
    time = 0,
  }, Pipes)
  self:clear()
  return self
end

function Pipes:clear()
  self.segments, self.joints, self.heads, self.hash = {}, {}, {}, {}
end

local function cell_key(x, y, z)
  return floor(x / CELL) * 4096 + floor(y / CELL) * 64 + floor(z / CELL)
end

local function register(self, seg)
  local key = cell_key(seg.x + seg.dx * 0.5, seg.y + seg.dy * 0.5, seg.z + seg.dz * 0.5)
  seg.key = key
  local list = self.hash[key]
  if not list then list = {}; self.hash[key] = list end
  list[#list + 1] = seg
end

local function unregister(self, seg)
  local list = self.hash[seg.key]
  if not list then return end
  for i = #list, 1, -1 do
    if list[i] == seg then table.remove(list, i); break end
  end
  if #list == 0 then self.hash[seg.key] = nil end
end

--- Whether a unit run from (x,y,z) along d fits: inside the cube, clear of every other pipe.
--- `ignore` is the run it continues from, which it touches by design.
function Pipes:fits(x, y, z, dx, dy, dz, ignore)
  local size = self.size
  local ex, ey, ez = x + dx, y + dy, z + dz
  if ex < 0 or ey < 0 or ez < 0 or ex > size or ey > size or ez > size then return false end
  local gap2 = Pipes.MIN_GAP * Pipes.MIN_GAP
  local mx, my, mz = x + dx * 0.5, y + dy * 0.5, z + dz * 0.5
  local cx, cy, cz = floor(mx / CELL), floor(my / CELL), floor(mz / CELL)
  local hash = self.hash
  for ax = cx - 1, cx + 1 do
    for ay = cy - 1, cy + 1 do
      for az = cz - 1, cz + 1 do
        local list = hash[ax * 4096 + ay * 64 + az]
        if list then
          for i = 1, #list do
            local seg = list[i]
            if seg ~= ignore and segment_distance2(x, y, z, dx, dy, dz, seg.x, seg.y, seg.z, seg.dx, seg.dy, seg.dz) < gap2 then
              return false
            end
          end
        end
      end
    end
  end
  return true
end

-- Choose the way on from (x,y,z) for a pipe heading d: straight, or a bend of a multiple of 360/n.
-- Returns dx, dy, dz, or nil when boxed in.
local function choose(self, x, y, z, dx, dy, dz, ignore)
  local rng, n = self.rng, self.bend
  local straight = self:fits(x, y, z, dx, dy, dz, ignore)
  if straight and not rng:chance(self.turn_chance) then return dx, dy, dz end
  local a = 2 * pi / n
  local most = math.ceil(n / 2) - 1           -- short of a U-turn
  local count = most * n
  if count > 0 then
    local ux, uy, uz, vx, vy, vz = basis(dx, dy, dz)
    local order = {}
    for i = 1, count do order[i] = i - 1 end
    rng:shuffle(order)
    for _, index in ipairs(order) do
      local k, j = floor(index / n) + 1, index % n
      local roll = j * a
      local kx, ky, kz = ux * cos(roll) + vx * sin(roll), uy * cos(roll) + vy * sin(roll), uz * cos(roll) + vz * sin(roll)
      local nx, ny, nz = turned(dx, dy, dz, kx, ky, kz, k * a)
      if self:fits(x, y, z, nx, ny, nz, ignore) then return nx, ny, nz end
    end
  end
  if straight then return dx, dy, dz end
  return nil
end

local function start_pipe(self)
  local rng, size = self.rng, self.size
  local dirs = directions(self.bend)
  for _ = 1, 40 do
    local x, y, z = rng:range(0.5, size - 0.5), rng:range(0.5, size - 0.5), rng:range(0.5, size - 0.5)
    local d = rng:pick(dirs)
    if self:fits(x, y, z, d[1], d[2], d[3], nil) then
      local pipe = self.next_pipe
      self.next_pipe = pipe + 1
      self.joints[#self.joints + 1] = { x = x, y = y, z = z, pipe = pipe, born = self.time }
      local seg = { x = x, y = y, z = z, dx = d[1], dy = d[2], dz = d[3], pipe = pipe }
      register(self, seg)
      local head = { pipe = pipe, x = x, y = y, z = z, dx = d[1], dy = d[2], dz = d[3], t = 0, seg = seg }
      self.heads[#self.heads + 1] = head
      return head
    end
  end
  return nil
end

-- The head reached the end of its run: commit it, then go straight, bend, or stop.
local function arrive(self, head)
  local seg = head.seg
  seg.born = self.time
  self.segments[#self.segments + 1] = seg
  local x, y, z = head.x + head.dx, head.y + head.dy, head.z + head.dz
  head.x, head.y, head.z, head.t = x, y, z, 0
  local nx, ny, nz = choose(self, x, y, z, head.dx, head.dy, head.dz, seg)
  if not nx then
    self.joints[#self.joints + 1] = { x = x, y = y, z = z, pipe = head.pipe, born = self.time }
    return false
  end
  if nx * head.dx + ny * head.dy + nz * head.dz < 0.9999 then
    self.joints[#self.joints + 1] = { x = x, y = y, z = z, pipe = head.pipe, born = self.time }
  end
  head.dx, head.dy, head.dz = nx, ny, nz
  head.seg = { x = x, y = y, z = z, dx = nx, dy = ny, dz = nz, pipe = head.pipe }
  register(self, head.seg)
  return true
end

--- Advance every growing pipe by `cells` units. Starts pipes up to the wanted number, and
--- clears the field first when it holds `max_segments`.
function Pipes:grow(cells)
  if cells <= 0 and #self.heads >= self.wanted then return end
  cells = math.min(cells, MAX_STEP)
  if #self.segments >= self.max_segments then
    self:clear()
    self.generation = self.generation + 1
  end
  while #self.heads < self.wanted do
    if not start_pipe(self) then break end
  end
  local index = 1
  while index <= #self.heads do
    local head = self.heads[index]
    local left, alive = cells, true
    while left > 0 and alive do
      local need = 1 - head.t
      if left >= need then
        left = left - need
        alive = arrive(self, head)
      else
        head.t, left = head.t + left, 0
      end
    end
    if alive then index = index + 1 else table.remove(self.heads, index) end
  end
end

function Pipes:tick(dt) self.time = self.time + dt end

-- drop the first `count` entries of a list, keeping order
local function drop(list, count)
  if count <= 0 then return end
  local n = #list
  for i = 1, n - count do list[i] = list[i + count] end
  for i = n - count + 1, n do list[i] = nil end
end

--- Remove every run and ball older than `seconds`, so the room is free again. 0 or less keeps all.
function Pipes:expire(seconds)
  if not seconds or seconds <= 0 then return end
  local oldest = self.time - seconds
  local count = 0
  for _, seg in ipairs(self.segments) do
    if seg.born > oldest then break end
    unregister(self, seg)
    count = count + 1
  end
  drop(self.segments, count)
  count = 0
  for _, joint in ipairs(self.joints) do
    if joint.born > oldest then break end
    count = count + 1
  end
  drop(self.joints, count)
end

--- How many pipes are wanted growing at once, how many segments before the field clears, and the
--- divisions n of a bend (a setting; they apply as pipes grow).
function Pipes:set_pipes(count) self.wanted = count end
function Pipes:set_max_segments(count) self.max_segments = count end
function Pipes:set_bend(n) self.bend = math.max(3, math.floor(n)) end

return Pipes
