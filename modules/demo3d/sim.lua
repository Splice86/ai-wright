-- The demo's rules: a player, some monsters, a weapon and a level. Pure Lua.
--
-- Everything that decides what happens is here and nothing that shows it. The state is
-- plain data (it can be saved, hashed, sent to a worker, kept across a reload); one tick
-- is one call; and the same commands always produce the same game.
--
--   local Sim = require("modules.demo3d.sim")
--   local state = Sim.new(defs, { players = 2 })       -- defs = { level =, enemies = { id = def }, weapon = }
--   local runtime = Sim.runtime(state, defs)           -- the level's collision and paths: rebuilt, never saved
--   local events = Sim.step(state, runtime, {
--     [1] = { forward = 1, right = 0, yaw = yaw, pitch = pitch, jump = false, fire = true },
--     [2] = { forward = 0, yaw = 1.2, pitch = 0 },
--   }, 1 / 60)
--   for _, event in ipairs(events) do ... end           -- { kind = "fired" | "enemy_hurt" | "enemy_died" | "dug" |
--                                                       --   "player_hurt" | "player_died" | "door" | "grabbed" |
--                                                       --   "won" | "lost", ... }
--
-- A command may also say `crouch` (duck), and `grab`: take hold of a rope in reach, or
-- else of the rock in front. On a rope or a rock face, forward is up and back is down;
-- jump lets go with a leap.
--
-- A level is one of two things: a map of squares (`rows`, modules/3d/level3d.lua), or
-- open land (`land`) with whatever stands on it: a `building` (a map with an origin and an
-- outside), a `cave` of voxel ground, loose `solids`. Either may have `platforms` (doors
-- and lifts) and `ropes`.
--
-- A command is what one player wants this tick, wherever it came from: the keyboard, a
-- test, a replay, an agent, or another machine. That is the whole multiplayer hook: the
-- rules take a command per player and nothing else, so machines that share the commands
-- (`modules.core.lockstep` over `modules.core.net`) have the same game. A player with no
-- command this tick stands still.
local Collide3D = require("modules.3d.collide3d")
local Level3D = require("modules.3d.level3d")
local Mover = require("modules.3d.mover3d")
local Pathfind = require("modules.core.pathfind")
local Voxel = require("modules.3d.voxel")
local Terrain3D = require("modules.3d.terrain3d")
local Nav3D = require("modules.3d.nav3d")
local Platforms3D = require("modules.3d.platforms3d")
local Zones3D = require("modules.3d.zones3d")
local Verlet = require("modules.3d.verlet")
local math3d = require("modules.3d.math3d")

local Sim = {}

local sqrt, max, min = math.sqrt, math.max, math.min

Sim.PLAYER_HEALTH = 100
Sim.GRAB_REACH = 1.6                -- how far from the eyes a rope can be taken hold of, in metres

--- A new game on `defs.level`. opts.players: how many (default 1). Monsters start where
--- the map says; players at the map's player spawns, sharing one if there are too few.
--- The height of a `land` definition anywhere: layers of hills, each a size and a height,
--- and level places (`flat = { { x0, z0, x1, z1, y, blend } }`: a rectangle at height y,
--- easing into the hills over `blend` metres) for things to stand on.
--- Pure, so every machine has the same land.
function Sim.land_height(def)
  local hills, base, flats = def.hills or {}, def.base or 0, def.flat or {}
  return function(x, z)
    local y = base
    for index = 1, #hills do
      local hill = hills[index]
      y = y + (Voxel.noise3(x / hill.size + index * 17.3, index * 5.1, z / hill.size - index * 9.7) - 0.5) * 2 * hill.height
    end
    for index = 1, #flats do
      local flat = flats[index]
      local dx, dz = max(flat.x0 - x, 0, x - flat.x1), max(flat.z0 - z, 0, z - flat.z1)
      local away = sqrt(dx * dx + dz * dz)
      if away < flat.blend then
        local t = away / flat.blend
        y = flat.y + (y - flat.y) * t * t * (3 - 2 * t)
      end
    end
    return y
  end
end

