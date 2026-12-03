-- A small first-person game built on the 3D toolkit: walk a level, shoot what comes at you.
--
-- It exists to show the modules working together and to be a starting point:
--
--   rules          sim.lua            pure Lua: movement, shooting, monsters, win and lose
--   content        content/<kind>/    levels, enemies, weapons: data files, one each
--   presentation   view.lua           game state -> a scene; events -> sounds (pure)
--                  art.lua            placeholder textures, shapes and sounds, as assets
--   host           init.lua           this file: input, the fixed time step, the renderer
--   tests          tests/*_suite.lua  `love . --test`
--
--   local Demo = require("modules.demo3d")
--   local game = Demo.new()                         -- with a GPU: also a renderer
--   game:update(dt, true)                           -- true: someone is playing
--   game:draw(x, y, width, height)                  -- into any rectangle
--   game:keypressed(key); game:keyreleased(key); game:mousemoved(dx, dy)
--   game:mousepressed(button); game:mousereleased(button)
--   local saved = game:snapshot()                   -- plain data
--   game:release(); game = Demo.new({ snapshot = saved })   -- the same moment, new objects
--
--   -- with others: every machine runs the same rules and they share only the commands
--   local game = Demo.new({ players = 2, player = my_number })
--   game:connect(session, endpoint)                 -- modules.core.lockstep, modules.core.net
--
-- The gallery (`love .`, the "3D" page) runs it; so does `love . --play3d`.
--
-- Everything that is not this demo's own (movement, collision, the level format, the
-- scene, the renderer) is a general module in modules/core. To start a game from it, copy
-- this folder to modules/program and change the content.
local Fs = require("modules.core.fs")
local Content = require("modules.core.content")
local GameInput = require("modules.core.gameinput")
local Camera3D = require("modules.3d.camera3d")
local Scene3D = require("modules.3d.scene3d")
local Level3D = require("modules.3d.level3d")
local Assets = require("modules.core.assets")
local Models = require("modules.3d.models")
local Audio = require("modules.core.audio")
local Art = require("modules.demo3d.art")
local Replay = require("modules.core.replay")
local VoxelMesh = require("modules.3d.voxelmesh")
local Particles3D = require("modules.3d.particles3d")
local MeshGen = require("modules.3d.meshgen")
local Sim = require("modules.demo3d.sim")
local View = require("modules.demo3d.view")
local DemoContent = require("modules.demo3d.content")

local Demo = {}
Demo.__index = Demo

Demo.ROOT = "modules/demo3d"
Demo.STEP = 1 / 60
Demo.SENSITIVITY = 0.0025           -- radians per pixel of mouse movement

local function load_definitions(fs, root, level_id)
  local content, ok = DemoContent.load(fs, root .. "/content")
  if not ok then error("the 3D demo's content is not valid:\n" .. Content.format(content:errors()), 0) end
  local enemies = {}
  for _, id in ipairs(content:ids("enemy")) do enemies[id] = content:get("enemy", id) end
  local effects = {}
  for _, id in ipairs(content:ids("effect")) do effects[id] = content:copy("effect", id) end
  return { level = content:get("level", level_id), level_id = level_id, enemies = enemies, weapon = content:get("weapon", "blaster"),
    effects = effects }
end

--- opts.fs (default LÖVE's), opts.root, opts.level (default "yard"), opts.snapshot (from
--- `game:snapshot()`), opts.graphics (default `love.graphics`; false or absent: no
--- renderer, the game still runs), opts.renderer (options for `modules.3d.render3d`),
--- opts.players (how many, default 1) and opts.player (which one this machine is).
function Demo.new(opts)
  opts = opts or {}
  local snapshot = opts.snapshot
  local self = setmetatable({ root = opts.root or Demo.ROOT, accumulator = 0, message = nil, turn = 0 }, Demo)
  self.defs = load_definitions(opts.fs or Fs.love(), self.root, snapshot and snapshot.level or opts.level or "yard")
  self.player = opts.player or (snapshot and snapshot.player) or 1
  self.state = snapshot and snapshot.sim or Sim.new(self.defs, { players = opts.players or 1 })
  self.runtime = Sim.runtime(self.state, self.defs)
  -- Where this player is looking. It turns with the mouse at once; the rules hear of it
  -- through the command, like everything else the player does.
  self.yaw, self.pitch = self.state.players[self.player].yaw, self.state.players[self.player].pitch
  self.inputs = {}                                            -- the latest command of each player
  -- with geometry, for the picture. Open land has no map (its meshes come as the player
  -- moves), but a building standing on it has, and so have the loose solids.
  local def = self.defs.level
  self.level = (def.rows and Level3D.build(def)) or (def.building and Level3D.build(def.building)) or { materials = {}, lights = {}, geometry = {} }
  for _, solid in ipairs(not def.rows and def.solids or {}) do
    local material, b = solid.material, solid.box
    if not self.level.geometry[material] then
      self.level.geometry[material] = MeshGen.new()
      self.level.materials[#self.level.materials + 1] = material
      table.sort(self.level.materials)
    end
    self.level.geometry[material]:box(b[1], b[2], b[3], b[4], b[5], b[6], { tile = 0.5 })
  end
  self.camera = Camera3D.new({ fov = math.rad(78), near = 0.05, far = def.view or 250 })
  self.scene = View.environment(Scene3D.new(), self.defs.level)
  self.command = {}

  local keys = GameInput.new()
  keys:bind("forward", { "w", "up" }); keys:bind("back", { "s", "down" })
  keys:bind("left", { "a", "left" }); keys:bind("right", { "d", "right" })
  keys:bind("jump", "space"); keys:bind("fire", { "mouse:1", "lctrl", "rctrl" })
  keys:bind("crouch", "c"); keys:bind("grab", { "e", "mouse:2" })
  self.keys = keys

  -- Effects are content: each file under content/effects is one.
  self.particles = Particles3D.new()
  for id, effect in pairs(self.defs.effects) do
    effect.id = nil
    self.particles:define(id, effect)
  end

  -- Media by id: the renderer and the audio both ask the same assets.
  self.assets = Art.declare(opts.assets or Assets.new({ loaders = Models.loaders() }))
  self.audio = Audio.new({ assets = self.assets, backend = opts.audio_backend })
  for name, spec in pairs(Art.SOUND_SPECS) do self.audio:define(name, spec) end

  local graphics = opts.graphics
  if graphics == nil then graphics = love and love.graphics or false end
  if graphics then
    local Render3D = require("modules.3d.render3d")
    local settings = opts.renderer or { shadows = { size = 2048, distance = 34 }, msaa = 4 }
    settings.assets, settings.sheets = self.assets, Art.SHEETS
    self.renderer = Render3D.new(settings)
    Art.install_level(self.renderer, self.level)
    for _, platform in ipairs(def.platforms or {}) do                   -- doors and lifts: each a box, drawn where it has got to
      local b = platform.box
      self.renderer:set_mesh("platform:" .. platform.name, MeshGen.new():box(b[1], b[2], b[3], b[4], b[5], b[6], { tile = 0.5 }), { texture = platform.material })
    end
  end
  self:refresh_terrain(true)
  return self
end

--- Rebuild the meshes of terrain chunks that changed (all of them when `everything`), and
--- hand them to the renderer. Without a renderer it only keeps the list of chunk ids.
function Demo:refresh_terrain(everything)
  local field = self.runtime.terrain
  if not field then self.terrain_ids = {}; return end
  if everything then self.terrain_meshes = {}; field:take_dirty() end
  for _, chunk in ipairs(everything and field:all_chunks() or field:take_dirty()) do
    local id = VoxelMesh.id("terrain", chunk)
    local geometry = VoxelMesh.build(field, chunk.x, chunk.y, chunk.z, { palette = self.runtime.land and Art.CAVE_PALETTE or Art.TERRAIN_PALETTE })
    self.terrain_meshes[id] = geometry:triangles() > 0 or nil
    if self.renderer then self.renderer:set_mesh(id, geometry, { texture = "earth", usage = "dynamic", triplanar = 0.5 }) end
  end
  self.terrain_ids = {}
  for id in pairs(self.terrain_meshes) do self.terrain_ids[#self.terrain_ids + 1] = id end
  table.sort(self.terrain_ids)
end

--- Start the level again.
function Demo:restart()
  self.state = Sim.new(self.defs, { players = #self.state.players })
  self.runtime = Sim.runtime(self.state, self.defs)
  self:refresh_terrain(true)
  self.accumulator, self.message, self.inputs = 0, nil, {}
  self.yaw, self.pitch = self.state.players[self.player].yaw, 0
  self.keys:clear()
  return self
end

--- Play with other machines. `session` is a `modules.core.lockstep` session for this
--- player and `endpoint` a `modules.core.net` endpoint. From now on this machine's
--- commands go to everyone and a tick runs only when every player's commands for it are
--- here; `game.waiting` lists who is being waited for. Every machine must start from the
--- same game (the same level and number of players).
function Demo:connect(session, endpoint)
  self.session, self.endpoint, self.waiting = session, endpoint, nil
  return self
end

--- Advance the game. `playing` false means nobody is at the controls: the world stands
--- still and the view turns slowly, as a preview.
function Demo:update(dt, playing)
  if not playing then
    self.turn = self.turn + dt * 0.25
    return
  end
  self.accumulator = math.min(self.accumulator + dt, 0.25)
  local keys = self.keys
  if self.session then
    for _, message in ipairs(self.endpoint:receive()) do self.session:receive(message) end
  end
  while self.accumulator >= Demo.STEP do
    -- what this player wants now, as plain data
    local command = { forward = keys:axis("back", "forward"), right = keys:axis("left", "right"),
      yaw = self.yaw, pitch = self.pitch, jump = keys:down("jump"), fire = keys:down("fire"),
      crouch = keys:down("crouch") or nil, grab = keys:down("grab") or nil }
    if self.session then
      self.session:queue("input", command)
      local list, waiting = self.session:advance()
      if not list then
        self.waiting = waiting                               -- nobody steps until everyone can
        break
      end
      self.waiting = nil
      for _, entry in ipairs(list) do self.inputs[entry.player] = entry.payload end
    else
      self.inputs[self.player] = command
    end
    self.accumulator = self.accumulator - Demo.STEP
    local profiler = self.profiler
    if profiler then profiler:begin("demo.sim") end
    local events = Sim.step(self.state, self.runtime, self.inputs, Demo.STEP)
    if profiler then profiler:finish("demo.sim") end
    self.steps = (self.steps or 0) + 1
    self:watch_for_stuck(command)
    View.sounds(self.audio, events, self.state, self.player)
    View.effects(self.particles, events, self.state)
    for _, event in ipairs(events) do
      if event.kind == "dug" then
        if profiler then profiler:begin("demo.terrain") end
        self:refresh_terrain()
        if profiler then profiler:finish("demo.terrain") end
      end
      if event.kind == "won" then self.message = string.format("Clear. %d shots, %.1f seconds.", event.shots, event.time)
      elseif event.kind == "lost" then self.message = "Everyone is down."
      elseif event.kind == "player_died" and event.player == self.player then self.message = "You died." end
    end
    if self.session and self.state.tick % 30 == 0 then self.session:hash(self.state.tick, Replay.hash(self.state)) end
  end
  keys:update(dt)
  self.audio:update(dt)
  self.particles:update(dt)
end

--- Development aid: notice when the player is pushing a movement key and going nowhere,
--- and hand `self.on_stuck` everything needed to reproduce it (the whole game, as plain
--- data). Once per episode: it re-arms when the player moves again.
function Demo:watch_for_stuck(command)
  local body = self.state.players[self.player].body
  local watch = self.stuck_watch or { x = body.x, y = body.y, z = body.z, ticks = 0, told = false }
  self.stuck_watch = watch
  local pushing = (command.forward ~= 0 or command.right ~= 0) and self.state.players[self.player].health > 0
  local moved = math.abs(body.x - watch.x) + math.abs(body.y - watch.y) + math.abs(body.z - watch.z)
  if not pushing or moved > 0.05 then
    watch.x, watch.y, watch.z, watch.ticks, watch.told = body.x, body.y, body.z, 0, false
    return
  end
  watch.ticks = watch.ticks + 1
  if watch.ticks >= 15 and not watch.told and self.on_stuck then
    watch.told = true
    local world, hy = self.runtime.world, body.height / 2
    local fx, fz = -math.sin(self.yaw), -math.cos(self.yaw)
    local fraction, nx, ny, nz, _, solid, which = world:trace(body.x, body.y + hy, body.z, body.x + fx * 0.1, body.y + hy, body.z + fz * 0.1, body.radius, hy, body.radius)
    local ux, uy, uz = 0, 0, 0
    if world.unstick then ux, uy, uz = world:unstick(body.x, body.y + hy, body.z, body.radius, hy, body.radius) end
    self.on_stuck({
      tick = self.state.tick, x = body.x, y = body.y, z = body.z, vx = body.vx, vy = body.vy, vz = body.vz,
      on_ground = body.on_ground, yaw = self.yaw, pitch = self.pitch, forward = command.forward, right = command.right,
      ahead = { fraction = fraction, nx = nx, ny = ny, nz = nz, start_solid = solid, which = which },
      unstick = { ux, uy, uz }, edits = #self.state.edits,
    }, self:snapshot())
  end
end

--- The mouse moved by this many pixels while it was captured: turn the view.
function Demo:mousemoved(dx, dy)
  if self.state.status ~= "playing" then return end
  self.yaw = self.yaw - dx * Demo.SENSITIVITY
  self.pitch = math.max(-1.5, math.min(1.5, self.pitch - dy * Demo.SENSITIVITY))
end

function Demo:keypressed(key) self.keys:keypressed(key, nil, false) end
function Demo:keyreleased(key) self.keys:keyreleased(key) end
function Demo:mousepressed(button) self.keys:mousepressed(button) end
function Demo:mousereleased(button) self.keys:mousereleased(button) end
--- Let go of everything: the window lost focus, or a menu opened.
function Demo:release_keys() self.keys:clear() end

--- Fill the scene for this moment (also what a test reads). `preview` turns the camera
--- slowly and hides the weapon.
function Demo:build_scene(preview)
  local opts = preview and { player = self.player, yaw = self.yaw + self.turn, pitch = -0.05, weapon = false }
    or { player = self.player, yaw = self.yaw, pitch = self.pitch }
  opts.terrain, opts.flag = self.terrain_ids, Art.FLAG
  View.build(self.scene, self.camera, self.state, self.level, self.defs, opts)
  local land = self.runtime.land
  if land then
    -- open land: build a few chunks a frame around the player, drop the ones left behind
    if self.renderer then
      local body = self.state.players[self.player].body
      local changes = land:update(body.x, body.z, { max = self.land_started and 3 or 400 })
      self.land_started = true
      for _, chunk in ipairs(changes.add) do self.renderer:set_mesh(chunk.id, land:build(chunk), { texture = "earth", triplanar = 0.5 }) end
      for _, id in ipairs(changes.remove) do self.renderer:remove_mesh(id) end
    end
    land:draw(self.scene)
  end
  -- ropes: a tube through the points, made again each frame (they swing)
  if self.renderer and self.runtime.ropes then
    local verlet, path = self.runtime.verlet, self.rope_path or {}
    self.rope_path = path
    for index, rope in ipairs(self.runtime.ropes) do
      for n = #path, 1, -1 do path[n] = nil end
      for _, id in ipairs(rope.points) do
        path[#path + 1], path[#path + 2], path[#path + 3] = verlet.x[id], verlet.y[id], verlet.z[id]
      end
      self.renderer:set_mesh("rope:" .. index, MeshGen.new():color(0.72, 0.6, 0.4):tube(path, 0.035, { sides = 5 }), { usage = "dynamic" })
    end
  end
  self.particles:draw(self.scene)
  return self.scene
end

--- Draw into a rectangle. Returns the renderer's stats, or nil when there is no renderer.
function Demo:draw(x, y, width, height, preview)
  local profiler = self.profiler
  if profiler then profiler:begin("demo.scene") end
  self:build_scene(preview)
  self.audio:listen(self.camera)                    -- the ears are where the eyes are
  if profiler then profiler:finish("demo.scene") end
  if not self.renderer then return nil end
  if profiler then profiler:begin("demo.render") end
  local stats = self.renderer:draw(self.scene, x, y, width, height)
  if profiler then profiler:finish("demo.render") end
  return stats
end

--- Plain data: the whole game at this moment.
function Demo:snapshot()
  return { version = 2, level = self.defs.level_id, player = self.player, sim = self.state }
end

--- What a HUD or a tool wants to know.
function Demo:summary()
  local summary = Sim.summary(self.state, self.player)
  summary.level = self.defs.level.name
  summary.waiting = self.waiting
  summary.message = self.message
  return summary
end

--- Free the GPU objects. The game cannot be drawn afterwards.
function Demo:release()
  self.audio:stop_all()
  if self.renderer then self.renderer:release() end
  self.assets:release()
  self.renderer = nil
end

return Demo
