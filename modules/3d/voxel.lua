-- voxel: terrain you can dig and build, as a field of density.
--
-- The ground is not a mesh. It is a number at every point of a grid: positive inside the
-- ground, negative in the air, about the distance to the surface in metres. The surface is
-- where it crosses zero, which is why it can be smooth, overhang, and have caves. A
-- material id is kept beside each number.
--
-- The world is a function plus the edits made to it. `generator(x, y, z)` says what the
-- ground is anywhere (a mound, a height map minus the altitude, noise for caves); digging
-- and filling are recorded as a list. Only chunks that were looked at exist in memory, and
-- a save is the list of edits, however large the world is.
--
--   local Voxel = require("modules.3d.voxel")
--   local field = Voxel.new({
--     size = 0.5,                                   -- metres between grid points
--     min = { 0, -2, 0 }, max = { 32, 8, 32 },      -- the box the field covers; nothing outside it is hit
--     generator = function(x, y, z)
--       return 3 + Voxel.noise3(x * 0.2, 0, z * 0.2) * 2 - y, 1     -- density, material
--     end,
--   })
--
--   field:dig(x, y, z, 1.2)                         -- carve a sphere out
--   field:fill(x, y, z, 0.8, 2)                     -- add a sphere of material 2
--   local d = field:density(x, y, z)                -- > 0: inside the ground
--   local nx, ny, nz = field:normal(x, y, z)        -- which way the surface faces there
--
--   -- what changed, to rebuild only those meshes (modules.3d.voxelmesh)
--   for _, chunk in ipairs(field:take_dirty()) do ... chunk.x, chunk.y, chunk.z ... end
--
--   -- the same query everything else uses: a character walks on it unchanged
--   local fraction, nx, ny, nz, id, start_solid = field:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
--   Mover.step(body, input, dt, field)
--
--   -- joining it to ordinary polygon ground
--   generator = Voxel.height(function(x, z) return ground_height(x, z) end)   -- the same surface the polygons have
--   field:add_box(4, 0, 4, 8, 3, 6, 2)              -- a block of material 2: polygon shapes become diggable ground
--   field:add_brush(planes, 2)                      -- any convex solid, as collide3d and meshgen take it
--   field:cut_box(5, 0, 4, 6, 2, 6)                 -- and a doorway through it
--   Voxel.combine({ level_solids, field })          -- one thing to walk on and shoot at
--   -- the mesh is sealed to the field's box (modules.3d.voxelmesh), so where the generator
--   -- matches the polygon surface at the box's faces, the two meet with no gap
--   -- (That is the surface. A cavern that reaches a face of the box is cut off there and
--   -- shows whatever is beyond: make the generator close its caverns before the faces.)
--
--   -- ground with no edges: leave out min and max, and stream it round the viewer
--   local world = Voxel.new({ size = 1, generator = generator })
--   local changes = world:update(camera.x, camera.y, camera.z, 48, { max = 4 })
--   for _, chunk in ipairs(changes.add) do renderer:set_mesh(VoxelMesh.id("ground", chunk), VoxelMesh.build(world, chunk.x, chunk.y, chunk.z)) end
--   for _, chunk in ipairs(changes.remove) do renderer:remove_mesh(VoxelMesh.id("ground", chunk)) end
--
--   -- saving and reloading: the edits are plain data
--   local edits = field:edits()
--   local again = Voxel.new({ ... the same options ..., edits = edits })
--
-- `trace` samples the field under a body as it moves, half a grid step at a time, and
-- reports the surface's own normal, so slopes are slopes and not stairs. The body is
-- tested as a rounded shape (a narrow foot and rings up its height), which slides over
-- lumps where a box's corners would catch. A body that is touching or a little inside the
-- ground can always move out of it. A ray looks eight times as closely wherever there is
-- ground nearby, so a thin sliver left between two holes can still be hit. It is an
-- approximation: features much smaller than the body can be missed. And it is not cheap: a
-- character's step on voxel ground costs about a hundred times one on flat brushes. A
-- box nowhere near the field costs nothing, so only what is on the terrain pays. A handful
-- of characters is fine; a crowd on voxel ground needs a faster collider than this one.
-- `field:revision()` changes with every edit, which lets a body at rest on the ground
-- sleep until it is dug (`modules.3d.mover3d`).
--
-- Boundaries: pure Lua, no LÖVE, deterministic. The generator must be a pure function of
-- its arguments (`Voxel.noise3` is a noise that is); with the same generator and the same
-- edits two machines have the same ground.
local math3d = require("modules.3d.math3d")

local Voxel = {}
Voxel.__index = Voxel