-- The level's ropes: a `modules.3d.verlet` simulation, each rope hung from its top end.
local function make_ropes(def)
  if not def.ropes then return nil end
  local height = def.land and Sim.land_height(def.land)
  local verlet, ropes = Verlet.new({ iterations = 12 }), {}
  for index, rope in ipairs(def.ropes) do
    local top = rope.y or (height(rope.x, rope.z) + (rope.above or 2))
    ropes[index] = verlet:rope(rope.x, top, rope.z, rope.x, top - rope.length, rope.z, rope.segments or math.ceil(rope.length * 2), { pin_start = true })
    ropes[index].length = rope.length
  end
  return verlet, ropes
end

-- Where things start. A level drawn as a map says so on the map; open land lists them.
local function spawn_points(def)
  if def.rows then return Level3D.build(def, { geometry = false }).spawns end
  local height = Sim.land_height(def.land)
  local spawns = {}
  if def.building then                                         -- a building on the land has its own, on its map
    for _, spawn in ipairs(Level3D.build(def.building, { geometry = false }).spawns) do spawns[#spawns + 1] = spawn end
  end
  for _, spawn in ipairs(def.spawns or {}) do
    local copy = {}
    for key, value in pairs(spawn) do copy[key] = value end
    copy.y = spawn.y or (height(spawn.x, spawn.z) - (spawn.below or 0))
    spawns[#spawns + 1] = copy
  end
  return spawns
end

function Sim.new(defs, opts)
  opts = opts or {}
  local level = { spawns = spawn_points(defs.level) }
  local state = { version = 2, tick = 0, time = 0, status = "playing", kills = 0, shots = 0, players = {}, enemies = {},
    edits = {} }                       -- what has been dug out of the level's terrain: the ground is a function plus these
  local starts = {}
  for _, spawn in ipairs(level.spawns) do
    if spawn.kind == "player" then
      starts[#starts + 1] = spawn
    elseif spawn.kind == "enemy" then
      local def = defs.enemies[spawn.enemy]
      if not def then error("the level places an enemy '" .. tostring(spawn.enemy) .. "' that has no definition", 0) end
      state.enemies[#state.enemies + 1] = {
        id = #state.enemies + 1, kind = spawn.enemy, health = def.health, alert = false, cooldown = 0, hurt = 0, dead = 0,
        yaw = 0,
        body = Mover.new({ x = spawn.x, y = spawn.y, z = spawn.z, radius = def.radius, height = def.height,
          eye = def.height * 0.85, speed = def.speed }),
      }
    end
  end
  if #starts == 0 then error("the level has no player spawn", 0) end
  -- doors and lifts: where each is along its travel, and where it is heading
  if defs.level.platforms then
    state.platforms = {}
    for index, platform in ipairs(defs.level.platforms) do
      state.platforms[index] = { name = platform.name, t = 0, goal = platform.mode == "loop" and 1 or 0, pause = 0 }
    end
  end
  -- ropes: where every point is and was. These lists are the rope: the simulation works on them directly.
  local verlet = make_ropes(defs.level)
  if verlet then
    state.ropes = { x = verlet.x, y = verlet.y, z = verlet.z, px = verlet.px, py = verlet.py, pz = verlet.pz }
  end
  for id = 1, opts.players or 1 do
    local spawn = starts[(id - 1) % #starts + 1]
    local lap = math.floor((id - 1) / #starts)                -- more players than spawns: stand beside it
    state.players[id] = {
      id = id, health = Sim.PLAYER_HEALTH, yaw = spawn.yaw or 0, pitch = 0, cooldown = 0, flash = 0, hurt = 0,
      body = Mover.new({ x = spawn.x, y = spawn.y, z = spawn.z + lap * 1.0 }),
    }
  end
  return state
end

--- The ground a level's `terrain` describes, as a function of position: density (positive
--- inside) and material (1 earth, 2 rock). Pure, so every machine has the same ground.
function Sim.terrain_generator(def)
  return function(x, y, z)
    local density = -1
    for _, mound in ipairs(def.mounds or {}) do
      local away = ((x - mound.x) ^ 2 + (z - mound.z) ^ 2) / (mound.radius * mound.radius)
      -- A rounded top that flattens out into the floor at its edge: nowhere steeper than a
      -- person can walk, so the mound can be climbed from any side.
      -- (and it goes on falling away smoothly outside the edge: a field with a sudden drop
      -- there would report the edge as a wall)
      -- It also sits a little into the floor (`sink`), so its surface crosses the floor at
      -- an angle. A surface that only touches the floor lies in the same plane as it, and
      -- the two flicker through each other.
      local top = mound.height * (1 - away) * (1 - away) * (away < 1 and 1 or -1) - (def.sink or 0.15)
      if top < -1 then top = -1 end
      if away < 1 then top = top + (Voxel.noise3(x * 0.45, 0, z * 0.45) - 0.5) * (def.roughness or 0) * (1 - away) * (1 - away) end
      if top - y > density then density = top - y end
    end
    local rock = y < 0.5 or Voxel.noise3(x * 0.35 + 50, y * 0.35, z * 0.35) > 0.6
    return density, rock and 2 or 1
  end
end

--- What a tick needs besides the state, built from the definitions and the state's edits:
--- the level's solids, its terrain, and where things can walk. Not saved: build it again
--- after loading or reloading.
function Sim.runtime(state, defs)
  if defs.level.land then return Sim.land_runtime(state, defs) end
  local solids = Collide3D.new({ cell = 4 })
  local level = Level3D.build(defs.level, { geometry = false, world = solids })
  local world, terrain = solids, nil
  local def = defs.level.terrain
  if def then
    terrain = Voxel.new({ size = def.size, min = def.min, max = def.max, generator = Sim.terrain_generator(def), edits = state.edits })
    world = Voxel.combine({ solids, terrain })                 -- member 2 is the terrain
  end
  local runtime = { defs = defs, world = world, terrain = terrain, level = level, cost = Level3D.walk_cost(level, 0.5), events = {}, field = nil, field_key = nil,
    dig = def and def.dig or 0.7, solids = solids, dig_which = terrain and 2 or nil, solids_which = terrain and 1 or nil }
  return Sim.moving_parts(state, runtime)
end

--- The parts of a level that move, added to a runtime: doors and lifts (solids of its
--- collision world, moved by `modules.3d.platforms3d`, opened by `modules.3d.zones3d`)
--- and ropes (`modules.3d.verlet`). Where they are is in the state; this puts them there.
function Sim.moving_parts(state, runtime)
  local def = runtime.defs.level
  if def.platforms and state.platforms and runtime.solids then
    local platforms, zones = Platforms3D.new({ world = runtime.solids, which = runtime.solids_which }), Zones3D.new()
    for _, platform in ipairs(def.platforms) do
      local b = platform.box
      local id = runtime.solids:add_box(b[1], b[2], b[3], b[4], b[5], b[6], "platform")
      platforms:add(platform.name, id, { to = platform.to, speed = platform.speed, mode = platform.mode, wait = platform.wait })
      local z = platform.zone                                  -- a door opens while anyone stands here
      if z then zones:box(platform.name, z[1], z[2], z[3], z[4], z[5], z[6]) end
    end
    platforms:restore({ platforms = state.platforms })
    runtime.platforms, runtime.zones, runtime.bodies, runtime.things = platforms, zones, {}, {}
  end
  if def.ropes and state.ropes then
    local verlet, ropes = make_ropes(def)
    local saved = state.ropes
    verlet.x, verlet.y, verlet.z, verlet.px, verlet.py, verlet.pz = saved.x, saved.y, saved.z, saved.px, saved.py, saved.pz
    runtime.verlet, runtime.ropes, runtime.hang = verlet, ropes, { 0, 0, 0 }
  end
  runtime.player_input = {}
  return runtime
end

--- The same for a level of open land: the land (a height function), and a cave of voxel
--- ground set into a hole in it. Member 2 of the world is the voxels, as in a map level,
--- so a shot that strikes them digs.
function Sim.land_runtime(state, defs)
  local def, cave = defs.level.land, defs.level.cave
  local height = Sim.land_height(def)
  local land = Terrain3D.new({ height = height, size = def.size, chunk = def.chunk, radius = def.radius, detail = def.detail })
  local world, terrain = land, nil
  local members = { land }
  -- What stands on the land: a building (a map with an outside) and loose solids. Monsters
  -- plan their ways on a copy without the doors, which open for them.
  local solids, plain, level
  if defs.level.building or defs.level.solids or defs.level.platforms then
    solids, plain = Collide3D.new({ cell = 4 }), Collide3D.new({ cell = 4 })
    if defs.level.building then
      level = Level3D.build(defs.level.building, { geometry = false, world = solids })
      Level3D.build(defs.level.building, { geometry = false, world = plain })
    end
    for _, solid in ipairs(defs.level.solids or {}) do
      local b = solid.box
      solids:add_box(b[1], b[2], b[3], b[4], b[5], b[6], solid.material)
      plain:add_box(b[1], b[2], b[3], b[4], b[5], b[6], solid.material)
    end
  end
  if cave then
    local mid = height((cave.min[1] + cave.max[1]) / 2, (cave.min[3] + cave.max[3]) / 2)
    local floor_y, wall = mid + cave.min[2], cave.wall or 5       -- the bottom of the box, and how near its faces caverns may come
    land:add_hole(cave.min[1], cave.min[3], cave.max[1], cave.max[3])
    terrain = Voxel.new({ size = cave.size, min = { cave.min[1], mid + cave.min[2], cave.min[3] }, max = { cave.max[1], mid + cave.max[2], cave.max[3] },
      generator = function(x, y, z)
        local d = height(x, z) - y                               -- the land's own surface...
        -- ...with caverns under it, but not beneath the way in: that must have a floor
        if d > cave.roof and not (cave.entrance and x < cave.entrance.to_x - 2) then
          local n = Voxel.noise3(x * cave.scale, y * cave.scale, z * cave.scale)
          -- They close up before the sides and the bottom of the box. A cavern cut off by
          -- the box would be a window out of the world: beyond it there is no ground.
          local edge = min(x - cave.min[1], cave.max[1] - x, z - cave.min[3], cave.max[3] - z, y - floor_y)
          if edge < wall then n = n - (1 - edge / wall) * 0.35 end
          if n > cave.threshold then d = math.min(d, (cave.threshold - n) * 8) end
        end
        return d, d > 1.5 and 2 or 1
      end })
    -- the way in: a sloping tunnel from the surface (part of the level, not of what the players dug)
    local e = cave.entrance
    if e then
      -- it starts as a shallow scoop in the surface, so there is no lip to climb at the mouth
      local y0, y1 = height(e.x, e.z) + e.radius - 0.5, height(e.to_x, e.to_z) - e.depth
      for step = 0, 12 do
        local t = step / 12
        terrain:dig(e.x + (e.to_x - e.x) * t, y0 + (y1 - y0) * t, e.z + (e.to_z - e.z) * t, e.radius)
      end
      -- and a chamber where it ends, which the caverns beyond open off
      if e.chamber then terrain:dig(e.to_x + e.chamber * 0.6, y1 + e.chamber * 0.45, e.to_z, e.chamber) end
    end
    -- shafts: straight down from the surface, to be gone down on a rope
    for _, shaft in ipairs(cave.shafts or {}) do
      local top = height(shaft.x, shaft.z) + shaft.radius * 0.5
      for step = 0, math.ceil(shaft.depth / (shaft.radius * 0.5)) do
        terrain:dig(shaft.x, top - step * shaft.radius * 0.5, shaft.z, shaft.radius)
      end
    end
    for _, edit in ipairs(state.edits) do terrain:apply(edit) end
    members[2] = terrain
  end
  if solids then members[#members + 1] = solids end
  if #members > 1 then world = Voxel.combine(members) end
  local runtime = { defs = defs, world = world, terrain = terrain, land = land, level = nil, building = level, events = {}, dig = cave and cave.dig or 0.8,
    solids = solids, dig_which = terrain and 2 or nil, solids_which = solids and #members or nil }
  Sim.moving_parts(state, runtime)
  if cave then
    -- Where monsters can walk: the cave and the land round its mouth, mapped a few columns
    -- a tick so that starting the level does not stall. They use what is mapped so far.
    -- mapped for the largest monster, so that a route is one all of them fit through
    local radius, tall = 0.35, 1.8
    for _, enemy in pairs(defs.enemies) do radius, tall = math.max(radius, enemy.radius), math.max(tall, enemy.height) end
    local ways = world
    if plain then ways = Voxel.combine({ land, terrain, plain }) end
    runtime.nav = Nav3D.new({ world = ways, cell = 1, drop = 4, radius = radius, height = tall })
    local mid = height((cave.min[1] + cave.max[1]) / 2, (cave.min[3] + cave.max[3]) / 2)
    local west, north, south = cave.min[1] - 30, cave.min[3] - 10, cave.max[3] + 10
    if level then west, north, south = min(west, level.min_x - 2), min(north, level.min_z - 2), max(south, level.max_z + 2) end
    -- the land first, and only as deep as the land goes; then the cave, all the way down
    local low, high = math.huge, -math.huge
    for z = north, south, 4 do
      for x = west, cave.max[1], 4 do
        local y = height(x, z)
        low, high = min(low, y), max(high, y)
      end
    end
    if level then high = max(high, level.max_y) end
    runtime.nav:queue(west, low - 2, north, cave.max[1], high + 3, south)
    runtime.nav:queue(cave.min[1], mid + cave.min[2], cave.min[3], cave.max[1], mid + cave.max[2] + 10, cave.max[3])
  end
  return runtime
end

local function emit(runtime, event)
  runtime.events[#runtime.events + 1] = event
end

local function alive_count(state)
  local count = 0
  for _, enemy in ipairs(state.enemies) do if enemy.health > 0 then count = count + 1 end end
  return count
end

--- How many monsters are still standing.
function Sim.remaining(state) return alive_count(state) end

local IDLE = {}

local function fire(state, runtime, player)
  local weapon, world = runtime.defs.weapon, runtime.world
  player.cooldown, player.flash = weapon.cooldown, 0.06
  state.shots = state.shots + 1
  local ox, oy, oz = Mover.eye(player.body)
  local dx, dy, dz = math3d.forward(player.yaw, player.pitch)
  local reach = weapon.range
  local nearest, _, _, _, _, _, which = world:ray(ox, oy, oz, dx, dy, dz, reach)       -- as far as the wall, or the ground
  local hit
  for _, enemy in ipairs(state.enemies) do
    if enemy.health > 0 then
      local t = Collide3D.ray_box(ox, oy, oz, dx * reach, dy * reach, dz * reach, Mover.box(enemy.body))
      if t and t < nearest then nearest, hit = t, enemy end
    end
  end
  emit(runtime, { kind = "fired", player = player.id, hit = hit and hit.id or nil, distance = nearest * reach })
  if not hit and which ~= nil and which == runtime.dig_which and runtime.terrain then
    -- the shot struck the terrain: carve it. The edit is part of the state, so a save, a
    -- reload and every other machine get the same hole.
    local edit = { kind = "dig", x = ox + dx * reach * nearest, y = oy + dy * reach * nearest, z = oz + dz * reach * nearest,
      radius = runtime.dig or 0.7 }
    state.edits[#state.edits + 1] = edit
    runtime.terrain:dig(edit.x, edit.y, edit.z, edit.radius)
    if runtime.nav then                                           -- the ways through it may have changed: map that part again, in turn
      local r = edit.radius + 1.5
      runtime.nav:queue(edit.x - r, edit.y - r, edit.z - r, edit.x + r, edit.y + r, edit.z + r)
    end
    emit(runtime, { kind = "dug", x = edit.x, y = edit.y, z = edit.z, radius = edit.radius, player = player.id })
  end
  if hit then
    hit.health, hit.hurt, hit.alert = hit.health - weapon.damage, 0.15, true
    if hit.health <= 0 then
      hit.health = 0
      state.kills = state.kills + 1
      emit(runtime, { kind = "enemy_died", id = hit.id, by = player.id })
    else
      emit(runtime, { kind = "enemy_hurt", id = hit.id, by = player.id })
    end
  end
end

-- The living player nearest a body (the lower id wins a tie), and how far away.
local function nearest_player(state, body)
  local best, best_distance
  for _, player in ipairs(state.players) do
    if player.health > 0 then
      local dx, dz = player.body.x - body.x, player.body.z - body.z
      local distance = sqrt(dx * dx + dz * dz)
      if not best or distance < best_distance then best, best_distance = player, distance end
    end
  end
  return best, best_distance
end

local function think(state, runtime, enemy, dt)
  local def, world, level = runtime.defs.enemies[enemy.kind], runtime.world, runtime.level
  local body = enemy.body
  local prey, distance = nearest_player(state, body)
  enemy.cooldown = enemy.cooldown > dt and enemy.cooldown - dt or 0
  local forward = 0
  if prey then
    local target = prey.body
    local ex, ey, ez = Mover.eye(body)
    local px, py, pz = Mover.eye(target)
    local dx, dz = target.x - body.x, target.z - body.z
    local sees = distance <= def.sight and world:clear(ex, ey, ez, px, py, pz)
    if sees then enemy.alert = true end
    if enemy.alert then
      local wx, wz = dx, dz
      if not sees and level then
        -- out of sight: walk downhill on the distance field towards the nearest player's square
        local cx, cz = Level3D.cell_at(level, body.x, body.z)
        local nx, nz = Pathfind.downhill(runtime.field, cx, cz)
        if nx then
          local tx, _, tz = Level3D.center(level, nx, nz)
          if tx then wx, wz = tx - body.x, tz - body.z end
        end
      elseif not sees and runtime.nav then
        -- out of sight on open land or in a cave: plan a way now and then, and follow it
        if not enemy.path or (state.tick + enemy.id * 7) % 45 == 0 then
          local path = runtime.nav:find(body.x, body.y, body.z, target.x, target.y, target.z, { max_nodes = 4000 })
          enemy.path, enemy.step = path, 2
        end
        local point = enemy.path and enemy.path[enemy.step]
        if point then
          local px2, pz2 = point.x - body.x, point.z - body.z
          if px2 * px2 + pz2 * pz2 < 0.35 and enemy.path[enemy.step + 1] then
            enemy.step = enemy.step + 1
            point = enemy.path[enemy.step]
            px2, pz2 = point.x - body.x, point.z - body.z
          end
          wx, wz = px2, pz2
        end
      else
        enemy.path = nil
      end
      local length = sqrt(wx * wx + wz * wz)
      if length > 1e-6 then wx, wz = wx / length, wz / length end
      -- keep a little apart from the others, so a crowd does not stand in one spot
      for _, other in ipairs(state.enemies) do
        if other ~= enemy and other.health > 0 then
          local ox, oz = body.x - other.body.x, body.z - other.body.z
          local gap = sqrt(ox * ox + oz * oz)
          local room = body.radius + other.body.radius + 0.3
          if gap < room and gap > 1e-6 then wx, wz = wx + ox / gap * (room - gap) * 2, wz + oz / gap * (room - gap) * 2 end
        end
      end
      enemy.yaw = math3d.yaw_pitch(wx, 0, wz)
      local vertical = math.abs(target.y - body.y)
      if distance > def.reach * 0.8 then forward = 1 end
      if distance <= def.reach and vertical < 1.5 and enemy.cooldown == 0 then
        enemy.cooldown = def.attack_time
        prey.health, prey.hurt = prey.health - def.damage, 0.3
        emit(runtime, { kind = "player_hurt", player = prey.id, by = enemy.id, amount = def.damage })
        if prey.health <= 0 then
          prey.health = 0
          emit(runtime, { kind = "player_died", player = prey.id })
        end
      end
    end
  end
  -- trying to move and getting nowhere (a lip, a notch, a rock): hop, as anything would
  local before_x, before_z = body.x, body.z
  runtime.input.forward, runtime.input.yaw = forward, enemy.yaw
  runtime.input.jump = forward > 0 and (enemy.stalled or 0) > 20
  Mover.step(body, runtime.input, dt, world)
  local moved = math.abs(body.x - before_x) + math.abs(body.z - before_z)
  enemy.stalled = (forward > 0 and moved < 0.005) and (enemy.stalled or 0) + 1 or 0
end

-- Is a body with its feet here in the ground?
local function blocked(world, body, x, y, z)
  local hy = body.height / 2
  local fraction, _, _, _, _, inside = world:trace(x, y + hy, z, x, y + hy, z, body.radius, hy, body.radius)
  return inside or fraction < 1                    -- (a move of no length: brushes say "inside", uneven ground says "stopped")
end

-- A player holding on (`grab`): to a rope in reach, or else to the rock in front. Fills in
-- what the mover is asked for: `hang` (the place on the rope) or `climb`.
local function hold(runtime, player, command, input, dt)
  local body, world, verlet = player.body, runtime.world, runtime.verlet
  if verlet and not player.rope and (player.rope_wait or 0) == 0 then
    local ex, ey, ez = Mover.eye(body)
    local id = verlet:nearest(ex, ey, ez, Sim.GRAB_REACH)
    for index, rope in ipairs(id and runtime.ropes or {}) do
      local first = rope.points[1]
      if id >= first and id <= rope.points[#rope.points] then
        -- take hold where it is nearest, or higher if that would put the feet in the ground
        local at = max(0.4, (id - first) * rope.segment)
        for _ = 1, 10 do
          local x, y, z = verlet:along(rope, at)
          if at <= 0.4 or not blocked(world, body, x, y - body.hang_below, z) then break end
          at = max(0.4, at - 0.25)
        end
        player.rope, player.rope_at = index, at
        verlet:push(id, body.vx * 0.5, 0, body.vz * 0.5, dt)        -- it takes some of the speed they came with
        runtime.events[#runtime.events + 1] = { kind = "grabbed", player = player.id, rope = index }
        break
      end
    end
  end
  if player.rope then
    local rope = runtime.ropes[player.rope]
    if command.jump then
      -- let go with a leap, the way they face
      local fx, _, fz = math3d.forward(command.yaw or player.yaw, 0)
      body.vx, body.vy, body.vz = body.vx + fx * 4, body.jump_speed * 0.8, body.vz + fz * 4
      body.hanging, player.rope, player.rope_wait = false, nil, 0.5
      return
    end
    -- forward is up the rope, back is down it, as far as there is room for the feet
    local at = max(0.4, min(rope.length, player.rope_at - (command.forward or 0) * body.climb_speed * dt))
    local x, y, z = verlet:along(rope, at)
    if at > player.rope_at and blocked(world, body, x, y - body.hang_below, z) then
      at = player.rope_at
      x, y, z = verlet:along(rope, at)
    end
    player.rope_at = at
    -- leaning sideways sets it swinging
    local right = command.right or 0
    if right ~= 0 then
      local grip = rope.points[min(#rope.points, math.floor(at / rope.segment) + 2)]
      local yaw = command.yaw or player.yaw
      verlet:push(grip, math.cos(yaw) * right * 6 * dt, 0, -math.sin(yaw) * right * 6 * dt, dt)
    end
    local hang = runtime.hang
    hang[1], hang[2], hang[3] = x, y, z
    input.hang = hang
    return
  end
  -- no rope: the rock in front, if it is rock (earth and stone can be climbed; masonry cannot)
  if body.climbing then input.climb = true return end
  local hy, yaw = body.height / 2, command.yaw or player.yaw
  local fx, fz = -math.sin(yaw), -math.cos(yaw)
  local fraction, _, _, _, _, _, which = world:trace(body.x, body.y + hy, body.z, body.x + fx * body.climb_reach, body.y + hy, body.z + fz * body.climb_reach,
    body.radius, hy, body.radius)
  if fraction < 1 and which ~= nil and which ~= runtime.solids_which then input.climb = true end
end

-- Doors and lifts. A door is open while anyone, player or monster, stands in its zone.
local function move_platforms(state, runtime, dt)
  local platforms, zones, bodies, things = runtime.platforms, runtime.zones, runtime.bodies, runtime.things
  local count = 0
  local function add(id, body)
    count = count + 1
    bodies[count] = body
    local thing = things[count] or {}
    things[count] = thing
    thing.id, thing.x, thing.y, thing.z = id, body.x, body.y + body.height / 2, body.z
  end
  for _, player in ipairs(state.players) do if player.health > 0 then add(player.id, player.body) end end
  for _, enemy in ipairs(state.enemies) do if enemy.health > 0 then add(-enemy.id, enemy.body) end end
  for index = #bodies, count + 1, -1 do bodies[index], things[index] = nil, nil end
  for _, event in ipairs(zones:update(things)) do
    local door = platforms.items[event.zone]
    local goal = next(zones.zones[event.zone].inside) ~= nil and 1 or 0
    if door.goal ~= goal then
      door.goal = goal
      runtime.events[#runtime.events + 1] = { kind = "door", name = event.zone, open = goal == 1 }
    end
  end
  platforms:update(dt, bodies)
  for index, name in ipairs(platforms.order) do
    local item, saved = platforms.items[name], state.platforms[index]
    saved.t, saved.goal, saved.pause = item.t, item.goal, item.pause
  end
end

--- Advance the game by one tick. `commands[id]` is what player `id` wants (see the top of
--- the file); a player without one stands still. Returns this tick's events (a list that
--- is reused: read it before the next step).
function Sim.step(state, runtime, commands, dt)
  local events = runtime.events
  for index = #events, 1, -1 do events[index] = nil end
  runtime.input = runtime.input or {}
  state.tick, state.time = state.tick + 1, state.time + dt

  for _, enemy in ipairs(state.enemies) do
    enemy.hurt = enemy.hurt > dt and enemy.hurt - dt or 0
    if enemy.health <= 0 then enemy.dead = enemy.dead + dt end
  end

  if runtime.platforms and state.status == "playing" then move_platforms(state, runtime, dt) end
  if runtime.verlet then runtime.verlet:step(dt, runtime.world) end

  -- players, in id order: the same order on every machine
  local key = ""
  for _, player in ipairs(state.players) do
    player.cooldown = player.cooldown > dt and player.cooldown - dt or 0
    player.flash = player.flash > dt and player.flash - dt or 0
    player.hurt = player.hurt > dt and player.hurt - dt or 0
    if state.status == "playing" and player.health > 0 then
      local command = commands[player.id] or IDLE
      player.yaw, player.pitch = command.yaw or player.yaw, command.pitch or player.pitch
      -- what the body is asked to do: the command, and whatever holding on comes to
      local input = runtime.player_input
      input.forward, input.right, input.yaw, input.pitch = command.forward, command.right, command.yaw, command.pitch
      input.jump, input.fly, input.up = command.jump, command.fly, command.up
      input.crouch, input.climb, input.hang = command.crouch and true or nil, nil, nil
      player.rope_wait = (player.rope_wait or 0) > dt and player.rope_wait - dt or nil
      if command.grab then hold(runtime, player, command, input, dt) else player.rope = nil end
      Mover.step(player.body, input, dt, runtime.world)
      if command.fire and player.cooldown == 0 then fire(state, runtime, player) end
      if runtime.level then
        local cx, cz = Level3D.cell_at(runtime.level, player.body.x, player.body.z)
        key = key .. cx .. "," .. cz .. ";"
      end
    end
  end

  -- One distance field towards the living players serves every monster; it is redone
  -- when a player changes square.
  if runtime.level and (key ~= runtime.field_key or not runtime.field) then
    runtime.field_key = key
    local goals = {}
    for _, player in ipairs(state.players) do
      if player.health > 0 then
        local cx, cz = Level3D.cell_at(runtime.level, player.body.x, player.body.z)
        goals[#goals + 1] = { x = cx, y = cz }
      end
    end
    runtime.field = Pathfind.field({ width = runtime.level.width, height = runtime.level.depth, goals = goals, cost = runtime.cost })
  end
  if runtime.nav then runtime.nav:work(4) end
  if state.status == "playing" then
    for _, enemy in ipairs(state.enemies) do
      if enemy.health > 0 then think(state, runtime, enemy, dt) end
    end
    local standing = 0
    for _, player in ipairs(state.players) do if player.health > 0 then standing = standing + 1 end end
    if standing == 0 then
      state.status = "lost"
      emit(runtime, { kind = "lost" })
    elseif alive_count(state) == 0 then
      state.status = "won"
      emit(runtime, { kind = "won", time = state.time, shots = state.shots })
    end
  end
  return events
end

--- A short description of the moment as one player sees it, for a HUD or a tool.
function Sim.summary(state, id)
  local player = state.players[id or 1]
  local body = player.body
  return {
    status = state.status, tick = state.tick, time = state.time, health = player.health, players = #state.players,
    enemies = alive_count(state), kills = state.kills, shots = state.shots,
    x = body.x, y = body.y, z = body.z, yaw = player.yaw, pitch = player.pitch, on_ground = body.on_ground,
    crouched = body.crouched or false, climbing = body.climbing or false, on_rope = player.rope ~= nil,
  }
end

return Sim
