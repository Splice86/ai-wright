-- platforms3d: doors and lifts as moving solids that carry and are blocked by bodies.
local Platforms3D = require("modules.3d.platforms3d")
local Collide3D = require("modules.3d.collide3d")
local Mover = require("modules.3d.mover3d")
local json = require("modules.core.json")

return function(t)
  local DT = 1 / 60
  local function corridor()
    local world = Collide3D.new()
    world:add_box(-10, -1, -10, 10, 0, 10, "floor")
    world:add_box(-10, 0, -4, -1, 4, -3, "wall left"); world:add_box(1, 0, -4, 10, 4, -3, "wall right")
    local door = world:add_box(-1, 0, -4, 1, 3, -3, "door")
    return world, door
  end

  t.test("a solid can be moved and keeps its id, tag and shape", function()
    local world, door = corridor()
    t.eq(world:solid_at(0, 1, -3.5), true)
    t.eq(world:move(door, 0, 3, 0), true)
    t.eq(world:solid_at(0, 1, -3.5), false); t.eq(world:solid_at(0, 4, -3.5), true); t.eq(world:tag(door), "door")
    local _, y0, _, _, y1 = world:bounds(door)
    t.eq(y0, 3); t.eq(y1, 6)
    t.eq(world:move(999, 1, 0, 0), false)
  end)

  t.test("a door blocks the way until it is opened, and closes again", function()
    local world, door = corridor()
    local platforms = Platforms3D.new({ world = world })
    platforms:add("door", door, { to = { 0, 3, 0 }, speed = 3 })
    local body = Mover.new({ x = 0, y = 0, z = 2 })
    local function run(seconds, input)
      for _ = 1, math.floor(seconds / DT + 0.5) do
        Mover.step(body, input, DT, world)
        platforms:update(DT, { body })
      end
    end
    run(1.5, { forward = 1 })
    t.near(body.z, -3 + body.radius, 0.02, "stopped by the closed door"); t.eq(platforms:state("door"), "closed")
    platforms:open("door")
    run(0.5, {})
    t.eq(platforms:state("door"), "opening"); t.near(platforms:at("door"), 0.5, 0.02)
    run(1, {})
    t.eq(platforms:state("door"), "open")
    run(0.5, { forward = 1 })
    t.ok(body.z < -4.5, "through the doorway: " .. body.z)
    platforms:close("door")
    run(1.5, {})
    t.eq(platforms:state("door"), "closed"); t.eq(world:solid_at(0, 1, -3.5), true)
  end)

  t.test("a door does not close on a body standing in it", function()
    local world, door = corridor()
    local platforms = Platforms3D.new({ world = world })
    platforms:add("door", door, { to = { 0, 3, 0 }, speed = 3 })
    platforms:open("door")
    for _ = 1, 90 do platforms:update(DT, {}) end
    local body = Mover.new({ x = 0, y = 0, z = -3.5 })               -- in the doorway
    for _ = 1, 30 do Mover.step(body, {}, DT, world) end
    platforms:close("door")
    for _ = 1, 120 do Mover.step(body, {}, DT, world); platforms:update(DT, { body }) end
    t.eq(platforms:state("door"), "blocked"); t.ok(platforms:at("door") > 0.3, "it stopped above their head")
    t.eq(world:stuck(body.x, body.y + 0.9, body.z, body.radius, 0.9, body.radius), nil, "and they are not inside it")
    body.z = 3                                                        -- they step out
    for _ = 1, 120 do Mover.step(body, {}, DT, world); platforms:update(DT, { body }) end
    t.eq(platforms:state("door"), "closed")
  end)

  t.test("a lift carries who stands on it, up and back down, and waits at each end", function()
    local world = Collide3D.new()
    world:add_box(-10, -1, -10, 10, 0, 10, "floor")
    local lift = world:add_box(-1, 0, -1, 1, 0.3, 1, "lift")
    local platforms = Platforms3D.new({ world = world })
    platforms:add("lift", lift, { to = { 0, 6, 0 }, speed = 2, mode = "loop", wait = 1 })
    local rider, bystander = Mover.new({ x = 0, y = 0.3, z = 0 }), Mover.new({ x = 5, y = 0, z = 0 })
    local highest, top_ticks = 0, 0
    for _ = 1, 60 * 5 do
      Mover.step(rider, {}, DT, world); Mover.step(bystander, {}, DT, world)
      platforms:update(DT, { rider, bystander })
      highest = math.max(highest, rider.y)
      if platforms:at("lift") == 1 then top_ticks = top_ticks + 1 end
    end
    t.near(highest, 6.3, 0.02, "the rider went up with it"); t.near(bystander.y, 0, 0.01, "the bystander did not")
    t.near(top_ticks, 60, 3, "it waited a second at the top")
    t.ok(rider.on_ground, "and the rider is still standing on it")
    for _ = 1, 60 * 4 do Mover.step(rider, {}, DT, world); platforms:update(DT, { rider }) end
    t.ok(rider.y < 3, "and came back down with it: " .. rider.y)
  end)

  t.test("a snapshot puts platforms back where they were, going the same way", function()
    local world, door = corridor()
    local platforms = Platforms3D.new({ world = world })
    platforms:add("door", door, { to = { 0, 3, 0 }, speed = 3 })
    platforms:open("door")
    for _ = 1, 30 do platforms:update(DT, {}) end
    local saved = json.decode(json.encode(platforms:snapshot()))
    local world2, door2 = corridor()
    local again = Platforms3D.new({ world = world2 })
    again:add("door", door2, { to = { 0, 3, 0 }, speed = 3 })
    again:restore(saved)
    t.eq(again:at("door"), platforms:at("door")); t.eq(again:state("door"), "opening")
    for _ = 1, 60 do platforms:update(DT, {}); again:update(DT, {}) end
    local _, a = world:bounds(door); local _, b = world2:bounds(door2)
    t.near(b, a, 1e-9)
  end)
end
