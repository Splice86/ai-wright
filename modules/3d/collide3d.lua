-- collide3d: solid level geometry and the one question everything asks of it.
--
-- A world is a set of convex solids ("brushes": boxes, ramps, wedges, any shape bounded by
-- planes). Every query is a *trace*: slide a box from one point towards another and report
-- how far it got and what it hit. Walking, falling, bullets, line of sight, "is there
-- floor here" and "would this fit" are all traces, so there is one code path to get right.
--
--   local Collide3D = require("modules.3d.collide3d")
--   local world = Collide3D.new({ cell = 4 })
--   local floor = world:add_box(-20, -1, -20, 20, 0, 20, "floor")
--   local ramp = world:add_brush({ 0, -1, 0, 0,   0, 0, 1, 4,   0, 0, -1, 0,   1, 0, 0, 2,   -1, 0, 0, 2,
--                                  0, 0.8, -0.6, 0 }, "ramp")        -- planes: nx, ny, nz, d
--
--   -- move a box (half extents hx, hy, hz) from start towards end
--   local fraction, nx, ny, nz, id, start_solid = world:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
--   --   fraction     0..1: how much of the move is free (1 = nothing in the way)
--   --   nx, ny, nz   the surface normal that stopped it (0, 0, 0 when nothing did)
--   --   id           which solid; world:tag(id) is what you stored with it
--   --   start_solid  the box began inside something
--
--   local fraction, nx, ny, nz, id = world:ray(ox, oy, oz, dx, dy, dz, length)   -- a thin trace
--   if world:stuck(x, y, z, hx, hy, hz) then ... end                             -- would a box fit here?
--
--   world:move(id, dx, dy, dz)             -- a solid that moves: a door, a lift (modules.3d.platforms3d)
--   world:set_enabled(id, false)           -- or one that is switched off
--   world:revision()                       -- a number that changes whenever the solids do
--
--   local t = Collide3D.ray_box(ox, oy, oz, dx, dy, dz, min_x, ..., max_z)       -- vs one loose box:
--                                                                                -- monsters, pickups
--
-- A trace stops a hair (1 mm) short of the surface. A box that is exactly touching a
-- surface is on it, not in it: it can slide along and move away, and a move into the
-- surface is fraction 0. A trace that starts properly inside a solid but leaves it ignores
-- that solid (so something stuck can walk out); one that starts and ends inside returns
-- fraction 0 with start_solid.
--
-- Moving things (doors, lifts): `world:set_enabled(id, false)`, or `remove` and add again
-- at the new place. Things that move every frame and are small (monsters, the player) do
-- not belong in the world: test them with `ray_box` or `collide`'s box overlap.
--
-- Solids are found through a uniform grid, `cell` metres a side (default 4): pick roughly
-- the size of a room feature. A player-sized trace against a few thousand brushes costs
-- microseconds.
--
-- Boundaries: pure Lua, no LÖVE, deterministic (same calls, same answers, in the same
-- order). `world:snapshot()` is plain data and `Collide3D.restore` rebuilds the world from
-- it with the same ids, so a world survives a save, a reload and a trip to a worker thread.
local math3d = require("modules.3d.math3d")

local Collide3D = {}
Collide3D.__index = Collide3D

local floor, abs, max, min, huge, ceil = math.floor, math.abs, math.max, math.min, math.huge, math.ceil

Collide3D.EPSILON = 0.001          -- how far short of a surface a trace stops, in metres
local EPS = Collide3D.EPSILON
local OFFSET, SPAN = 32768, 65536  -- grid cells from -32768 to 32767 on each axis
local TOUCH = EPS / 2              -- a box this close to a face is touching it, not inside it
local LARGE = 512                  -- a solid covering more cells than this is kept in a list instead
local STRIDE = 4                   -- cells per step of a long trace

--- opts.cell: grid cell size in metres (default 4).
function Collide3D.new(opts)
  opts = opts or {}
  return setmetatable({
    cell = opts.cell or 4,
    planes = {},                    -- every solid's planes, end to end: nx, ny, nz, d
    first = {}, count = {},         -- where a solid's planes start, and how many
    min_x = {}, min_y = {}, min_z = {}, max_x = {}, max_y = {}, max_z = {},
    enabled = {}, alive = {}, tags = {}, stamps = {},
    cells = {}, large = {}, is_large = {},
    solids = 0, last_id = 0, stamp = 0,
  }, Collide3D)
end

local function key(gx, gy, gz)
  return ((gz + OFFSET) * SPAN + (gy + OFFSET)) * SPAN + (gx + OFFSET)
end