local floor, sqrt, max, min, ceil, huge, abs = math.floor, math.sqrt, math.max, math.min, math.ceil, math.huge, math.abs

local EPS = 0.001

--- A repeatable noise in 0..1 for terrain functions: smooth, the same on every machine,
--- with no state. Scale the coordinates to choose the size of its features.
-- (No function is created inside the hot functions of this file: LuaJIT cannot compile a
-- function that makes a closure, and a closure per call is garbage per call.)
local function corner(i, j, k)
  local h = ((i + 1013) * 73856093 + (j + 2029) * 19349663 + (k + 3041) * 83492791) % 2147483647
  h = (h * 48271) % 2147483647
  return ((h * 69621) % 2147483647) / 2147483647
end
local function lerp(a, b, t) return a + (b - a) * t end

function Voxel.noise3(x, y, z)
  local xi, yi, zi = floor(x), floor(y), floor(z)
  local fx, fy, fz = x - xi, y - yi, z - zi
  fx, fy, fz = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy), fz * fz * (3 - 2 * fz)
  local x00 = lerp(corner(xi, yi, zi), corner(xi + 1, yi, zi), fx)
  local x10 = lerp(corner(xi, yi + 1, zi), corner(xi + 1, yi + 1, zi), fx)
  local x01 = lerp(corner(xi, yi, zi + 1), corner(xi + 1, yi, zi + 1), fx)
  local x11 = lerp(corner(xi, yi + 1, zi + 1), corner(xi + 1, yi + 1, zi + 1), fx)
  return lerp(lerp(x00, x10, fy), lerp(x01, x11, fy), fz)
end

--- A generator for ground whose surface is a height: `height(x, z)` gives the altitude of
--- the surface there. Use the same function the polygon terrain around it was built from
--- and the two surfaces agree where they meet.
function Voxel.height(height, material)
  material = material or 1
  return function(x, y, z) return height(x, z) - y, material end
end

--- opts.size (metres per grid step, default 0.5), opts.chunk (grid points per chunk side,
--- default 16), opts.min and opts.max ({ x, y, z }: the box covered), opts.generator
--- (function(x, y, z) -> density, material; default: all air), opts.edits (to replay),
--- opts.crumble (ground left beside a hole thinner than this fraction of a grid step falls
--- away with it; default 0.3, 0 to keep every scrap).
function Voxel.new(opts)
  opts = opts or {}
  local size = opts.size or 0.5
  -- With no box given the field has no edges: ground everywhere the generator says, in
  -- chunks made as they are needed and dropped again when the viewer has gone (`update`).
  local bounded = opts.min ~= nil or opts.max ~= nil
  local lo, hi = opts.min or { 0, 0, 0 }, opts.max or { 16, 16, 16 }
  if not bounded then lo, hi = { 0, 0, 0 }, { huge, huge, huge } end
  local self = setmetatable({
    bounded = bounded, loaded = {},
    size = size, chunk = opts.chunk or 16, generator = opts.generator,
    ox = lo[1], oy = lo[2], oz = lo[3],
    nx = bounded and max(1, ceil((hi[1] - lo[1]) / size)) or huge, ny = bounded and max(1, ceil((hi[2] - lo[2]) / size)) or huge,
    nz = bounded and max(1, ceil((hi[3] - lo[3]) / size)) or huge,
    chunks = {}, dirty = {}, edit_list = {}, version = 0,
    crumble = (opts.crumble or 0.3) * size,
  }, Voxel)
  self.max_x, self.max_y, self.max_z = self.ox + self.nx * size, self.oy + self.ny * size, self.oz + self.nz * size
  -- the edges of the box, for "is this anywhere near the field": none when it has no box
  self.lo_x, self.lo_y, self.lo_z = self.ox, self.oy, self.oz
  if not bounded then self.lo_x, self.lo_y, self.lo_z = -huge, -huge, -huge end
  for _, edit in ipairs(opts.edits or {}) do self:apply(edit) end
  return self
end

local function chunk_key(cx, cy, cz) return ((cz + 2048) * 4096 + (cy + 2048)) * 4096 + (cx + 2048) end

-- The chunk holding grid point (i, j, k), filled from the generator the first time.
local function chunk_at(self, cx, cy, cz)
  local key = chunk_key(cx, cy, cz)
  local chunk = self.chunks[key]
  if chunk then return chunk end
  local n, size, generator = self.chunk, self.size, self.generator
  local d, m = {}, {}
  local index = 0
  for k = 0, n - 1 do
    local z = self.oz + (cz * n + k) * size
    for j = 0, n - 1 do
      local y = self.oy + (cy * n + j) * size
      for i = 0, n - 1 do
        index = index + 1
        if generator then
          local density, material = generator(self.ox + (cx * n + i) * size, y, z)
          d[index], m[index] = density, material or 1
        else
          d[index], m[index] = -1, 0
        end
      end
    end
  end
  chunk = { d = d, m = m, x = cx, y = cy, z = cz }
  self.chunks[key] = chunk
  return chunk
