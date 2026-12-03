-- mover3d: a character moving through a collide3d world, tick by tick, with no window.
local Mover = require("modules.3d.mover3d")
local Collide3D = require("modules.3d.collide3d")
local json = require("modules.core.json")

return function(t)
  t.test("sleeping leaves nothing of the world in the body: the same body on a rebuilt world is the same data", function()
    local Collide3D = require("modules.3d.collide3d")
    local function world(extra)
      local w = Collide3D.new({ cell = 4 })
      w:add_box(-10, -1, -10, 10, 0, 10)
      for index = 1, extra do w:move(w:add_box(20, 0, 20 + index, 21, 1, 21 + index), 0, 0, 0) end     -- a different history: another revision
      return w
    end
    local a, b = world(0), world(7)
    t.ok(a:revision() ~= b:revision())
    local one, two = Mover.new({ x = 0, y = 0.5, z = 0 }), Mover.new({ x = 0, y = 0.5, z = 0 })
    for _ = 1, 120 do Mover.step(one, {}, 1 / 60, a); Mover.step(two, {}, 1 / 60, b) end
    for key, value in pairs(one) do t.eq(two[key], value, "field " .. key) end
    for key in pairs(two) do t.ok(one[key] ~= nil, "field " .. key) end
    -- moved onto the other world (a game loaded on another machine), it carries on the same
    for _ = 1, 30 do Mover.step(one, {}, 1 / 60, b); Mover.step(two, {}, 1 / 60, b) end
    for key, value in pairs(one) do t.eq(two[key], value, "field " .. key) end
  end)

  local DT = 1 / 60

  local function level()
    local world = Collide3D.new({ cell = 4 })
    world:add_box(-30, -1, -30, 30, 0, 30, "floor")
    world:add_box(-30, 0, -31, 30, 5, -30, "north wall")
    return world
  end

  local function run(body, world, seconds, input)
    for _ = 1, math.floor(seconds / DT + 0.5) do Mover.step(body, input, DT, world) end
    return body
  end

  local function settled(world, x, y, z, opts)
    opts = opts or {}
    opts.x, opts.y, opts.z = x, y, z
    return run(Mover.new(opts), world, 1, {})
  end

  t.test("a body dropped above the floor falls, lands once and stands", function()
    local world = level()
    local body = Mover.new({ x = 0, y = 3, z = 0 })
    local impacts, speed = 0, 0
    for _ = 1, 120 do
      Mover.step(body, {}, DT, world)
      if body.landed > 0 then impacts, speed = impacts + 1, body.landed end
    end
    t.eq(impacts, 1); t.ok(speed > 9 and speed < 13, "about sqrt(2 g h): " .. speed)
    t.eq(body.on_ground, true); t.near(body.y, 0, 0.005); t.eq(body.vy, 0)
  end)

  t.test("a body placed exactly on the floor is standing on it from the first tick", function()
    local world = level()
    local body = Mover.new({ x = 0, y = 0, z = 0 })
    Mover.step(body, {}, DT, world)
    t.eq(body.on_ground, true); t.eq(body.y, 0); t.eq(body.landed, 0)
    run(body, world, 1, { forward = 1 })
    t.ok(body.z < -4, "and it can walk")
  end)

  t.test("forward follows yaw, right is to its right, and it reaches walking speed", function()
    local world = level()
    local body = run(settled(world, 0, 0, 0), world, 2, { forward = 1, yaw = 0 })
    t.ok(body.z < -10, "yaw 0 walks towards -Z"); t.near(body.x, 0, 1e-9)
    t.near(math.sqrt(body.vx ^ 2 + body.vz ^ 2), body.speed, 0.01)
    body = run(settled(world, 0, 0, 0), world, 1, { right = 1, yaw = 0 })
    t.ok(body.x > 4); t.near(body.z, 0, 1e-9)
    body = run(settled(world, 0, 0, 0), world, 1, { forward = 1, yaw = math.pi / 2 })
    t.ok(body.x < -4, "yaw a quarter turn left walks towards -X")
    -- pushing two keys is not faster than one
    body = run(settled(world, 0, 0, 0), world, 2, { forward = 1, right = 1, yaw = 0 })
    t.near(math.sqrt(body.vx ^ 2 + body.vz ^ 2), body.speed, 0.01)
  end)

  t.test("letting go stops it quickly, and standing still costs nothing", function()
    local world = level()
    local body = run(settled(world, 0, 0, 0), world, 1, { forward = 1 })
    run(body, world, 0.5, {})
    t.eq(body.vx, 0); t.eq(body.vz, 0)
    local z = body.z
    run(body, world, 1, {})
    t.eq(body.z, z)
  end)

  t.test("a wall stops it, and walking into a wall at an angle slides along it", function()
    local world = level()
    local body = run(settled(world, 0, 0, -25), world, 2, { forward = 1 })
    t.near(body.z, -30 + body.radius, 0.01)
    t.eq(world:stuck(body.x, body.y + body.height / 2, body.z, body.radius, body.height / 2, body.radius), nil, "never inside the wall")
    body = run(settled(world, 0, 0, -29), world, 2, { forward = 1, right = 1 })
    t.near(body.z, -30 + body.radius, 0.01); t.ok(body.x > 5, "it kept moving along the wall: " .. body.x)
  end)

  t.test("stairs are walked up; a ledge taller than a step is not, until it jumps", function()
    local world = level()
    for index = 1, 6 do world:add_box(-2, 0, -4 - index, 2, index * 0.3, -3 - index, "stair") end
    local body = run(settled(world, 0, 0, 0), world, 1.5, { forward = 1 })
    t.near(body.y, 1.8, 0.01, "on the top stair"); t.eq(body.on_ground, true)
    t.ok(body.z < -9 and body.z > -10, "and still on it: " .. body.z)

    world = level()
    world:add_box(-2, 0, -20, 2, 1.0, -4, "ledge")
    body = run(settled(world, 0, 0, 0), world, 2, { forward = 1 })
    t.near(body.z, -4 + body.radius, 0.01); t.near(body.y, 0, 0.005)
    for tick = 1, 60 do Mover.step(body, { forward = 1, jump = tick == 1 }, DT, world) end
    t.near(body.y, 1.0, 0.01, "a jump of about 1.25 m clears it"); t.ok(body.z < -4.3)
  end)

  t.test("walking down stairs stays on the ground the whole way", function()
    local world = level()
    for index = 1, 6 do world:add_box(-2, 0, -4 - index, 2, index * 0.3, -3 - index, "stair") end
    local body = settled(world, 0, 1.8, -9.5)
    local airborne = 0
    for _ = 1, 150 do
      Mover.step(body, { forward = -1 }, DT, world)
      if not body.on_ground then airborne = airborne + 1 end
    end
    t.eq(airborne, 0); t.near(body.y, 0, 0.005); t.ok(body.z > -4)
  end)

  t.test("walking off a tall ledge falls and lands", function()
    local world = level()
    world:add_box(-2, 0, -6, 2, 3, 6, "tower")
    local body = settled(world, 0, 3, 0)
    local fell, landed = false, 0
    for _ = 1, 180 do
      Mover.step(body, { right = 1 }, DT, world)
      if not body.on_ground then fell = true end
      if body.landed > 0 then landed = body.landed end
    end
    t.eq(fell, true); t.ok(landed > 8); t.near(body.y, 0, 0.005)
  end)

  t.test("a gentle ramp is ground; a steep one is a wall", function()
    local function ramp(rise)
      -- rises along -Z from z = 0, `rise` high over 4 metres
      local length = math.sqrt(16 + rise * rise)
      local world = level()
      world:add_brush({ 0, -1, 0, 0,  0, 0, 1, 0,  1, 0, 0, 3,  -1, 0, 0, 3,  0, 0, -1, 4,  0, 4 / length, rise / length, 0 }, "ramp")
      return world
    end
    local world = ramp(2)                                     -- about 27 degrees
    local body = run(settled(world, 0, 0, 2), world, 0.8, { forward = 1 })
    t.ok(body.y > 1.2, "it walked up: " .. body.y); t.eq(body.on_ground, true)
    t.ok(body.z > -4, "and is still on the ramp")
    world = ramp(9)                                           -- about 66 degrees
    body = run(settled(world, 0, 0, 2), world, 2, { forward = 1 })
    t.ok(body.y < 0.8, "it did not climb: " .. body.y)
  end)

  t.test("pushed into a corner it comes to rest instead of jittering", function()
    local world = level()
    world:add_box(-31, 0, -30, -30, 5, 30, "west wall")
    local body = run(settled(world, -28, 0, -28), world, 2, { forward = 1, right = -1 })
    local x, z = body.x, body.z
    run(body, world, 1, { forward = 1, right = -1 })
    t.near(body.x, x, 1e-6); t.near(body.z, z, 1e-6)
    t.near(body.x, -30 + body.radius, 0.01); t.near(body.z, -30 + body.radius, 0.01)
  end)

  t.test("flying ignores gravity and goes where it looks, but still stops at walls", function()
    local world = level()
    local body = run(Mover.new({ x = 0, y = 2, z = 0 }), world, 1, { fly = true, forward = 1, yaw = 0, pitch = math.pi / 4 })
    t.ok(body.y > 7); t.ok(body.z < -5)
    body = run(Mover.new({ x = 0, y = 2, z = -25 }), world, 2, { fly = true, forward = 1, yaw = 0, pitch = 0 })
    t.near(body.z, -30 + body.radius, 0.01)
  end)

  t.test("tuning is per body: a slow heavy thing and a quick light one", function()
    local world = level()
    local slow = run(settled(world, -5, 0, 0, { speed = 2 }), world, 2, { forward = 1 })
    local quick = run(settled(world, 5, 0, 0, { speed = 9 }), world, 2, { forward = 1 })
    t.near(math.abs(slow.vz), 2, 0.01); t.near(math.abs(quick.vz), 9, 0.01)
    t.eq(Mover.DEFAULTS.speed, 6.5, "the defaults were not changed by it")
  end)

  t.test("the body is plain data: saved mid-jump and restored, it finishes the same move", function()
    local world = level()
    world:add_box(3, 0, -8, 6, 1, -5, "block")
    local function inputs(tick)
      return { forward = 1, right = tick % 90 < 45 and 0.5 or -0.5, yaw = tick * 0.01, jump = tick % 50 == 0 }
    end
    local a = settled(world, 0, 0, 0)
    for tick = 1, 130 do Mover.step(a, inputs(tick), DT, world) end
    local b = json.decode(json.encode(a))
    for tick = 131, 400 do Mover.step(a, inputs(tick), DT, world); Mover.step(b, inputs(tick), DT, world) end
    t.eq(b.x, a.x); t.eq(b.y, a.y); t.eq(b.z, a.z); t.eq(b.vy, a.vy); t.eq(b.on_ground, a.on_ground)
    local ex, ey, ez = Mover.eye(a)
    t.eq(ex, a.x); t.eq(ey, a.y + a.eye - a.eye_lag); t.eq(ez, a.z)
    local x0, y0, _, x1, y1 = Mover.box(a)
    t.near(x1 - x0, 2 * a.radius, 1e-12); t.near(y1 - y0, a.height, 1e-12)
  end)

  t.test("the level can be anything with a trace: here, an endless flat plain", function()
    local plain = {}
    function plain:trace(sx, sy, sz, ex, ey, ez, hx, hy, hz)
      local bottom_start, bottom_end = sy - hy, ey - hy
      if bottom_end >= 0.001 or bottom_end >= bottom_start then return 1, 0, 0, 0, nil, false end
      local f = (bottom_start - 0.001) / (bottom_start - bottom_end)
      return f < 0 and 0 or f, 0, 1, 0, 1, false
    end
    local body = run(Mover.new({ x = 0, y = 2, z = 0 }), plain, 3, { forward = 1 })
    t.eq(body.on_ground, true); t.near(body.y, 0, 0.005); t.ok(body.z < -10)
  end)

  t.test("the feet go up a stair in one tick; the eyes follow smoothly and settle on top", function()
    local world = level()
    for index = 1, 4 do world:add_box(-2, 0, -4 - index * 2, 2, index * 0.4, -2 - index * 2, "stair") end
    local body = settled(world, 0, 0, 0)
    local last_feet, last_eye = body.y, select(2, Mover.eye(body))
    local biggest_feet, biggest_eye = 0, 0
    for _ = 1, 100 do
      Mover.step(body, { forward = 1 }, DT, world)
      local eye = select(2, Mover.eye(body))
      biggest_feet = math.max(biggest_feet, math.abs(body.y - last_feet))
      biggest_eye = math.max(biggest_eye, math.abs(eye - last_eye))
      last_feet, last_eye = body.y, eye
    end
    t.ok(biggest_feet > 0.35, "the feet do jump a whole stair at once: " .. biggest_feet)
    t.ok(biggest_eye < 0.12, "the eyes never move more than a few centimetres a tick: " .. biggest_eye)
    t.near(body.y, 1.6, 0.01)
    for _ = 1, 40 do Mover.step(body, {}, DT, world) end
    t.eq(body.eye_lag, 0); t.near(select(2, Mover.eye(body)), 1.6 + body.eye, 0.01, "and they end where they belong")
    -- a jump and a landing are not smoothed: only steps taken while walking
    for tick = 1, 50 do Mover.step(body, { jump = tick == 1 }, DT, world) end
    t.eq(body.eye_lag, 0)
  end)

  t.test("crouching fits under a low beam, is slower, and cannot stand up until there is headroom", function()
    local world = level()
    world:add_box(-3, 1.2, -8, 3, 3, -5, "beam")                     -- 1.2 m of clearance, 3 m long
    local body = run(settled(world, 0, 0, 0), world, 2, { forward = 1 })
    t.near(body.z, -5 + body.radius, 0.02, "standing, it is stopped by the beam")
    run(body, world, 0.2, { crouch = true })
    t.eq(body.crouched, true); t.eq(body.height, 1.0); t.ok(body.eye < 1)
    run(body, world, 0.6, { forward = 1, crouch = true })
    t.ok(body.z < -5.5 and body.z > -8, "crouched, it goes under: " .. body.z)
    t.near(math.sqrt(body.vx ^ 2 + body.vz ^ 2), body.speed * body.crouch_speed, 0.05, "at crouching speed")
    run(body, world, 0.3, { crouch = false })
    t.eq(body.crouched, true, "it cannot stand up under the beam")
    run(body, world, 2.5, { forward = 1, crouch = false })
    t.eq(body.crouched, false, "and stands again once it is out"); t.eq(body.height, 1.8); t.near(body.eye, 1.62, 1e-9)
    t.ok(body.z < -8.3)
  end)

  t.test("climbing: up a wall too tall to jump, along it, down it, and over the top", function()
    local world = level()
    world:add_box(-6, 0, -12, 6, 5, -8, "cliff")                      -- 5 m high
    local body = run(settled(world, 0, 0, -6), world, 1, { forward = 1 })
    t.near(body.y, 0, 0.01, "walking at it does nothing")
    run(body, world, 1, { forward = 1, climb = true })
    t.eq(body.climbing, true); t.near(body.y, body.climb_speed, 0.2, "climbing, it goes up at climbing speed")
    t.near(body.wall_z, 1, 1e-6, "it knows which way the wall faces")
    local x = body.x
    run(body, world, 1, { right = 1, climb = true })
    t.near(body.x - x, body.climb_speed, 0.25, "sideways along the wall"); t.near(body.z, -8 + body.radius, 0.05, "still on it")
    local y = body.y
    run(body, world, 0.5, { climb = true })
    t.near(body.y, y, 0.01, "holding on without moving: it does not slip")
    run(body, world, 0.4, { forward = -1, climb = true })
    t.ok(body.y < y - 0.5, "and down")
    for _ = 1, 60 * 5 do
      Mover.step(body, { forward = 1, climb = true }, DT, world)
      if body.on_ground and body.y > 4.9 then break end
    end
    t.near(body.y, 5, 0.05, "up and over: standing on top"); t.eq(body.on_ground, true); t.ok(body.z < -8.2, "past the edge: " .. body.z)
    t.eq(body.climbing, false)
    -- letting go falls; a jump from the wall pushes away from it
    body = run(settled(world, 0, 0, -6), world, 1.5, { forward = 1, climb = true })
    Mover.step(body, { climb = true, jump = true }, DT, world)
    t.ok(body.vz > 2 and body.vy > 3, "pushed off, away and up")
    run(body, world, 2, {})
    t.near(body.y, 0, 0.01); t.ok(body.z > -7)
  end)

  t.test("hanging from a point: it goes where the point goes, and keeps the swing when it lets go", function()
    local world = level()
    local body = Mover.new({ x = 0, y = 0, z = 0 })
    for tick = 1, 60 do
      -- a point swinging east at 3 m/s, 6 m up
      Mover.step(body, { hang = { tick * 3 * DT, 6, -4 } }, DT, world)
    end
    t.eq(body.hanging, true); t.near(body.x, 3, 1e-9); t.near(body.y, 6 - body.hang_below, 1e-9); t.near(body.z, -4, 1e-9)
    t.near(body.vx, 3, 1e-6, "it has the point's speed")
    Mover.step(body, {}, DT, world)
    t.eq(body.hanging, false)
    run(body, world, 0.5, {})
    t.ok(body.x > 3.8, "let go, it carries on east: " .. body.x)
    run(body, world, 2, {})
    t.near(body.y, 0, 0.01, "and lands")
  end)

  t.test("a body standing still with nothing asked of it sleeps, and wakes when anything changes", function()
    local world = level()
    local traces = 0
    local counted = setmetatable({ trace = function(_, ...) traces = traces + 1; return world:trace(...) end,
      revision = function() return world:revision() end }, { __index = world })
    local body = Mover.new({ x = 0, y = 2, z = 0 })
    for _ = 1, 120 do Mover.step(body, {}, DT, counted) end
    t.eq(body.on_ground, true)
    traces = 0
    for _ = 1, 600 do Mover.step(body, {}, DT, counted) end
    t.eq(traces, 0, "ten seconds of standing still asked the world nothing")
    Mover.step(body, { forward = 1 }, DT, counted)
    t.ok(traces > 0, "an input wakes it"); t.ok(body.vz < 0)
    for _ = 1, 60 do Mover.step(body, {}, DT, counted) end
    -- the floor is taken away: it must notice and fall
    world:remove(1)
    for _ = 1, 30 do Mover.step(body, {}, DT, counted) end
    t.ok(body.y < -1, "the ground changed under it: " .. body.y)
    -- and being put somewhere else wakes it too
    local other = level()
    local sleeper = Mover.new({ x = 0, y = 0, z = 0 })
    for _ = 1, 60 do Mover.step(sleeper, {}, DT, other) end
    sleeper.y = 5
    for _ = 1, 20 do Mover.step(sleeper, {}, DT, other) end
    t.ok(sleeper.y < 5, "lifted and let go, it falls")
  end)
end
