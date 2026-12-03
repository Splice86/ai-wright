-- The demo's rules, played headlessly: no window, no GPU, on a worker thread.
local Sim = require("modules.demo3d.sim")
local DemoContent = require("modules.demo3d.content")
local Fs = require("modules.core.fs")
local Content = require("modules.core.content")
local Replay = require("modules.core.replay")
local json = require("modules.core.json")
local math3d = require("modules.3d.math3d")

local DT = 1 / 60

local function definitions(level)
  local content, ok = DemoContent.load(Fs.love(), "modules/demo3d/content")
  assert(ok, Content.format(content:errors()))
  local enemies = {}
  for _, id in ipairs(content:ids("enemy")) do enemies[id] = content:get("enemy", id) end
  return { level = level or content:get("level", "yard"), enemies = enemies, weapon = content:get("weapon", "blaster") }
end

--- A small test level: the player faces a grunt down a corridor, with a wall beyond it.
local function corridor(extra_rows)
  local rows = { "#########", "#P.....g#", "#########" }
  for _, row in ipairs(extra_rows or {}) do rows[#rows + 1] = row end
  return { name = "corridor", cell = 2, height = 3, rows = rows,
    legend = { P = { spawn = "player", yaw = -math.pi / 2 }, g = { spawn = "enemy", enemy = "grunt" }, o = { spawn = "enemy", enemy = "grunt" } } }
end

local function play(state, runtime, ticks, command)
  local seen = {}
  for _ = 1, ticks do
    for _, event in ipairs(Sim.step(state, runtime, { command }, DT)) do seen[#seen + 1] = event.kind end
    if state.status ~= "playing" then break end
  end
  return seen
end

return function(t)
  t.test("every content file is valid, and the yard has a player and monsters", function()
    local defs = definitions()
    local state = Sim.new(defs)
    t.ok(state.players[1].body, "a player spawn")
    t.ok(#state.enemies >= 4, "monsters: " .. #state.enemies)
    t.eq(Sim.summary(state).enemies, #state.enemies)
    t.eq(state.status, "playing")
  end)

  t.test("the player walks where the command says and is stopped by walls", function()
    local defs = definitions(corridor())
    defs.enemies.grunt = setmetatable({ sight = 0 }, { __index = defs.enemies.grunt })      -- asleep
    local state = Sim.new(defs)
    local runtime = Sim.runtime(state, defs)
    local start = state.players[1].body.x
    play(state, runtime, 30, { forward = 1, yaw = -math.pi / 2, pitch = 0 })
    t.ok(state.players[1].body.x > start + 1, "east along the corridor")
    play(state, runtime, 120, { forward = 1, yaw = 0, pitch = 0 })
    t.near(state.players[1].body.z, 2 + state.players[1].body.radius, 0.02, "north into the wall")
    t.eq(state.players[1].body.on_ground, true)
  end)

  t.test("shots hit what the player looks at, take the weapon's damage, and kill", function()
    local defs = definitions(corridor())
    defs.enemies.grunt = setmetatable({ sight = 0 }, { __index = defs.enemies.grunt })
    local state = Sim.new(defs)
    local runtime = Sim.runtime(state, defs)
    local aim = { yaw = -math.pi / 2, pitch = 0, fire = true }
    local events = Sim.step(state, runtime, { aim }, DT)
    t.eq(events[1].kind, "fired"); t.eq(events[1].hit, 1)
    t.near(events[1].distance, 12 - defs.enemies.grunt.radius, 0.01, "six squares to its near side")
    t.eq(state.enemies[1].health, defs.enemies.grunt.health - defs.weapon.damage)
    -- the next tick is inside the cooldown
    t.eq(#Sim.step(state, runtime, { aim }, DT), 0)
    local seen = play(state, runtime, 200, aim)
    t.eq(state.enemies[1].health, 0); t.eq(state.kills, 1)
    t.eq(seen[#seen], "won"); t.eq(state.status, "won")
    t.eq(state.shots, math.ceil(defs.enemies.grunt.health / defs.weapon.damage))
  end)

  t.test("a shot at the wall, or past the monster, hits nothing", function()
    local defs = definitions(corridor())
    defs.enemies.grunt = setmetatable({ sight = 0 }, { __index = defs.enemies.grunt })
    local state = Sim.new(defs)
    local runtime = Sim.runtime(state, defs)
    local events = Sim.step(state, runtime, { { yaw = 0, pitch = 0, fire = true } }, DT)
    t.eq(events[1].kind, "fired"); t.eq(events[1].hit, nil)
    t.near(events[1].distance, 1, 0.01, "the north wall is one metre away")
    play(state, runtime, 20, {})
    events = Sim.step(state, runtime, { { yaw = -math.pi / 2, pitch = 0.4, fire = true } }, DT)
    t.eq(events[1].hit, nil, "over its head")
  end)

  t.test("a monster that sees the player comes for them and hurts them until they die", function()
    local defs = definitions(corridor())
    local state = Sim.new(defs)
    local runtime = Sim.runtime(state, defs)
    local start = state.enemies[1].body.x
    local seen = play(state, runtime, 60, {})
    t.eq(state.enemies[1].alert, true); t.ok(state.enemies[1].body.x < start - 2, "it walked towards the player")
    seen = play(state, runtime, 60 * 30, {})
    t.eq(state.status, "lost"); t.eq(state.players[1].health, 0)
    t.eq(seen[#seen], "lost"); t.eq(seen[#seen - 1], "player_died")
    local hurts = 0
    for _, kind in ipairs(seen) do if kind == "player_hurt" then hurts = hurts + 1 end end
    t.ok(hurts >= 5)
    local x = state.players[1].body.x
    play(state, runtime, 30, { forward = 1, yaw = 0 })
    t.eq(state.players[1].body.x, x, "the dead do not walk")
  end)

  t.test("a monster with no line of sight finds its way round the wall once it is alerted", function()
    local level = { name = "bend", cell = 2, height = 3, rows = {
      "#######",
      "#P#..o#",
      "#.#.###",
      "#...###",
      "#######" },
      legend = { P = { spawn = "player" }, o = { spawn = "enemy", enemy = "grunt" } } }
    local defs = definitions(level)
    local state = Sim.new(defs)
    local runtime = Sim.runtime(state, defs)
    play(state, runtime, 30, {})
    t.eq(state.enemies[1].alert, false, "it cannot see through the wall")
    state.enemies[1].alert = true                       -- as a shot would do
    play(state, runtime, 60 * 8, {})
    local dx, dz = state.enemies[1].body.x - state.players[1].body.x, state.enemies[1].body.z - state.players[1].body.z
    t.ok(math.sqrt(dx * dx + dz * dz) < 2.5, "it came round the bend")
    t.ok(state.players[1].health < Sim.PLAYER_HEALTH)
  end)

  t.test("the same commands give the same game, and a saved game continues identically", function()
    local function commands(tick)
      return { forward = tick % 200 < 150 and 1 or 0, right = tick % 90 < 30 and 1 or 0, yaw = -1.5708 + tick * 0.004,
        pitch = 0, jump = tick % 70 == 0, fire = tick % 3 == 0 }
    end
    local defs = definitions()
    local a, b = Sim.new(defs), Sim.new(defs)
    local ra, rb = Sim.runtime(a, defs), Sim.runtime(b, defs)
    for tick = 1, 400 do Sim.step(a, ra, { commands(tick) }, DT); Sim.step(b, rb, { commands(tick) }, DT) end
    t.eq(Replay.hash(a), Replay.hash(b))
    -- save through JSON, rebuild the runtime, carry on
    local c = json.decode(json.encode(a))
    local rc = Sim.runtime(c, defs)
    for tick = 401, 900 do Sim.step(a, ra, { commands(tick) }, DT); Sim.step(c, rc, { commands(tick) }, DT) end
    t.eq(Replay.hash(c), Replay.hash(a))
    t.ok(a.tick == 900 or a.status ~= "playing")
  end)

  t.test("a level that names a monster nobody defined is refused with its name", function()
    local level = corridor()
    level.legend.g.enemy = "dragon"
    local ok, err = pcall(Sim.new, definitions(level))
    t.eq(ok, false); t.contains(err, "'dragon' that has no definition")
    local _ = math3d
  end)

  t.test("two players share a level: monsters go for the nearer, one can fall and the other still win", function()
    local level = { name = "hall", cell = 2, height = 3, rows = { "#########", "#P.....g#", "#P.....o#", "#########" },
      legend = { P = { spawn = "player", yaw = -math.pi / 2 }, g = { spawn = "enemy", enemy = "grunt" }, o = { spawn = "enemy", enemy = "grunt" } } }
    local defs = definitions(level)
    local state = Sim.new(defs, { players = 2 })
    local runtime = Sim.runtime(state, defs)
    t.eq(#state.players, 2); t.eq(#state.enemies, 2)
    t.ok(state.players[1].body.z ~= state.players[2].body.z, "each at their own spawn")
    -- Player 2 never moves. Player 1 shoots the monster that comes for them, holds fire while
    -- the other kills player 2, then shoots that one too.
    local seen = {}
    for _ = 1, 60 * 60 do
      local me = state.players[1].body
      local target = state.enemies[1].health > 0 and state.enemies[1] or (state.players[2].health <= 0 and state.enemies[2] or nil)
      local command = {}
      if target then
        local dx, dz = target.body.x - me.x, target.body.z - me.z
        command = { yaw = math3d.yaw_pitch(dx, 0, dz), pitch = 0, fire = true }
      end
      for _, event in ipairs(Sim.step(state, runtime, { [1] = command }, DT)) do
        seen[#seen + 1] = event.kind .. (event.player and (":" .. event.player) or "")
      end
      if state.status ~= "playing" then break end
    end
    local text = table.concat(seen, " ")
    t.contains(text, "player_died:2"); t.contains(text, "fired:1")
    t.eq(state.players[2].health, 0); t.ok(state.players[1].health > 0)
    t.eq(state.status, "won", text:sub(-160))
    t.eq(Sim.summary(state, 2).health, 0); t.eq(Sim.summary(state, 1).players, 2)
  end)

  t.test("two machines that share only commands stay in the same game (lockstep over a loopback network)", function()
    local Demo = require("modules.demo3d")
    local Lockstep = require("modules.core.lockstep")
    local Net = require("modules.core.net")
    local hub = Net.loopback()
    local machines = {}
    for id = 1, 2 do
      local endpoint = hub:endpoint(id)
      local game = Demo.new({ graphics = false, players = 2, player = id })
      game:connect(Lockstep.new({ player = id, players = { 1, 2 }, delay = 2, send = function(message) endpoint:send(message) end }), endpoint)
      machines[id] = game
    end
    local a, b = machines[1], machines[2]
    local hashes = { {}, {} }
    for frame = 1, 240 do
      if frame == 10 then a:keypressed("w"); b:keypressed("d") end
      if frame == 60 then a:mousemoved(120, -20); b:mousepressed(1) end
      if frame == 100 then a:keyreleased("w"); a:keypressed("space"); b:mousemoved(-300, 10) end
      if frame == 130 then a:mousepressed(1); b:keyreleased("d"); b:keypressed("s") end
      for id, game in ipairs(machines) do
        local before = game.state.tick
        game:update(1 / 60, true)
        if game.state.tick ~= before then hashes[id][game.state.tick] = Replay.hash(game.state) end
      end
    end
    t.ok(a.state.tick > 200 and b.state.tick > 200, "they advanced: " .. a.state.tick .. ", " .. b.state.tick)
    t.eq(a.session.desync, nil); t.eq(b.session.desync, nil)
    local compared = 0
    for tick, hash in pairs(hashes[1]) do
      if hashes[2][tick] then compared = compared + 1; t.eq(hashes[2][tick], hash, "the two worlds differ at tick " .. tick) end
    end
    t.ok(compared > 150, "the same world on both machines, tick for tick: " .. compared .. " compared")
    t.ok(a.state.shots > 0, "player 2's shots happened on machine 1 too")
    t.ok(a.state.players[1].body.x > 4, "and player 1 walked")
    -- a machine that stops hearing from the other waits instead of running ahead
    local stalled = a.state.tick
    for _ = 1, 30 do a:update(1 / 60, true) end
    t.ok(a.state.tick - stalled <= 3, "it stopped within the delay")
    t.eq(a.waiting[1], 2, "and says who it is waiting for")
  end)

  t.test("the yard's mound is ground: it can be stood on, and a shot carves a hole that is part of the game", function()
    local Mover = require("modules.3d.mover3d")
    local defs = definitions()
    for id, def in pairs(defs.enemies) do defs.enemies[id] = setmetatable({ sight = 0 }, { __index = def }) end   -- asleep
    local state = Sim.new(defs)
    local runtime = Sim.runtime(state, defs)
    local mound = defs.level.terrain.mounds[1]
    t.ok(runtime.terrain, "the level has terrain")
    -- drop the player onto the top of the mound
    local body = state.players[1].body
    body.x, body.y, body.z = mound.x, mound.height + 2, mound.z
    for _ = 1, 90 do Sim.step(state, runtime, {}, DT) end
    t.eq(body.on_ground, true); t.ok(body.y > mound.height - 1.2 and body.y < mound.height + 0.6, "standing on it: " .. body.y)
    -- look straight down and fire
    local before = runtime.terrain:density(mound.x, body.y - 0.3, mound.z)
    t.ok(before > 0, "there is ground underfoot")
    local events = Sim.step(state, runtime, { { yaw = 0, pitch = -1.5, fire = true } }, DT)
    local kinds = {}
    for _, event in ipairs(events) do kinds[event.kind] = event end
    t.ok(kinds.fired and kinds.dug, "the shot dug"); t.eq(#state.edits, 1)
    t.near(kinds.dug.x, mound.x, 0.3); t.eq(kinds.dug.radius, defs.level.terrain.dig)
    t.ok(runtime.terrain:density(mound.x, body.y - 0.3, mound.z) < 0, "the ground there is gone")
    local y = body.y
    for _ = 1, 60 do Sim.step(state, runtime, {}, DT) end
    t.ok(body.y < y - 0.3, "and the player sank into the hole: " .. body.y)
    -- the hole is in the state: a saved game has it, and so does a rebuilt runtime
    local saved = json.decode(json.encode(state))
    local again = Sim.runtime(saved, defs)
    t.eq(again.terrain:density(mound.x, y - 0.3, mound.z), runtime.terrain:density(mound.x, y - 0.3, mound.z))
    for _ = 1, 120 do
      Sim.step(state, runtime, { { right = 0.3, yaw = 1, fire = true, pitch = -1.25 } }, DT)
      Sim.step(saved, again, { { right = 0.3, yaw = 1, fire = true, pitch = -1.25 } }, DT)
    end
    t.eq(Replay.hash(saved), Replay.hash(state), "and it carries on identically, digging as it goes")
    t.ok(#state.edits > 1)
    local _ = Mover
  end)

  t.test("the dark hill: open land, a cave to walk down into and dig, a torch that casts shadows", function()
    local Demo = require("modules.demo3d")
    local g = Demo.new({ graphics = false, level = "hill" })
    local defs, state, runtime = g.defs, g.state, g.runtime
    for id, def in pairs(defs.enemies) do defs.enemies[id] = setmetatable({ sight = 0 }, { __index = def }) end   -- asleep
    local height = Sim.land_height(defs.level.land)
    local body = state.players[1].body
    t.ok(runtime.land and runtime.terrain, "it has land and a cave"); t.eq(runtime.level, nil)
    for _ = 1, 60 do Sim.step(state, runtime, {}, DT) end
    t.near(body.y, height(body.x, body.z), 0.3, "the player stands on the land"); t.eq(body.on_ground, true)
    -- walk east: into the mouth and down
    local deepest = 0
    for _ = 1, 60 * 9 do
      Sim.step(state, runtime, { { forward = 1, yaw = -math.pi / 2, pitch = 0 } }, DT)
      deepest = math.max(deepest, height(body.x, body.z) - body.y)
    end
    t.ok(deepest > 5, "it went underground: " .. deepest .. " m below the surface at x = " .. body.x)
    t.ok(body.x > 45, "inside the cave's box")
    -- a shot at the cave wall digs it
    local events = Sim.step(state, runtime, { { yaw = -math.pi / 2, pitch = -0.4, fire = true } }, DT)
    local dug = false
    for _, event in ipairs(events) do if event.kind == "dug" then dug = true end end
    t.ok(dug, "the cave can be dug further"); t.eq(#state.edits, 1)
    -- the picture: a torch that casts shadows, and the cave's meshes
    local scene = g:build_scene()
    local lights, n = scene:list("light")
    local torch
    for index = 1, n do if lights[index].shadow then torch = lights[index] end end       -- (the other is the shot's flash)
    t.ok(torch, "the torch casts shadows"); t.near(torch.x, body.x, 1)
    t.ok(#g.terrain_ids > 3, "the cave is meshed chunk by chunk: " .. #g.terrain_ids)
    t.ok(scene.env.ambient[1] < 0.05, "and it is dark")
    -- a saved game comes back underground, with the hole
    local again = Demo.new({ graphics = false, snapshot = json.decode(json.encode(g:snapshot())) })
    t.eq(again.defs.level.name, "The dark hill"); t.eq(#again.state.edits, 1)
    t.eq(Replay.hash(again.state), Replay.hash(g.state))
  end)

  t.test("on the dark hill a monster deep in the cave finds its way up and out to the player", function()
    local Demo = require("modules.demo3d")
    local g = Demo.new({ graphics = false, level = "hill" })
    local state, runtime = g.state, g.runtime
    local height = Sim.land_height(g.defs.level.land)
    local brute
    for _, enemy in ipairs(state.enemies) do
      if enemy.kind == "brute" then brute = enemy else enemy.health = 0 end       -- only the one in the cave
    end
    local player = state.players[1]
    -- let the map of the cave fill in, with the player out of sight on the surface
    for _ = 1, 60 * 14 do Sim.step(state, runtime, {}, DT); player.health = 100 end
    t.eq(runtime.nav:work(0), 0, "the map is complete: " .. runtime.nav:size() .. " places")
    local start_depth = height(brute.body.x, brute.body.z) - brute.body.y
    t.ok(start_depth > 6, "it starts underground: " .. start_depth)
    local way, why = runtime.nav:find(brute.body.x, brute.body.y, brute.body.z, player.body.x, player.body.y, player.body.z)
    t.ok(way, "there is a way from it to the player: " .. tostring(why))
    brute.alert = true                                             -- as a shot would do
    local nearest = 999
    for _ = 1, 60 * 25 do
      Sim.step(state, runtime, {}, DT)
      player.health = 100
      local dx, dz = brute.body.x - player.body.x, brute.body.z - player.body.z
      nearest = math.min(nearest, math.sqrt(dx * dx + dz * dz))
    end
    t.ok(nearest < 3, "it came up out of the cave and reached the player: nearest " .. nearest)
  end)

  -- The outpost: everything in one map. Monsters are put to sleep and the path map left
  -- unbuilt in these (they are about the level's moving parts).
  local function outpost()
    local Demo = require("modules.demo3d")
    local g = Demo.new({ graphics = false, level = "outpost" })
    for id, def in pairs(g.defs.enemies) do g.defs.enemies[id] = setmetatable({ sight = 0 }, { __index = def }) end
    g.runtime.nav = nil
    local player = g.state.players[1]
    local function put(x, y, z)
      local b = player.body
      b.x, b.y, b.z, b.vx, b.vy, b.vz = x, y, z, 0, 0, 0
    end
    local function run(ticks, command, each)
      local seen = {}
      for tick = 1, ticks do
        for _, event in ipairs(Sim.step(g.state, g.runtime, { command }, DT)) do seen[#seen + 1] = event end
        if each then each(tick) end
      end
      return seen
    end
    return g, player, put, run, Sim.land_height(g.defs.level.land)
  end
  local EAST, WEST, NORTH, SOUTH = -math.pi / 2, math.pi / 2, 0, math.pi

  t.test("the outpost: a building on open land; its door opens for whoever comes and shuts behind them", function()
    local g, player, _, run, height = outpost()
    local body, building = player.body, g.runtime.building
    t.ok(g.runtime.land and g.runtime.terrain and building, "land, a cave and a building")
    t.eq(#g.state.enemies, 4, "one monster in the building, three outside")
    t.near(body.y, building.origin[2], 1e-6, "the player starts on the building's floor")
    t.near(height(9, 0), building.origin[2] - 0.04, 1e-6, "which stands on a levelled place")
    t.eq(g.state.platforms[1].name, "door"); t.eq(g.state.platforms[1].t, 0)
    -- walk east along the passage: the door is shut until the player is near, then opens, and they go out
    local events = run(60 * 5, { forward = 1, yaw = EAST })
    local doors = {}
    for _, event in ipairs(events) do if event.kind == "door" then doors[#doors + 1] = event.open end end
    t.eq(doors[1], true, "it opened"); t.eq(doors[2], false, "and shut again behind them")
    t.ok(body.x > building.max_x + 3, "the player is outside, east of the building: x = " .. body.x)
    t.near(body.y, height(body.x, body.z), 0.2, "standing on the land")
    run(60, {})
    t.eq(g.state.platforms[1].t, 0, "the door is shut")
    -- shut, it is a wall: from outside, far to one side of its zone, nothing gets through (walk at it from the south along the wall)
    -- and a monster opens it too
    local grunt = g.state.enemies[1]
    grunt.body.x, grunt.body.y, grunt.body.z = building.max_x - 3, building.origin[2], 0
    events = run(30, {})
    t.eq(events[1] and events[1].kind, "door", "a monster in the doorway opens it"); t.ok(g.state.platforms[1].t > 0.5)
  end)

  t.test("the outpost: the lift carries a rider to the roof, and the low gap is passed only by ducking", function()
    local g, player, put, run = outpost()
    local body, building = player.body, g.runtime.building
    local floor, roof = building.origin[2], building.max_y
    put(13.2, floor + 0.3, -10.2)                                  -- on the lift's boards, outside the north wall
    local low, high = math.huge, -math.huge
    run(60 * 12, { yaw = SOUTH }, function() low, high = math.min(low, body.y), math.max(high, body.y) end)
    t.near(low, floor + 0.16, 0.02, "down at the ground"); t.near(high, roof, 0.02, "up level with the roof")
    -- ride up, step off southwards, and stand on the roof
    local guard = 0
    while g.state.platforms[2].t > 0 and guard < 2000 do run(1, { yaw = SOUTH }); guard = guard + 1 end
    put(13.2, floor + 0.3, -10.2)
    while not (g.state.platforms[2].t == 1 and g.state.platforms[2].pause > 0.2) and guard < 2000 do run(1, { yaw = SOUTH }); guard = guard + 1 end
    run(40, { yaw = SOUTH, forward = 1 })
    run(30, { yaw = SOUTH })
    t.near(body.y, roof, 0.02, "standing on the roof"); t.eq(body.on_ground, true); t.ok(body.z > -9 and body.z < 9)
    -- inside: the gap into the store room is too low to walk through
    put(11, floor, -4)
    run(120, { yaw = EAST, forward = 1 })
    t.ok(body.x < 12, "standing, the wall over the gap stops them at x = " .. body.x)
    run(180, { yaw = EAST, forward = 1, crouch = true })
    t.ok(body.x > 14.5, "ducked, they are through into the store room at x = " .. body.x); t.eq(body.crouched, true)
    run(20, { yaw = EAST })
    t.eq(body.crouched, false, "and stand up again once there is room")
  end)

  t.test("the outpost: down the shaft on the rope and back up; rock is climbed, masonry is not", function()
    local g, player, put, run, height = outpost()
    local body, verlet, rope = player.body, g.runtime.verlet, g.runtime.ropes[1]
    local def = g.defs.level.ropes[1]
    run(60, {})
    local last = rope.points[#rope.points]
    t.near(verlet.x[last], def.x, 0.2, "the rope hangs straight down the shaft"); t.ok(verlet.y[last] < height(def.x, def.z) - 8, "into the chamber")
    -- from the rim: take hold, and go down
    put(def.x - 1.5, height(def.x - 1.5, def.z) + 0.05, def.z)
    run(5, { yaw = EAST })
    t.eq(body.on_ground, true, "standing at the rim")
    local events = run(10, { yaw = EAST, grab = true })
    t.eq(events[1] and events[1].kind, "grabbed"); t.eq(player.rope, 1); t.eq(body.hanging, true)
    t.near(body.x, def.x, 0.3, "hanging on the rope, over the shaft")
    run(60 * 7, { yaw = EAST, grab = true, forward = -1 })
    local bottom = body.y
    t.ok(bottom < height(def.x, def.z) - 7, "down in the chamber: " .. bottom)
    run(30, { yaw = EAST })
    t.eq(player.rope, nil); t.eq(body.on_ground, true, "let go, standing on the chamber floor")
    -- and back up it, and off at the top with a leap
    run(10, { yaw = EAST, grab = true })
    t.eq(player.rope, 1, "taken hold of from the floor")
    run(60 * 7, { yaw = EAST, grab = true, forward = 1 })
    t.ok(body.y > height(def.x, def.z), "climbed to the top: " .. body.y)
    run(1, { yaw = WEST, grab = true, jump = true })
    t.eq(player.rope, nil, "a jump lets go")
    run(60, { yaw = WEST, forward = 1 })
    t.eq(body.on_ground, true); t.near(body.y, height(body.x, body.z), 0.2, "landed on the hillside beside the shaft")
    t.ok(math.abs(body.x - def.x) > 2, "clear of the shaft")
    -- rock: the wall of the cave mouth cannot be walked up, and can be climbed
    put(48, 3, 0.2)
    run(60, { yaw = NORTH })
    local trench = body.y
    run(40, { yaw = NORTH, forward = 1 })
    t.ok(body.y < trench + 1.2, "walking at the wall does not get up it")
    run(60 * 3, { yaw = NORTH, forward = 1, grab = true })
    t.near(body.y, height(body.x, body.z), 0.3, "holding on, they climb out onto the land"); t.ok(body.y > trench + 2)
    -- masonry: the building's wall is not climbed
    put(20.6, height(20.6, 5) + 0.05, 5)
    run(120, { yaw = WEST, forward = 1, grab = true })
    t.near(body.y, height(body.x, body.z), 0.1); t.ok(not body.climbing)
  end)

  t.test("the outpost: its moving parts are part of the game: the same commands give the same doors, lift and rope, and a save continues", function()
    local function play(g, ticks, from)
      for tick = from, from + ticks - 1 do
        local command = { forward = 1, yaw = EAST + math.sin(tick * 0.05) * 0.3, grab = tick % 90 < 40 or nil, crouch = tick % 130 < 20 or nil, jump = tick % 75 == 0 }
        Sim.step(g.state, g.runtime, { command }, DT)
      end
    end
    local a = outpost()
    local b = outpost()
    play(a, 240, 1); play(b, 240, 1)
    t.eq(Replay.hash(a.state), Replay.hash(b.state), "two runs agree")
    t.ok(a.state.platforms[2].t > 0, "the lift has moved"); t.ok(a.state.ropes and #a.state.ropes.x == 26, "the rope's points are in the state")
    -- a save taken now, loaded into a new game, goes on exactly as the first does
    local Demo = require("modules.demo3d")
    local c = Demo.new({ graphics = false, snapshot = json.decode(json.encode(a:snapshot())) })
    for id, def in pairs(c.defs.enemies) do c.defs.enemies[id] = setmetatable({ sight = 0 }, { __index = def }) end
    c.runtime.nav = nil
    t.eq(Replay.hash(c.state), Replay.hash(a.state), "the loaded game is the same moment")
    t.eq(c.runtime.platforms:at("lift"), a.runtime.platforms:at("lift"), "with the lift where it was")
    play(a, 240, 241); play(c, 240, 241)
    t.eq(Replay.hash(c.state), Replay.hash(a.state), "and it continues identically")
  end)
end
