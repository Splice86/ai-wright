-- math3d: vectors, 4x4 matrices and quaternions for 3D, as arithmetic.
--
-- The conventions every 3D module in the toolkit shares:
--
--   * Right-handed, Y up. X is right, -Z is forward (the same as glTF and OpenGL).
--   * One unit is one metre. Angles are radians.
--   * An orientation is a unit quaternion, four numbers x, y, z, w. That is what cameras,
--     scene objects, bones and model files use, and what is blended (`quat.slerp`).
--   * Yaw and pitch are a convenience on top, for the two cases that really are two
--     numbers: mouse look and things that stay upright. Yaw turns about Y; yaw 0 faces -Z
--     and positive yaw turns left (towards -X). Pitch turns about X; positive looks up.
--     `quat.from_euler(yaw, pitch, roll)` turns them into an orientation. Keep the angles
--     as the state for a first-person view (adding mouse movement to a quaternion slowly
--     rolls the horizon) and convert at the edge.
--   * A matrix is a flat table of 16 numbers, column-major (m[1..4] is the first column,
--     m[13..15] the translation), which is the layout GLSL expects:
--     `shader:send("uModel", "column", m)`.
--   * A plane is nx, ny, nz, d with n.p = d on the plane and n pointing out of the solid.
--
--   local math3d = require("modules.3d.math3d")
--   local vec3, mat4, quat = math3d.vec3, math3d.mat4, math3d.quat
--
--   local x, y, z = vec3.normalize(vec3.cross(ax, ay, az, bx, by, bz))
--   local qx, qy, qz, qw = quat.from_euler(yaw, pitch)                  -- angles -> orientation
--   local model = mat4.compose(mat4.new(), 4, 0, -2, qx, qy, qz, qw, 1.5)   -- place anything
--   local model = mat4.place(mat4.new(), 4, 0, -2, yaw, 1.5)            -- the upright shortcut
--   local view_projection = mat4.multiply(mat4.new(), projection, view)
--   local fx, fy, fz = math3d.forward(yaw, pitch)                       -- where a camera looks
--
-- Vectors are three numbers in and three numbers out, so nothing is allocated. Matrix
-- functions write into the table you pass first and return it; `out` may be one of the
-- inputs. Keep the tables and reuse them: a frame should not build matrices as garbage.
--
-- Boundaries: pure Lua, no LÖVE, no state. The same code runs in the game, a spec and a
-- worker thread, and the same inputs give the same outputs on one machine. (`sin` and
-- `cos` are not guaranteed identical across different CPUs and C libraries; a lockstep
-- game that must agree across machines should keep angles out of its simulation.)
local math3d = {}
local vec3, mat4, quat = {}, {}, {}
math3d.vec3, math3d.mat4, math3d.quat = vec3, mat4, quat

local sqrt, sin, cos, tan, abs, atan2, asin, acos = math.sqrt, math.sin, math.cos, math.tan, math.abs, math.atan2, math.asin, math.acos

-- -- vectors -------------------------------------------------------------------------------

--- Vectors as three loose numbers: sum, difference, scaled by a number, dot product, cross
--- product, length and squared length (cheaper, for comparing).
function vec3.add(ax, ay, az, bx, by, bz) return ax + bx, ay + by, az + bz end
function vec3.sub(ax, ay, az, bx, by, bz) return ax - bx, ay - by, az - bz end
function vec3.scale(x, y, z, s) return x * s, y * s, z * s end
function vec3.dot(ax, ay, az, bx, by, bz) return ax * bx + ay * by + az * bz end
function vec3.cross(ax, ay, az, bx, by, bz) return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx end
function vec3.length(x, y, z) return sqrt(x * x + y * y + z * z) end
function vec3.length2(x, y, z) return x * x + y * y + z * z end

--- How far apart two points are.
function vec3.distance(ax, ay, az, bx, by, bz)
  local x, y, z = bx - ax, by - ay, bz - az
  return sqrt(x * x + y * y + z * z)
end

