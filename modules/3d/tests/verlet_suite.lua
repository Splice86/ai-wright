-- verlet: ropes that hang, swing, carry weight and lie on the ground, with no window.
local Verlet = require("modules.3d.verlet")
local Collide3D = require("modules.3d.collide3d")
local MeshGen = require("modules.3d.meshgen")
local json = require("modules.core.json")
local vec3 = require("modules.3d.math3d").vec3

return function(t)
  local DT = 1 / 60
  local function run(sim, seconds, world) for _ = 1, math.floor(seconds / DT + 0.5) do sim:step(DT, world) end end
  local function rope_length(sim, rope)
    local total = 0
    for index = 1, #rope.points - 1 do
      local ax, ay, az = sim:position(rope.points[index]); local bx, by, bz = sim:position(rope.points[index + 1])
      total = total + vec3.distance(ax, ay, az, bx, by, bz)
    end
    return total
  end

  t.test("a rope pinned at one end swings down and hangs straight, keeping its length", function()
    local sim = Verlet.new({ damping = 1.5 })
    local rope = sim:rope(0, 10, 0, 6, 10, 0, 12, { pin_start = true })      -- held out sideways, then let go
    run(sim, 14)
    local x, y, z = sim:position(rope.points[#rope.points])
    t.near(x, 0, 0.15, "the end is under the hook"); t.near(y, 4, 0.15, "six metres down"); t.near(z, 0, 1e-9)
    t.near(rope_length(sim, rope), 6, 0.1)
    local hx, hy = sim:position(rope.points[1])
    t.eq(hx, 0); t.eq(hy, 10, "the pinned end never moved")
  end)

  t.test("a rope between two hooks sags by its slack, lowest in the middle", function()
    local sim = Verlet.new()
    local rope = sim:rope(0, 5, 0, 8, 5, 0, 16, { pin_start = true, pin_end = true, slack = 1.15 })
    run(sim, 8)
    local _, middle = sim:position(rope.points[9])
    local _, quarter = sim:position(rope.points[5])
    t.ok(middle < 5 - 1.2 and middle > 5 - 3, "it sags: " .. middle); t.ok(quarter > middle, "and is lowest in the middle")
    t.near(rope_length(sim, rope), 8 * 1.15, 0.1)
  end)

  t.test("a heavy weight on the end stretches the rope taut and swings like a pendulum", function()
    local sim = Verlet.new({ damping = 0 })
    local rope = sim:rope(0, 10, 0, 0, 6, 0, 8, { pin_start = true })
    local weight = sim:point(3, 7.4, 0, { mass = 60 })                       -- held out to the side, 4 m from the hook
    sim:link(rope.points[#rope.points], weight, 0)
    sim:tether(rope.points[1], weight, 4)                                    -- it hangs from the hook by 4 m of rope
    local lowest, furthest = 99, 0
    for _ = 1, 400 do
      sim:step(DT)
      local x, y = sim:position(weight)
      lowest, furthest = math.min(lowest, y), math.max(furthest, -x)
    end
    t.near(lowest, 6, 0.1, "the bottom of the swing is the rope's length below the hook: it does not stretch")
    t.ok(furthest > 2, "and it swings out the other side: " .. furthest)
  end)

  t.test("a rope falls onto the ground and lies on it; it does not pass through", function()
    local world = Collide3D.new()
    world:add_box(-20, -1, -20, 20, 0, 20, "floor")
    world:add_box(2, 0, -1, 3, 1, 1, "crate")
    local sim = Verlet.new()
    local rope = sim:rope(0, 3, 0, 5, 3, 0, 20)                              -- no pins: it drops
    run(sim, 3, world)
    for index, id in ipairs(rope.points) do
      local x, y = sim:position(id)
      t.ok(y > -0.01, "point " .. index .. " is under the floor: " .. y)
      if x > 2.1 and x < 2.9 then t.ok(y > 0.95, "and the part over the crate lies on top of it: " .. y) end
    end
    t.near(rope_length(sim, rope), 5, 0.4)
  end)

  t.test("a shove moves a rope; a pinned point can be carried; the nearest point and a place along it can be found", function()
    local sim = Verlet.new({ damping = 1.5 })
    local rope = sim:rope(0, 6, 0, 0, 0, 0, 12, { pin_start = true })
    run(sim, 1)
    local id, distance = sim:nearest(0.2, 3, 0, 0.5)
    t.eq(id, rope.points[7]); t.near(distance, 0.2, 0.02)
    t.eq(sim:nearest(5, 3, 0, 0.5), nil, "nothing in reach")
    local x, y = sim:along(rope, 2.5)
    t.near(x, 0, 0.01); t.near(y, 3.5, 0.03)
    sim:push(id, 6, 0, 0, DT)
    run(sim, 0.3)
    t.ok((sim:position(id)) > 0.1, "it swung away from the shove")
    sim:move(rope.points[1], 4, 6, 0)                                        -- carry the hook
    run(sim, 8)
    t.near((sim:position(rope.points[#rope.points])), 4, 0.2, "the rope followed")
    sim:unpin(rope.points[1])
    run(sim, 0.5)
    t.ok(select(2, sim:position(rope.points[1])) < 5, "let go, it falls"); t.eq(sim:pinned(rope.points[1]), false)
  end)

  t.test("the same steps give the same rope, and a snapshot carries on identically", function()
    local function build()
      local sim = Verlet.new()
      local rope = sim:rope(0, 8, 0, 5, 8, 0, 14, { pin_start = true })
      return sim, rope
    end
    local a, rope = build()
    run(a, 1.3)
    local b = Verlet.restore(json.decode(json.encode(a:snapshot())))
    run(a, 2); run(b, 2)
    for _, id in ipairs(rope.points) do
      local ax, ay = a:position(id); local bx, by = b:position(id)
      t.eq(bx, ax); t.eq(by, ay)
    end
  end)

  t.test("a tube follows a path: rings around every point, facing outwards", function()
    local path = { 0, 3, 0, 0, 2, 0.2, 0.3, 1, 0.3, 0.5, 0, 0 }
    local g = MeshGen.new():tube(path, 0.05, { sides = 6 })
    t.eq(g.count, 4 * 7); t.eq(g:triangles(), 3 * 6 * 2)
    local S, v = MeshGen.STRIDE, g.vertices
    for n = 0, (g.count - 1) * S, S do
      local ring = math.floor(n / S / 7)
      local cx, cy, cz = path[ring * 3 + 1], path[ring * 3 + 2], path[ring * 3 + 3]
      t.near(vec3.distance(v[n + 1], v[n + 2], v[n + 3], cx, cy, cz), 0.05, 1e-9, "each vertex is the radius from its point")
      t.near(vec3.dot(v[n + 4], v[n + 5], v[n + 6], (v[n + 1] - cx) / 0.05, (v[n + 2] - cy) / 0.05, (v[n + 3] - cz) / 0.05), 1, 1e-9, "normals point out")
    end
    for index = 1, #g.indices, 3 do
      local a, b, c = (g.indices[index] - 1) * S, (g.indices[index + 1] - 1) * S, (g.indices[index + 2] - 1) * S
      local nx, ny, nz = vec3.cross(v[b + 1] - v[a + 1], v[b + 2] - v[a + 2], v[b + 3] - v[a + 3], v[c + 1] - v[a + 1], v[c + 2] - v[a + 2], v[c + 3] - v[a + 3])
      t.ok(vec3.dot(nx, ny, nz, v[a + 4], v[a + 5], v[a + 6]) > 0, "wound to face outwards")
    end
    t.eq(MeshGen.new():tube({ 0, 0, 0 }, 0.1).count, 0, "one point is not a path")
  end)
end
