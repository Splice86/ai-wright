-- The demo's picture, as data: turn the game state into a scene. Pure Lua.
--
-- Nothing here draws or plays. It says what is in view (the level, the monsters as
-- sprites, the lights, the weapon in hand) and which sounds this tick's events call for,
-- and `modules.3d.render3d` and `modules.core.audio` do the rest. A test builds the same
-- scene and asks for the same sounds with no window and no speaker.
local Mover = require("modules.3d.mover3d")
local math3d = require("modules.3d.math3d")
local mat4 = math3d.mat4

local View = {}

View.PLAYER_COLORS = { { 0.3, 0.8, 1.0, 1 }, { 1.0, 0.8, 0.2, 1 }, { 0.5, 1.0, 0.4, 1 }, { 1.0, 0.5, 0.9, 1 } }

--- The level's light, fog and sky, from its definition.
function View.environment(scene, level_def)
  local sun = level_def.sun or {}
  scene:set_environment({
    sun = { direction = sun.direction or { -0.4, -1, -0.3 }, color = sun.color or { 1, 0.96, 0.9 }, shadows = true },
    ambient = level_def.ambient or { 0.22, 0.24, 0.3 },
    fog = level_def.fog or false,
    sky = level_def.sky or { top = { 0.2, 0.4, 0.8 }, horizon = { 0.65, 0.75, 0.9 } },
  })
  return scene
end

--- A flag's bones at a time: the node matrices of the model `Art.flag` makes, written into
--- `out`. Each bone turns a little further than the one before, in a wave that runs out
--- along the cloth. `shape` is `Art.FLAG`.
function View.flag_pose(shape, time, out)
  out = out or {}
  local piece = shape.length / (shape.bones - 1)
  local turn, step = out.turn or mat4.new(), out.step or mat4.new()
  out.turn, out.step = turn, step
  out[1] = mat4.identity(out[1] or mat4.new())
  for bone = 1, shape.bones do
    local angle = math.sin(time * 3.1 - bone * 0.9) * 0.28 + math.sin(time * 1.3 + bone * 0.4) * 0.12
    mat4.rotation_y(turn, bone == 1 and angle * 0.4 or angle)
    local node = out[bone + 1] or mat4.new()
    out[bone + 1] = node
    if bone == 1 then
      mat4.copy(node, turn)
    else
      mat4.translation(step, piece, 0, 0)
      mat4.multiply(node, out[bone], mat4.multiply(step, step, turn))
    end
  end
  return out
end

--- Where a level's circling lamp is at a time: x, y, z.
function View.beacon(beacon, time)
  local angle = time / beacon.period * 2 * math.pi
  return beacon.x + math.cos(angle) * beacon.orbit, beacon.y, beacon.z + math.sin(angle) * beacon.orbit
end