--- Unit vector and the original length. A zero vector stays zero (length 0).
function vec3.normalize(x, y, z)
  local length = sqrt(x * x + y * y + z * z)
  if length < 1e-12 then return 0, 0, 0, 0 end
  return x / length, y / length, z / length, length
end

--- From a to b by t: 0 gives a, 1 gives b.
function vec3.lerp(ax, ay, az, bx, by, bz, t)
  return ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t
end

--- The part of a vector that lies in the plane with unit normal n: what is left of a
--- velocity after it runs into a wall.
function vec3.slide(x, y, z, nx, ny, nz)
  local into = x * nx + y * ny + z * nz
  return x - nx * into, y - ny * into, z - nz * into
end

--- A direction bounced off a surface whose unit normal is n.
function vec3.reflect(x, y, z, nx, ny, nz)
  local into = 2 * (x * nx + y * ny + z * nz)
  return x - nx * into, y - ny * into, z - nz * into
end

-- -- directions ----------------------------------------------------------------------------

--- The unit direction a camera with this yaw and pitch looks along.
function math3d.forward(yaw, pitch)
  local cp = cos(pitch or 0)
  return -sin(yaw) * cp, sin(pitch or 0), -cos(yaw) * cp
end

--- The unit direction to the right of a yaw (always horizontal).
function math3d.right(yaw)
  return cos(yaw), 0, -sin(yaw)
end

--- The yaw and pitch that look along a direction. Straight up or down keeps yaw 0.
function math3d.yaw_pitch(x, y, z)
  local length = sqrt(x * x + y * y + z * z)
  if length < 1e-12 then return 0, 0 end
  local flat = sqrt(x * x + z * z)
  local yaw = flat < 1e-12 and 0 or atan2(-x, -z)
  local s = y / length
  return yaw, asin(s > 1 and 1 or (s < -1 and -1 or s))
end

--- The point where three planes meet, or nil when two of them are parallel. Each plane is
--- nx, ny, nz, d (n.p = d).
function math3d.plane_point(ax, ay, az, ad, bx, by, bz, bd, cx, cy, cz, cd)
  local ux, uy, uz = by * cz - bz * cy, bz * cx - bx * cz, bx * cy - by * cx      -- b x c
  local det = ax * ux + ay * uy + az * uz
  if abs(det) < 1e-9 then return nil end
  local vx, vy, vz = cy * az - cz * ay, cz * ax - cx * az, cx * ay - cy * ax      -- c x a
  local wx, wy, wz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx      -- a x b
  return (ad * ux + bd * vx + cd * wx) / det, (ad * uy + bd * vy + cd * wy) / det, (ad * uz + bd * vz + cd * wz) / det
end

-- -- matrices ------------------------------------------------------------------------------

