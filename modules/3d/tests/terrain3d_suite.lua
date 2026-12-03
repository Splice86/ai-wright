-- terrain3d: large land from a height function, walked and meshed with no window.
local Terrain3D = require("modules.3d.terrain3d")
local Mover = require("modules.3d.mover3d")
local Voxel = require("modules.3d.voxel")
local MeshGen = require("modules.3d.meshgen")
local vec3 = require("modules.3d.math3d").vec3

return function(t)
  local function hills(x, z) return 6 * math.sin(x * 0.05) * math.cos(z * 0.04) + 0.02 * x end
  local function land(extra)
    local opts = { height = hills, size = 1, chunk = 16, radius = 200, detail = 48 }
    for key, value in pairs(extra or {}) do opts[key] = value end
    return Terrain3D.new(opts)
  end

  t.test("height and normal come straight from the function", function()
    local l = Terrain3D.new({ height = function(x) return 0.5 * x end })
    t.eq(l:height(10, 3), 5)
    local nx, ny, nz = l:normal(10, 3)
    t.near(nx, -0.4472, 1e-3); t.near(ny, 0.8944, 1e-3); t.near(nz, 0, 1e-9)
  end)

  t.test("a body lands on the land, a ray finds the hillside, and nothing is hit above it", function()
    local l = land()
    local ground = hills(30, 40)
    local fraction, _, ny, _, id = l:trace(30, ground + 10, 40, 30, ground - 10, 40, 0.35, 0.9, 0.35)
    t.ok(ny > 0.8); t.eq(id, 1)
    t.ok(ground + 10 - 20 * fraction - 0.9 >= ground - 0.05, "the feet are on the surface, not under it")
    t.ok(ground + 10 - 20 * fraction - 0.9 < ground + 0.4, "and not far above it")
    t.eq((l:trace(30, ground + 20, 40, 80, ground + 20, 40, 0.35, 0.9, 0.35)), 1)
    local f = l:ray(0, 3, 0, 1, 0, 0, 400)
    local x = 400 * f
    t.near(hills(x, 0), 3, 0.15, "the ray stops where the land rises to its height, at x = " .. x)
    t.eq(l:clear(0, 50, 0, 300, 50, 0), true); t.eq(l:clear(0, -50, 0, 300, 50, 0), false)
  end)

  t.test("a character walks a kilometre of hills and stays on the ground", function()
    local l = land()
    local body = Mover.new({ x = 0, y = hills(0, 0) + 1, z = 0 })
    local worst, airborne = 0, 0
    for tick = 1, 60 * 160 do
      Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, l)
      if tick > 30 then
        worst = math.max(worst, math.abs(body.y - hills(body.x, body.z)))
        if not body.on_ground then airborne = airborne + 1 end
      end
    end
    t.ok(body.x > 900, "it covered the distance: " .. body.x)
    t.ok(worst < 0.5, "never far from the surface: " .. worst)
    t.ok(airborne < 60 * 160 * 0.1, "and on the ground nearly all the way: " .. airborne .. " ticks in the air")
  end)

  t.test("a chunk is a grid of the land with a skirt, at the detail asked for", function()
    local l = land()
    local fine, coarse = l:build(l:tile_at(0, 0, 0)), l:build(l:tile_at(0, 0, 2))
    t.eq(fine:triangles(), 16 * 16 * 2 + 16 * 4 * 2); t.eq(coarse:triangles(), fine:triangles(), "a far tile has the same triangles")
    local _, _, _, cx1 = coarse:bounds()
    t.eq(cx1, 64, "over four times the width")
    local S, v = MeshGen.STRIDE, fine.vertices
    for n = 0, (17 * 17 - 1) * S, S do
      t.near(v[n + 2], hills(v[n + 1], v[n + 3]), 1e-9, "every surface vertex is on the land")
      t.ok(v[n + 5] > 0, "and its normal points up")
    end
    local x0, _, z0, x1, _, z1 = fine:bounds()
    t.eq(x0, 0); t.eq(z0, 0); t.eq(x1, 16); t.eq(z1, 16)
    -- the surface faces up
    for index = 1, 16 * 16 * 2 * 3, 3 do
      local a, b, c = (fine.indices[index] - 1) * S, (fine.indices[index + 1] - 1) * S, (fine.indices[index + 2] - 1) * S
      local _, ny = vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3], v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3])
      t.ok(ny > 0)
    end
  end)

  t.test("detail falls with distance, and the triangle count of a wide view stays modest", function()
    local l = land({ radius = 600, detail = 64, chunk = 32 })
    t.eq(l:lod_at(10), 0); t.eq(l:lod_at(100), 1); t.eq(l:lod_at(200), 2); t.eq(l:lod_at(1e6), 5)
    local changes = l:update(0, 0)
    local area, coarsest = 0, 0
    for _, tile in ipairs(changes.add) do area, coarsest = area + tile.size * tile.size, math.max(coarsest, tile.lod) end
    local smallest = (32 * 1) ^ 2
    t.ok(#changes.add < 250, "a 600 m view is a couple of hundred meshes: " .. #changes.add)
    t.ok(area / smallest > 1100, "where tiles all of the smallest size would be over a thousand: " .. area / smallest)
    t.ok(area >= math.pi * 600 * 600, "and they cover the whole view")
    t.ok(coarsest >= 3, "the far ones are large: lod " .. coarsest)
    t.eq(changes.add[1].lod, 0, "nearest first, at full detail")
    -- no two tiles overlap: together they tile the plane
    local seen = {}
    for _, tile in ipairs(changes.add) do
      for z = tile.z0, tile.z0 + tile.size - 32, 32 do
        for x = tile.x0, tile.x0 + tile.size - 32, 32 do
          local key = x .. "," .. z
          t.eq(seen[key], nil, "the ground at " .. key .. " is covered twice")
          seen[key] = true
        end
      end
    end
  end)

  t.test("moving the viewer adds what comes into range, drops what leaves, and can be spread over frames", function()
    local l = land()
    local first = l:update(0, 0, { max = 10 })
    t.eq(#first.add, 10); t.ok(first.pending > 30, "the rest wait")
    local guard = 0
    while l:update(0, 0, { max = 50 }).pending > 0 do guard = guard + 1; assert(guard < 100) end
    local count = #l:visible()
    t.eq(#l:update(0, 0).add, 0, "nothing more to do while the viewer stands still")
    local moved = l:update(400, 0)
    t.ok(#moved.add > 30 and #moved.remove > 30, "new land ahead, old land behind: +" .. #moved.add .. " -" .. #moved.remove)
    t.near(#l:visible(), count, count * 0.25)
    t.contains(moved.add[1].id, "land:")
  end)

  t.test("a patch of diggable ground sits flush in the land", function()
    local l = land()
    local field = Voxel.new({ size = 0.5, min = { 20, hills(24, 24) - 6, 20 }, max = { 28, hills(24, 24) + 6, 28 }, generator = Voxel.height(hills) })
    local both = Voxel.combine({ l, field })
    local body = Mover.new({ x = 14, y = hills(14, 24) + 0.5, z = 24 })
    local worst = 0
    for _ = 1, 60 * 3 do
      Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, both)
      if body.on_ground then worst = math.max(worst, math.abs(body.y - hills(body.x, 24))) end
    end
    t.ok(body.x > 30, "it walked across the patch: " .. body.x); t.ok(worst < 0.2, "without a step at its edges: " .. worst)
  end)

  t.test("a hole in the land is where voxels take over: a cave you can walk down into", function()
    local l = Terrain3D.new({ height = function() return 10 end, size = 1, chunk = 16, radius = 60 })     -- a flat plateau
    l:update(24, 24)
    l:add_hole(16, 16, 32, 32)
    local again = l:update(24, 24)
    t.eq(#again.add, 1, "the tile the hole is in is built again"); t.eq(again.add[1].x0, 16)
    local with_hole = l:build(again.add[1])
    t.eq(with_hole:triangles(), 0, "that tile is all hole: nothing of it is left, its skirt included")
    t.eq(l:build(l:tile_at(0, 0, 0)):triangles(), 16 * 16 * 2 + 16 * 4 * 2, "its neighbour is whole")
    -- nothing of the land is hit inside the hole; beside it the land is still there
    t.eq((l:trace(24, 20, 24, 24, 0, 24, 0.3, 0.9, 0.3)), 1)
    t.ok((l:trace(8, 20, 8, 8, 0, 8, 0.3, 0.9, 0.3)) < 1)
    -- voxels fill it with the same surface, and a sloping tunnel is cut into them
    local field = Voxel.new({ size = 1, min = { 16, -6, 16 }, max = { 32, 16, 32 }, generator = Voxel.height(function() return 10 end) })
    for step = 0, 10 do field:dig(18 + step * 1.1, 10.2 - step * 0.7, 24, 1.6) end
    local ground = Voxel.combine({ l, field })
    local body = Mover.new({ x = 10, y = 10, z = 24 })
    local lowest = 99
    for _ = 1, 60 * 6 do
      Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, ground)
      lowest = math.min(lowest, body.y)
    end
    t.ok(lowest < 6, "it walked off the plateau and down into the cave: " .. lowest)
    t.ok(body.x > 20 and body.x < 32, "and is inside it: " .. body.x)
    -- from down there the sky above the plateau cannot be seen: there is rock overhead
    t.eq(ground:clear(body.x, body.y + 1.6, body.z, body.x + 3, 30, body.z), false)
  end)

  t.test("a hole leaves nothing behind: no squares, and no skirts hanging where other ground will be dug", function()
    local land = Terrain3D.new({ height = function() return 5 end, size = 1, chunk = 16 })
    local whole = land:build(land:tile_at(16, 0, 0)):triangles()
    land:add_hole(8, 0, 40, 16)                                   -- over half of one tile and all of the next
    t.eq(land:build(land:tile_at(16, 0, 0)):triangles(), 0, "a tile wholly in a hole is nothing at all, skirt included")
    local half = land:build(land:tile_at(0, 0, 0))
    -- the west half is there: 8 x 16 squares, and a skirt along its three outer edges (8 + 16 + 8 pieces)
    t.eq(half:triangles(), 8 * 16 * 2 + (8 + 16 + 8) * 2)
    local x0, _, _, x1 = half:bounds()
    t.eq(x0, 0); t.eq(x1, 16, "the points are still there, unused")
    local S, v = require("modules.3d.meshgen").STRIDE, half.vertices
    for index = 1, #half.indices do
      local n = (half.indices[index] - 1) * S
      if v[n + 1] > 8.001 then error("a triangle reaches into the hole at x " .. v[n + 1]) end
    end
    t.ok(whole > 0)
  end)
end
