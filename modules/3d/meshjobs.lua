-- meshjobs: build terrain and voxel meshes on worker threads.
--
-- Meshing a tile of land or a chunk of voxels takes a millisecond or a few. One is nothing;
-- a landscape streaming in as the player runs is a stutter. These are the functions
-- `modules.core.jobs` runs on its workers to do that work off the main thread, and the
-- result comes back as packed vertex data ready to become a Mesh.
--
--   local jobs = require("modules.core.jobs").new()
--   local job = jobs:run("modules.3d.meshjobs", "terrain", {
--     source = { module = "modules.program.land", fn = "height", params = { seed = 7 } },
--     size = 2, chunk = 32, tile = tile,                     -- a tile from land:update()
--   })
--   -- each frame
--   jobs:update()
--   if job.done and job.ok then
--     renderer:set_mesh(tile.id, Mesh3D.from_packed(job.result), { triangles = job.result.triangles, owned = true })
--   end
--
-- A worker is a separate Lua state, so it cannot be handed the game's height function or
-- voxel generator. It is told where to find one instead: `source` names a module and a
-- function in it that, given `params` (plain data), *returns* the function:
--
--   -- modules/program/land.lua
--   function Land.height(params) return function(x, z) ... end end
--
-- The game uses the same factory on the main thread for walking and shooting, so both
-- sides have the same ground. Two ready-made sources are here: `hills` (layers of noise:
-- a height function) and `ground` (that land as voxels, with optional caverns).
--
-- For voxels, pass the `edits` that touch the chunk (`field:edits()`, plain data): the
-- worker builds the ground from the generator and replays them.
--
-- Boundaries: runs with no window (`love.data` only). Deterministic: the same arguments
-- give the same bytes on a worker as on the main thread.
local Terrain3D = require("modules.3d.terrain3d")
local Voxel = require("modules.3d.voxel")
local VoxelMesh = require("modules.3d.voxelmesh")
local Mesh3D = require("modules.3d.mesh3d")

local MeshJobs = {}

local function resolve(source)
  if type(source) ~= "table" or not source.module or not source.fn then
    error("meshjobs: `source` must be { module = ..., fn = ..., params = ... }", 0)
  end
  local factory = require(source.module)[source.fn]
  if type(factory) ~= "function" then error("meshjobs: " .. source.module .. " has no function '" .. tostring(source.fn) .. "'", 0) end
  return factory(source.params or {})
end

local function pack(geometry)
  local result = { count = geometry.count, triangles = #geometry.indices / 3 }
  if geometry.count == 0 then return result end
  local data, index_data, index_type = Mesh3D.pack(geometry)
  if data then
    result.vertices, result.indices, result.index_type = data, index_data, index_type
  else
    result.geometry = { vertices = geometry.vertices, indices = geometry.indices, count = geometry.count }     -- no JIT: plain tables
  end
  return result
end

--- A source: land as layers of smooth noise. params.base, params.layers = { { size =
--- metres across, height = metres up and down }, ... }. Returns height(x, z).
function MeshJobs.hills(params)
  local layers, base = params.layers or {}, params.base or 0
  return function(x, z)
    local y = base
    for index = 1, #layers do
      local layer = layers[index]
      y = y + (Voxel.noise3(x / layer.size + index * 17.3, index * 5.1, z / layer.size - index * 9.7) - 0.5) * 2 * layer.height
    end
    return y
  end
end

--- A source: that land as voxel ground. params as for `hills`, plus params.caves = {
--- scale, threshold, roof } for caverns at least `roof` metres under the surface.
--- Returns generator(x, y, z).
function MeshJobs.ground(params)
  local height, caves = MeshJobs.hills(params), params.caves
  return function(x, y, z)
    local d = height(x, z) - y
    if caves and d > (caves.roof or 3) then
      local n = Voxel.noise3(x * caves.scale, y * caves.scale, z * caves.scale)
      if n > caves.threshold then d = math.min(d, (caves.threshold - n) * 8) end
    end
    return d, d > 1.5 and 2 or 1
  end
end

--- Build one tile of land. args: source (a height factory), size, chunk, tile (from
--- `land:update` or `land:tile_at`), holes (the land's `holes` list), tile_scale.
function MeshJobs.terrain(args)
  local land = Terrain3D.new({ height = resolve(args.source), size = args.size, chunk = args.chunk, tile = args.tile_scale })
  land.holes = args.holes or {}
  return pack(land:build(args.tile))
end

--- Build one chunk of voxel ground. args: source (a generator factory), size, chunk, min
--- and max (for a field with edges), edits, x, y, z (the chunk), palette, ao.
function MeshJobs.voxel(args)
  local field = Voxel.new({ size = args.size, chunk = args.chunk, min = args.min, max = args.max, generator = resolve(args.source), edits = args.edits })
  return pack(VoxelMesh.build(field, args.x, args.y, args.z, { palette = args.palette, ao = args.ao }))
end

return MeshJobs