--- A new identity matrix.
function mat4.new()
  return { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
end

--- Make `out` the identity (the matrix that changes nothing). Returns `out`, as all of these do.
function mat4.identity(out)
  out[1], out[2], out[3], out[4] = 1, 0, 0, 0
  out[5], out[6], out[7], out[8] = 0, 1, 0, 0
  out[9], out[10], out[11], out[12] = 0, 0, 1, 0
  out[13], out[14], out[15], out[16] = 0, 0, 0, 1
  return out
end

--- Copy m into `out`.
function mat4.copy(out, m)
  for index = 1, 16 do out[index] = m[index] end
  return out
end

--- out = a * b: `b` is applied to a point first, then `a`.
function mat4.multiply(out, a, b)
  local a1, a2, a3, a4, a5, a6, a7, a8 = a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8]
  local a9, a10, a11, a12, a13, a14, a15, a16 = a[9], a[10], a[11], a[12], a[13], a[14], a[15], a[16]
  local b1, b2, b3, b4 = b[1], b[2], b[3], b[4]
  out[1] = a1 * b1 + a5 * b2 + a9 * b3 + a13 * b4
  out[2] = a2 * b1 + a6 * b2 + a10 * b3 + a14 * b4
  out[3] = a3 * b1 + a7 * b2 + a11 * b3 + a15 * b4
  out[4] = a4 * b1 + a8 * b2 + a12 * b3 + a16 * b4
  b1, b2, b3, b4 = b[5], b[6], b[7], b[8]
  out[5] = a1 * b1 + a5 * b2 + a9 * b3 + a13 * b4
  out[6] = a2 * b1 + a6 * b2 + a10 * b3 + a14 * b4
  out[7] = a3 * b1 + a7 * b2 + a11 * b3 + a15 * b4
  out[8] = a4 * b1 + a8 * b2 + a12 * b3 + a16 * b4
  b1, b2, b3, b4 = b[9], b[10], b[11], b[12]
  out[9] = a1 * b1 + a5 * b2 + a9 * b3 + a13 * b4
  out[10] = a2 * b1 + a6 * b2 + a10 * b3 + a14 * b4
  out[11] = a3 * b1 + a7 * b2 + a11 * b3 + a15 * b4
  out[12] = a4 * b1 + a8 * b2 + a12 * b3 + a16 * b4
  b1, b2, b3, b4 = b[13], b[14], b[15], b[16]
  out[13] = a1 * b1 + a5 * b2 + a9 * b3 + a13 * b4
  out[14] = a2 * b1 + a6 * b2 + a10 * b3 + a14 * b4
  out[15] = a3 * b1 + a7 * b2 + a11 * b3 + a15 * b4
  out[16] = a4 * b1 + a8 * b2 + a12 * b3 + a16 * b4
  return out
end

--- Make `out` a move by x, y, z.
function mat4.translation(out, x, y, z)
  mat4.identity(out)
  out[13], out[14], out[15] = x, y, z
  return out
end

--- Make `out` a stretch by x, y, z along the axes.
function mat4.scaling(out, x, y, z)
  mat4.identity(out)
  out[1], out[6], out[11] = x, y or x, z or x
  return out
end

--- Make `out` a turn of `angle` radians about the X axis. Likewise `rotation_y` and `rotation_z`.
function mat4.rotation_x(out, angle)
  local c, s = cos(angle), sin(angle)
  mat4.identity(out)
  out[6], out[7], out[10], out[11] = c, s, -s, c
  return out
end

--- A turn about the Y axis: positive turns left, seen from above (as yaw does).
function mat4.rotation_y(out, angle)
  local c, s = cos(angle), sin(angle)
  mat4.identity(out)
  out[1], out[3], out[9], out[11] = c, -s, s, c
  return out
end

--- A turn about the Z axis.
function mat4.rotation_z(out, angle)
  local c, s = cos(angle), sin(angle)
  mat4.identity(out)
  out[1], out[2], out[5], out[6] = c, s, -s, c
  return out
end

--- Rotation from a unit quaternion.
function mat4.from_quat(out, x, y, z, w)
  local xx, yy, zz, xy, xz, yz, wx, wy, wz = x * x, y * y, z * z, x * y, x * z, y * z, w * x, w * y, w * z
  out[1], out[2], out[3], out[4] = 1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy), 0
  out[5], out[6], out[7], out[8] = 2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx), 0
  out[9], out[10], out[11], out[12] = 2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy), 0
  out[13], out[14], out[15], out[16] = 0, 0, 0, 1
  return out
end

--- Translation, rotation (a unit quaternion) and scale in one matrix: what a model file's
--- node or a bone has.
function mat4.compose(out, x, y, z, qx, qy, qz, qw, sx, sy, sz)
  mat4.from_quat(out, qx, qy, qz, qw)
  sx = sx or 1; sy = sy or sx; sz = sz or sx
  out[1], out[2], out[3] = out[1] * sx, out[2] * sx, out[3] * sx
  out[5], out[6], out[7] = out[5] * sy, out[6] * sy, out[7] * sy
  out[9], out[10], out[11] = out[9] * sz, out[10] * sz, out[11] * sz
  out[13], out[14], out[15] = x, y, z
  return out
end

