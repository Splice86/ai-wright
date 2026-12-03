-- terrain3d: large open land from a height function.
--
-- The land is `height(x, z)`: any function (a height map image sampled, layered noise, a
-- formula). Nothing is stored. Around the viewer it is cut into square chunks, each built as
-- a mesh at a level of detail that halves with distance, so a few kilometres of land costs
-- about as many triangles as a few hundred metres. Walking on it is cheap: the ground under
-- a point is one call to the function.
--
--   local Terrain3D = require("modules.3d.terrain3d")
--   local land = Terrain3D.new({
--     height = function(x, z) return 12 * Voxel.noise3(x * 0.01, 0, z * 0.01) + 3 * Voxel.noise3(x * 0.05, 7, z * 0.05) end,
--     size = 1,              -- metres between samples at full detail
--     chunk = 32,            -- samples along a chunk's side: a chunk is 32 m here
--     radius = 600,          -- how far from the viewer land is built
--     detail = 96,           -- full detail within this distance; half within twice it; and so on
--   })
--
--   -- each frame (or when the viewer has moved): what to build and what to drop
--   local changes = land:update(camera.x, camera.z, { max = 4 })        -- at most 4 new meshes a frame
--   for _, tile in ipairs(changes.add) do renderer:set_mesh(tile.id, land:build(tile), { texture = "grass" }) end
--   for _, id in ipairs(changes.remove) do renderer:remove_mesh(id) end
--   land:draw(scene)                                                   -- adds the built chunks; those out of view are culled
--
--   -- the same query as every other kind of ground
--   Mover.step(body, input, dt, land)
--   local y = land:height(x, z)
--   local nx, ny, nz = land:normal(x, z)
--
-- Caves and other diggable ground: the land itself has no caves (a height has no
-- overhang), so cut a hole and put a voxel field in it:
--
--   land:add_hole(40, 40, 72, 72)                                   -- the land stops here
--   local field = Voxel.new({ size = 1, min = { 40, -30, 40 }, max = { 72, 40, 72 },
--     generator = function(x, y, z)
--       local d = land:height(x, z) - y                             -- the same surface as the land...
--       local cave = Voxel.noise3(x * 0.08, y * 0.08, z * 0.08)     -- ...with caves through it
--       return cave > 0.62 and math.min(d, 0.62 - cave) or d, 1
--     end })
--   local ground = Voxel.combine({ land, field })                   -- walk on both; dig the voxels
--
-- Each chunk has a skirt (its edge turned down), which hides the cracks where a chunk meets
-- a coarser neighbour. There is none where a hole is: the ground there is someone else's,
-- and may be dug away. `opts.color(x, y, z, steepness)` returns r, g, b for a vertex; the
-- default is grass on the flat and rock on the steep.
--
-- Limits: a height function has no caves or overhangs (that is what voxels are for), and
-- chunks are built on the calling thread: `land:build` is plain data in and out, so a
-- game with a long view should run it through `modules.core.jobs`.
--
-- Boundaries: pure Lua, no LÖVE, deterministic. The only state is which chunks are
-- currently wanted.
local MeshGen = require("modules.3d.meshgen")

local Terrain3D = {}
Terrain3D.__index = Terrain3D

local floor, sqrt, max, min, ceil, abs = math.floor, math.sqrt, math.max, math.min, math.ceil, math.abs
local SKIN = 0.004

local function default_color(_, _, _, steepness)
  if steepness > 0.45 then return 0.50, 0.48, 0.46 end        -- rock
  local t = steepness / 0.45
  return 0.30 + 0.20 * t, 0.50 - 0.05 * t, 0.22 + 0.20 * t    -- grass, greying as it steepens
end

--- opts.height (required: function(x, z) -> y), opts.size (1), opts.chunk (32), opts.radius
--- (600), opts.detail (96), opts.max_lod (5), opts.color, opts.tile (texture repeats per
--- metre, default 0.25), opts.prefix (mesh id prefix, default "land").
function Terrain3D.new(opts)
  assert(type(opts) == "table" and type(opts.height) == "function", "Terrain3D.new needs a height(x, z) function")
  return setmetatable({
    height_fn = opts.height, size = opts.size or 1, chunk = opts.chunk or 32, radius = opts.radius or 600,
    detail = opts.detail or 96, max_lod = opts.max_lod or 5, color = opts.color or default_color,
    tile = opts.tile or 0.25, prefix = opts.prefix or "land",
    loaded = {}, order = {}, holes = {},
  }, Terrain3D)
