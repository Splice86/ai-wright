-- voxel and voxelmesh: ground as a field, dug and filled, meshed and walked on, headless.
local Voxel = require("modules.3d.voxel")
local VoxelMesh = require("modules.3d.voxelmesh")
local Mover = require("modules.3d.mover3d")
local Collide3D = require("modules.3d.collide3d")
local MeshGen = require("modules.3d.meshgen")
local json = require("modules.core.json")
local vec3 = require("modules.3d.math3d").vec3

return function(t)
  --- Flat ground 2 metres deep in a 16 x 8 x 16 metre box.
  local function plain(extra)
    local opts = { size = 0.5, min = { 0, 0, 0 }, max = { 16, 8, 16 }, generator = function(_, y) return 2 - y, 1 end }
    for key, value in pairs(extra or {}) do opts[key] = value end
    return Voxel.new(opts)
  end

  --- A hill: a hemisphere of radius 4 on the floor at (8, 0, 8).
  local function hill()
    return Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 8, 16 }, generator = function(x, y, z)
      return 4 - math.sqrt((x - 8) ^ 2 + y ^ 2 + (z - 8) ^ 2), 1
    end })
  end

  --- A mound gentle enough to walk up: 2.5 metres high, 7 across at the floor.
  local function mound()
    return Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 8, 16 }, generator = function(x, y, z)
      return 2.5 * (1 - ((x - 8) ^ 2 + (z - 8) ^ 2) / 49) - y, 1
    end })
  end

  local function mesh_all(field, opts)
    local g = MeshGen.new()
    for _, chunk in ipairs(field:all_chunks()) do g:append(VoxelMesh.build(field, chunk.x, chunk.y, chunk.z, opts)) end
    return g
  end

  t.test("density is positive in the ground, negative in the air, and blended between grid points", function()
    local field = plain()
    t.near(field:density(5, 0.5, 5), 1.5, 1e-9); t.near(field:density(5, 3, 5), -1, 1e-9)
    t.near(field:density(5.2, 1.9, 5.3), 0.1, 1e-9, "between grid points")
    t.eq(field:density(5, -3, 5), field:density(5, 0, 5), "below the box the ground goes on down")
    local nx, ny, nz = field:normal(5, 2, 5)
    t.near(nx, 0, 1e-9); t.near(ny, 1, 1e-9); t.near(nz, 0, 1e-9)
    local d, material = field:get(3, 1, 3)
    t.eq(d, 1.5); t.eq(material, 1)
  end)

  t.test("digging carves a hole, filling adds ground of a material, and only what changed is marked", function()
    local field = plain()
    field:take_dirty()
    field:dig(4, 2, 4, 1)
    t.ok(field:density(4, 1.6, 4) < 0, "the hole"); t.ok(field:density(4, 0.5, 4) > 0, "the ground under it")
    t.ok(field:density(7, 1.5, 4) > 0, "the ground beside it is untouched")
    local dirty = field:take_dirty()
    t.eq(#dirty, 1); t.eq(dirty[1].x, 0); t.eq(dirty[1].z, 0)
    t.eq(#field:take_dirty(), 0, "asking again: nothing new")
    field:fill(12, 2.5, 12, 1, 2)
    t.ok(field:density(12, 2.8, 12) > 0, "a mound")
    local _, material = field:get(24, 5, 24)
    t.eq(material, 2)
    -- an edit on a chunk border marks both sides
    field:take_dirty()
    field:dig(8, 2, 4, 0.6)
    t.eq(#field:take_dirty(), 2)
    t.eq(field:dig(500, 0, 0, 1), false, "outside the box")
  end)

  t.test("the edits are the save: the same generator and the same edits give the same ground", function()
    local field = plain()
    field:dig(4, 2, 4, 1.2); field:fill(10, 2.4, 9, 0.9, 3); field:dig(10.5, 2.4, 9, 0.5)
    local again = plain({ edits = json.decode(json.encode(field:edits())) })
    for _, point in ipairs({ { 4, 1.5, 4 }, { 10, 2.6, 9 }, { 10.6, 2.5, 9.1 }, { 1, 1, 1 }, { 9.7, 2.1, 8.3 } }) do
      t.eq(again:density(point[1], point[2], point[3]), field:density(point[1], point[2], point[3]))
    end
    t.eq(#again:edits(), 3)
  end)

  t.test("noise3 is smooth, stays in 0..1 and is the same every time", function()
    local low, high = 1, 0
    for i = 0, 400 do
      local v = Voxel.noise3(i * 0.37, i * 0.11 - 20, i * 0.23)
      low, high = math.min(low, v), math.max(high, v)
      t.ok(math.abs(v - Voxel.noise3(i * 0.37 + 0.01, i * 0.11 - 20, i * 0.23)) < 0.05, "smooth")
    end
    t.ok(low >= 0 and high <= 1); t.ok(high - low > 0.5, "it varies")
    t.eq(Voxel.noise3(1.5, -2.25, 7.75), Voxel.noise3(1.5, -2.25, 7.75))
  end)

  t.test("the mesh of flat ground is flat, faces up, and has no seams between chunks", function()
    local field = plain()
    local g = mesh_all(field)
    t.ok(g:triangles() > 500, "triangles: " .. g:triangles())
    local S, v = MeshGen.STRIDE, g.vertices
    for n = 0, (g.count - 1) * S, S do
      t.near(v[n + 2], 2, 1e-9, "every vertex is on the surface"); t.near(v[n + 5], 1, 1e-9, "and its normal is up")
    end
    -- the triangles together cover the whole 16 x 16 metre top exactly once
    local area = 0
    for index = 1, #g.indices, 3 do
      local a, b, c = (g.indices[index] - 1) * S, (g.indices[index + 1] - 1) * S, (g.indices[index + 2] - 1) * S
      local nx, ny, nz = vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3], v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3])
      t.ok(ny > 0, "wound to face up")
      area = area + ny / 2
    end
    t.near(area, 16 * 16, 1e-6, "sealed to the box: the whole top, exactly: " .. area)
  end)

  t.test("the mesh of a hill is round, smooth and faces outwards", function()
    local field = hill()
    local g = mesh_all(field, { palette = { [1] = { 0.5, 0.4, 0.3 } } })
    local S, v = MeshGen.STRIDE, g.vertices
    t.ok(g:triangles() > 300)
    for n = 0, (g.count - 1) * S, S do
      local x, y, z = v[n + 1], v[n + 2], v[n + 3]
      if y > 0.6 then
        local radius = math.sqrt((x - 8) ^ 2 + y ^ 2 + (z - 8) ^ 2)
        t.near(radius, 4, 0.12, "on the sphere")
        t.ok(vec3.dot(v[n + 4], v[n + 5], v[n + 6], (x - 8) / radius, y / radius, (z - 8) / radius) > 0.9, "normal points out")
      end
      t.near(v[n + 9] / v[n + 10], 0.5 / 0.4, 1e-9, "coloured by the palette")
    end
    for index = 1, #g.indices, 3 do
      local a, b, c = (g.indices[index] - 1) * S, (g.indices[index + 1] - 1) * S, (g.indices[index + 2] - 1) * S
      local nx, ny, nz = vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3], v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3])
      local mx, my, mz = (v[a + 1] + v[b + 1] + v[c + 1]) / 3 - 8, (v[a + 2] + v[b + 2] + v[c + 2]) / 3, (v[a + 3] + v[b + 3] + v[c + 3]) / 3 - 8
      if my > 0.6 then t.ok(vec3.dot(nx, ny, nz, mx, my, mz) > 0, "a triangle faces into the hill") end
    end
    t.eq(VoxelMesh.build(Voxel.new({ min = { 0, 0, 0 }, max = { 8, 8, 8 } }), 0, 0, 0):triangles(), 0, "all air: nothing")
    t.eq(VoxelMesh.id("ground", { x = 2, y = 0, z = 1 }), "ground:2,0,1")
  end)

  t.test("trace is collide3d's trace: a box lands on the ground, a ray finds the hillside with its slope", function()
    local field = plain()
    local fraction, nx, ny, nz, id, start_solid = field:trace(5, 6, 5, 5, 0, 5, 0.35, 0.9, 0.35)
    t.near(6 - 6 * fraction, 2 + 0.9, 0.02, "the box's bottom rests on the surface")
    t.near(ny, 1, 1e-6); t.eq(id, 1); t.eq(start_solid, false)
    t.eq((field:trace(5, 6, 5, 9, 6, 5, 0.35, 0.9, 0.35)), 1, "nothing in the way above ground")
    local h = hill()
    fraction, nx, ny, nz = h:ray(0, 2, 8, 1, 0, 0, 16)
    local x = 16 * fraction
    t.near(math.sqrt((x - 8) ^ 2 + 4), 4, 0.1, "the ray stops on the sphere")
    t.ok(nx < -0.7 and ny > 0.3, "the normal leans back and up: " .. nx .. ", " .. ny); t.near(nz, 0, 0.05)
    t.eq(h:clear(0, 7, 8, 16, 7, 8), true); t.eq(h:clear(0, 1, 8, 16, 1, 8), false)
    t.eq((field:trace(-40, 5, 5, -30, 5, 5, 0.3, 0.3, 0.3)), 1, "far outside the box")
  end)

  t.test("a character walks over a hill, and falls into a hole that was dug under it", function()
    local field = mound()
    local world = Collide3D.new()
    world:add_box(-10, -1, -10, 30, 0, 30, "floor")
    local both = Voxel.combine({ world, field })
    local body = Mover.new({ x = 0.5, y = 0, z = 8 })
    local highest = 0
    for _ = 1, 60 * 4 do
      Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, both)
      highest = math.max(highest, body.y)
    end
    t.ok(highest > 2.2 and highest < 2.8, "it went over the top: " .. highest)
    t.ok(body.x > 15.5, "and down the far side: " .. body.x); t.near(body.y, 0, 0.05)
    -- stand on top, then dig the ground out from under
    body = Mover.new({ x = 8, y = 2.8, z = 8 })
    for _ = 1, 60 do Mover.step(body, {}, 1 / 60, both) end
    t.near(body.y, 2.5, 0.15); t.eq(body.on_ground, true)
    field:dig(8, 1.8, 8, 1.5)
    for _ = 1, 60 do Mover.step(body, {}, 1 / 60, both) end
    t.ok(body.y < 1.2, "it dropped into the pit: " .. body.y); t.eq(body.on_ground, true)
    -- which member was hit comes back from a combined trace
    local _, _, _, _, _, _, which = both:trace(8, 6, 8, 8, -3, 8, 0.2, 0.2, 0.2)
    t.eq(which, 2, "the ground, not the floor")
    _, _, _, _, _, _, which = both:trace(20, 6, 20, 20, -3, 20, 0.2, 0.2, 0.2)
    t.eq(which, 1)
  end)

  t.test("a thin sliver left between two holes can still be hit, and then dug away", function()
    local field = Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 4, 16 }, generator = function() return 1, 1 end, crumble = 0 })
    field:dig(6, 2, 8, 1.9); field:dig(10, 2, 8, 1.9)                 -- the two holes stop 0.2 m apart
    t.ok(field:density(8, 2, 8) > 0, "a wall is left between them"); t.ok(field:density(7.6, 2, 8) < 0); t.ok(field:density(8.4, 2, 8) < 0)
    -- rays from inside one hole towards the other, from many starting points: none may pass through
    for index = 0, 40 do
      local start = 5.0 + index * 0.013
      local fraction, nx = field:ray(start, 2, 8, 1, 0, 0, 6)
      t.ok(fraction < 1, "the ray from x = " .. start .. " went through the wall")
      t.near(start + 6 * fraction, 7.9, 0.08, "it stops at the near face"); t.ok(nx < -0.5, "which faces back along the ray")
    end
    -- a shot digs where it hit, and the wall is gone
    local fraction = field:ray(5, 2, 8, 1, 0, 0, 6)
    field:dig(5 + 6 * fraction, 2, 8, 0.75)
    t.ok(field:density(8, 2, 8) < 0)
    t.eq((field:ray(5, 2, 8, 1, 0, 0, 6)), 1, "and the next ray goes through")
  end)

  t.test("a body that ends up a little inside the ground is not frozen: it can move out", function()
    local field = mound()
    local world = Collide3D.new()
    world:add_box(-10, -1, -10, 30, 0, 30, "floor")
    local both = Voxel.combine({ world, field })
    -- pressed 6 cm into the slope
    local body = Mover.new({ x = 4, y = 2.5 * (1 - 16 / 49) - 0.06, z = 8 })
    local fraction, _, ny, _, _, start_solid = field:trace(4, body.y + 0.9, 8, 4.1, body.y + 0.9, 8, 0.35, 0.9, 0.35)
    t.eq(fraction, 0, "a move further in is stopped"); t.ok(ny > 0.5, "by the surface it is in"); t.eq(start_solid, false)
    t.eq((field:trace(4, body.y + 0.9, 8, 4, body.y + 1.4, 8, 0.35, 0.9, 0.35)), 1, "a move out is free")
    local x = body.x
    for _ = 1, 90 do Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, both) end
    t.ok(body.x > x + 3, "it walked on over the mound: " .. body.x)
    -- ground poured around a standing body: it can still jump out
    body = Mover.new({ x = 13.5, y = 0, z = 3 })
    for _ = 1, 20 do Mover.step(body, {}, 1 / 60, both) end
    field:fill(13.5, 0.2, 3, 0.7, 1)
    local escaped = false
    for tick = 1, 240 do
      Mover.step(body, { forward = 1, yaw = tick * 0.05, jump = tick % 20 == 1 }, 1 / 60, both)
      if math.abs(body.x - 13.5) > 1.2 or math.abs(body.z - 3) > 1.2 then escaped = true end
    end
    t.ok(escaped, "it got out of the heap: " .. body.x .. ", " .. body.y .. ", " .. body.z)
  end)

  t.test("walking across a mound pitted with craters keeps going: it hops out of the bowls and never freezes", function()
    local field = mound()
    local function top(x, z) return 2.5 * (1 - ((x - 8) ^ 2 + (z - 8) ^ 2) / 49) end
    for _, hole in ipairs({ { 5, 8 }, { 6.5, 7.4 }, { 8, 8.3 }, { 9.6, 8 }, { 11, 7.6 }, { 7.2, 9.2 }, { 8.8, 6.9 } }) do
      field:dig(hole[1], top(hole[1], hole[2]) + 0.15, hole[2], 0.75)          -- a bowl in the surface
    end
    local world = Collide3D.new()
    world:add_box(-10, -1, -10, 30, 0, 30, "floor")
    local both = Voxel.combine({ world, field })
    for _, lane in ipairs({ 6.6, 7.4, 8, 8.7, 9.5 }) do
      local body = Mover.new({ x = 0.5, y = 0, z = lane })
      local furthest, since, frozen, longest, last = body.x, 0, 0, 0, body.x
      for _ = 1, 60 * 10 do
        -- keep heading east; jump when no ground has been gained for half a second, as a player would
        Mover.step(body, { forward = 1, yaw = -math.pi / 2, jump = since > 30 }, 1 / 60, both)
        if body.x > furthest + 0.01 then furthest, since = body.x, 0 else since = since + 1 end
        if math.abs(body.x - last) + math.abs(body.y - 0) < 1e-9 then frozen = frozen + 1 else frozen = 0 end
        if math.abs(body.x - last) < 1e-6 and body.vx == 0 and body.vy == 0 then longest = math.max(longest, frozen + 1) end
        last = body.x
        if body.x > 15 then break end
      end
      t.ok(body.x > 15, "lane " .. lane .. " stopped at x = " .. body.x .. ", y = " .. body.y)
      t.ok(since < 120, "lane " .. lane .. " gained no ground for " .. since .. " ticks at the end")
    end
  end)

  t.test("by default a crust too thin to be ground crumbles when the hole beside it is dug", function()
    local field = Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 4, 16 }, generator = function() return 1, 1 end })
    field:dig(6, 2, 8, 1.9); field:dig(10, 2, 8, 1.9)                 -- with crumbling off, a 0.2 m wall stays between these
    t.ok(field:density(8, 2, 8) < 0, "no wall is left")
    t.eq((field:ray(5, 2, 8, 1, 0, 0, 6)), 1, "one hole opens into the other")
    t.ok(field:density(8, 2, 5) > 0.5, "ground further off is untouched")
  end)

  t.test("a tunnel too low to stand in stops a body where the roof begins; it is never wedged and can walk back out", function()
    local field = mound()
    for x = 2.6, 6, 0.6 do field:dig(x, 0.7, 8, 0.7) end              -- a low tunnel into the hillside
    local world = Collide3D.new()
    world:add_box(-10, -1, -10, 30, 0, 30, "floor")
    local both = Voxel.combine({ world, field })
    local body = Mover.new({ x = 0.5, y = 0, z = 8 })
    for _ = 1, 180 do Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, both) end
    local blocked_at = body.x
    t.ok(blocked_at > 2 and blocked_at < 6.5, "it went in as far as the roof and no further: " .. blocked_at)
    local dx, dy, dz = field:unstick(body.x, body.y + 0.9, body.z, 0.35, 0.9, 0.35)
    t.ok(math.abs(dx) + math.abs(dy) + math.abs(dz) < 0.02, "and it is not left inside the ground")
    for _ = 1, 60 do Mover.step(body, { forward = -1, yaw = -math.pi / 2 }, 1 / 60, both) end
    t.ok(body.x < blocked_at - 2, "it backed out: " .. body.x)
    -- a body dropped a little into the ground is lifted out
    dx, dy, dz = field:unstick(8, 2.5 - 0.1 + 0.9, 8, 0.35, 0.9, 0.35)
    t.near(dy, 0.1, 0.03); t.near(dx, 0, 0.02); t.near(dz, 0, 0.02)
    t.eq(field:unstick(50, 50, 50, 0.35, 0.9, 0.35), 0, "nothing to do far away")
  end)

  t.test("polygon shapes become ground: boxes and convex solids are added and cut, and replay from the edits", function()
    local field = Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 8, 16 } })      -- all air
    field:add_box(4, 0, 4, 8, 3, 6, 2)
    t.ok(field:density(6, 1.5, 5) > 0.9, "solid in the middle"); t.ok(field:density(6, 4, 5) < 0); t.ok(field:density(9, 1.5, 5) < 0)
    local _, material = field:get(12, 3, 10)
    t.eq(material, 2)
    local fraction, _, ny = field:trace(6, 6, 5, 6, 0, 5, 0.35, 0.9, 0.35)
    t.near(6 - 6 * fraction, 3 + 0.9, 0.03, "a body lands on its top"); t.near(ny, 1, 1e-6)
    field:cut_box(5, 0, 3, 6, 2, 7)                                   -- a doorway through it
    t.ok(field:density(5.5, 1, 5) < 0, "the doorway is open"); t.ok(field:density(7, 1, 5) > 0, "the wall beside it stands")
    t.eq(field:clear(5.5, 1, 0, 5.5, 1, 14), true, "and can be seen through")
    -- a ramp from planes, exactly as collide3d takes it
    field:add_brush({ 0, -1, 0, 0,  0, 0, 1, 14,  1, 0, 0, 14,  -1, 0, 0, -10,  0, 0, -1, -10,  0, 0.8, 0.6, 8.4 }, 1)
    t.ok(field:density(12, 0.5, 11) > 0); t.ok(field:density(12, 2.5, 13.5) < 0, "above the slope")
    local nx, nyy, nz = field:normal(12, 1.45, 12.05)
    t.near(nyy, 0.8, 0.1); t.near(nz, 0.6, 0.1); t.near(nx, 0, 0.05)
    t.ok(VoxelMesh.build(field, 0, 0, 0):triangles() > 100)
    local again = Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 8, 16 }, edits = json.decode(json.encode(field:edits())) })
    for _, point in ipairs({ { 6, 1.5, 5 }, { 5.5, 1, 5 }, { 12, 0.5, 11 }, { 7.2, 2.9, 4.3 } }) do
      t.eq(again:density(point[1], point[2], point[3]), field:density(point[1], point[2], point[3]))
    end
  end)

  t.test("a field whose generator is the terrain's own height meets polygon ground with no gap at its faces", function()
    local function height(x, z) return 1 + 0.1 * x + 0.05 * z end                   -- the land's shape, everywhere
    local field = Voxel.new({ size = 0.5, min = { 4, -2, 4 }, max = { 12, 6, 12 }, generator = Voxel.height(height, 3) })
    local g = mesh_all(field)
    local S, v = MeshGen.STRIDE, g.vertices
    local x0, _, z0, x1, _, z1 = g:bounds()
    t.near(x0, 4, 1e-9); t.near(x1, 12, 1e-9); t.near(z0, 4, 1e-9); t.near(z1, 12, 1e-9)
    for n = 0, (g.count - 1) * S, S do
      t.near(v[n + 2], height(v[n + 1], v[n + 3]), 0.03, "every vertex lies on the land's surface, the edge ones included")
    end
    -- a body walks from polygon ground (a slab at the land's height beside the field) onto the voxels without a bump
    local world = Collide3D.new()
    world:add_brush({ 0, -1, 0, 2,  1, 0, 0, 4,  -1, 0, 0, 2,  0, 0, 1, 12,  0, 0, -1, -4,  -0.0995, 0.995, 0, 0.995 * 1.4 - 0.0995 * 0 }, "slab")
    local both = Voxel.combine({ world, field })
    local body = Mover.new({ x = 0, y = height(0, 8) + 0.5, z = 8 })
    local worst = 0
    for _ = 1, 150 do
      Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, both)
      if body.on_ground then worst = math.max(worst, math.abs(body.y - height(body.x, 8))) end
    end
    t.ok(body.x > 9, "it crossed onto the voxel ground: " .. body.x)
    t.ok(worst < 0.12, "and stayed on the land's surface the whole way: off by " .. worst)
  end)

  t.test("with no box given the ground has no edges: far away and at negative coordinates it is all there", function()
    local function generator(x, y, z) return 4 + 2 * Voxel.noise3(x * 0.05, 0, z * 0.05) - y, 1 end
    local world = Voxel.new({ size = 1, generator = generator })
    for _, p in ipairs({ { 3, 2, 3 }, { -517.5, 3, 9040.25 }, { 20000, 4.5, -20000 } }) do
      local expected = generator(math.floor(p[1]), p[2], math.floor(p[3]))          -- on a grid line in x and z: no blending to allow for
      t.near(world:density(math.floor(p[1]), p[2], math.floor(p[3])), expected, 0.6, "the generator's ground at " .. p[1] .. ", " .. p[3])
    end
    t.ok(world:density(-800, 0, -800) > 0 and world:density(-800, 30, -800) < 0)
    world:dig(-800, 4, -800, 2)
    t.ok(world:density(-800, 3, -800) < 0, "and it can be dug there")
    local body = Mover.new({ x = -790, y = 9, z = -800 })
    for _ = 1, 60 do Mover.step(body, {}, 1 / 60, world) end                                       -- drop onto it
    for _ = 1, 50 do Mover.step(body, { forward = 1, yaw = math.pi / 2 }, 1 / 60, world) end      -- west, towards the hole
    t.ok(body.x < -792, "a character walks it: " .. body.x)
    t.near(body.y, generator(body.x, 0, body.z), 0.8, "on the surface, not through it or far above it")
    -- chunks meet without a seam in the open too: flat ground meshed as two chunks is all at one height
    local flat = Voxel.new({ size = 1, generator = function(_, y) return 3.5 - y, 1 end })
    local g = MeshGen.new():append(VoxelMesh.build(flat, -1, 0, 0)):append(VoxelMesh.build(flat, 0, 0, 0))
    t.ok(g:triangles() >= 2 * 16 * 16 * 2 - 8, "both chunks are covered: " .. g:triangles())
    local S, v = MeshGen.STRIDE, g.vertices
    for n = 0, (g.count - 1) * S, S do t.near(v[n + 2], 3.5, 1e-9) end
    local x0, _, _, x1 = g:bounds()
    t.ok(x0 <= -15.5 and x1 >= 15.5, "from one chunk into the next: " .. x0 .. " to " .. x1)
  end)

  t.test("ground streams with the viewer: chunks come and go, and what was dug is still there on the way back", function()
    local world = Voxel.new({ size = 1, generator = function(x, y, z) return 4 + 2 * Voxel.noise3(x * 0.05, 0, z * 0.05) - y, 1 end })
    local first = world:update(0, 4, 0, 24, { max = 6 })
    t.eq(#first.add, 6); t.ok(first.pending > 10, "the rest wait for later calls: " .. first.pending)
    local guard, meshed = 0, 6
    while true do
      local more = world:update(0, 4, 0, 24, { max = 20 })
      meshed = meshed + #more.add
      for _, chunk in ipairs(more.add) do VoxelMesh.build(world, chunk.x, chunk.y, chunk.z) end
      guard = guard + 1; assert(guard < 100)
      if more.pending == 0 then break end
    end
    t.ok(meshed > 20, "chunks round the viewer: " .. meshed)
    t.eq(#world:update(0, 4, 0, 24).add, 0, "nothing more while the viewer stands still")
    world:dig(2, 4, 2, 2.5)
    local hole = world:density(2, 3, 2)
    t.ok(hole < 0)
    local held = world:chunk_count()
    -- walk a long way off
    local moved = world:update(600, 4, 0, 24)
    t.ok(#moved.remove > 20 and #moved.add > 20, "old ground dropped, new ground wanted")
    t.ok(world:chunk_count() < held, "untouched chunks were forgotten: " .. world:chunk_count() .. " of " .. held)
    t.ok(world:chunk_count() >= 1, "the dug ones were kept")
    -- and come back
    world:update(0, 4, 0, 24)
    t.eq(world:density(2, 3, 2), hole, "the hole is still there")
    t.near(world:density(10, 2, -9), 4 + 2 * Voxel.noise3(0.5, 0, -0.45) - 2, 1e-9, "and the untouched ground was made again the same")
  end)

  t.test("ambient occlusion is baked into the colours: a pit is darker than open ground", function()
    local field = plain()
    field:dig(8, 1.9, 8, 1.4)                                        -- a pit in the middle, about 1.4 m deep
    local g = mesh_all(field)
    local S, v = MeshGen.STRIDE, g.vertices
    local open_ground, pit = {}, {}
    for n = 0, (g.count - 1) * S, S do
      local x, y, z = v[n + 1], v[n + 2], v[n + 3]
      local away = math.sqrt((x - 8) ^ 2 + (z - 8) ^ 2)
      if away > 5 and y > 1.9 then open_ground[#open_ground + 1] = v[n + 9] elseif away < 0.8 and y < 0.9 then pit[#pit + 1] = v[n + 9] end
    end
    t.ok(#open_ground > 50 and #pit > 0)
    local function mean(list) local sum = 0; for _, value in ipairs(list) do sum = sum + value end; return sum / #list end
    t.ok(mean(open_ground) > 0.93, "open ground stays bright: " .. mean(open_ground))
    t.ok(mean(pit) < mean(open_ground) - 0.15, "the bottom of the pit is darker: " .. mean(pit))
    local plain_colours = MeshGen.new()
    for _, chunk in ipairs(field:all_chunks()) do plain_colours:append(VoxelMesh.build(field, chunk.x, chunk.y, chunk.z, { ao = false })) end
    for n = 0, (plain_colours.count - 1) * S, S do t.eq(plain_colours.vertices[n + 9], 1, "and it can be switched off") end
  end)
end