--- The shortcut for a thing that stands upright: a position, a yaw and a uniform scale.
--- Anything that can tilt takes an orientation: `mat4.compose`.
function mat4.place(out, x, y, z, yaw, scale)
  local c, s = cos(yaw or 0), sin(yaw or 0)
  scale = scale or 1
  out[1], out[2], out[3], out[4] = c * scale, 0, -s * scale, 0
  out[5], out[6], out[7], out[8] = 0, scale, 0, 0
  out[9], out[10], out[11], out[12] = s * scale, 0, c * scale, 0
  out[13], out[14], out[15], out[16] = x, y, z, 1
  return out
end

--- Perspective projection. `fov_y` is the full vertical angle. Clip space is OpenGL's
--- (z from -1 at `near` to 1 at `far`).
function mat4.perspective(out, fov_y, aspect, near, far)
  local f = 1 / tan(fov_y / 2)
  out[1], out[2], out[3], out[4] = f / aspect, 0, 0, 0
  out[5], out[6], out[7], out[8] = 0, f, 0, 0
  out[9], out[10], out[11], out[12] = 0, 0, (far + near) / (near - far), -1
  out[13], out[14], out[15], out[16] = 0, 0, 2 * far * near / (near - far), 0
  return out
end

--- Make `out` a projection without perspective: the box from left..right, bottom..top, near..far.
function mat4.ortho(out, left, right, bottom, top, near, far)
  out[1], out[2], out[3], out[4] = 2 / (right - left), 0, 0, 0
  out[5], out[6], out[7], out[8] = 0, 2 / (top - bottom), 0, 0
  out[9], out[10], out[11], out[12] = 0, 0, -2 / (far - near), 0
  out[13], out[14], out[15], out[16] = -(right + left) / (right - left), -(top + bottom) / (top - bottom), -(far + near) / (far - near), 1
  return out
end

--- A view matrix: the world as seen from `eye`, looking at `target`. `up` defaults to +Y;
--- looking straight along it falls back to another axis instead of producing NaNs.
function mat4.look_at(out, ex, ey, ez, tx, ty, tz, ux, uy, uz)
  ux, uy, uz = ux or 0, uy or 1, uz or 0
  local fx, fy, fz = vec3.normalize(tx - ex, ty - ey, tz - ez)
  if fx == 0 and fy == 0 and fz == 0 then fz = -1 end
  local sx, sy, sz, length = vec3.normalize(vec3.cross(fx, fy, fz, ux, uy, uz))
  if length < 1e-6 then
    sx, sy, sz = vec3.normalize(vec3.cross(fx, fy, fz, 0, 0, abs(fy) > 0.999 and -1 or 1))
    if abs(fy) > 0.999 then sx, sy, sz = 1, 0, 0 end
  end
  local vx, vy, vz = vec3.cross(sx, sy, sz, fx, fy, fz)
  out[1], out[2], out[3], out[4] = sx, vx, -fx, 0
  out[5], out[6], out[7], out[8] = sy, vy, -fy, 0
  out[9], out[10], out[11], out[12] = sz, vz, -fz, 0
  out[13], out[14], out[15], out[16] = -(sx * ex + sy * ey + sz * ez), -(vx * ex + vy * ey + vz * ez), fx * ex + fy * ey + fz * ez, 1
  return out
end

--- Make `out` the transpose of m (rows and columns swapped). `out` may be m.
function mat4.transpose(out, m)
  local m2, m3, m4, m7, m8, m12 = m[2], m[3], m[4], m[7], m[8], m[12]
  out[1], out[6], out[11], out[16] = m[1], m[6], m[11], m[16]
  out[2], out[3], out[4] = m[5], m[9], m[13]
  out[7], out[8] = m[10], m[14]
  out[12] = m[15]
  out[5], out[9], out[13] = m2, m3, m4
  out[10], out[14] = m7, m8
  out[15] = m12
  return out
end

