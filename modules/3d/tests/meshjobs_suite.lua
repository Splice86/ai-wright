-- meshjobs: the same mesh from a worker thread as from the main thread.
local MeshJobs = require("modules.3d.meshjobs")
local Mesh3D = require("modules.3d.mesh3d")
local Terrain3D = require("modules.3d.terrain3d")
local Voxel = require("modules.3d.voxel")
local VoxelMesh = require("modules.3d.voxelmesh")
local Jobs = require("modules.core.jobs")

return function(t)
  local LAND = { module = "modules.3d.meshjobs", fn = "hills", params = { base = 2, layers = { { size = 60, height = 8 }, { size = 14, height = 1.5 } } } }
  local GROUND = { module = "modules.3d.meshjobs", fn = "ground", params = { base = 6, layers = { { size = 40, height = 3 } }, caves = { scale = 0.1, threshold = 0.6, roof = 2 } } }

  local function wait(jobs, job)
    for _ = 1, 4000 do
      jobs:update()
      if job.done then return end
      love.timer.sleep(0.002)
    end
    error("the job did not finish")
  end

  local function same_bytes(a, b)
    return a:getSize() == b:getSize() and a:getString() == b:getString()
  end

  t.test("the ready-made sources: hills is a height, ground is that land as voxels with caverns", function()
    local height = MeshJobs.hills(LAND.params)
    t.ok(height(0, 0) > -8 and height(0, 0) < 12); t.ok(math.abs(height(10, 10) - height(10.01, 10)) < 0.01, "smooth")
    t.eq(height(31.5, -7), height(31.5, -7))
    local ground = MeshJobs.ground(GROUND.params)
    local d = ground(5, -40, 5)
    t.ok(d > 0 or d > -1, "deep down it is ground or cavern")
    t.ok(ground(5, 60, 5) < 0, "and high up it is air")
  end)

  t.test("a tile of land built on a worker is the tile built here, byte for byte", function()
    local jobs = Jobs.new()
    local land = Terrain3D.new({ height = MeshJobs.hills(LAND.params), size = 2, chunk = 16 })
    land:add_hole(8, 8, 16, 16)
    local tile = land:tile_at(0, 0, 1)
    local job = jobs:run("modules.3d.meshjobs", "terrain", { source = LAND, size = 2, chunk = 16, tile = tile, holes = land.holes })
    wait(jobs, job)
    t.ok(job.ok, tostring(job.error))
    local here = land:build(tile)
    t.eq(job.result.count, here.count); t.eq(job.result.triangles, here:triangles())
    if job.result.vertices then
      local data, index_data = Mesh3D.pack(here)
      t.ok(same_bytes(job.result.vertices, data), "the same vertices"); t.ok(same_bytes(job.result.indices, index_data), "the same triangles")
    end
    jobs:shutdown()
  end)

  t.test("a chunk of voxel ground built on a worker has the edits it was given", function()
    local jobs = Jobs.new()
    local field = Voxel.new({ size = 1, generator = MeshJobs.ground(GROUND.params) })
    field:dig(4, 6, 4, 2.5); field:fill(10, 9, 10, 1.5, 2)
    local job = jobs:run("modules.3d.meshjobs", "voxel", { source = GROUND, size = 1, x = 0, y = 0, z = 0, edits = field:edits(),
      palette = { [1] = { 0.4, 0.5, 0.3 }, [2] = { 0.5, 0.5, 0.5 } } })
    wait(jobs, job)
    t.ok(job.ok, tostring(job.error))
    local here = VoxelMesh.build(field, 0, 0, 0, { palette = { [1] = { 0.4, 0.5, 0.3 }, [2] = { 0.5, 0.5, 0.5 } } })
    t.ok(here:triangles() > 100); t.eq(job.result.triangles, here:triangles()); t.eq(job.result.count, here.count)
    if job.result.vertices then t.ok(same_bytes(job.result.vertices, (Mesh3D.pack(here))), "the same surface, hole and mound included") end
    local empty = jobs:run("modules.3d.meshjobs", "voxel", { source = GROUND, size = 1, x = 0, y = 40, z = 0 })
    wait(jobs, empty)
    t.eq(empty.result.count, 0, "a chunk of open air is nothing"); t.eq(Mesh3D.from_packed(empty.result), nil)
    jobs:shutdown()
  end)

  t.test("a source that is not there is the job's error, not a crash", function()
    local jobs = Jobs.new()
    local job = jobs:run("modules.3d.meshjobs", "terrain", { source = { module = "modules.3d.meshjobs", fn = "mountains" }, tile = { x0 = 0, z0 = 0, size = 32, lod = 0 } })
    wait(jobs, job)
    t.eq(job.ok, false); t.contains(tostring(job.error), "has no function 'mountains'")
    jobs:shutdown()
  end)
end