--- The six planes of an axis-aligned box.
function Collide3D.box_planes(min_x, min_y, min_z, max_x, max_y, max_z)
  return { 1, 0, 0, max_x, -1, 0, 0, -min_x, 0, 1, 0, max_y, 0, -1, 0, -min_y, 0, 0, 1, max_z, 0, 0, -1, -min_z }
end

--- The corners of a convex solid given by planes, as a flat list x, y, z, ...
function Collide3D.brush_vertices(planes)
  local out = {}
  local n = #planes / 4
  for a = 0, n - 3 do
    for b = a + 1, n - 2 do
      for c = b + 1, n - 1 do
        local x, y, z = math3d.plane_point(
          planes[a * 4 + 1], planes[a * 4 + 2], planes[a * 4 + 3], planes[a * 4 + 4],
          planes[b * 4 + 1], planes[b * 4 + 2], planes[b * 4 + 3], planes[b * 4 + 4],
          planes[c * 4 + 1], planes[c * 4 + 2], planes[c * 4 + 3], planes[c * 4 + 4])
        if x then
          local inside = true
          for p = 0, n - 1 do
            if planes[p * 4 + 1] * x + planes[p * 4 + 2] * y + planes[p * 4 + 3] * z > planes[p * 4 + 4] + 1e-6 then inside = false break end
          end
          if inside then out[#out + 1] = x; out[#out + 1] = y; out[#out + 1] = z end
        end
      end
    end
  end
  return out
end

local function link(self, id)
  local cell = self.cell
  local x0, y0, z0 = floor(self.min_x[id] / cell), floor(self.min_y[id] / cell), floor(self.min_z[id] / cell)
  local x1, y1, z1 = floor(self.max_x[id] / cell), floor(self.max_y[id] / cell), floor(self.max_z[id] / cell)
  if (x1 - x0 + 1) * (y1 - y0 + 1) * (z1 - z0 + 1) > LARGE then
    self.large[#self.large + 1] = id
    self.is_large[id] = true
    return
  end
  local cells = self.cells
  for gz = z0, z1 do
    for gy = y0, y1 do
      for gx = x0, x1 do
        local k = key(gx, gy, gz)
        local list = cells[k]
        if not list then list = {}; cells[k] = list end
        list[#list + 1] = id
      end
    end
  end
end

local function unlink(self, id)
  if self.is_large[id] then
    self.is_large[id] = nil
    for index, other in ipairs(self.large) do
      if other == id then table.remove(self.large, index) break end
    end
    return
  end
  local cell, cells = self.cell, self.cells
  for gz = floor(self.min_z[id] / cell), floor(self.max_z[id] / cell) do
    for gy = floor(self.min_y[id] / cell), floor(self.max_y[id] / cell) do
      for gx = floor(self.min_x[id] / cell), floor(self.max_x[id] / cell) do
        local k = key(gx, gy, gz)
        local list = cells[k]
        if list then
          for index = 1, #list do
            if list[index] == id then table.remove(list, index) break end
          end
          if #list == 0 then cells[k] = nil end
        end
      end
    end
  end
end

--- Add a convex solid from its planes: a flat list of nx, ny, nz, d with unit normals
--- pointing out of the solid (n.p = d on the face). It must be closed. `tag` is whatever
--- you want back from `world:tag(id)`: a material name, an entity id. Returns the id.
function Collide3D:add_brush(planes, tag)
  self.changes = (self.changes or 0) + 1
  assert(type(planes) == "table" and #planes >= 16 and #planes % 4 == 0,
    "add_brush needs at least four planes as a flat list of nx, ny, nz, d")
  local corners = Collide3D.brush_vertices(planes)
  assert(#corners >= 12, "add_brush: these planes do not enclose a solid (check that the normals point outwards)")
  local x0, y0, z0, x1, y1, z1 = huge, huge, huge, -huge, -huge, -huge
  for index = 1, #corners, 3 do
    local x, y, z = corners[index], corners[index + 1], corners[index + 2]
    if x < x0 then x0 = x end; if x > x1 then x1 = x end
    if y < y0 then y0 = y end; if y > y1 then y1 = y end
    if z < z0 then z0 = z end; if z > z1 then z1 = z end
  end
  local id = self.last_id + 1
  self.last_id = id
  local store = self.planes
  self.first[id], self.count[id] = #store + 1, #planes / 4
  for index = 1, #planes do store[#store + 1] = planes[index] end
  self.min_x[id], self.min_y[id], self.min_z[id], self.max_x[id], self.max_y[id], self.max_z[id] = x0, y0, z0, x1, y1, z1
  self.enabled[id], self.alive[id], self.tags[id], self.stamps[id] = true, true, tag, 0
  self.solids = self.solids + 1
  link(self, id)
  return id
end

--- Add an axis-aligned box. Returns the id.
function Collide3D:add_box(min_x, min_y, min_z, max_x, max_y, max_z, tag)
  self.changes = (self.changes or 0) + 1
  assert(max_x > min_x and max_y > min_y and max_z > min_z, "add_box: the box has no volume (min must be below max on every axis)")
  local id = self.last_id + 1
  self.last_id = id
  local store = self.planes
  self.first[id], self.count[id] = #store + 1, 6
  local n = #store
  store[n + 1], store[n + 2], store[n + 3], store[n + 4] = 1, 0, 0, max_x
  store[n + 5], store[n + 6], store[n + 7], store[n + 8] = -1, 0, 0, -min_x
  store[n + 9], store[n + 10], store[n + 11], store[n + 12] = 0, 1, 0, max_y
  store[n + 13], store[n + 14], store[n + 15], store[n + 16] = 0, -1, 0, -min_y
  store[n + 17], store[n + 18], store[n + 19], store[n + 20] = 0, 0, 1, max_z
  store[n + 21], store[n + 22], store[n + 23], store[n + 24] = 0, 0, -1, -min_z
  self.min_x[id], self.min_y[id], self.min_z[id], self.max_x[id], self.max_y[id], self.max_z[id] = min_x, min_y, min_z, max_x, max_y, max_z
  self.enabled[id], self.alive[id], self.tags[id], self.stamps[id] = true, true, tag, 0
  self.solids = self.solids + 1
  link(self, id)
  return id
end

--- Take a solid out of the world. Its id is not reused.
function Collide3D:remove(id)
  self.changes = (self.changes or 0) + 1
  if not self.alive[id] then return false end
  unlink(self, id)
  self.alive[id], self.enabled[id], self.tags[id] = nil, nil, nil
  self.solids = self.solids - 1
  return true
end

--- Shift a solid by (dx, dy, dz), keeping its id: a door sliding, a lift rising. Whatever
--- stands on it is not moved with it; `modules.3d.platforms3d` does that.
function Collide3D:move(id, dx, dy, dz)
  self.changes = (self.changes or 0) + 1
  if not self.alive[id] then return false end
  unlink(self, id)
  local planes, p = self.planes, self.first[id]
  for _ = 1, self.count[id] do
    planes[p + 3] = planes[p + 3] + planes[p] * dx + planes[p + 1] * dy + planes[p + 2] * dz
    p = p + 4
  end
  self.min_x[id], self.max_x[id] = self.min_x[id] + dx, self.max_x[id] + dx
  self.min_y[id], self.max_y[id] = self.min_y[id] + dy, self.max_y[id] + dy
  self.min_z[id], self.max_z[id] = self.min_z[id] + dz, self.max_z[id] + dz
  link(self, id)
  return true
end

--- A disabled solid stays in the world but nothing collides with it: an open door.
function Collide3D:set_enabled(id, on)
  self.changes = (self.changes or 0) + 1
  if self.alive[id] then self.enabled[id] = on and true or false end
  return self
end

--- Is a solid switched on? (Off, nothing collides with it.)
function Collide3D:is_enabled(id) return self.enabled[id] == true end

--- A number that changes whenever a solid is added, removed, moved or switched.
function Collide3D:revision() return self.changes or 0 end
function Collide3D:tag(id) return self.tags[id] end
function Collide3D:size() return self.solids end

--- The box around a solid: min x, y, z then max x, y, z. nil for an id that is gone.
function Collide3D:bounds(id)
  if not self.alive[id] then return nil end
  return self.min_x[id], self.min_y[id], self.min_z[id], self.max_x[id], self.max_y[id], self.max_z[id]
end

-- Clip one move against one solid. Returns the fraction at which the box enters it (nil
-- when it does not), the normal of the face it enters through, and whether the box began
-- inside (then the fraction is 0 if it also ends inside, nil if it gets out).
local function clip(planes, p, n, sx, sy, sz, ex, ey, ez, hx, hy, hz)
  local enter, leave = -1, 1
  local enx, eny, enz = 0, 0, 0
  local start_out, end_out = false, false
  for _ = 1, n do
    local nx, ny, nz = planes[p], planes[p + 1], planes[p + 2]
    local d = planes[p + 3] + abs(nx) * hx + abs(ny) * hy + abs(nz) * hz      -- the face, pushed out by the box
    local d1 = nx * sx + ny * sy + nz * sz - d
    local d2 = nx * ex + ny * ey + nz * ez - d
    if d2 > 0 then end_out = true end
    if d1 > -TOUCH then
      -- On or in front of this face. Touching is not inside: a body placed exactly on a
      -- floor stands on it, and can slide along it.
      start_out = true
      if d2 >= d1 then return nil, 0, 0, 0, false end        -- and not approaching
    end
    if d1 > -TOUCH or d2 > 0 then
      if d1 > d2 then
        local f = (d1 - EPS) / (d1 - d2)
        if f > enter then enter, enx, eny, enz = f, nx, ny, nz end
      else
        local f = (d1 + EPS) / (d1 - d2)
        if f < leave then leave = f end
      end
    end
    p = p + 4
  end
  if not start_out then
    if end_out then return nil, 0, 0, 0, true end            -- inside, and walking out
    return 0, 0, 0, 0, true                                  -- inside the whole way
  end
  if enter < leave and enter > -1 then
    return enter < 0 and 0 or enter, enx, eny, enz, false
  end
  return nil, 0, 0, 0, false
end

--- Move a box with half extents hx, hy, hz (0 for a ray) from s towards e.
--- Returns fraction, nx, ny, nz, id, start_solid (see the top of the file).
function Collide3D:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
  hx, hy, hz = hx or 0, hy or 0, hz or 0
  local stamp = self.stamp + 1
  self.stamp = stamp
  local planes, first, count, enabled, stamps = self.planes, self.first, self.count, self.enabled, self.stamps
  local bx0, by0, bz0, bx1, by1, bz1 = self.min_x, self.min_y, self.min_z, self.max_x, self.max_y, self.max_z
  local best, bnx, bny, bnz, bid, start_solid = 1, 0, 0, 0, nil, false
  -- the whole move's box, to reject solids nowhere near it
  local wx0, wx1 = min(sx, ex) - hx - EPS, max(sx, ex) + hx + EPS
  local wy0, wy1 = min(sy, ey) - hy - EPS, max(sy, ey) + hy + EPS
  local wz0, wz1 = min(sz, ez) - hz - EPS, max(sz, ez) + hz + EPS

  local large = self.large
  for index = 1, #large do
    local id = large[index]
    if enabled[id] and bx0[id] <= wx1 and bx1[id] >= wx0 and by0[id] <= wy1 and by1[id] >= wy0 and bz0[id] <= wz1 and bz1[id] >= wz0 then
      local f, nx, ny, nz, inside = clip(planes, first[id], count[id], sx, sy, sz, ex, ey, ez, hx, hy, hz)
      if inside then start_solid = true end
      if f and f < best then best, bnx, bny, bnz, bid = f, nx, ny, nz, id end
    end
  end

  -- Walk the grid a few cells at a time, so a long ray looks at the cells along it and not
  -- at the whole box around it. A hit inside the stretch just walked is the first hit.
  local cell, cells = self.cell, self.cells
  local dx, dy, dz = ex - sx, ey - sy, ez - sz
  local reach = max(abs(dx), abs(dy), abs(dz))
  local steps = max(1, ceil(reach / (cell * STRIDE)))
  for step = 1, steps do
    local t0, t1 = (step - 1) / steps, step / steps
    if best <= t0 then break end
    local ax, ay, az = sx + dx * t0, sy + dy * t0, sz + dz * t0
    local cx, cy, cz = sx + dx * t1, sy + dy * t1, sz + dz * t1
    local gx0, gx1 = floor((min(ax, cx) - hx - EPS) / cell), floor((max(ax, cx) + hx + EPS) / cell)
    local gy0, gy1 = floor((min(ay, cy) - hy - EPS) / cell), floor((max(ay, cy) + hy + EPS) / cell)
    local gz0, gz1 = floor((min(az, cz) - hz - EPS) / cell), floor((max(az, cz) + hz + EPS) / cell)
    for gz = gz0, gz1 do
      for gy = gy0, gy1 do
        for gx = gx0, gx1 do
          local list = cells[((gz + OFFSET) * SPAN + (gy + OFFSET)) * SPAN + (gx + OFFSET)]
          if list then
            for index = 1, #list do
              local id = list[index]
              if stamps[id] ~= stamp then
                stamps[id] = stamp
                if enabled[id] and bx0[id] <= wx1 and bx1[id] >= wx0 and by0[id] <= wy1 and by1[id] >= wy0 and bz0[id] <= wz1 and bz1[id] >= wz0 then
                  local f, nx, ny, nz, inside = clip(planes, first[id], count[id], sx, sy, sz, ex, ey, ez, hx, hy, hz)
                  if inside then start_solid = true end
                  if f and f < best then best, bnx, bny, bnz, bid = f, nx, ny, nz, id end
                end
              end
            end
          end
        end
      end
    end
  end
  return best, bnx, bny, bnz, bid, start_solid
end

--- A ray from an origin along a direction for `length` metres (the direction need not be
--- a unit vector; `length` scales it). Returns fraction, nx, ny, nz, id; the hit point is
--- origin + direction * length * fraction.
function Collide3D:ray(ox, oy, oz, dx, dy, dz, length)
  length = length or 1
  return self:trace(ox, oy, oz, ox + dx * length, oy + dy * length, oz + dz * length, 0, 0, 0)
end

--- Would a box centred here be inside something? Returns the id of a solid it is in, or
--- nil. For a solid with slanted faces this errs towards "yes" within a few millimetres
--- of its edges.
function Collide3D:stuck(x, y, z, hx, hy, hz)
  local fraction, _, _, _, id, inside = self:trace(x, y, z, x, y, z, hx or 0, hy or 0, hz or 0)
  if inside and fraction == 0 then return id end
  return nil
end

--- Is this point inside a solid?
function Collide3D:solid_at(x, y, z)
  return self:stuck(x, y, z, 0, 0, 0) ~= nil
end

--- Can one point see another: nothing solid on the line between them.
function Collide3D:clear(ax, ay, az, bx, by, bz)
  return self:trace(ax, ay, az, bx, by, bz, 0, 0, 0) >= 1
end

--- Plain data for a save or a reload. Tags must themselves be plain data.
function Collide3D:snapshot()
  local solids = {}
  for id = 1, self.last_id do
    if self.alive[id] then
      local planes, p = {}, self.first[id]
      for index = 1, self.count[id] * 4 do planes[index] = self.planes[p + index - 1] end
      solids[id] = { planes = planes, tag = self.tags[id], enabled = self.enabled[id] }
    else
      solids[id] = false
    end
  end
  return { version = 1, cell = self.cell, solids = solids }
end

--- Rebuild a world from a snapshot. Every solid keeps its id.
function Collide3D.restore(data)
  assert(type(data) == "table" and data.version == 1, "Collide3D.restore: not a collide3d snapshot")
  local world = Collide3D.new({ cell = data.cell })
  for index = 1, #data.solids do
    local solid = data.solids[index]
    if solid then
      world.last_id = index - 1
      local id = world:add_brush(solid.planes, solid.tag)
      if solid.enabled == false then world:set_enabled(id, false) end
    end
  end
  world.last_id = #data.solids
  return world
end

--- Where a ray enters an axis-aligned box: the distance along the direction (in units of
--- its length), or nil when it misses or the box is behind. 0 when the origin is inside.
--- For the things that are not in the world: monsters, pickups, buttons.
function Collide3D.ray_box(ox, oy, oz, dx, dy, dz, min_x, min_y, min_z, max_x, max_y, max_z)
  local t0, t1 = 0, huge
  if abs(dx) < 1e-12 then
    if ox < min_x or ox > max_x then return nil end
  else
    local a, b = (min_x - ox) / dx, (max_x - ox) / dx
    if a > b then a, b = b, a end
    if a > t0 then t0 = a end; if b < t1 then t1 = b end
    if t0 > t1 then return nil end
  end
  if abs(dy) < 1e-12 then
    if oy < min_y or oy > max_y then return nil end
  else
    local a, b = (min_y - oy) / dy, (max_y - oy) / dy
    if a > b then a, b = b, a end
    if a > t0 then t0 = a end; if b < t1 then t1 = b end
    if t0 > t1 then return nil end
  end
  if abs(dz) < 1e-12 then
    if oz < min_z or oz > max_z then return nil end
  else
    local a, b = (min_z - oz) / dz, (max_z - oz) / dz
    if a > b then a, b = b, a end
    if a > t0 then t0 = a end; if b < t1 then t1 = b end
    if t0 > t1 then return nil end
  end
  return t0
end

--- Where a ray enters a sphere, as `ray_box` reports it; nil for a miss.
function Collide3D.ray_sphere(ox, oy, oz, dx, dy, dz, cx, cy, cz, radius)
  local mx, my, mz = ox - cx, oy - cy, oz - cz
  local a = dx * dx + dy * dy + dz * dz
  if a < 1e-18 then return nil end
  local b = mx * dx + my * dy + mz * dz
  local c = mx * mx + my * my + mz * mz - radius * radius
  if c <= 0 then return 0 end
  if b > 0 then return nil end
  local disc = b * b - a * c
  if disc < 0 then return nil end
  return (-b - math.sqrt(disc)) / a
end

return Collide3D
