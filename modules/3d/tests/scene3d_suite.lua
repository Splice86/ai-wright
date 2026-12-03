-- scene3d: what a frame contains, asserted without drawing it.
local Scene3D = require("modules.3d.scene3d")
local Camera3D = require("modules.3d.camera3d")
local math3d = require("modules.3d.math3d")
local mat4, quat = math3d.mat4, math3d.quat

return function(t)
  local function near3(ax, ay, az, bx, by, bz)
    t.near(ax, bx, 1e-9); t.near(ay, by, 1e-9); t.near(az, bz, 1e-9)
  end

  local function scene_with_camera(opts)
    local scene = Scene3D.new()
    scene:set_camera(Camera3D.new(opts or { x = 0, y = 1.6, z = 0, width = 800, height = 600, far = 100 }))
    return scene
  end

  t.test("a frame is a list of what was said: meshes, billboards, lights, lines, a viewmodel", function()
    local scene = scene_with_camera()
    scene:mesh("level:brick", 0, 0, 0)
    scene:mesh("crate", 4, 0, -2, { yaw = 0.3, scale = 2, tint = { 1, 0.5, 0.25 }, id = "the crate" })
    scene:billboard("grunt", 1, 0, -5, 1, 1.8, { uv = { 0.25, 0, 0.5, 1 } })
    scene:light(0, 2, -3, 1, 0.6, 0.2, 6)
    scene:line(0, 0, 0, 1, 1, 1, 1, 0, 0)
    scene:viewmodel("blaster", 0.25, -0.2, -0.5)
    local stats = scene:stats()
    t.eq(stats.mesh, 2); t.eq(stats.billboard, 1); t.eq(stats.light, 1); t.eq(stats.line, 1); t.eq(stats.viewmodel, 1)
    local crate = scene:find("the crate")
    t.eq(crate.mesh, "crate"); t.eq(crate.g, 0.5); t.eq(crate.a, 1); t.eq(crate.shadow, true)
    near3(4 + 2 * math.sin(0.3), 0, -2 + 2 * math.cos(0.3), mat4.transform_point(crate.matrix, 0, 0, 1))
    local list, n = scene:list("billboard")
    t.eq(n, 1); t.eq(list[1].u0, 0.25); t.eq(list[1].anchor, "bottom"); t.eq(list[1].blend, false)
    t.eq(scene:find("nobody"), nil)
  end)

  t.test("a mesh can be placed by yaw, by an orientation, by separate scales or by a whole matrix", function()
    local scene = scene_with_camera()
    local qx, qy, qz, qw = quat.from_euler(0.4, 0.7, -0.2)
    local tilted = scene:mesh("ship", 1, 2, 3, { rotation = { qx, qy, qz, qw }, scale = 2 })
    local rx, ry, rz = quat.rotate(qx, qy, qz, qw, 0, 0, -2)
    near3(1 + rx, 2 + ry, 3 + rz, mat4.transform_point(tilted.matrix, 0, 0, -1))
    local stretched = scene:mesh("wall", 0, 0, 0, { scale = { 4, 3, 0.2 } })
    near3(4, 3, 0.2, mat4.transform_point(stretched.matrix, 1, 1, 1))
    local given = scene:mesh("thing", 0, 0, 0, { matrix = mat4.translation(mat4.new(), 7, 8, 9) })
    near3(7, 8, 9, mat4.transform_point(given.matrix, 0, 0, 0))
  end)

  t.test("clear starts a new frame, keeps the environment, and reuses the items", function()
    local scene = scene_with_camera()
    scene:set_environment({ fog = { color = { 0.5, 0.5, 0.5 }, near = 5, far = 40 }, ambient = { 0.1, 0.1, 0.1 } })
    local first = scene:mesh("a", 0, 0, 0, { id = "one", tint = { 0, 1, 0 }, radius = 2, shadow = false })
    scene:clear()
    t.eq(scene:count("mesh"), 0); t.eq(scene:find("one"), nil)
    local second = scene:mesh("b", 1, 1, 1)
    t.eq(second, first, "the same table again: no garbage per frame")
    t.eq(second.id, nil); t.eq(second.r, 1); t.eq(second.radius, nil); t.eq(second.shadow, true, "and nothing left over from last frame")
    t.eq(scene.env.fog.far, 40); t.eq(scene.env.ambient[1], 0.1)
    t.ok(scene.env.sun.direction, "keys that were not given keep their defaults")
  end)

  t.test("cull marks what the camera cannot see, for items that gave a radius", function()
    local scene = scene_with_camera()
    local ahead = scene:mesh("crate", 0, 1, -10, { radius = 1 })
    local behind = scene:mesh("crate", 0, 1, 10, { radius = 1 })
    local level = scene:mesh("level", 0, 0, 500)                               -- no radius: never culled
    local grunt = scene:billboard("grunt", 0, 0, 20, 1, 2)
    local seen = scene:billboard("grunt", 2, 0, -20, 1, 2)
    t.eq(scene:cull(), 2)
    t.eq(ahead.visible, true); t.eq(behind.visible, false); t.eq(level.visible, true)
    t.eq(grunt.visible, false); t.eq(seen.visible, true)
    t.eq(scene:stats().culled, 2)
    scene.camera:set_angles(math.pi, 0)
    scene:cull()
    t.eq(ahead.visible, false); t.eq(behind.visible, true)
  end)

  t.test("a billboard stands upright and faces the camera wherever the camera is", function()
    local scene = scene_with_camera({ x = 5, y = 3, z = 5, width = 800, height = 600 })
    scene.camera:look_at(0, 1, 0)
    local item = scene:billboard("grunt", 0, 0, 0, 1.5, 2)
    local m = scene:billboard_matrix(item, {})
    near3(0, 0, 0, mat4.transform_point(m, 0, 0, 0))                           -- bottom centre is where it stands
    near3(0, 2, 0, mat4.transform_point(m, 0, 1, 0))                           -- top is straight above: upright
    local lx, _, lz = mat4.transform_point(m, -0.5, 0, 0)
    local rx, _, rz = mat4.transform_point(m, 0.5, 0, 0)
    t.near(math.sqrt((rx - lx) ^ 2 + (rz - lz) ^ 2), 1.5, 1e-9, "as wide as asked")
    -- its face points back towards the camera (horizontally)
    local nx, ny, nz = mat4.transform_direction(m, 0, 0, 1)
    t.near(ny, 0, 1e-9); t.ok(nx * 5 + nz * 5 > 0.99 * math.sqrt(50), "the normal looks at the eye")
    -- left on the quad is left on the screen
    local sx_left = scene.camera:to_screen(lx, 1, lz)
    local sx_right = scene.camera:to_screen(rx, 1, rz)
    t.ok(sx_left < sx_right)
    -- a particle tilts with the camera and is centred
    local spark = scene:billboard("spark", 0, 1, 0, 1, 1, { upright = false, anchor = "center" })
    m = scene:billboard_matrix(spark, {})
    near3(0, 1, 0, mat4.transform_point(m, 0, 0.5, 0))
    local ux, uy, uz = scene.camera:up()
    near3(ux, uy, uz, mat4.transform_direction(m, 0, 1, 0))
  end)

  t.test("when there are more lights than the renderer takes, the nearest by reach are chosen", function()
    local scene = scene_with_camera()
    scene:light(0, 0, -50, 1, 1, 1, 5)          -- far
    scene:light(0, 0, -3, 1, 0, 0, 5)           -- near
    scene:light(0, 0, -30, 0, 1, 0, 40)         -- far, but it reaches here
    scene:light(0, 0, -8, 0, 0, 1, 2)
    local out = {}
    t.eq(scene:nearest_lights(0, 0, 0, 2, out), 2)
    t.eq(out[1].g, 1, "the big one covers the camera"); t.eq(out[2].r, 1)
    t.eq(scene:nearest_lights(0, 0, 0, 8, out), 4)
    t.eq(out[4].z, -50)
    scene:clear()
    t.eq(scene:nearest_lights(0, 0, 0, 8, out), 0); t.eq(#out, 0)
  end)

  t.test("see-through billboards come back furthest first; solid ones are not in that list", function()
    local scene = scene_with_camera()
    scene:billboard("smoke", 0, 0, -5, 1, 1, { blend = true, id = "near" })
    scene:billboard("grunt", 0, 0, -7, 1, 1)
    scene:billboard("smoke", 0, 0, -20, 1, 1, { blend = true, id = "far" })
    scene:billboard("smoke", 0, 0, -10, 1, 1, { blend = true, id = "middle" })
    scene:cull()
    local out = {}
    t.eq(scene:blended_back_to_front(out), 3)
    t.eq(out[1].id, "far"); t.eq(out[2].id, "middle"); t.eq(out[3].id, "near")
  end)
end
