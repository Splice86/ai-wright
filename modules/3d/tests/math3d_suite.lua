-- math3d: the conventions every 3D module leans on, pinned down.
local math3d = require("modules.3d.math3d")
local vec3, mat4, quat = math3d.vec3, math3d.mat4, math3d.quat

return function(t)
  local function near3(ax, ay, az, bx, by, bz, message)
    t.near(ax, bx, 1e-9, message); t.near(ay, by, 1e-9, message); t.near(az, bz, 1e-9, message)
  end

  t.test("the axes: Y up, -Z forward, positive yaw turns left, positive pitch looks up", function()
    near3(0, 0, -1, math3d.forward(0, 0))
    near3(-1, 0, 0, math3d.forward(math.pi / 2, 0))
    near3(0, 1, 0, math3d.forward(0, math.pi / 2))
    near3(1, 0, 0, math3d.right(0))
    local yaw, pitch = math3d.yaw_pitch(math3d.forward(0.7, -0.3))
    t.near(yaw, 0.7, 1e-9); t.near(pitch, -0.3, 1e-9)
    near3(0, 1, 0, vec3.cross(0, 0, 1, 1, 0, 0))             -- right-handed: z x x = y
  end)

  t.test("vectors: normalize a zero vector, slide along a wall, reflect", function()
    local x, y, z, length = vec3.normalize(0, 0, 0)
    near3(0, 0, 0, x, y, z); t.eq(length, 0)
    x, y, z, length = vec3.normalize(3, 0, 4)
    near3(0.6, 0, 0.8, x, y, z); t.near(length, 5, 1e-12)
    near3(2, 0, 0, vec3.slide(2, -3, 0, 0, 1, 0))
    near3(2, 3, 0, vec3.reflect(2, -3, 0, 0, 1, 0))
  end)

  t.test("matrices are column-major and multiply as a * b applies b first", function()
    local translate, scale, out = mat4.translation(mat4.new(), 10, 0, 0), mat4.scaling(mat4.new(), 2), mat4.new()
    t.eq(translate[13], 10)
    near3(12, 0, 0, mat4.transform_point(mat4.multiply(out, translate, scale), 1, 0, 0))   -- scale, then move
    near3(22, 0, 0, mat4.transform_point(mat4.multiply(out, scale, translate), 1, 0, 0))   -- move, then scale
    -- out may be an input
    local a = mat4.translation(mat4.new(), 1, 2, 3)
    mat4.multiply(a, a, a)
    near3(2, 4, 6, mat4.transform_point(a, 0, 0, 0))
  end)

  t.test("rotations agree with the direction helpers and with quaternions", function()
    local m = mat4.new()
    near3(-1, 0, 0, mat4.transform_direction(mat4.rotation_y(m, math.pi / 2), 0, 0, -1))
    near3(0, 1, 0, mat4.transform_direction(mat4.rotation_x(m, math.pi / 2), 0, 0, -1))
    near3(0, 1, 0, mat4.transform_direction(mat4.rotation_z(m, math.pi / 2), 1, 0, 0))
    for _, angles in ipairs({ { 0.4, 0.2, 0 }, { -2.1, -0.9, 0.3 }, { 3.0, 1.2, -1.1 } }) do
      local qx, qy, qz, qw = quat.from_euler(angles[1], angles[2], angles[3])
      local fx, fy, fz = math3d.forward(angles[1], angles[2])
      near3(fx, fy, fz, quat.rotate(qx, qy, qz, qw, 0, 0, -1))
      local rx, ry, rz = mat4.transform_direction(mat4.from_quat(m, qx, qy, qz, qw), 0.3, -0.5, 0.8)
      near3(rx, ry, rz, quat.rotate(qx, qy, qz, qw, 0.3, -0.5, 0.8))
      local yaw, pitch, roll = quat.to_euler(qx, qy, qz, qw)
      t.near(math.cos(yaw - angles[1]), 1, 1e-9, "yaw"); t.near(pitch, angles[2], 1e-9, "pitch"); t.near(roll, angles[3], 1e-9, "roll")
    end
    local fx, fy, fz = math3d.forward(0.5, 0)
    near3(fx, fy, fz, mat4.transform_direction(mat4.place(m, 0, 0, 0, 0.5, 1), 0, 0, -1))
  end)

  t.test("quaternions: multiply applies the right one first; slerp takes the short way", function()
    local ax, ay, az, aw = quat.from_axis_angle(0, 1, 0, math.pi / 2)        -- yaw left
    local bx, by, bz, bw = quat.from_axis_angle(1, 0, 0, math.pi / 2)        -- pitch up
    local x, y, z, w = quat.multiply(ax, ay, az, aw, bx, by, bz, bw)          -- pitch, then yaw
    near3(0, 1, 0, quat.rotate(x, y, z, w, 0, 0, -1))
    x, y, z, w = quat.multiply(bx, by, bz, bw, ax, ay, az, aw)                -- yaw, then pitch
    near3(-1, 0, 0, quat.rotate(x, y, z, w, 0, 0, -1))
    local fx, fy, fz = math3d.forward(math.pi / 4, 0)
    local hx, hy, hz, hw = quat.slerp(0, 0, 0, 1, ax, ay, az, aw, 0.5)
    near3(fx, fy, fz, quat.rotate(hx, hy, hz, hw, 0, 0, -1))
    hx, hy, hz, hw = quat.slerp(0, 0, 0, 1, -ax, -ay, -az, -aw, 0.5)           -- the same orientation, other sign
    near3(fx, fy, fz, quat.rotate(hx, hy, hz, hw, 0, 0, -1))
    fx, fy, fz = math3d.forward(0.3, 0.2)
    local lx, ly, lz, lw = quat.look(fx, fy, fz)
    near3(fx, fy, fz, quat.rotate(lx, ly, lz, lw, 0, 0, -1))
  end)

  t.test("compose places, turns and scales; invert undoes it; a zero scale has no inverse", function()
    local qx, qy, qz, qw = quat.from_euler(0.9, -0.4, 0.2)
    local m = mat4.compose(mat4.new(), 5, -2, 7, qx, qy, qz, qw, 2, 3, 4)
    local rx, ry, rz = quat.rotate(qx, qy, qz, qw, 1 * 2, 1 * 3, 1 * 4)
    near3(rx + 5, ry - 2, rz + 7, mat4.transform_point(m, 1, 1, 1))
    local inverse = mat4.invert(mat4.new(), m)
    local px, py, pz = mat4.transform_point(m, 0.3, -1.5, 2.5)
    near3(0.3, -1.5, 2.5, mat4.transform_point(inverse, px, py, pz))
    t.eq(mat4.invert(mat4.new(), mat4.scaling(mat4.new(), 1, 0, 1)), nil)
    local back = mat4.transpose(mat4.new(), mat4.transpose(mat4.new(), m))
    for index = 1, 16 do t.near(back[index], m[index], 1e-12) end
    t.eq(mat4.transpose(mat4.new(), m)[2], m[5])
  end)

  t.test("a view and a projection put what is ahead in the middle, near at -1 and far at 1", function()
    local view = mat4.look_at(mat4.new(), 0, 2, 5, 0, 2, 0)
    near3(0, 0, -5, mat4.transform_point(view, 0, 2, 0))               -- 5 ahead is -5 in view space
    near3(1, 0, -5, mat4.transform_point(view, 1, 2, 0))               -- +X stays right
    local vp = mat4.multiply(mat4.new(), mat4.perspective(mat4.new(), math.rad(90), 2, 1, 100), view)
    local x, y, z, w = mat4.project(vp, 0, 2, 4)                       -- on the near plane
    near3(0, 0, -1, x, y, z); t.near(w, 1, 1e-9)
    x, y, z = mat4.project(vp, 0, 2, -95)                               -- on the far plane
    near3(0, 0, 1, x, y, z)
    x, y = mat4.project(vp, 0, 2 + 5, 0)                                -- 45 degrees up: the top edge
    t.near(y, 1, 1e-9)
    x = mat4.project(vp, 10, 2, 0)                                      -- aspect 2: the right edge is twice as far out
    t.near(x, 1, 1e-9)
    local _, _, _, behind = mat4.project(vp, 0, 2, 9)
    t.ok(behind <= 0, "a point behind the eye has w <= 0")
    -- straight down does not produce NaNs
    local down = mat4.look_at(mat4.new(), 0, 10, 0, 0, 0, 0)
    for index = 1, 16 do t.ok(down[index] == down[index], "no NaN") end
    near3(0, 0, -10, mat4.transform_point(down, 0, 0, 0))
  end)

  t.test("an orthographic projection maps its box to the unit cube", function()
    local m = mat4.ortho(mat4.new(), -4, 4, -2, 2, 1, 11)
    near3(1, 1, -1, mat4.project(m, 4, 2, -1))
    near3(-1, -1, 1, mat4.project(m, -4, -2, -11))
  end)

  t.test("three planes meet at a point, unless two are parallel", function()
    near3(1, 2, 3, math3d.plane_point(1, 0, 0, 1, 0, 1, 0, 2, 0, 0, 1, 3))
    t.eq(math3d.plane_point(1, 0, 0, 1, 1, 0, 0, 2, 0, 0, 1, 3), nil)
  end)
end
