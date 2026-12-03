-- What the demo would show, checked as data: no window, no GPU.
local Demo = require("modules.demo3d")
local Sim = require("modules.demo3d.sim")
local Art = require("modules.demo3d.art")
local json = require("modules.core.json")

return function(t)
  local function game(snapshot) return Demo.new({ graphics = false, snapshot = snapshot }) end

  t.test("the scene has the level, its lights, every monster and the weapon", function()
    local g = game()
    local scene = g:build_scene()
    t.eq(scene:count("mesh"), #g.level.materials + #g.terrain_ids)
    t.ok(#g.terrain_ids >= 1, "the yard's mound is voxel ground, a mesh per chunk")
    t.eq(scene:count("billboard"), #g.state.enemies)
    t.eq(scene:count("light"), #g.level.lights)
    t.eq(scene:count("viewmodel"), 1)
    t.ok(scene.env.sun.shadows); t.ok(scene.env.fog, "the level's fog was applied")
    local ex, ey, ez = g.camera.x, g.camera.y, g.camera.z
    t.near(ey, g.state.players[1].body.y + g.state.players[1].body.eye, 1e-9, "the camera is at the player's eyes")
    t.near(ex, g.state.players[1].body.x, 1e-9); t.near(ez, g.state.players[1].body.z, 1e-9)
  end)

  t.test("every material the level uses and every sprite a monster names has art", function()
    local g = game()
    local known = {}
    for _, name in ipairs(Art.textures()) do known[name] = true end
    for _, material in ipairs(g.level.materials) do t.ok(known[material], "no texture for material '" .. material .. "'") end
    for id, def in pairs(g.defs.enemies) do t.ok(known[def.sprite], id .. " names a sprite with no art: " .. def.sprite) end
    t.ok(Art.weapon():triangles() > 0)
    -- and all of it is in the one set of assets the renderer and the audio share
    for _, name in ipairs(Art.textures()) do t.ok(g.assets:has("image", name), name) end
    t.ok(g.assets:has("model", "weapon"))
    for name in pairs(Art.SOUND_SPECS) do t.ok(g.assets:has("sound", name), "no sound asset for " .. name) end
  end)

  t.test("a shot lights the scene for a moment; a hit flashes the monster; a dead one lies flat", function()
    local g = game()
    local enemy = g.state.enemies[1]
    local def = g.defs.enemies[enemy.kind]
    g.state.players[1].flash = 0.05
    t.eq(g:build_scene():count("light"), #g.level.lights + 1)
    g.state.players[1].flash = 0
    enemy.hurt = 0.1
    t.ok(g:build_scene():find("enemy:1").r > 1, "flashes white")
    enemy.hurt, enemy.health, enemy.dead = 0, 0, 1
    local body = g:build_scene():find("enemy:1")
    t.ok(body.h < def.height * 0.3); t.eq(body.shadow, false)
  end)

  t.test("the preview turns the camera and hides the weapon without moving the game", function()
    local g = game()
    local tick = g.state.tick
    g:update(2, false)
    t.eq(g.state.tick, tick, "the world stands still")
    local scene = g:build_scene(true)
    t.eq(scene:count("viewmodel"), 0)
    local yaw = g.camera:angles()
    t.near(math.cos(yaw - (g.yaw + 0.5)), 1, 1e-9)
  end)

  t.test("keys and the mouse become commands: W walks, the mouse turns, the button fires", function()
    local g = game()
    local start_x, yaw = g.state.players[1].body.x, g.yaw
    g:keypressed("w")
    for _ = 1, 30 do g:update(1 / 60, true) end
    t.ok(g.state.players[1].body.x > start_x + 1, "the spawn faces east")
    g:keyreleased("w")
    g:mousemoved(100, -40)
    t.near(g.yaw, yaw - 100 * Demo.SENSITIVITY, 1e-12, "mouse right turns right")
    t.near(g.pitch, 40 * Demo.SENSITIVITY, 1e-12, "mouse up looks up")
    g:mousemoved(0, -100000)
    t.eq(g.pitch, 1.5, "and cannot flip over")
    g:mousepressed(1)
    g:update(1 / 60, true)
    t.eq(g.state.shots, 1)
    t.eq(g.state.players[1].pitch, 1.5, "the rules heard where the player looks, through the command")
    g:mousereleased(1)
  end)

  t.test("a snapshot is plain data and a new game made from it is at the same moment", function()
    local a = game()
    a:keypressed("w"); a:mousepressed(1)
    for _ = 1, 90 do a:update(1 / 60, true) end
    local saved = json.decode(json.encode(a:snapshot()))
    local b = game(saved)
    t.eq(b.state.tick, a.state.tick); t.eq(b.state.shots, a.state.shots)
    t.eq(b.state.players[1].body.x, a.state.players[1].body.x)
    t.eq(b:summary().level, "The yard")
    -- and it carries on: the restored game can be played
    b:keypressed("w")
    for _ = 1, 30 do b:update(1 / 60, true) end
    t.ok(b.state.tick == a.state.tick + 30)
    a:restart()
    t.eq(a.state.tick, 0); t.eq(a.state.players[1].health, Sim.PLAYER_HEALTH)
  end)

  t.test("events become sounds where they happened: a shot at the player, a hit at the monster", function()
    local g = game()
    local enemy = g.state.enemies[1]
    local body = g.state.players[1].body
    -- stand the monster in front of the player and fire
    enemy.body.x, enemy.body.y, enemy.body.z = body.x + 4, body.y, body.z
    g:mousepressed(1)
    g:update(1 / 60, true)
    local heard = g.audio:recent()
    t.eq(heard[1].name, "shot"); t.eq(heard[1].ok, true)
    t.near(heard[1].x, body.x, 1e-9); t.near(heard[1].y, body.y + body.eye, 1e-9)
    t.eq(heard[2].name, "hit"); t.near(heard[2].x, enemy.body.x, 0.2)
    -- the ears follow the eyes
    g:draw(0, 0, 320, 200)
    t.near(g.audio:listener().x, g.camera.x, 1e-9); t.near(g.audio:listener().y, g.camera.y, 1e-9)
    -- a walking monster sways between the two frames of its sheet
    enemy.alert = true
    local frames = {}
    for _ = 1, 30 do g:update(1 / 60, true); frames[g:build_scene():find("enemy:1").frame] = true end
    t.ok(frames[1] and frames[2])
  end)

  t.test("events set off particle effects: sparks where a shot strikes a wall, dust where the ground is dug", function()
    local g = game()
    for _, enemy in ipairs(g.state.enemies) do enemy.body.x, enemy.body.z = 3, 15 end         -- out of the way
    t.eq(g.particles:count(), 0)
    g:mousepressed(1)
    g:update(1 / 60, true)                                     -- the spawn faces a wall: the shot strikes it
    local sparks = g.particles:count()
    t.ok(sparks > 0, "sparks at the wall")
    local scene = g:build_scene()
    t.eq(scene:count("billboard"), #g.state.enemies + sparks, "they are in the scene with the monsters")
    g:mousereleased(1)
    for _ = 1, 40 do g:update(1 / 60, true) end
    t.eq(g.particles:count(), 0, "and gone in under a second")
    -- on the mound, firing down: dust
    local mound = g.defs.level.terrain.mounds[1]
    local body = g.state.players[1].body
    body.x, body.y, body.z = mound.x, mound.height + 0.5, mound.z
    for _ = 1, 40 do g:update(1 / 60, true) end
    g.pitch = -1.5
    g:mousepressed(1)
    g:update(1 / 60, true)
    t.eq(#g.state.edits, 1); t.ok(g.particles:count() >= 16, "dust: " .. g.particles:count())
    for id in pairs(g.defs.effects) do t.ok(g.particles.effects[id], "the effect file " .. id .. " was defined") end
  end)

  t.test("the outpost's picture: a building with art for all of it, a door and a lift where they have got to, a rope, lamps that cast shadows, a flag bent by bones", function()
    local View = require("modules.demo3d.view")
    local g = Demo.new({ graphics = false, level = "outpost" })
    for id, def in pairs(g.defs.enemies) do g.defs.enemies[id] = setmetatable({ sight = 0 }, { __index = def }) end
    g.runtime.nav = nil
    local known = {}
    for _, name in ipairs(Art.textures()) do known[name] = true end
    for _, material in ipairs(g.level.materials) do t.ok(known[material], "no texture for material '" .. material .. "'") end
    for _, platform in ipairs(g.defs.level.platforms) do t.ok(known[platform.material], "no texture for the " .. platform.name) end
    t.ok(g.level.geometry.wood:triangles() >= 12 * 5, "the crates and the frame over the shaft are drawn")
    local function find(scene, kind, test)
      local list, n = scene:list(kind)
      for index = 1, n do if test(list[index]) then return list[index] end end
    end
    local scene = g:build_scene()
    local lift = find(scene, "mesh", function(item) return item.mesh == "platform:lift" end)
    local door = find(scene, "mesh", function(item) return item.mesh == "platform:door" end)
    t.ok(lift and door, "both are in the scene"); t.eq(door.z, 0, "the door is shut")
    t.ok(find(scene, "mesh", function(item) return item.mesh == "rope:1" end), "the rope")
    local flag = find(scene, "mesh", function(item) return item.mesh == "flag" end)
    t.ok(flag and flag.pose and #flag.pose == Art.FLAG.bones + 1, "the flag, with a matrix for the model and for each bone")
    local beacon = find(scene, "light", function(item) return item.shadow and item.b > item.r end)
    local torch = find(scene, "light", function(item) return item.shadow and item.r > item.b end)
    t.ok(beacon and torch, "two lights cast shadows: the lamp and the torch")
    local bx, bz, tip = beacon.x, beacon.z, flag.pose[#flag.pose][13]
    -- two seconds on: the lift has risen, the lamp has gone round, the flag has moved
    for _ = 1, 120 do g:update(1 / 60, true) end
    scene = g:build_scene()
    lift = find(scene, "mesh", function(item) return item.mesh == "platform:lift" end)
    beacon = find(scene, "light", function(item) return item.shadow and item.b > item.r end)
    flag = find(scene, "mesh", function(item) return item.mesh == "flag" end)
    t.ok(lift.y > 1, "the lift is drawn where it has risen to: " .. lift.y)
    t.ok(math.abs(beacon.x - bx) + math.abs(beacon.z - bz) > 1, "the lamp has moved, and its shadows with it")
    t.ok(flag.pose[#flag.pose][13] ~= tip, "the end of the flag has moved")
    -- the flag's shape: a skinned model as the renderer takes them
    local model = Art.flag()
    t.eq(#model.skins[1].joints, Art.FLAG.bones); t.eq(#model.parts[2].joints, model.parts[2].geometry.count * 4)
    local pose = View.flag_pose(Art.FLAG, 0, {})
    for bone = 2, Art.FLAG.bones do
      local dx, dz = pose[bone + 1][13] - pose[bone][13], pose[bone + 1][15] - pose[bone][15]
      t.near(math.sqrt(dx * dx + dz * dz), Art.FLAG.length / (Art.FLAG.bones - 1), 1e-9, "the bones stay their length apart as they turn")
    end
    t.ok(g.assets:has("model", "flag"))
  end)
end
