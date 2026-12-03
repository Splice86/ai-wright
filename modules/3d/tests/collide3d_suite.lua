-- collide3d: the trace, the one primitive the rest of 3D gameplay is built on.
local Collide3D = require("modules.3d.collide3d")
local json = require("modules.core.json")

return function(t)
  local EPS = Collide3D.EPSILON

  local function room()
    local world = Collide3D.new({ cell = 4 })
    world:add_box(-10, -1, -10, 10, 0, 10, "floor")
    world:add_box(-10, 0, -11, 10, 4, -10, "north wall")
    world:add_box(4, 0, -2, 6, 2, 2, "crate")
    return world
  end

  t.test("a box falls onto the floor and stops a hair above it", function()
    local world = room()
    local fraction, nx, ny, nz, id, start_solid = world:trace(0, 5, 0, 0, -5, 0, 0.5, 1, 0.5)
    t.near(5 - 10 * fraction, 1 + EPS, 1e-9, "the centre rests one half-height above the floor")
    t.eq(nx, 0); t.eq(ny, 1); t.eq(nz, 0)
    t.eq(world:tag(id), "floor"); t.eq(start_solid, false)
  end)

  t.test("a move with nothing in the way is fraction 1 and hits nothing", function()
    local world = room()
    local fraction, nx, ny, nz, id = world:trace(0, 2, 0, 2, 2, 5, 0.5, 1, 0.5)
    t.eq(fraction, 1); t.eq(nx, 0); t.eq(ny, 0); t.eq(nz, 0); t.eq(id, nil)
  end)

  t.test("walking into a wall reports the wall's face", function()
    local world = room()
    local fraction, nx, ny, nz, id = world:trace(0, 1.01, 0, 0, 1.01, -20, 0.4, 1, 0.4)
    t.near(-20 * fraction, -10 + 0.4 + EPS, 1e-9)
    t.eq(nz, 1); t.eq(world:tag(id), "north wall")
    -- the crate, from the side: its -X face
    fraction, nx = world:trace(0, 1.01, 0, 10, 1.01, 0, 0.4, 1, 0.4)
    t.near(10 * fraction, 4 - 0.4 - EPS, 1e-9); t.eq(nx, -1)
  end)

  t.test("a ray is a trace with no size; the nearest solid wins whatever the order they were added", function()
    local world = Collide3D.new({ cell = 2 })
    local far = world:add_box(20, 0, -1, 21, 2, 1, "far")
    local near = world:add_box(5, 0, -1, 6, 2, 1, "near")
    local fraction, nx, _, _, id = world:ray(0, 1, 0, 1, 0, 0, 100)
    t.near(100 * fraction, 5 - EPS, 1e-9); t.eq(id, near); t.eq(nx, -1)
    world:set_enabled(near, false)
    fraction, _, _, _, id = world:ray(0, 1, 0, 1, 0, 0, 100)
    t.near(100 * fraction, 20 - EPS, 1e-9); t.eq(id, far)
    world:remove(far)
    t.eq((world:ray(0, 1, 0, 1, 0, 0, 100)), 1)
    t.eq(world:size(), 1)
    t.eq(world:clear(0, 1, 0, 50, 1, 0), true)
    world:set_enabled(near, true)
    t.eq(world:clear(0, 1, 0, 50, 1, 0), false)
  end)

  t.test("a long diagonal ray finds a small solid far away, and one just off the line is missed", function()
    local world = Collide3D.new({ cell = 4 })
    world:add_box(299, 199, 99, 301, 201, 101, "target")
    world:add_box(150, 104, 50, 151, 105, 51, "beside the line")
    local fraction, _, _, _, id = world:ray(0, 0, 0, 300, 200, 100, 1)
    t.eq(world:tag(id), "target")
    t.ok(fraction > 0.99 and fraction < 1)
  end)

  t.test("a ramp is a brush: a slanted plane stops a falling box with its own normal", function()
    local world = Collide3D.new()
    -- a wedge rising along -Z: 4 long, 3 high
    world:add_brush({ 0, -1, 0, 0,  0, 0, 1, 0,  1, 0, 0, 2,  -1, 0, 0, 2,  0, 0, -1, 4,  0, 0.8, 0.6, 0 }, "ramp")
    local fraction, nx, ny, nz = world:trace(0, 10, -2, 0, -10, -2, 0, 0, 0)
    t.near(nx, 0, 1e-12); t.near(ny, 0.8, 1e-12); t.near(nz, 0.6, 1e-12)
    t.near(10 - 20 * fraction, 1.5, 0.01, "the surface is 1.5 high halfway along")
    local x0, y0, z0, x1, y1, z1 = world:bounds(1)
    t.near(x0, -2, 1e-9); t.near(y0, 0, 1e-9); t.near(z0, -4, 1e-9); t.near(x1, 2, 1e-9); t.near(y1, 3, 1e-9); t.near(z1, 0, 1e-9)
  end)

  t.test("planes that do not close a solid are refused with a reason", function()
    local world = Collide3D.new()
    local ok, err = pcall(world.add_brush, world, { 1, 0, 0, 1, -1, 0, 0, 1, 0, 1, 0, 1, 0, -1, 0, 1 })
    t.eq(ok, false); t.contains(err, "do not enclose a solid")
    ok, err = pcall(world.add_box, world, 0, 0, 0, 1, 0, 1)
    t.eq(ok, false); t.contains(err, "no volume")
  end)

  t.test("starting inside a solid: walking out is allowed, staying in is fraction 0", function()
    local world = room()
    local fraction, _, _, _, id, start_solid = world:trace(5, 1, 0, 5, 1, 0.5, 0.2, 0.2, 0.2)
    t.eq(fraction, 0); t.eq(start_solid, true); t.eq(world:tag(id), "crate")
    fraction, _, _, _, _, start_solid = world:trace(5, 1, 0, 5, 6, 0, 0.2, 0.2, 0.2)
    t.eq(fraction, 1, "it leaves the crate and nothing else is in the way"); t.eq(start_solid, true)
    t.eq(world:tag(world:stuck(5, 1, 0, 0.2, 0.2, 0.2)), "crate")
    t.eq(world:stuck(0, 2, 0, 0.4, 1, 0.4), nil)
    t.eq(world:solid_at(5, 1, 0), true); t.eq(world:solid_at(5, 3, 0), false)
  end)

  t.test("touching is not inside: a box exactly on a surface slides along it and cannot sink into it", function()
    local world = room()
    local fraction, _, _, _, _, start_solid = world:trace(0, 1, 0, 3, 1, 0, 0.5, 1, 0.5)      -- bottom exactly at y = 0
    t.eq(fraction, 1); t.eq(start_solid, false)
    local ny
    fraction, _, ny = world:trace(0, 1, 0, 0, 0.5, 0, 0.5, 1, 0.5)
    t.eq(fraction, 0); t.eq(ny, 1)
    t.eq((world:trace(0, 1, 0, 0, 3, 0, 0.5, 1, 0.5)), 1, "and it can leave")
    t.eq(world:stuck(0, 1, 0, 0.5, 1, 0.5), nil)
    t.ok(world:stuck(0, 0.9, 0, 0.5, 1, 0.5), "ten centimetres in is stuck")
  end)

  t.test("a box that came to rest can move again: the next trace does not start solid", function()
    local world = room()
    local y = 5
    local fraction = world:trace(0, y, 0, 0, -5, 0, 0.5, 1, 0.5)
    y = y + (-5 - y) * fraction
    local again, _, _, _, _, start_solid = world:trace(0, y, 0, 3, y, 0, 0.5, 1, 0.5)
    t.eq(start_solid, false); t.eq(again, 1, "it slides along the floor freely")
  end)

  t.test("a solid much larger than the grid is still found, and so is one on the far side of the origin", function()
    local world = Collide3D.new({ cell = 1 })
    world:add_box(-500, -1, -500, 500, 0, 500, "ground")
    world:add_box(-300, 0, -300, -299, 2, -299, "post")
    local fraction, _, ny, _, id = world:trace(123, 4, -77, 123, -4, -77, 0.3, 0.9, 0.3)
    t.eq(world:tag(id), "ground"); t.eq(ny, 1); t.near(4 - 8 * fraction, 0.9 + EPS, 1e-9)
    local _, _, _, _, post = world:ray(-310, 1, -299.5, 1, 0, 0, 20)
    t.eq(world:tag(post), "post")
  end)

  t.test("a snapshot is plain data and restores the same world with the same ids", function()
    local world = room()
    world:add_brush({ 0, -1, 0, 0,  0, 0, 1, 0,  1, 0, 0, 2,  -1, 0, 0, 2,  0, 0, -1, 4,  0, 0.8, 0.6, 0 }, { kind = "ramp" })
    world:remove(2)
    world:set_enabled(3, false)
    local copy = Collide3D.restore(json.decode(json.encode(world:snapshot())))
    t.eq(copy:size(), world:size()); t.eq(copy:tag(1), "floor"); t.eq(copy:tag(4).kind, "ramp")
    t.eq(copy:is_enabled(3), false); t.eq(copy:bounds(2), nil)
    for _, move in ipairs({ { 0, 5, 0, 0, -5, 0 }, { 0, 1.2, 0, 0, 1.2, -20 }, { 0, 6, -2, 0, -2, -2 }, { 0, 1.2, 0, 10, 1.2, 0 } }) do
      local a = { world:trace(move[1], move[2], move[3], move[4], move[5], move[6], 0.3, 0.9, 0.3) }
      local b = { copy:trace(move[1], move[2], move[3], move[4], move[5], move[6], 0.3, 0.9, 0.3) }
      for index = 1, 6 do t.eq(b[index], a[index]) end
    end
    t.eq(copy:add_box(0, 10, 0, 1, 11, 1), 5, "new ids continue after the old ones")
  end)

  t.test("ray_box and ray_sphere find loose things: distance along the ray, or nil", function()
    t.near(Collide3D.ray_box(0, 1, 0, 0, 0, -1, -1, 0, -6, 1, 2, -4), 4, 1e-12)
    t.eq(Collide3D.ray_box(0, 1, 0, 0, 0, 1, -1, 0, -6, 1, 2, -4), nil, "behind")
    t.eq(Collide3D.ray_box(5, 1, 0, 0, 0, -1, -1, 0, -6, 1, 2, -4), nil, "beside")
    t.eq(Collide3D.ray_box(0, 1, -5, 0, 0, -1, -1, 0, -6, 1, 2, -4), 0, "from inside")
    t.near(Collide3D.ray_box(0, 1, 0, 0, 0, -10, -1, 0, -6, 1, 2, -4), 0.4, 1e-12, "in units of the direction's length")
    t.near(Collide3D.ray_sphere(0, 0, 0, 1, 0, 0, 10, 0, 0, 2), 8, 1e-12)
    t.eq(Collide3D.ray_sphere(0, 0, 0, -1, 0, 0, 10, 0, 0, 2), nil)
    t.eq(Collide3D.ray_sphere(0, 5, 0, 1, 0, 0, 10, 0, 0, 2), nil)
  end)

  t.test("the same calls give the same answers: traces through a crowded world, twice", function()
    local function run()
      local world = Collide3D.new({ cell = 3 })
      local seed = 99
      local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end
      for _ = 1, 300 do
        local x, y, z = rnd() * 60 - 30, rnd() * 10, rnd() * 60 - 30
        world:add_box(x, y, z, x + 0.5 + rnd() * 3, y + 0.5 + rnd() * 3, z + 0.5 + rnd() * 3)
      end
      local sum = 0
      for _ = 1, 500 do
        local f, nx, ny, nz, id = world:trace(rnd() * 60 - 30, rnd() * 10, rnd() * 60 - 30, rnd() * 60 - 30, rnd() * 10, rnd() * 60 - 30, 0.3, 0.9, 0.3)
        sum = sum + f * 7 + nx + ny * 2 + nz * 3 + (id or 0)
      end
      return sum
    end
    t.eq(run(), run())
  end)

  t.test("the grid agrees with checking every solid: 400 traces against brute force", function()
    local world = Collide3D.new({ cell = 2 })
    local boxes, seed = {}, 5
    local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end
    for index = 1, 200 do
      local x, y, z = rnd() * 40 - 20, rnd() * 8, rnd() * 40 - 20
      boxes[index] = { x, y, z, x + 0.3 + rnd() * 4, y + 0.3 + rnd() * 2, z + 0.3 + rnd() * 4 }
      world:add_box(unpack(boxes[index]))
    end
    for _ = 1, 400 do
      local sx, sy, sz, ex, ey, ez = rnd() * 50 - 25, rnd() * 8, rnd() * 50 - 25, rnd() * 50 - 25, rnd() * 8, rnd() * 50 - 25
      local best = 1
      for _, box in ipairs(boxes) do
        local single = Collide3D.new()
        single:add_box(unpack(box))
        local f = single:trace(sx, sy, sz, ex, ey, ez, 0.25, 0.5, 0.25)
        if f < best then best = f end
      end
      t.near((world:trace(sx, sy, sz, ex, ey, ez, 0.25, 0.5, 0.25)), best, 1e-12)
    end
  end)
end