end

--- Leave a rectangular hole in the land (in x and z): no surface is drawn there and
--- nothing is hit there. It is where other ground takes over: a voxel field whose box
--- covers the hole and whose generator is `Voxel.height(land.height_fn)` meets the land
--- exactly at the hole's edge, and can then be dug into caves, mine shafts and tunnels.
--- Align the hole to the land's full-detail grid (multiples of `size`) for a clean join.
function Terrain3D:add_hole(x0, z0, x1, z1)
  self.holes[#self.holes + 1] = { x0, z0, x1, z1 }
  -- the tiles it touches are built again on the next update
  for _, entry in pairs(self.loaded) do
    if entry.x0 < x1 and entry.x0 + entry.size > x0 and entry.z0 < z1 and entry.z0 + entry.size > z0 then entry.stale = true end
  end
  return self
end

local function in_hole(holes, x, z)
  for index = 1, #holes do
    local hole = holes[index]
    if x > hole[1] and x < hole[3] and z > hole[2] and z < hole[4] then return true end
  end
  return false
end

--- The altitude of the land at a place.
function Terrain3D:height(x, z) return self.height_fn(x, z) end

--- The way the land faces at a place: a unit vector, up on flat ground.
function Terrain3D:normal(x, z, step)
  local h, f = step or self.size * 0.5, self.height_fn
  local gx, gz = f(x + h, z) - f(x - h, z), f(x, z + h) - f(x, z - h)
  local length = sqrt(gx * gx + 4 * h * h + gz * gz)
  return -gx / length, 2 * h / length, -gz / length
end

-- How far a body is under the land (its centre and four points round its foot); nil if clear.
local function depth(self, x, y, z, hx, hy, hz)
  local f, bottom, holes = self.height_fn, y - hy, self.holes
  local open = #holes > 0                                   -- over a hole there is no land to be under
  local deepest, px, pz = 0, x, z
  if not (open and in_hole(holes, x, z)) then deepest = f(x, z) - bottom end
  if hx > 0 or hz > 0 then
    local d
    if not (open and in_hole(holes, x + hx, z)) then d = f(x + hx, z) - bottom; if d > deepest then deepest, px, pz = d, x + hx, z end end
    if not (open and in_hole(holes, x - hx, z)) then d = f(x - hx, z) - bottom; if d > deepest then deepest, px, pz = d, x - hx, z end end
    if not (open and in_hole(holes, x, z + hz)) then d = f(x, z + hz) - bottom; if d > deepest then deepest, px, pz = d, x, z + hz end end
    if not (open and in_hole(holes, x, z - hz)) then d = f(x, z - hz) - bottom; if d > deepest then deepest, px, pz = d, x, z - hz end end
  end
  if deepest > 0 then return deepest, px, pz end
  return nil
end

--- Move a body with half extents hx, hy, hz (0 for a ray) from s towards e over the land.
--- Returns fraction, nx, ny, nz, id, start_solid, as `collide3d`'s trace does.
function Terrain3D:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
  hx, hy, hz = hx or 0, hy or 0, hz or 0
  local dx, dy, dz = ex - sx, ey - sy, ez - sz
  local length = sqrt(dx * dx + dy * dy + dz * dz)
  local under, px, pz = depth(self, sx, sy, sz, hx, hy, hz)
  if under then
    -- already in the ground: a move that takes it out, or no deeper, is free
    if length > 0 then
      local at_end = depth(self, ex, ey, ez, hx, hy, hz)
      if not at_end or at_end < under - 1e-6 then return 1, 0, 0, 0, nil, true end
    end
    local nx, ny, nz = self:normal(px, pz)
    return 0, nx, ny, nz, 1, false
  end
  if length == 0 then return 1, 0, 0, 0, nil, false end
  local flat = sqrt(dx * dx + dz * dz)
  local steps = max(1, ceil(flat / (self.size * 0.5)))
  local clear = 0
  for step = 1, steps do
    local t = step / steps
    if depth(self, sx + dx * t, sy + dy * t, sz + dz * t, hx, hy, hz) then
      local low, high = clear, t
      for _ = 1, 8 do
        local middle = (low + high) / 2
        if depth(self, sx + dx * middle, sy + dy * middle, sz + dz * middle, hx, hy, hz) then high = middle else low = middle end
      end
      local _, qx, qz = depth(self, sx + dx * high, sy + dy * high, sz + dz * high, hx, hy, hz)
      local back = SKIN / length                           -- stop short, but keep half of any progress
      if back > low * 0.5 then back = low * 0.5 end
      local nx, ny, nz = self:normal(qx or sx + dx * high, qz or sz + dz * high)
      return low - back, nx, ny, nz, 1, false
    end
    clear = t
  end
  return 1, 0, 0, 0, nil, false
end

--- A number that changes when the land does (a hole is cut).
function Terrain3D:revision() return #self.holes end

--- A ray from o along the unit direction d, `length` metres (default 1). Returns as `trace`
--- does: the fraction of the way it got, and the land's normal where it struck.
function Terrain3D:ray(ox, oy, oz, dx, dy, dz, length)
  length = length or 1
  return self:trace(ox, oy, oz, ox + dx * length, oy + dy * length, oz + dz * length, 0, 0, 0)
end

--- Can one point see another over the land? (A point under the ground sees nothing.)
function Terrain3D:clear(ax, ay, az, bx, by, bz)
  local fraction, _, _, _, _, inside = self:trace(ax, ay, az, bx, by, bz, 0, 0, 0)
  return fraction >= 1 and not inside
end

--- The lift that puts a body back on top of the land it has sunk into: dx, dy, dz.
function Terrain3D:unstick(x, y, z, hx, hy, hz)
  local under = depth(self, x, y, z, hx or 0, hy or 0, hz or 0)
  if under then return 0, under + SKIN, 0 end
  return 0, 0, 0
end

--- The level of detail for a chunk whose centre is `distance` away: 0 is full detail.
function Terrain3D:lod_at(distance)
  local lod, reach = 0, self.detail
  while distance > reach and lod < self.max_lod do lod, reach = lod + 1, reach * 2 end
  return lod
end

--- A tile of the land: the square from (x0, z0), `chunk * size * 2 ^ lod` metres a side.
--- `update` hands these out; this makes one directly.
function Terrain3D:tile_at(x0, z0, lod)
  local size = self.chunk * self.size * 2 ^ lod
  return { id = self.prefix .. ":" .. lod .. ":" .. (x0 / size) .. "," .. (z0 / size), key = lod .. ":" .. (x0 / size) .. "," .. (z0 / size),
    x0 = x0, z0 = z0, size = size, lod = lod }
end

--- Geometry for a tile (as `update` gives them). Every tile has the same number of
--- triangles whatever its size: a far one covers more land with them.
function Terrain3D:build(chunk)
  local g = MeshGen.new()
  local f, tile, color = self.height_fn, self.tile, self.color
  local cells = self.chunk
  local step = chunk.size / cells
  local x0, z0 = chunk.x0, chunk.z0
  local side = cells + 1
  for j = 0, cells do
    for i = 0, cells do
      local x, z = x0 + i * step, z0 + j * step
      local y = f(x, z)
      local gx, gz = f(x + step, z) - f(x - step, z), f(x, z + step) - f(x, z - step)
      local length = sqrt(gx * gx + 4 * step * step + gz * gz)
      local ny = 2 * step / length
      local r, gr, b = color(x, y, z, 1 - ny)
      g:color(r, gr, b, 1)
      g:vertex(x, y, z, -gx / length, ny, -gz / length, x * tile, z * tile)
    end
  end
  local holes = self.holes
  for j = 0, cells - 1 do
    for i = 0, cells - 1 do
      -- a square whose middle is over a hole is left out
      if #holes == 0 or not in_hole(holes, x0 + (i + 0.5) * step, z0 + (j + 0.5) * step) then
        local a = j * side + i + 1
        local b, c, d = a + 1, a + side + 1, a + side
        g:triangle(a, d, c)
        g:triangle(a, c, b)
      end
    end
  end
  -- the skirt: the edge turned down, to cover the crack beside a coarser neighbour
  local drop = step * 1.5
  local S, v = MeshGen.STRIDE, g.vertices
  local function skirt(i0, j0, i1, j1)
    local a, b = j0 * side + i0 + 1, j1 * side + i1 + 1
    local an, bn = (a - 1) * S, (b - 1) * S
    g:color(v[an + 9], v[an + 10], v[an + 11], 1)
    local c = g:vertex(v[bn + 1], v[bn + 2] - drop, v[bn + 3], v[bn + 4], v[bn + 5], v[bn + 6], v[bn + 7], v[bn + 8])
    local d = g:vertex(v[an + 1], v[an + 2] - drop, v[an + 3], v[an + 4], v[an + 5], v[an + 6], v[an + 7], v[an + 8])
    g:triangle(a, b, c)
    g:triangle(a, c, d)
  end
  -- (not where the square it hangs from was left out for a hole: other ground is there,
  -- and when that ground is dug away a skirt would be left standing in the pit)
  local function there(i, j)
    return #holes == 0 or not in_hole(holes, x0 + (i + 0.5) * step, z0 + (j + 0.5) * step)
  end
  for i = 0, cells - 1 do
    if there(i, 0) then skirt(i + 1, 0, i, 0) end                           -- north edge (facing -Z)
    if there(i, cells - 1) then skirt(i, cells, i + 1, cells) end           -- south
  end
  for j = 0, cells - 1 do
    if there(0, j) then skirt(0, j, 0, j + 1) end                           -- west
    if there(cells - 1, j) then skirt(cells, j + 1, cells, j) end           -- east
  end
  return g
end

--- Say where the viewer is. Returns { add = { tile, ... nearest first }, remove = { id,
--- ... }, pending }: the tiles to build (`land:build(tile)`, registered under `tile.id`) and
--- the meshes to drop since the last call. The land is covered by square tiles that double
--- in size with distance, so a wide view is a few dozen meshes, not thousands. opts.max:
--- build at most this many per call (the rest come next time).
function Terrain3D:update(view_x, view_z, opts)
  local span = self.chunk * self.size
  local top = span * 2 ^ self.max_lod
  local wanted, list = {}, {}
  local function visit(x0, z0, size, lod)
    local dx = max(x0 - view_x, 0, view_x - (x0 + size))
    local dz = max(z0 - view_z, 0, view_z - (z0 + size))
    local distance = sqrt(dx * dx + dz * dz)
    if distance > self.radius then return end
    if lod > 0 and distance < self.detail * 2 ^ (lod - 1) then
      -- too near to be this coarse: four tiles of half the size
      local half = size / 2
      visit(x0, z0, half, lod - 1); visit(x0 + half, z0, half, lod - 1)
      visit(x0, z0 + half, half, lod - 1); visit(x0 + half, z0 + half, half, lod - 1)
      return
    end
    local chunk = self:tile_at(x0, z0, lod)
    wanted[chunk.key] = true
    local have = self.loaded[chunk.key]
    if not have or have.stale then
      chunk.distance = distance
      list[#list + 1] = chunk
    end
  end
  for tz = floor((view_z - self.radius) / top), floor((view_z + self.radius) / top) do
    for tx = floor((view_x - self.radius) / top), floor((view_x + self.radius) / top) do
      visit(tx * top, tz * top, top, self.max_lod)
    end
  end
  table.sort(list, function(a, b) if a.distance ~= b.distance then return a.distance < b.distance end return a.key < b.key end)
  local limit = opts and opts.max or #list
  local changes = { add = {}, remove = {}, pending = max(0, #list - limit) }
  for index = 1, min(limit, #list) do
    local chunk = list[index]
    changes.add[index] = chunk
    local mx, mz = chunk.x0 + chunk.size / 2, chunk.z0 + chunk.size / 2
    self.loaded[chunk.key] = { id = chunk.id, lod = chunk.lod, x0 = chunk.x0, z0 = chunk.z0, size = chunk.size,
      center = { mx, self.height_fn(mx, mz), mz } }
  end
  local gone = {}
  for key in pairs(self.loaded) do if not wanted[key] then gone[#gone + 1] = key end end
  table.sort(gone)
  -- a tile is dropped only once what replaces it is built, so the land never shows a gap
  if changes.pending == 0 then
    for _, key in ipairs(gone) do
      changes.remove[#changes.remove + 1] = self.loaded[key].id
      self.loaded[key] = nil
    end
  end
  return changes
end

--- Add every built chunk to a scene (`modules.3d.scene3d`), each with where it is and
--- how big, so the ones out of view are not drawn. Returns how many.
function Terrain3D:draw(scene)
  local opts = self.draw_opts or { center = nil, radius = 0 }
  self.draw_opts = opts
  local count = 0
  for _, entry in pairs(self.loaded) do
    opts.center, opts.radius = entry.center, entry.size * 1.1
    scene:mesh(entry.id, 0, 0, 0, opts)
    count = count + 1
  end
  return count
end

--- The mesh ids of every chunk currently built, sorted.
function Terrain3D:visible()
  local ids = {}
  for _, entry in pairs(self.loaded) do ids[#ids + 1] = entry.id end
  table.sort(ids)
  return ids
end

return Terrain3D