end

--- The density and material at a grid point (i, j, k count from 0 at the box's min corner).
--- A point outside the box has the value of the nearest one inside, so the surface does
--- not turn a corner at the box's faces: a mound that sits on a floor has no underside.
function Voxel:get(i, j, k)
  if self.bounded then
    if i < 0 then i = 0 elseif i > self.nx then i = self.nx end
    if j < 0 then j = 0 elseif j > self.ny then j = self.ny end
    if k < 0 then k = 0 elseif k > self.nz then k = self.nz end
  end
  local n = self.chunk
  local cx, cy, cz = floor(i / n), floor(j / n), floor(k / n)
  local chunk = self.chunks[((cz + 2048) * 4096 + (cy + 2048)) * 4096 + (cx + 2048)] or chunk_at(self, cx, cy, cz)
  local index = ((k - cz * n) * n + (j - cy * n)) * n + (i - cx * n) + 1
  return chunk.d[index], chunk.m[index]
end

local function set(self, i, j, k, density, material)
  local n = self.chunk
  local cx, cy, cz = floor(i / n), floor(j / n), floor(k / n)
  local chunk = chunk_at(self, cx, cy, cz)
  local index = ((k - cz * n) * n + (j - cy * n)) * n + (i - cx * n) + 1
  chunk.d[index] = density
  chunk.edited = true                                  -- it now differs from what the generator makes: keep it
  if material then chunk.m[index] = material end
end

--- The density at any point in the world (blended between grid points). > 0 is ground.
--- A point outside the box has the value of the nearest point on it, so ground that
--- reaches the bottom of the box goes on down. (`trace` ignores anything wholly outside.)
function Voxel:density(x, y, z)
  local size = self.size
  local gx, gy, gz = (x - self.ox) / size, (y - self.oy) / size, (z - self.oz) / size
  if self.bounded then
    if gx < 0 then gx = 0 elseif gx > self.nx then gx = self.nx end
    if gy < 0 then gy = 0 elseif gy > self.ny then gy = self.ny end
    if gz < 0 then gz = 0 elseif gz > self.nz then gz = self.nz end
  end
  local i, j, k = floor(gx), floor(gy), floor(gz)
  local fx, fy, fz = gx - i, gy - j, gz - k
  local n = self.chunk
  local li, lj, lk = i % n, j % n, k % n
  if li < n - 1 and lj < n - 1 and lk < n - 1 and i < self.nx and j < self.ny and k < self.nz then
    -- the usual case: all eight corners are in one chunk, read them straight out of it
    local cx, cy, cz = (i - li) / n, (j - lj) / n, (k - lk) / n
    local chunk = self.chunks[((cz + 2048) * 4096 + (cy + 2048)) * 4096 + (cx + 2048)] or chunk_at(self, cx, cy, cz)
    local d, at, row, slab = chunk.d, (lk * n + lj) * n + li + 1, n, n * n
    local x00, x10 = d[at] + (d[at + 1] - d[at]) * fx, d[at + row] + (d[at + row + 1] - d[at + row]) * fx
    local x01, x11 = d[at + slab] + (d[at + slab + 1] - d[at + slab]) * fx, d[at + slab + row] + (d[at + slab + row + 1] - d[at + slab + row]) * fx
    local y0, y1 = x00 + (x10 - x00) * fy, x01 + (x11 - x01) * fy
    return y0 + (y1 - y0) * fz
  end
  local a = self:get(i, j, k); local b = self:get(i + 1, j, k)
  local c = self:get(i, j + 1, k); local d = self:get(i + 1, j + 1, k)
  local e = self:get(i, j, k + 1); local f = self:get(i + 1, j, k + 1)
  local g = self:get(i, j + 1, k + 1); local h = self:get(i + 1, j + 1, k + 1)
  local x00, x10, x01, x11 = a + (b - a) * fx, c + (d - c) * fx, e + (f - e) * fx, g + (h - g) * fx
  local y0, y1 = x00 + (x10 - x00) * fy, x01 + (x11 - x01) * fy
  return y0 + (y1 - y0) * fz
end

--- The way the surface faces near a point: a unit vector out of the ground. (0, 1, 0) where
--- the field is flat (deep inside, or in open air).
function Voxel:normal(x, y, z)
  local h = self.size * 0.5
  local gx = self:density(x + h, y, z) - self:density(x - h, y, z)
  local gy = self:density(x, y + h, z) - self:density(x, y - h, z)
  local gz = self:density(x, y, z + h) - self:density(x, y, z - h)
  local length = sqrt(gx * gx + gy * gy + gz * gz)
  if length < 1e-9 then return 0, 1, 0 end
  return -gx / length, -gy / length, -gz / length
end

local function mark(self, i0, j0, k0, i1, j1, k1)
  local n = self.chunk
  local low = self.bounded and 0 or -huge
  for cz = floor(max(low, k0 - 1) / n), floor(min(self.nz - 1, k1 + 1) / n) do
    for cy = floor(max(low, j0 - 1) / n), floor(min(self.ny - 1, j1 + 1) / n) do
      for cx = floor(max(low, i0 - 1) / n), floor(min(self.nx - 1, i1 + 1) / n) do
        self.dirty[chunk_key(cx, cy, cz)] = { x = cx, y = cy, z = cz }
      end
    end
  end
end

local function brush(self, x, y, z, radius, material, digging)
  local size = self.size
  local reach = radius + size
  local low = self.bounded and 0 or -huge
  local i0, i1 = max(low, floor((x - reach - self.ox) / size)), min(self.nx, ceil((x + reach - self.ox) / size))
  local j0, j1 = max(low, floor((y - reach - self.oy) / size)), min(self.ny, ceil((y + reach - self.oy) / size))
  local k0, k1 = max(low, floor((z - reach - self.oz) / size)), min(self.nz, ceil((z + reach - self.oz) / size))
  if i0 > i1 or j0 > j1 or k0 > k1 then return false end
  for k = k0, k1 do
    for j = j0, j1 do
      for i = i0, i1 do
        local dx, dy, dz = self.ox + i * size - x, self.oy + j * size - y, self.oz + k * size - z
        local distance = sqrt(dx * dx + dy * dy + dz * dz)
        local old = self:get(i, j, k)
        if digging then
          local carved = distance - radius < old and distance - radius or old              -- the lower of the two: carve
          -- A crust thinner than a fraction of a grid step crumbles: what is left beside a
          -- hole is either proper ground or nothing, never a shell too thin to stand on,
          -- collide with or shoot.
          if carved > 0 and carved < self.crumble and distance < radius + size then carved = -0.01 end
          if carved ~= old then set(self, i, j, k, carved) end
        elseif radius - distance > old then
          set(self, i, j, k, radius - distance, material)                                  -- the higher: add
        end
      end
    end
  end
  mark(self, i0, j0, k0, i1, j1, k1)
  self.version = self.version + 1
  return true
end

--- Carve a sphere out of the ground. Returns false when it is wholly outside the field.
function Voxel:dig(x, y, z, radius)
  self.edit_list[#self.edit_list + 1] = { kind = "dig", x = x, y = y, z = z, radius = radius }
  return brush(self, x, y, z, radius, nil, true)
end

--- Add a sphere of ground of a material.
function Voxel:fill(x, y, z, radius, material)
  self.edit_list[#self.edit_list + 1] = { kind = "fill", x = x, y = y, z = z, radius = radius, material = material or 1 }
  return brush(self, x, y, z, radius, material or 1, false)
end

-- Add (or cut away) a convex solid given by planes (nx, ny, nz, d each, normals outwards).
local function solid(self, planes, material, cutting)
  -- the box around the solid, from its corners
  local x0, y0, z0, x1, y1, z1 = huge, huge, huge, -huge, -huge, -huge
  local count = #planes / 4
  for a = 0, count - 3 do
    for b = a + 1, count - 2 do
      for c = b + 1, count - 1 do
        local x, y, z = math3d.plane_point(planes[a * 4 + 1], planes[a * 4 + 2], planes[a * 4 + 3], planes[a * 4 + 4],
          planes[b * 4 + 1], planes[b * 4 + 2], planes[b * 4 + 3], planes[b * 4 + 4],
          planes[c * 4 + 1], planes[c * 4 + 2], planes[c * 4 + 3], planes[c * 4 + 4])
        if x then
          local inside = true
          for p = 0, count - 1 do
            if planes[p * 4 + 1] * x + planes[p * 4 + 2] * y + planes[p * 4 + 3] * z > planes[p * 4 + 4] + 1e-6 then inside = false break end
          end
          if inside then
            x0, y0, z0, x1, y1, z1 = min(x0, x), min(y0, y), min(z0, z), max(x1, x), max(y1, y), max(z1, z)
          end
        end
      end
    end
  end
  if x0 == huge then return false end
  local size = self.size
  local low = self.bounded and 0 or -huge
  local i0, i1 = max(low, floor((x0 - self.ox) / size) - 1), min(self.nx, ceil((x1 - self.ox) / size) + 1)
  local j0, j1 = max(low, floor((y0 - self.oy) / size) - 1), min(self.ny, ceil((y1 - self.oy) / size) + 1)
  local k0, k1 = max(low, floor((z0 - self.oz) / size) - 1), min(self.nz, ceil((z1 - self.oz) / size) + 1)
  if i0 > i1 or j0 > j1 or k0 > k1 then return false end
  for k = k0, k1 do
    for j = j0, j1 do
      for i = i0, i1 do
        local x, y, z = self.ox + i * size, self.oy + j * size, self.oz + k * size
        local outside = -huge                               -- how far outside the solid: negative within it
        for p = 0, count - 1 do
          local d = planes[p * 4 + 1] * x + planes[p * 4 + 2] * y + planes[p * 4 + 3] * z - planes[p * 4 + 4]
          if d > outside then outside = d end
        end
        local old = self:get(i, j, k)
        if cutting then
          if outside < old then set(self, i, j, k, outside) end
        elseif -outside > old then
          set(self, i, j, k, -outside, material)
        end
      end
    end
  end
  mark(self, i0, j0, k0, i1, j1, k1)
  self.version = self.version + 1
  return true
end

local function copy_list(list)
  local out = {}
  for index = 1, #list do out[index] = list[index] end
  return out
end

--- Turn a convex solid into ground of a material. `planes` is a flat list of nx, ny, nz, d
--- with normals pointing outwards: what `collide3d`'s `add_brush` and `meshgen`'s `convex`
--- take, so a shape blocked out in polygons can become ground that is dug.
function Voxel:add_brush(planes, material)
  self.edit_list[#self.edit_list + 1] = { kind = "add_brush", planes = copy_list(planes), material = material or 1 }
  return solid(self, planes, material or 1, false)
end

--- Cut a convex solid out of the ground: a doorway, a trench, a room.
function Voxel:cut_brush(planes)
  self.edit_list[#self.edit_list + 1] = { kind = "cut_brush", planes = copy_list(planes) }
  return solid(self, planes, nil, true)
end

local function box_planes(x0, y0, z0, x1, y1, z1)
  return { 1, 0, 0, x1, -1, 0, 0, -x0, 0, 1, 0, y1, 0, -1, 0, -y0, 0, 0, 1, z1, 0, 0, -1, -z0 }
end

--- An axis-aligned box of ground, from its min and max corners.
function Voxel:add_box(x0, y0, z0, x1, y1, z1, material) return self:add_brush(box_planes(x0, y0, z0, x1, y1, z1), material) end
--- An axis-aligned box cut out of the ground.
function Voxel:cut_box(x0, y0, z0, x1, y1, z1) return self:cut_brush(box_planes(x0, y0, z0, x1, y1, z1)) end

--- Apply one recorded edit (an entry of `field:edits()`).
function Voxel:apply(edit)
  if edit.kind == "dig" then return self:dig(edit.x, edit.y, edit.z, edit.radius) end
  if edit.kind == "add_brush" then return self:add_brush(edit.planes, edit.material) end
  if edit.kind == "cut_brush" then return self:cut_brush(edit.planes) end
  return self:fill(edit.x, edit.y, edit.z, edit.radius, edit.material)
end

--- Every edit made so far, oldest first: plain data, and all a save needs.
function Voxel:edits() return self.edit_list end

--- The chunks whose surface may have changed since this was last called, in a fixed
--- order: { { x, y, z }, ... } in chunk coordinates.
function Voxel:take_dirty()
  local list = {}
  for key, chunk in pairs(self.dirty) do list[#list + 1] = { key = key, x = chunk.x, y = chunk.y, z = chunk.z } end
  table.sort(list, function(a, b) return a.key < b.key end)
  self.dirty = {}
  return list
end

--- For a field with no edges: say where the viewer is, and get back which chunks to mesh
--- and which meshes to drop. Returns { add = { { x, y, z }, ... nearest first }, remove =
--- { { x, y, z }, ... }, pending }. Chunks near the viewer are generated as they are
--- asked for; ones left far behind are forgotten again, unless they were dug or built in:
--- those are kept, since the generator cannot make them again. opts.max: at most this many
--- to add per call.
function Voxel:update(view_x, view_y, view_z, radius, opts)
  local span = self.chunk * self.size
  local reach = ceil(radius / span)
  local cx0, cy0, cz0 = floor((view_x - self.ox) / span), floor((view_y - self.oy) / span), floor((view_z - self.oz) / span)
  local wanted, list = {}, {}
  for cz = cz0 - reach, cz0 + reach do
    for cy = cy0 - reach, cy0 + reach do
      for cx = cx0 - reach, cx0 + reach do
        local dx, dy, dz = (cx + 0.5) * span + self.ox - view_x, (cy + 0.5) * span + self.oy - view_y, (cz + 0.5) * span + self.oz - view_z
        local distance = sqrt(dx * dx + dy * dy + dz * dz)
        if distance <= radius + span * 0.5 then
          local key = chunk_key(cx, cy, cz)
          wanted[key] = true
          if not self.loaded[key] then list[#list + 1] = { key = key, x = cx, y = cy, z = cz, distance = distance } end
        end
      end
    end
  end
  table.sort(list, function(a, b) if a.distance ~= b.distance then return a.distance < b.distance end return a.key < b.key end)
  local limit = opts and opts.max or #list
  local changes = { add = {}, remove = {}, pending = max(0, #list - limit) }
  for index = 1, min(limit, #list) do
    local chunk = list[index]
    changes.add[index] = chunk
    self.loaded[chunk.key] = { x = chunk.x, y = chunk.y, z = chunk.z }
  end
  local gone = {}
  for key in pairs(self.loaded) do if not wanted[key] then gone[#gone + 1] = key end end
  table.sort(gone)
  for _, key in ipairs(gone) do
    changes.remove[#changes.remove + 1] = self.loaded[key]
    self.loaded[key] = nil
    local chunk = self.chunks[key]
    if chunk and not chunk.edited then self.chunks[key] = nil end      -- the generator can make it again
  end
  return changes
end

--- How many chunks are held in memory.
function Voxel:chunk_count()
  local count = 0
  for _ in pairs(self.chunks) do count = count + 1 end
  return count
end

--- Every chunk the field's box covers, in a fixed order: for building all the meshes once.
function Voxel:all_chunks()
  local list, n = {}, self.chunk
  for cz = 0, floor((self.nz - 1) / n) do
    for cy = 0, floor((self.ny - 1) / n) do
      for cx = 0, floor((self.nx - 1) / n) do list[#list + 1] = { x = cx, y = cy, z = cz } end
    end
  end
  return list
end

-- How deep is a body in the ground? The body is tested as a rounded shape, not a box: a
-- narrow foot, a ring a little above it, rings at the middle and near the top, and the two
-- ends. Square corners catch on every lump; this glides over them, as a capsule does.
-- Returns the deepest density found and where (nil when it is clear).
local RING = { 1, 0, 0.5, 0.866, -0.5, 0.866, -1, 0, -0.5, -0.866, 0.5, -0.866 }
local function probe(self, x, y, z, hx, hy, hz)
  if hx == 0 and hy == 0 and hz == 0 then
    local d = self:density(x, y, z)
    if d > 0 then return d, x, y, z end
    return nil
  end
  local best, bx, by, bz = 0, nil, nil, nil
  local rise = (hx < hy and hx or hy) * 0.6
  local d = self:density(x, y - hy, z)
  if d > best then best, bx, by, bz = d, x, y - hy, z end
  d = self:density(x, y + hy, z)
  if d > best then best, bx, by, bz = d, x, y + hy, z end
  for level = 1, 4 do
    local py, scale = y - hy, 0.55                          -- the foot: narrow
    if level == 2 then py, scale = y - hy + rise, 1 elseif level == 3 then py, scale = y, 1 elseif level == 4 then py, scale = y + hy - rise, 1 end
    for index = 1, 11, 2 do
      local px, pz = x + RING[index] * hx * scale, z + RING[index + 1] * hz * scale
      d = self:density(px, py, pz)
      if d > best then best, bx, by, bz = d, px, py, pz end
    end
  end
  if bx then return best, bx, by, bz end
  return nil
end

-- Where a segment enters and leaves the field's box, as fractions of it (nil: it misses).
local function clip_axis(t0, t1, s, d, lo, hi)
  if abs(d) < 1e-12 then
    if s < lo or s > hi then return nil end
    return t0, t1
  end
  local a, b = (lo - s) / d, (hi - s) / d
  if a > b then a, b = b, a end
  if a > t0 then t0 = a end
  if b < t1 then t1 = b end
  if t0 > t1 then return nil end
  return t0, t1
end
local function clip_to_box(self, sx, sy, sz, dx, dy, dz, pad)
  if not self.bounded then return 0, 1 end
  local t0, t1 = clip_axis(0, 1, sx, dx, self.lo_x - pad, self.max_x + pad)
  if not t0 then return nil end
  t0, t1 = clip_axis(t0, t1, sy, dy, self.lo_y - pad, self.max_y + pad)
  if not t0 then return nil end
  return clip_axis(t0, t1, sz, dz, self.lo_z - pad, self.max_z + pad)
end

-- Is there ground at any corner of the grid cell a point is in? Then the surface is
-- close, and a ray has to look more carefully here.
local function near_ground(self, x, y, z)
  local size = self.size
  local i, j, k = floor((x - self.ox) / size), floor((y - self.oy) / size), floor((z - self.oz) / size)
  for c = 0, 7 do
    if self:get(i + c % 2, j + floor(c / 2) % 2, k + floor(c / 4)) > 0 then return true end
  end
  return false
end

Voxel.SKIN = 0.004       -- how far short of the surface a trace stops, in metres

-- Between `low` (clear) and `high` (in the ground) the body enters: close in on where.
local function hit(self, low, high, sx, sy, sz, dx, dy, dz, hx, hy, hz, length)
  local _, qx, qy, qz = probe(self, sx + dx * high, sy + dy * high, sz + dz * high, hx, hy, hz)
  -- halve the gap until it is under a millimetre or so of travel: a short move needs few
  -- halvings, and each one is a whole body's worth of samples
  local rounds = 2
  local gap = (high - low) * length
  while gap > 0.004 and rounds < 8 do rounds, gap = rounds + 1, gap * 0.5 end
  for _ = 1, rounds do
    local middle = (low + high) / 2
    local _, mx, my, mz = probe(self, sx + dx * middle, sy + dy * middle, sz + dz * middle, hx, hy, hz)
    if mx then high, qx, qy, qz = middle, mx, my, mz else low = middle end
  end
  -- Stop a little short of the surface, but never give back more than half of what was
  -- clear: on a very short move the whole stand-off would cancel the move, the body would
  -- never gather speed, and its moves would stay that short for ever.
  local back = Voxel.SKIN / length
  if back > low * 0.5 then back = low * 0.5 end
  local nx, ny, nz = self:normal(qx, qy, qz)
  return low - back, nx, ny, nz, 1, false
end

--- Move a body with half extents hx, hy, hz (0 for a ray) from s towards e through the
--- field. Returns fraction, nx, ny, nz, id, start_solid, exactly as `collide3d`'s trace
--- does (id is 1 when the ground was hit).
function Voxel:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
  hx, hy, hz = hx or 0, hy or 0, hz or 0
  local dx, dy, dz = ex - sx, ey - sy, ez - sz
  local length = sqrt(dx * dx + dy * dy + dz * dz)
  local ray = hx == 0 and hy == 0 and hz == 0
  -- only the part of the move inside the field's box matters
  local t_in, t_out = clip_to_box(self, sx, sy, sz, dx, dy, dz, max(hx, hy, hz))
  if not t_in then return 1, 0, 0, 0, nil, false end

  local depth, px, py, pz = probe(self, sx, sy, sz, hx, hy, hz)
  if depth then
    -- Already touching or a little inside (the ground is lumpy, and it can be filled
    -- around a body). A move that takes it out, or no deeper, is allowed; one that pushes
    -- further in is stopped by the surface it is in, so the body slides out along it.
    if length > 0 then
      local at_end = probe(self, ex, ey, ez, hx, hy, hz)
      if not at_end or at_end <= depth + 1e-4 then return 1, 0, 0, 0, nil, true end       -- out, or along: never deeper
    end
    -- Reported as an ordinary hit, not as "wedged": the mover then slides along the normal.
    local nx, ny, nz = self:normal(px, py, pz)
    return 0, nx, ny, nz, 1, false
  end
  if length == 0 then return 1, 0, 0, 0, nil, false end

  local span = (t_out - t_in) * length
  local steps = max(1, ceil(span / (self.size * 0.5)))
  local clear = t_in > 0 and t_in or 0
  for step = 1, steps do
    local t = t_in + (t_out - t_in) * step / steps
    if t > 1 then t = 1 end
    if probe(self, sx + dx * t, sy + dy * t, sz + dz * t, hx, hy, hz) then return hit(self, clear, t, sx, sy, sz, dx, dy, dz, hx, hy, hz, length) end
    if ray then
      -- A ray is thin and the ground can be thinner than a step (a sliver left between two
      -- holes). Where there is ground in this cell or the last, look eight times as closely.
      local middle = (clear + t) / 2
      if near_ground(self, sx + dx * t, sy + dy * t, sz + dz * t) or near_ground(self, sx + dx * middle, sy + dy * middle, sz + dz * middle)
        or near_ground(self, sx + dx * clear, sy + dy * clear, sz + dz * clear) then
        local before = clear
        for fine = 1, 7 do
          local ft = clear + (t - clear) * fine / 8
          if self:density(sx + dx * ft, sy + dy * ft, sz + dz * ft) > 0 then return hit(self, before, ft, sx, sy, sz, dx, dy, dz, hx, hy, hz, length) end
          before = ft
        end
      end
    end
    clear = t
  end
  return 1, 0, 0, 0, nil, false
end

--- The push that takes a body out of the ground it is in: dx, dy, dz (0, 0, 0 when it is
--- clear). Lumpy ground and a sampled collider let a body sink in a little now and then;
--- `modules.3d.mover3d` asks for this before every move, so that never builds up.
function Voxel:unstick(x, y, z, hx, hy, hz)
  local ox, oy, oz = x, y, z
  if max(hx, hy, hz) > 0 and (x + hx < self.lo_x or x - hx > self.max_x or y + hy < self.lo_y or y - hy > self.max_y
    or z + hz < self.lo_z or z - hz > self.max_z) then
    return 0, 0, 0
  end
  for _ = 1, 4 do
    local depth, px, py, pz = probe(self, x, y, z, hx, hy, hz)
    if not depth then break end
    local nx, ny, nz = self:normal(px, py, pz)
    local push = depth + Voxel.SKIN
    if push > self.size then push = self.size end           -- never more than a cell at a time
    x, y, z = x + nx * push, y + ny * push, z + nz * push
  end
  if probe(self, x, y, z, hx, hy, hz) then
    -- pushed from one side into the other: a notch too narrow for it. Lift it out instead.
    for lift = 1, 8 do
      if not probe(self, ox, oy + lift * 0.1, oz, hx, hy, hz) then return 0, lift * 0.1, 0 end
    end
  end
  return x - ox, y - oy, z - oz
end

--- A number that changes whenever the ground is dug or built.
function Voxel:revision() return self.version end

--- A ray: origin, direction, length. Returns fraction, nx, ny, nz, id.
function Voxel:ray(ox, oy, oz, dx, dy, dz, length)
  length = length or 1
  return self:trace(ox, oy, oz, ox + dx * length, oy + dy * length, oz + dz * length, 0, 0, 0)
end

--- Can one point see another through the field? (A point inside the ground sees nothing.)
function Voxel:clear(ax, ay, az, bx, by, bz)
  local fraction, _, _, _, _, inside = self:trace(ax, ay, az, bx, by, bz, 0, 0, 0)
  return fraction >= 1 and not inside
end

--- Several things to bump into, as one: a level of brushes (`modules.3d.collide3d`), a
--- voxel field, anything else with a `trace`. The nearest hit wins. Beyond the usual
--- results it returns which member was hit (its place in the list) as a seventh value.
function Voxel.combine(worlds)
  local joined = { worlds = worlds }
  function joined:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
    local best, bnx, bny, bnz, bid, solid, which = 1, 0, 0, 0, nil, false, nil
    for index = 1, #worlds do
      local fraction, nx, ny, nz, id, start_solid = worlds[index]:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
      if start_solid then solid = true end
      if fraction < best then best, bnx, bny, bnz, bid, which = fraction, nx, ny, nz, id, index end
    end
    return best, bnx, bny, bnz, bid, solid, which
  end
  function joined:ray(ox, oy, oz, dx, dy, dz, length)
    length = length or 1
    return self:trace(ox, oy, oz, ox + dx * length, oy + dy * length, oz + dz * length, 0, 0, 0)
  end
  function joined:clear(ax, ay, az, bx, by, bz)
    local fraction, _, _, _, _, inside = self:trace(ax, ay, az, bx, by, bz, 0, 0, 0)
    return fraction >= 1 and not inside
  end
  -- a number that changes whenever any member's ground changes: a body at rest can stay
  -- asleep until it does (`modules.3d.mover3d`)
  function joined:revision()
    local total = 0
    for index = 1, #worlds do
      local world = worlds[index]
      if world.revision then total = total + world:revision() elseif world.version then total = total + world.version end
    end
    return total
  end
  -- the push out of whatever member the body is in, as long as that does not put it into another
  function joined:unstick(x, y, z, hx, hy, hz)
    for index = 1, #worlds do
      local world = worlds[index]
      if world.unstick then
        local dx, dy, dz = world:unstick(x, y, z, hx, hy, hz)
        if dx ~= 0 or dy ~= 0 or dz ~= 0 then
          if self:trace(x, y, z, x + dx, y + dy, z + dz, hx, hy, hz) >= 1 then return dx, dy, dz end
        end
      end
    end
    return 0, 0, 0
  end
  return joined
end

return Voxel