--- The inverse, or nil when the matrix cannot be inverted (a zero scale).
function mat4.invert(out, m)
  local a00, a01, a02, a03 = m[1], m[2], m[3], m[4]
  local a10, a11, a12, a13 = m[5], m[6], m[7], m[8]
  local a20, a21, a22, a23 = m[9], m[10], m[11], m[12]
  local a30, a31, a32, a33 = m[13], m[14], m[15], m[16]
  local b00, b01, b02 = a00 * a11 - a01 * a10, a00 * a12 - a02 * a10, a00 * a13 - a03 * a10
  local b03, b04, b05 = a01 * a12 - a02 * a11, a01 * a13 - a03 * a11, a02 * a13 - a03 * a12
  local b06, b07, b08 = a20 * a31 - a21 * a30, a20 * a32 - a22 * a30, a20 * a33 - a23 * a30
  local b09, b10, b11 = a21 * a32 - a22 * a31, a21 * a33 - a23 * a31, a22 * a33 - a23 * a32
  local det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06
  if abs(det) < 1e-15 then return nil end
  det = 1 / det
  out[1] = (a11 * b11 - a12 * b10 + a13 * b09) * det
  out[2] = (a02 * b10 - a01 * b11 - a03 * b09) * det
  out[3] = (a31 * b05 - a32 * b04 + a33 * b03) * det
  out[4] = (a22 * b04 - a21 * b05 - a23 * b03) * det
  out[5] = (a12 * b08 - a10 * b11 - a13 * b07) * det
  out[6] = (a00 * b11 - a02 * b08 + a03 * b07) * det
  out[7] = (a32 * b02 - a30 * b05 - a33 * b01) * det
  out[8] = (a20 * b05 - a22 * b02 + a23 * b01) * det
  out[9] = (a10 * b10 - a11 * b08 + a13 * b06) * det
  out[10] = (a01 * b08 - a00 * b10 - a03 * b06) * det
  out[11] = (a30 * b04 - a31 * b02 + a33 * b00) * det
  out[12] = (a21 * b02 - a20 * b04 - a23 * b00) * det
  out[13] = (a11 * b07 - a10 * b09 - a12 * b06) * det
  out[14] = (a00 * b09 - a01 * b07 + a02 * b06) * det
  out[15] = (a31 * b01 - a30 * b03 - a32 * b00) * det
  out[16] = (a20 * b03 - a21 * b01 + a22 * b00) * det
  return out
end

--- Move a point through a matrix (rotation, scale and translation).
function mat4.transform_point(m, x, y, z)
  return m[1] * x + m[5] * y + m[9] * z + m[13], m[2] * x + m[6] * y + m[10] * z + m[14], m[3] * x + m[7] * y + m[11] * z + m[15]
end

--- Move a direction through a matrix (no translation).
function mat4.transform_direction(m, x, y, z)
  return m[1] * x + m[5] * y + m[9] * z, m[2] * x + m[6] * y + m[10] * z, m[3] * x + m[7] * y + m[11] * z
end

--- Project a point with a view-projection matrix: normalised device coordinates (each -1
--- to 1 inside the view) and w. w <= 0 means the point is behind the eye, and then the
--- coordinates are not divided and mean nothing.
function mat4.project(m, x, y, z)
  local cx = m[1] * x + m[5] * y + m[9] * z + m[13]
  local cy = m[2] * x + m[6] * y + m[10] * z + m[14]
  local cz = m[3] * x + m[7] * y + m[11] * z + m[15]
  local cw = m[4] * x + m[8] * y + m[12] * z + m[16]
  if cw <= 0 then return cx, cy, cz, cw end
  return cx / cw, cy / cw, cz / cw, cw
end

-- -- quaternions (x, y, z, w) ----------------------------------------------------------------

--- The rotation that turns nothing: x, y, z, w.
function quat.identity() return 0, 0, 0, 1 end

--- A turn of `angle` radians about an axis (any length): x, y, z, w.
function quat.from_axis_angle(ax, ay, az, angle)
  local nx, ny, nz = vec3.normalize(ax, ay, az)
  local s = sin(angle / 2)
  return nx * s, ny * s, nz * s, cos(angle / 2)
