-- nav3d and zones3d: finding the way on any ground, and noticing who is where.
local Nav3D = require("modules.3d.nav3d")
local Zones3D = require("modules.3d.zones3d")
local Collide3D = require("modules.3d.collide3d")
local Voxel = require("modules.3d.voxel")
local Mover = require("modules.3d.mover3d")
local json = require("modules.core.json")

return function(t)
  --- A 20 x 20 m floor with a wall across the middle that has one gap, and a platform.
  local function yard()
    local world = Collide3D.new()
    world:add_box(0, -1, 0, 20, 0, 20, "floor")
    world:add_box(9, 0, 0, 11, 3, 14, "wall")                 -- from z = 0 to 14: the gap is at z 14..20
    world:add_box(14, 0, 2, 18, 0.4, 6, "low step")
    world:add_box(14, 0, 8, 18, 2, 12, "high block")
    return world
  end

  t.test("it maps where a body can stand: the floor, the top of things, not inside walls", function()
    local nav = Nav3D.new({ world = yard(), cell = 1 })
    nav:build(0, -1, 0, 20, 6, 20)
    t.ok(nav:size() > 350, "standing places: " .. nav:size())
    local on_floor = nav:nearest(3.5, 0, 3.5)
    t.near(nav.y[on_floor], 0, 0.01)
    local on_block = nav:nearest(16.5, 2, 10.5)
    t.near(nav.y[on_block], 2, 0.01, "the top of the block is a place to stand")
    t.eq(nav:nearest(10, 1.5, 5, 0.6), nil, "inside the wall is not")
    t.eq(nav:nearest(100, 0, 100), nil)
  end)

  t.test("the way goes round the wall through the gap, and a body walking it arrives", function()
    local world = yard()
    local nav = Nav3D.new({ world = world, cell = 1 })
    nav:build(0, -1, 0, 20, 6, 20)
    local path, length = nav:find(3, 0, 3, 16, 0, 16)
    t.ok(path, tostring(length))
    t.ok(length > 22, "longer than the straight line, which the wall blocks: " .. length)
    local through_gap = false
    for _, point in ipairs(path) do
      t.ok(not (point.x > 9 and point.x < 11 and point.z < 14), "no step of it is in the wall")
      if point.x > 9 and point.x < 11 and point.z > 14 then through_gap = true end
    end
    t.ok(through_gap)
    -- walk it
    local body = Mover.new({ x = 3, y = 0, z = 3 })
    local target = 1
    for _ = 1, 60 * 20 do
      local point = path[target]
      local dx, dz = point.x - body.x, point.z - body.z
      if dx * dx + dz * dz < 0.3 and target < #path then target = target + 1 end
      Mover.step(body, { forward = 1, yaw = math.atan2(-dx, -dz) }, 1 / 60, world)
    end
    t.near(body.x, path[#path].x, 0.6); t.near(body.z, path[#path].z, 0.6)
    t.near(path[#path].x, 16, 0.71); t.near(path[#path].z, 16, 0.71, "which is the standing place nearest the goal")
  end)

  t.test("steps are climbed, tall blocks are not, and a drop is a one-way link", function()
    local nav = Nav3D.new({ world = yard(), cell = 1, step = 0.5, drop = 3 })
    nav:build(0, -1, 0, 20, 6, 20)
    t.ok(nav:find(12.5, 0, 4.5, 16.5, 0.4, 4.5), "up onto the low step")
    local up, why = nav:find(12.5, 0, 10.5, 16.5, 2, 10.5)
    t.eq(up, nil, "the 2 m block cannot be climbed"); t.eq(why, "unreachable")
    local down = nav:find(16.5, 2, 10.5, 12.5, 0, 10.5)
    t.ok(down, "but it can be jumped down from")
    local timid = Nav3D.new({ world = yard(), cell = 1, drop = 1 })
    timid:build(0, -1, 0, 20, 6, 20)
    t.eq(timid:find(16.5, 2, 10.5, 12.5, 0, 10.5), nil, "unless the creature will not drop that far")
    local _, reason = nav:find(3, 0, 3, 16, 0, 16, { max_nodes = 5 })
    t.eq(reason, "budget")
  end)

  t.test("when the ground changes, mapping that part again changes the routes", function()
    local world = yard()
    local nav = Nav3D.new({ world = world, cell = 1 })
    nav:build(0, -1, 0, 20, 6, 20)
    local _, before = nav:find(3, 0, 3, 16, 0, 3)
    local version = nav.version
    world:add_box(9, 0, 14, 11, 3, 20, "the gap is walled up")
    nav:rebuild(8, 0, 13, 12, 3, 20)
    t.ok(nav.version > version)
    local path, why = nav:find(3, 0, 3, 16, 0, 3)
    t.eq(path, nil); t.eq(why, "unreachable")
    world:remove(2)                                            -- and the whole wall is taken away
    nav:rebuild(8, 0, 0, 12, 3, 20)
    local _, after = nav:find(3, 0, 3, 16, 0, 3)
    t.ok(after < before, "now the way is straight across: " .. tostring(after) .. " against " .. tostring(before))
  end)

  t.test("on voxel ground it finds the cave under the surface, and a dug pit stops being a place to stand", function()
    local field = Voxel.new({ size = 0.5, min = { 0, 0, 0 }, max = { 16, 12, 16 }, generator = function(_, y) return 8 - y, 1 end })
    for x = 3, 13 do field:dig(x, 3.5, 8, 2) end                -- a tunnel 4 m below the surface
    local nav = Nav3D.new({ world = field, cell = 1, drop = 8 })       -- a creature that will jump down a shaft
    nav:build(1, 0, 1, 15, 12, 15)
    local above, below = nav:nearest(8.5, 8, 8.5, 1.5), nav:nearest(8.5, 2, 8.5, 1.5)
    t.ok(above and below and above ~= below, "two places to stand in one column: the surface and the tunnel")
    t.near(nav.y[above], 8, 0.1); t.ok(nav.y[below] < 3)
    t.ok(nav:find(4.5, 2, 8.5, 12.5, 2, 8.5), "along the tunnel")
    t.eq(nav:find(4.5, 8, 8.5, 12.5, 2, 8.5), nil, "but not from the surface into it: there is no way down")
    -- dig a shaft from the surface into the tunnel: now there is (it drops in)
    for y = 8, 4, -1 do field:dig(8.5, y, 8.5, 1.9) end
    nav:rebuild(6, 0, 6, 11, 12, 11)
    t.ok(nav:find(4.5, 8, 8.5, 12.5, 2, 8.5, { }), "down the shaft")
    t.eq(nav:nearest(8.5, 8, 8.5, 0.4), nil, "and where the shaft is, the surface is no longer a place to stand")
  end)

  t.test("zones report who enters and who leaves, in a fixed order", function()
    local zones = Zones3D.new()
    zones:box("door", 4, 0, 9, 6, 3, 11, { opens = "door_1" })
    zones:sphere("campfire", 20, 0, 5, 6)
    local a, b = { id = "p1", x = 0, y = 1, z = 10 }, { id = "wolf", x = 20, y = 0, z = 9 }
    local events = zones:update({ a, b })
    t.eq(#events, 1); t.eq(events[1].kind, "enter"); t.eq(events[1].zone, "campfire"); t.eq(events[1].thing, "wolf")
    a.x = 5
    events = zones:update({ a, b })
    t.eq(#events, 1); t.eq(events[1].zone, "door"); t.eq(events[1].data.opens, "door_1")
    t.eq(#zones:update({ a, b }), 0, "staying inside says nothing")
    t.eq(zones:inside("door")[1], "p1"); t.eq(zones:at(5, 1, 10)[1], "door"); t.eq(#zones:at(50, 0, 0), 0)
    local copy = Zones3D.restore(json.decode(json.encode(zones:snapshot())))
    a.x = 0
    events = copy:update({ a })                                -- p1 walks out; the wolf is gone from the list
    t.eq(#events, 2); t.eq(events[1].kind, "leave"); t.eq(events[1].zone, "door"); t.eq(events[2].thing, "wolf")
    t.eq(zones:remove("door"), true); t.eq(#zones:at(5, 1, 10), 0)
  end)

  t.test("a map can be built a few columns at a time, and is usable while it grows", function()
    local world = yard()
    local nav = Nav3D.new({ world = world, cell = 1 })
    nav:queue(0, -1, 0, 20, 6, 20)
    local left = nav:work(50)
    t.ok(left > 300 and nav:size() >= 40, "part done: " .. nav:size() .. " places, " .. left .. " columns to go")
    local guard = 0
    while nav:work(40) > 0 do guard = guard + 1; assert(guard < 100) end
    local whole = Nav3D.new({ world = world, cell = 1 })
    whole:build(0, -1, 0, 20, 6, 20)
    t.eq(nav:size(), whole:size(), "the same map as building it at once")
    local _, a = nav:find(3, 0, 3, 16, 0, 16); local _, b = whole:find(3, 0, 3, 16, 0, 16)
    t.near(a, b, 1e-9)
    t.eq(nav:work(10), 0, "nothing left to do")
  end)
end