--- Fill `scene` for this moment, as one player sees it. `level` is the built level (its
--- materials and lights), `defs` the definitions. opts.player: whose eyes (default 1);
--- opts.yaw / opts.pitch override where the camera looks (the preview turns slowly);
--- opts.weapon = false leaves the weapon out.
function View.build(scene, camera, state, level, defs, opts)
  opts = opts or {}
  local player = state.players[opts.player or 1]
  local ex, ey, ez = Mover.eye(player.body)
  camera:set_position(ex, ey, ez)
  camera:set_angles(opts.yaw or player.yaw, opts.pitch or player.pitch)
  scene:clear()
  scene:set_camera(camera)
  for _, material in ipairs(level.materials) do scene:mesh("level:" .. material, 0, 0, 0) end
  for _, id in ipairs(opts.terrain or {}) do scene:mesh(id, 0, 0, 0) end                   -- the voxel ground, chunk by chunk
  for _, light in ipairs(level.lights) do scene:light(light.x, light.y, light.z, light.r, light.g, light.b, light.radius) end
  -- doors and lifts, each where it is along its travel
  for index, platform in ipairs(defs.level.platforms or {}) do
    local t = state.platforms and state.platforms[index].t or 0
    scene:mesh("platform:" .. platform.name, platform.to[1] * t, platform.to[2] * t, platform.to[3] * t)
  end
  for index = 1, #(defs.level.ropes or {}) do scene:mesh("rope:" .. index, 0, 0, 0) end
  -- flags: one mesh each, bent by its bones as the time goes by
  for index, flag in ipairs(defs.level.flags or {}) do
    scene.poses = scene.poses or {}
    scene.poses[index] = View.flag_pose(opts.flag or { bones = 5, length = 1.8 }, state.time + index * 1.7, scene.poses[index])
    scene:mesh("flag", flag.x, flag.y, flag.z, { pose = scene.poses[index], yaw = flag.yaw, radius = 6, id = "flag:" .. index })
  end
  -- a lamp that goes round: its light casts shadows, which turn as it moves
  local beacon = defs.level.beacon
  if beacon then
    local x, y, z = View.beacon(beacon, state.time)
    scene:light(x, y, z, beacon.color[1], beacon.color[2], beacon.color[3], beacon.radius, { shadow = true })
    scene:billboard("puff", x, y, z, 0.5, 0.5, { anchor = "center", upright = false, blend = true, emissive = 1, shadow = false,
      tint = { beacon.color[1], beacon.color[2], beacon.color[3], 1 }, id = "beacon" })
  end

  for _, enemy in ipairs(state.enemies) do
    local def, body = defs.enemies[enemy.kind], enemy.body
    local color = def.color
    local r, g, b = color[1], color[2], color[3]
    local width, height = def.radius * 2.6, def.height
    if enemy.health <= 0 then
      -- a body on the floor: flat and dark
      local fall = enemy.dead < 0.25 and enemy.dead / 0.25 or 1
      height = def.height * (1 - 0.8 * fall)
      r, g, b = r * 0.45, g * 0.45, b * 0.45
    elseif enemy.hurt > 0 then
      r, g, b = 1.6, 1.6, 1.6                                   -- a white flash when hit
    end
    -- two frames on the sprite's sheet: it sways while it is after someone
    local frame = (enemy.alert and enemy.health > 0) and (1 + math.floor(state.time * 5 + enemy.id) % 2) or 1
    scene:billboard(def.sprite, body.x, body.y, body.z, width, height,
      { frame = frame, tint = { r, g, b, 1 }, id = "enemy:" .. enemy.id, shadow = enemy.health > 0 })
  end

  -- the other players: plain figures in their own colours, and the flash of anyone's shot
  for _, other in ipairs(state.players) do
    local body = other.body
    if other ~= player and other.health > 0 then
      local hue = View.PLAYER_COLORS[(other.id - 1) % #View.PLAYER_COLORS + 1]
      scene:billboard("player", body.x, body.y, body.z, body.radius * 2, body.height, { tint = hue, id = "player:" .. other.id })
    end
    if other.flash > 0 then
      local fx, fy, fz = math3d.forward(other.yaw, other.pitch)
      scene:light(body.x + fx * 0.8, body.y + body.eye + fy * 0.8 - 0.1, body.z + fz * 0.8, 2.4, 1.9, 1.0, 9)
    end
  end
  -- the level's torch: carried in the off hand, a little ahead, and it casts shadows
  local torch = defs.level.torch
  if torch and player.health > 0 then
    local fx, fy, fz = camera:forward()
    local rx, _, rz = camera:right()
    local flicker = 1 + 0.06 * math.sin(state.time * 13) + 0.04 * math.sin(state.time * 31 + 1)
    scene:light(ex + fx * 0.45 - rx * 0.3, ey - 0.15 + fy * 0.45, ez + fz * 0.45 - rz * 0.3,
      torch.color[1] * flicker, torch.color[2] * flicker, torch.color[3] * flicker, torch.radius, { shadow = true })
  end
  if opts.weapon ~= false and player.health > 0 then
    local weapon = defs.weapon
    local kick = player.cooldown > 0 and (player.cooldown / weapon.cooldown) or 0       -- 1 just after a shot
    scene:viewmodel("weapon", 0.20, -0.17 - kick * 0.01, -0.48 + kick * 0.06, { id = "weapon", scale = 0.8 })
  end
  return scene
end

--- Set off the particle effects this tick's events call for (`modules.3d.particles3d`).
function View.effects(particles, events, state)
  for _, event in ipairs(events) do
    if event.kind == "dug" then
      particles:burst("dust", event.x, event.y, event.z)
    elseif event.kind == "enemy_hurt" or event.kind == "enemy_died" then
      local body = state.enemies[event.id].body
      particles:burst("hit", body.x, body.y + body.height * 0.6, body.z, event.kind == "enemy_died" and { count = 24 } or nil)
    elseif event.kind == "fired" and not event.hit and event.distance < 59 then
      -- where the shot ended: a wall or the ground. Sparks fly back towards the shooter.
      local player = state.players[event.player]
      local ox, oy, oz = Mover.eye(player.body)
      local dx, dy, dz = math3d.forward(player.yaw, player.pitch)
      local reach = event.distance - 0.05
      particles:burst("spark", ox + dx * reach, oy + dy * reach, oz + dz * reach, { direction = { -dx, -dy + 0.5, -dz } })
    end
  end
end

--- Play what this tick's events call for, each where it happened. The rules know nothing
--- of this: they only said what occurred. `me` is the local player's id.
function View.sounds(audio, events, state, me)
  for _, event in ipairs(events) do
    if event.kind == "fired" then
      local x, y, z = Mover.eye(state.players[event.player].body)
      audio:play("shot", { x = x, y = y, z = z })
    elseif event.kind == "enemy_hurt" or event.kind == "enemy_died" then
      local body = state.enemies[event.id].body
      audio:play(event.kind == "enemy_died" and "death" or "hit", { x = body.x, y = body.y + body.height / 2, z = body.z })
    elseif event.kind == "dug" then
      audio:play("hit", { x = event.x, y = event.y, z = event.z })
    elseif event.kind == "player_hurt" and event.player == (me or 1) then
      audio:play("ouch")
    end
  end
end

return View
