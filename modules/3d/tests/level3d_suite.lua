-- level3d: one text map gives geometry, collision and spawns that agree with each other.
local Level3D = require("modules.3d.level3d")
local Collide3D = require("modules.3d.collide3d")
local Mover = require("modules.3d.mover3d")
local MeshGen = require("modules.3d.meshgen")
local Pathfind = require("modules.core.pathfind")
local vec3 = require("modules.3d.math3d").vec3

return function(t)
  local YARD = {
    name = "yard", cell = 2, height = 3, wall = "brick", floor = "stone", ceiling = "plaster",
    legend = {
      ["a"] = { floor_height = 0.3 }, ["b"] = { floor_height = 0.6 },
      ["="] = { floor_height = 0.9, floor = "wood", side = "wood" },
      ["T"] = { floor_height = 2.0, floor = "wood" },
      ["~"] = { ceiling = false },
      ["P"] = { spawn = "player", yaw = 1.5 },
      ["g"] = { spawn = "grunt", level = 3 },
      ["*"] = { light = { color = { 1, 0.7, 0.4 }, radius = 7, height = 2.4 } },
    },
    rows = {
      "##########",
      "#P..ab==g#",
      "#..*..#.T#",
      "#~~....#.#",
      "##########",
    },
  }

  local function build(data, opts)
    local world = Collide3D.new({ cell = 4 })
    opts = opts or {}
    opts.world = world
    return Level3D.build(data, opts), world
  end

  --- Every triangle of a builder faces `towards` (a function of the triangle's centre
  --- giving the point it should look at).
  local function faces(g, towards, only)
    local S, v = MeshGen.STRIDE, g.vertices
    for index = 1, #g.indices, 3 do
      local a, b, c = (g.indices[index] - 1) * S, (g.indices[index + 1] - 1) * S, (g.indices[index + 2] - 1) * S
      local nx, ny, nz = vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3], v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3])
      local mx, my, mz = (v[a + 1] + v[b + 1] + v[c + 1]) / 3, (v[a + 2] + v[b + 2] + v[c + 2]) / 3, (v[a + 3] + v[b + 3] + v[c + 3]) / 3
      local tx, ty, tz = towards(mx, my, mz)
      if (not only or only(mx, my, mz)) and vec3.dot(nx, ny, nz, tx - mx, ty - my, tz - mz) <= 0 then return false, string.format("a face at %.1f %.1f %.1f looks away", mx, my, mz) end
    end
    return true
  end

  t.test("a one-square room is a floor, a ceiling and four walls, all facing in", function()
    local level, world = build({ cell = 2, height = 3, rows = { "###", "#.#", "###" } })
    t.eq(level.width, 3); t.eq(level.depth, 3)
    t.eq(table.concat(level.materials, ","), "ceiling,floor,wall")
    t.eq(level.geometry.floor:triangles(), 2)
    t.eq(level.geometry.ceiling:triangles(), 4, "a ceiling is a slab: its underside and its top")
    -- four walls (8 triangles), and each of the 8 solid squares closed above and below (4 each)
    t.eq(level.geometry.wall:triangles(), 8 + 8 * 4)
    local function inside_the_room(_, y) return y > 0.01 and y < 2.99 end
    for _, name in ipairs(level.materials) do
      t.ok(faces(level.geometry[name], function() return 3, 1.5, 3 end, name ~= "floor" and inside_the_room or nil))
    end
    t.ok(faces(level.geometry.ceiling, function(x, y, z) return x, y + 5, z end, function(_, y) return y > 3.01 end), "the roof's top faces the sky")
    -- the caps: tops face up, bottoms face down, so a solid square is a closed box
    t.ok(faces(level.geometry.wall, function(x, y, z) return x, y + 5, z end, function(_, y) return y >= 2.99 end))
    t.ok(faces(level.geometry.wall, function(x, y, z) return x, y - 5, z end, function(_, y) return y <= 0.01 end))
    t.eq(world:solid_at(3, 1.5, 3), false); t.eq(world:solid_at(1, 1.5, 3), true)
    t.eq(world:solid_at(3, -0.5, 3), true, "under the floor"); t.eq(world:solid_at(3, 3.15, 3), true, "in the ceiling slab")
    t.eq(world:solid_at(3, 3.5, 3), false, "and open above it: a roof can be stood on")
  end)

  t.test("the map reads north-up: row 1 is -Z, column 1 is -X, and spawns come in map order", function()
    local level = build(YARD)
    t.eq(#level.spawns, 2)
    local player, grunt = level.spawns[1], level.spawns[2]
    t.eq(player.kind, "player"); t.eq(player.x, 3); t.eq(player.z, 3); t.eq(player.y, 0); t.eq(player.yaw, 1.5)
    t.eq(player.cx, 2); t.eq(player.cz, 2)
    t.eq(grunt.kind, "grunt"); t.eq(grunt.x, 17); t.eq(grunt.y, 0); t.eq(grunt.level, 3, "extra fields come along")
    t.eq(grunt.floor_height, nil)
    t.eq(#level.lights, 1)
    local light = level.lights[1]
    t.eq(light.x, 7); t.eq(light.z, 5); t.eq(light.y, 2.4); t.eq(light.g, 0.7); t.eq(light.radius, 7)
  end)

  t.test("squares know their place: cell_at, center, floor_at", function()
    local level = build(YARD)
    local cx, cz = Level3D.cell_at(level, 9.9, 3.2)
    t.eq(cx, 5); t.eq(cz, 2)
    local x, y, z = Level3D.center(level, 5, 2)
    t.eq(x, 9); t.eq(y, 0.3); t.eq(z, 3)
    t.eq(Level3D.center(level, 1, 1), nil, "a wall has no centre to stand on")
    t.eq(Level3D.center(level, 99, 1), nil)
    t.eq(Level3D.floor_at(level, 13, 3), 0.9); t.eq(Level3D.floor_at(level, 1, 1), nil); t.eq(Level3D.floor_at(level, -5, 3), nil)
  end)

  t.test("floors at different heights get risers, in the higher square's side material", function()
    local level = build(YARD)
    t.ok(level.geometry.wood, "the platform and its riser")
    -- wood floors: the platform's 2 squares and the tall block's 1 (6 triangles). Wood risers, each
    -- seen from the lower square beside the platform: from the stair, from the grunt's square, and
    -- from the square south of column 8 (2 triangles each).
    t.eq(level.geometry.wood:triangles(), 6 + 2 + 2 + 2)
    -- every stone floor faces up
    t.ok(faces(level.geometry.stone, function(x, y, z) return x, y + 5, z end))
    -- each ceiling is a slab: as many triangles face down (undersides) as up (tops)
    local up, down = 0, 0
    local S, v, g = MeshGen.STRIDE, level.geometry.plaster.vertices, level.geometry.plaster
    for index = 1, #g.indices, 3 do
      local ny = v[(g.indices[index] - 1) * S + 5]
      if ny > 0.5 then up = up + 1 elseif ny < -0.5 then down = down + 1 end
    end
    t.ok(down > 0); t.eq(up, down)
  end)

  t.test("an open-sky square has no ceiling to see or to hit", function()
    local level, world = build(YARD)
    local over_sky, over_room = 0, 0
    local S, v = MeshGen.STRIDE, level.geometry.plaster.vertices
    for n = 0, (level.geometry.plaster.count - 1) * S, S do
      if v[n + 3] > 6 and v[n + 1] < 6 and v[n + 1] > 2 then over_sky = over_sky + 1 else over_room = over_room + 1 end
    end
    t.ok(over_room > 0); t.eq(over_sky, 0)
    t.eq(world:solid_at(3, 3.15, 7), false, "nothing above the sky squares")
    t.eq(world:solid_at(9, 3.15, 7), true, "a ceiling above the roofed ones")
  end)

  t.test("a roof beside open sky ends in an edge, with nothing hanging from it", function()
    local level = build({ cell = 2, height = 3, roof = 0.3, legend = { ["~"] = { ceiling = false } }, rows = { "####", "#.~#", "####" } })
    -- the roofed square: underside, top, and the slab's edge facing the open square
    t.eq(level.geometry.ceiling:triangles(), 2 + 2 + 2)
    local S, v, edge = MeshGen.STRIDE, level.geometry.ceiling.vertices, 0
    for n = 0, (level.geometry.ceiling.count - 1) * S, S do
      if v[n + 4] == 1 then                                   -- a vertex whose normal is +X: looking at the open square
        edge = edge + 1
        t.eq(v[n + 1], 4); t.ok(v[n + 2] >= 3 and v[n + 2] <= 3.3)
      end
    end
    t.eq(edge, 4)
    -- and no wall face anywhere on the line between the two squares
    v = level.geometry.wall.vertices
    for n = 0, (level.geometry.wall.count - 1) * S, S do
      t.ok(not (v[n + 1] == 4 and math.abs(v[n + 4]) == 1), "a wall face on the boundary between the roofed and the open square")
    end
  end)

  t.test("a character walks the level: stopped by walls, up the stairs, not up the tall block", function()
    local level, world = build(YARD)
    local spawn = level.spawns[1]
    local body = Mover.new({ x = spawn.x, y = spawn.y, z = spawn.z })
    for _ = 1, 100 do Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, world) end     -- east, along row 2
    t.near(body.y, 0.9, 0.01, "up two steps and onto the platform"); t.ok(body.x > 12 and body.x < 16)
    for _ = 1, 120 do Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, world) end
    t.near(body.x, 18 - body.radius, 0.02, "and stopped by the east wall"); t.near(body.y, 0, 0.01, "back down at the grunt's square")
    for _ = 1, 120 do Mover.step(body, { forward = 1, yaw = math.pi }, 1 / 60, world) end           -- south, at the 2 m block
    t.near(body.z, 4 - body.radius, 0.02); t.near(body.y, 0, 0.01)
  end)

  t.test("an open square on the border cannot be walked out of", function()
    local level, world = build({ cell = 2, rows = { "...", "...", "..." } })
    local body = Mover.new({ x = 3, y = 0, z = 3 })
    for _ = 1, 200 do Mover.step(body, { forward = 1, right = 1, yaw = 0.3 }, 1 / 60, world) end
    t.ok(body.x >= 0 and body.x <= 6 and body.z >= 0 and body.z <= 6, "still on the map")
    -- and the edge is drawn as wall
    t.eq(level.geometry.wall:triangles(), 12 * 2)
  end)

  t.test("like squares along a row share one solid", function()
    local level, world = build({ cell = 2, rows = { "########", "#......#", "#......#", "########" } })
    -- rows 1 and 4: one wall each; rows 2 and 3: wall, floor + ceiling, wall; plus four edges
    t.eq(level.solids, 1 + 4 + 4 + 1 + 4)
    t.eq(world:size(), level.solids)
  end)

  t.test("extra solids: a crate by coordinates, and a ramp from planes, seen and solid", function()
    local data = { cell = 2, rows = { "#####", "#...#", "#...#", "#####" },
      solids = {
        { box = { 3, 0, 3, 4, 1, 4 }, material = "crate" },
        { planes = { 0, -1, 0, 0,  0, 0, 1, 6,  1, 0, 0, 8,  -1, 0, 0, -6,  0, 0, -1, -2,  0, 0.8, 0.6, 3.6 }, material = "ramp", tag = "the ramp" },
      } }
    local level, world = build(data)
    t.eq(level.geometry.crate:triangles(), 12)
    t.ok(level.geometry.ramp:triangles() >= 8)
    t.eq(world:solid_at(3.5, 0.5, 3.5), true)
    local _, _, _, _, id = world:ray(7, 2.9, 4, 0, -1, 0, 3)
    t.eq(world:tag(id), "the ramp")
    local ok, err = pcall(Level3D.build, { rows = { "." }, solids = { { material = "x" } } })
    t.eq(ok, false); t.contains(err, "needs `box` or `planes`")
  end)

  t.test("path finding uses the level: around walls, up steps, never up a tall ledge", function()
    local level = build(YARD)
    local cost = Level3D.walk_cost(level, 0.5)
    local path = Pathfind.find({ width = level.width, height = level.depth, from = { x = 2, y = 2 }, to = { x = 9, y = 2 }, cost = cost })
    t.ok(path, "along the stairs"); t.eq(#path, 8)
    local why
    path, why = Pathfind.find({ width = level.width, height = level.depth, from = { x = 8, y = 4 }, to = { x = 9, y = 3 }, cost = cost })
    t.eq(path, nil, "the 2 m block cannot be climbed"); t.eq(why, "unreachable")
    path = Pathfind.find({ width = level.width, height = level.depth, from = { x = 9, y = 3 }, to = { x = 9, y = 4 }, cost = cost })
    t.ok(path, "but it can be dropped off")
  end)

  t.test("a bad map says where: ragged rows, and a character that is not in the legend", function()
    local ok, err = pcall(Level3D.build, { name = "broken", rows = { "###", "#.", "###" } })
    t.eq(ok, false); t.contains(err, "level 'broken': row 2 is 2 characters wide; row 1 is 3")
    ok, err = pcall(Level3D.build, { rows = { "###", "#?#", "###" } })
    t.eq(ok, false); t.contains(err, "row 2, column 2: '?' is not in the legend")
    ok, err = pcall(Level3D.build, { cell = 2 })
    t.eq(ok, false); t.contains(err, "needs a table with `rows`")
  end)

  t.test("building is repeatable, and the pieces can be left out", function()
    local a, b = build(YARD), build(YARD)
    for _, name in ipairs(a.materials) do
      t.eq(#a.geometry[name].vertices, #b.geometry[name].vertices)
      for index = 1, #a.geometry[name].vertices, 97 do t.eq(a.geometry[name].vertices[index], b.geometry[name].vertices[index]) end
    end
    local bare = Level3D.build(YARD, { geometry = false })
    t.eq(#bare.materials, 0); t.eq(bare.solids, 0); t.eq(#bare.spawns, 2)
    t.eq(require("modules.core.json").encode(YARD.rows), require("modules.core.json").encode(YARD.rows), "the data was not changed")
  end)

  t.test("a square with no floor is a hole: nothing drawn, nothing to stand on (its ground is someone else's)", function()
    local data = { cell = 2, legend = { o = { floor = false } }, rows = { "#####", "#.o.#", "#####" } }
    local level, world = build(data)
    t.eq(level.geometry.floor:triangles(), 4, "two floors, not three")
    t.eq(world:solid_at(5, -0.5, 3), false, "nothing under the hole"); t.eq(world:solid_at(3, -0.5, 3), true)
    local body = Mover.new({ x = 5, y = 0.5, z = 3 })
    for _ = 1, 60 do Mover.step(body, {}, 1 / 60, world) end
    t.ok(body.y < -3, "a body there falls: " .. body.y)
    t.eq(Level3D.floor_at(level, 5, 3), 0, "its floor height is still known, for whatever supplies the ground")
  end)

  t.test("a building with an origin and an outside: placed there, walked out of through its doorway, seen from outside", function()
    local HUT = { name = "hut", cell = 2, height = 3, origin = { 100, 10, -40 }, edge = false, foundation = 0.6,
      legend = { P = { spawn = "player" }, ["*"] = { light = { radius = 5, height = 2 } } },
      rows = { "####", "#P*.", "####" },
      solids = { { box = { 2.2, 0, 2.2, 2.8, 1, 2.6 }, material = "crate" } } }
    local level, world = build(HUT)
    -- everything is where the building stands
    local spawn = level.spawns[1]
    t.eq(spawn.x, 103); t.eq(spawn.y, 10); t.eq(spawn.z, -37)
    t.eq(level.lights[1].x, 105); t.eq(level.lights[1].y, 12)
    t.eq(level.min_x, 100); t.eq(level.max_x, 108); t.eq(level.min_z, -40); t.eq(level.max_y, 13.3)
    local cx, cz = Level3D.cell_at(level, 103, -37)
    t.eq(cx, 2); t.eq(cz, 2)
    local x, y, z = Level3D.center(level, 3, 2)
    t.eq(x, 105); t.eq(y, 10); t.eq(z, -37); t.eq(Level3D.floor_at(level, 103, -37), 10)
    local x0, y0, z0, x1, y1 = level.geometry.floor:bounds()
    t.eq(x0, 102); t.eq(y0, 10); t.eq(z0, -38); t.eq(x1, 108); t.eq(y1, 10)
    -- the crate is inside it, seen and solid
    t.ok(world:stuck(102.5, 10.5, -37.6, 0.1, 0.1, 0.1) ~= nil, "the crate"); t.eq(world:stuck(105, 10.5, -37, 0.1, 0.1, 0.1), nil)
    -- the outer walls are drawn, facing out and going down past the floor
    local _, wy0 = level.geometry.wall:bounds()
    t.near(wy0, 10 - 0.6, 1e-9, "the walls go down by the foundation")
    local ok, why = faces(level.geometry.wall, function(mx, my, mz) return 104, 11.5, -37 end, function(mx, my, mz)
      return my > 10 and my < 13 and (mz < -39.99 or mz > -34.01 or mx < 100.01)          -- the faces on the outside of the border
    end)
    t.eq(ok, false, "the outer faces look away from the middle of the hut")
    local outer = 0
    local S, v = MeshGen.STRIDE, level.geometry.wall.vertices
    for n = 0, (level.geometry.wall.count - 1) * S, S do if v[n + 3] == -40 and v[n + 6] == -1 then outer = outer + 1 end end
    t.ok(outer >= 16, "the north face of the hut is there, looking north")
    -- nothing stops a body at the doorway: it walks out east and falls off the floor
    local body = Mover.new({ x = 103.5, y = 10, z = -36.6, radius = 0.3 })
    for _ = 1, 240 do Mover.step(body, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, world) end
    t.ok(body.x > 108.5, "out through the doorway at " .. body.x); t.ok(body.y < 9, "and off the edge of the floor")
    -- the same map without `edge = false` keeps it in
    local sealed = { name = "sealed", cell = 2, height = 3, origin = { 100, 10, -40 }, legend = HUT.legend, rows = HUT.rows }
    local _, closed = build(sealed)
    local held = Mover.new({ x = 105, y = 10, z = -37, radius = 0.3 })
    for _ = 1, 240 do Mover.step(held, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, closed) end
    t.ok(held.x < 108, "the edge of a sealed map is solid at " .. held.x)
    -- with an outside, the walls are as tall as they look: the roof is somewhere to stand
    t.eq(world:stuck(101, 13.3 + 0.5, -39, 0.2, 0.4, 0.2), nil); t.ok(closed:stuck(101, 13.3 + 0.5, -39, 0.2, 0.4, 0.2) ~= nil)
  end)

  t.test("a lintel: a low way through a wall is solid above, with no pit in the roof over it", function()
    local data = { name = "crawl", cell = 2, height = 3, edge = false, legend = { ["_"] = { height = 1.2, lintel = true }, ["-"] = { height = 1.2 } },
      rows = { "#####", "#._.#", "#.-.#", "#####" } }
    local level, world = build(data)
    -- over the lintel the roof is level with the rest (3.3); over the plain low square there is a pit down to 1.5
    t.eq(world:stuck(5, 2.5, 3, 0.2, 0.2, 0.2) ~= nil, true, "solid above the lintel"); t.eq(world:stuck(5, 2.5, 5, 0.2, 0.2, 0.2), nil, "open above a thin low ceiling")
    local over_lintel, over_slab = Mover.new({ x = 5, y = 4, z = 3, radius = 0.3 }), Mover.new({ x = 5, y = 4, z = 5, radius = 0.3 })
    for _ = 1, 120 do Mover.step(over_lintel, {}, 1 / 60, world); Mover.step(over_slab, {}, 1 / 60, world) end
    t.near(over_lintel.y, 3.3, 0.01, "standing on the roof"); t.near(over_slab.y, 1.5, 0.01, "down in the pit")
    -- and underneath, both are too low to walk through and high enough to duck through
    local walker = Mover.new({ x = 3, y = 0, z = 3, radius = 0.3 })
    for _ = 1, 120 do Mover.step(walker, { forward = 1, yaw = -math.pi / 2 }, 1 / 60, world) end
    t.ok(walker.x < 4, "standing, stopped at the lintel")
    for _ = 1, 180 do Mover.step(walker, { forward = 1, yaw = -math.pi / 2, crouch = true }, 1 / 60, world) end
    t.ok(walker.x > 6.5, "ducked, through to the other side at " .. walker.x)
    -- the lintel's top is drawn at roof height, not at its own ceiling
    local top = 0
    local S, v = MeshGen.STRIDE, level.geometry.ceiling.vertices
    for n = 0, (level.geometry.ceiling.count - 1) * S, S do
      if v[n + 1] >= 4 and v[n + 1] <= 6 and v[n + 3] >= 2 and v[n + 3] <= 4 and v[n + 5] == 1 then top = math.max(top, v[n + 2]) end
    end
    t.near(top, 3.3, 1e-9)
  end)
end