end

--- The orientation of something with this yaw, then pitch, then roll (the camera order).
function quat.from_euler(yaw, pitch, roll)
  local cy, sy = cos((yaw or 0) / 2), sin((yaw or 0) / 2)
  local cp, sp = cos((pitch or 0) / 2), sin((pitch or 0) / 2)
  local cr, sr = cos((roll or 0) / 2), sin((roll or 0) / 2)
  -- q = qy * qx * qz
  return cy * sp * cr + sy * cp * sr, sy * cp * cr - cy * sp * sr, cy * cp * sr - sy * sp * cr, cy * cp * cr + sy * sp * sr
end

--- a * b: rotate by b first, then by a.
function quat.multiply(ax, ay, az, aw, bx, by, bz, bw)
  return aw * bx + ax * bw + ay * bz - az * by,
    aw * by - ax * bz + ay * bw + az * bx,
    aw * bz + ax * by - ay * bx + az * bw,
    aw * bw - ax * bx - ay * by - az * bz
end

--- The opposite turn (for a unit quaternion): x, y, z, w.
function quat.conjugate(x, y, z, w) return -x, -y, -z, w end

function quat.normalize(x, y, z, w)
  local length = sqrt(x * x + y * y + z * z + w * w)
  if length < 1e-12 then return 0, 0, 0, 1 end
  return x / length, y / length, z / length, w / length
end

--- Rotate a vector by a unit quaternion.
function quat.rotate(qx, qy, qz, qw, x, y, z)
  local tx, ty, tz = 2 * (qy * z - qz * y), 2 * (qz * x - qx * z), 2 * (qx * y - qy * x)
  return x + qw * tx + (qy * tz - qz * ty), y + qw * ty + (qz * tx - qx * tz), z + qw * tz + (qx * ty - qy * tx)
end

--- The orientation that looks along a direction with +Y as up (no roll).
function quat.look(x, y, z)
  local yaw, pitch = math3d.yaw_pitch(x, y, z)
  return quat.from_euler(yaw, pitch, 0)
end

--- The yaw, pitch and roll of an orientation: the inverse of `quat.from_euler`. Looking
--- straight up or down, yaw and roll are the same turn; roll is then reported as 0.
function quat.to_euler(x, y, z, w)
  -- forward is -Z rotated; pitch is its elevation
  local fx, fy, fz = quat.rotate(x, y, z, w, 0, 0, -1)
  local yaw, pitch = math3d.yaw_pitch(fx, fy, fz)
  if abs(fy) > 0.99999 then
    -- yaw is free: take it from where "right" points
    local rx, _, rz = quat.rotate(x, y, z, w, 1, 0, 0)
    return atan2(-rz, rx), pitch, 0
  end
  -- roll: how far "right" has tipped out of the horizontal plane, about the forward axis
  local rx, ry, rz = quat.rotate(x, y, z, w, 1, 0, 0)
  local hx, _, hz = cos(yaw), 0, -sin(yaw)                 -- the level right for this yaw
  local ux, uy, uz = vec3.cross(hx, 0, hz, fx, fy, fz)     -- the level up for this view
  return yaw, pitch, atan2(rx * ux + ry * uy + rz * uz, rx * hx + rz * hz)
end

--- Blend two orientations the short way round. t = 0 is a, t = 1 is b.
function quat.slerp(ax, ay, az, aw, bx, by, bz, bw, t)
  local d = ax * bx + ay * by + az * bz + aw * bw
  if d < 0 then bx, by, bz, bw, d = -bx, -by, -bz, -bw, -d end
  if d > 0.9995 then
    return quat.normalize(ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t, aw + (bw - aw) * t)
  end
  local theta = acos(d)
  local sa, sb = sin((1 - t) * theta) / sin(theta), sin(t * theta) / sin(theta)
  return ax * sa + bx * sb, ay * sa + by * sb, az * sa + bz * sb, aw * sa + bw * sb
end

return math3d
