-- camera3d: where the eye is and what it can see, as arithmetic. It never draws.
--
--   local Camera3D = require("modules.3d.camera3d")
--   local camera = Camera3D.new({ fov = math.rad(75), near = 0.05, far = 300 })
--   camera:set_viewport(width, height)
--
--   -- first person: keep yaw and pitch as the state, hand them over each frame
--   camera:set_position(eye_x, eye_y, eye_z)
--   camera:set_angles(yaw, pitch)
--
--   -- anything that can tilt or roll: an orientation (`math3d.quat`)
--   camera:set_rotation(qx, qy, qz, qw)
--
--   -- third person, a model viewer, a top-down view
--   camera:orbit(target_x, target_y, target_z, distance, yaw, pitch)
--   camera:look_at(x, y, z)
--
--   local sx, sy = camera:to_screen(x, y, z)            -- nil when behind the eye
--   local ox, oy, oz, dx, dy, dz = camera:ray(mouse_x, mouse_y)   -- picking
--   if camera:sees_sphere(x, y, z, radius) then ... end -- culling
--   renderer and shaders read camera:view(), camera:projection(), camera:view_projection()
--
-- The orientation is a unit quaternion (`qx, qy, qz, qw`); `set_angles` and `orbit` are
-- conveniences that set it. Conventions are `modules.3d.math3d`'s: Y up, -Z forward,
-- metres, radians.
--
-- `projection = "ortho"` with `size` (the height of the view in world units) gives an
-- orthographic camera, for isometric and top-down games.
--
-- Change the camera through its methods. The matrices are worked out once after a change
-- and reused, so a camera that did not move costs nothing. The fields (`x, y, z`,
-- `qx..qw`, `fov`, `near`, `far`) are there to read; if you write one directly, call
-- `camera:touch()`.
--
-- Boundaries: pure Lua, no LÖVE. `camera:snapshot()` is plain data and
-- `Camera3D.new(snapshot)` rebuilds the same camera, which is how it survives a reload.
local math3d = require("modules.3d.math3d")
local vec3, mat4, quat = math3d.vec3, math3d.mat4, math3d.quat

local Camera3D = {}
Camera3D.__index = Camera3D

local tan, sqrt, abs = math.tan, math.sqrt, math.abs

--- opts: x, y, z; qx, qy, qz, qw or yaw, pitch, roll; fov (vertical, radians, default 70
--- degrees), near (0.05), far (500); projection ("perspective" | "ortho") and size (ortho
--- height in world units); viewport_x, viewport_y, width, height.
function Camera3D.new(opts)
  opts = opts or {}
  local self = setmetatable({
    x = opts.x or 0, y = opts.y or 0, z = opts.z or 0,
    qx = opts.qx or 0, qy = opts.qy or 0, qz = opts.qz or 0, qw = opts.qw or 1,
    fov = opts.fov or math.rad(70), near = opts.near or 0.05, far = opts.far or 500,
    projection_kind = opts.projection or opts.projection_kind or "perspective", size = opts.size or 10,
    viewport_x = opts.viewport_x or 0, viewport_y = opts.viewport_y or 0,
    width = opts.width or 1280, height = opts.height or 720,
    dirty = true,
    m_view = mat4.new(), m_projection = mat4.new(), m_view_projection = mat4.new(), planes = {},
  }, Camera3D)
  if opts.yaw or opts.pitch or opts.roll then self:set_angles(opts.yaw or 0, opts.pitch or 0, opts.roll or 0) end
  return self
end

--- Plain data that `Camera3D.new` turns back into this camera.
function Camera3D:snapshot()
  return {
    x = self.x, y = self.y, z = self.z, qx = self.qx, qy = self.qy, qz = self.qz, qw = self.qw,
    fov = self.fov, near = self.near, far = self.far, projection = self.projection_kind, size = self.size,
    viewport_x = self.viewport_x, viewport_y = self.viewport_y, width = self.width, height = self.height,
  }
end

--- Say that a field was written directly.
function Camera3D:touch()
  self.dirty = true
  return self
end

function Camera3D:set_position(x, y, z)
  self.x, self.y, self.z, self.dirty = x, y, z, true
  return self
end

function Camera3D:set_rotation(qx, qy, qz, qw)
  self.qx, self.qy, self.qz, self.qw = quat.normalize(qx, qy, qz, qw)
  self.dirty = true
  return self
end

--- Orientation from angles: yaw (left is positive), pitch (up is positive), roll.
function Camera3D:set_angles(yaw, pitch, roll)
  self.qx, self.qy, self.qz, self.qw = quat.from_euler(yaw or 0, pitch or 0, roll or 0)
  self.dirty = true
  return self
end

--- yaw, pitch, roll of the current orientation.
function Camera3D:angles()
  return quat.to_euler(self.qx, self.qy, self.qz, self.qw)
end

--- Turn to face a point, keeping the horizon level.
function Camera3D:look_at(x, y, z)
  self.qx, self.qy, self.qz, self.qw = quat.look(x - self.x, y - self.y, z - self.z)
  self.dirty = true
  return self
end

--- Sit `distance` away from a target and look at it. Yaw 0 looks along -Z at the target
--- (the camera is on its +Z side); positive pitch raises the camera above it.
function Camera3D:orbit(tx, ty, tz, distance, yaw, pitch)
  self:set_angles(yaw or 0, -(pitch or 0), 0)
  local fx, fy, fz = self:forward()
  self.x, self.y, self.z = tx - fx * distance, ty - fy * distance, tz - fz * distance
  self.dirty = true
  return self
end

--- The part of the window this camera fills, in pixels: (width, height) or (x, y, width, height).
function Camera3D:set_viewport(a, b, c, d)
  if c then self.viewport_x, self.viewport_y, self.width, self.height = a, b, c, d
  else self.viewport_x, self.viewport_y, self.width, self.height = 0, 0, a, b end
  self.dirty = true
  return self
end

--- fov is the full vertical angle in radians.
function Camera3D:set_lens(fov, near, far)
  self.fov, self.near, self.far = fov or self.fov, near or self.near, far or self.far
  self.dirty = true
  return self
end

--- The directions the camera faces, as unit vectors in the world: forward, right and up.
function Camera3D:forward() return quat.rotate(self.qx, self.qy, self.qz, self.qw, 0, 0, -1) end
function Camera3D:right() return quat.rotate(self.qx, self.qy, self.qz, self.qw, 1, 0, 0) end
function Camera3D:up() return quat.rotate(self.qx, self.qy, self.qz, self.qw, 0, 1, 0) end

local function refresh(self)
  if not self.dirty then return end
  self.dirty = false
  local rx, ry, rz = self:right()
  local ux, uy, uz = self:up()
  local fx, fy, fz = self:forward()
  local x, y, z = self.x, self.y, self.z
  local v = self.m_view
  v[1], v[2], v[3], v[4] = rx, ux, -fx, 0
  v[5], v[6], v[7], v[8] = ry, uy, -fy, 0
  v[9], v[10], v[11], v[12] = rz, uz, -fz, 0
  v[13], v[14], v[15], v[16] = -(rx * x + ry * y + rz * z), -(ux * x + uy * y + uz * z), fx * x + fy * y + fz * z, 1
  local aspect = self.width / (self.height > 0 and self.height or 1)
  if self.projection_kind == "ortho" then
    local half = self.size / 2
    mat4.ortho(self.m_projection, -half * aspect, half * aspect, -half, half, self.near, self.far)
  else
    mat4.perspective(self.m_projection, self.fov, aspect, self.near, self.far)
  end
  local m = mat4.multiply(self.m_view_projection, self.m_projection, v)
  -- Six planes from the rows of the matrix: a point is inside when n.p + d >= 0 for all.
  local planes = self.planes
  local function plane(index, a, b, c, d)
    local length = sqrt(a * a + b * b + c * c)
    if length < 1e-12 then length = 1 end
    planes[index], planes[index + 1], planes[index + 2], planes[index + 3] = a / length, b / length, c / length, d / length
  end
  plane(1, m[4] + m[1], m[8] + m[5], m[12] + m[9], m[16] + m[13])       -- left
  plane(5, m[4] - m[1], m[8] - m[5], m[12] - m[9], m[16] - m[13])       -- right
  plane(9, m[4] + m[2], m[8] + m[6], m[12] + m[10], m[16] + m[14])      -- bottom
  plane(13, m[4] - m[2], m[8] - m[6], m[12] - m[10], m[16] - m[14])     -- top
  plane(17, m[4] + m[3], m[8] + m[7], m[12] + m[11], m[16] + m[15])     -- near
  plane(21, m[4] - m[3], m[8] - m[7], m[12] - m[11], m[16] - m[15])     -- far
end

--- World to eye space. The tables these three return belong to the camera: read, do not keep.
function Camera3D:view() refresh(self); return self.m_view end
function Camera3D:projection() refresh(self); return self.m_projection end
function Camera3D:view_projection() refresh(self); return self.m_view_projection end

--- The six planes of the view as 24 numbers (nx, ny, nz, d each; inside is n.p + d >= 0):
--- left, right, bottom, top, near, far.
function Camera3D:frustum() refresh(self); return self.planes end

function Camera3D:sees_sphere(x, y, z, radius)
  refresh(self)
  local planes = self.planes
  for index = 1, 21, 4 do
    if planes[index] * x + planes[index + 1] * y + planes[index + 2] * z + planes[index + 3] < -radius then return false end
  end
  return true
end

--- Can any of this box be in view? (It may say yes for a box just outside a corner of the view.)
function Camera3D:sees_box(min_x, min_y, min_z, max_x, max_y, max_z)
  refresh(self)
  local planes = self.planes
  for index = 1, 21, 4 do
    local nx, ny, nz = planes[index], planes[index + 1], planes[index + 2]
    -- the corner furthest along the plane's normal
    local d = nx * (nx >= 0 and max_x or min_x) + ny * (ny >= 0 and max_y or min_y) + nz * (nz >= 0 and max_z or min_z)
    if d + planes[index + 3] < 0 then return false end
  end
  return true
end

--- Where a world point lands in the window: x, y in pixels, then depth (-1 near .. 1 far)
--- and the distance in front of the eye. nil when the point is behind the eye.
function Camera3D:to_screen(x, y, z)
  refresh(self)
  local nx, ny, nz, w = mat4.project(self.m_view_projection, x, y, z)
  if w <= 0 then return nil end
  return self.viewport_x + (nx * 0.5 + 0.5) * self.width, self.viewport_y + (0.5 - ny * 0.5) * self.height, nz, w
end

--- The ray under a pixel: origin, then a unit direction. Use it with
--- `collide3d` (`world:ray`) or `Collide3D.ray_box` to find what the pointer is on.
function Camera3D:ray(screen_x, screen_y)
  local nx = ((screen_x - self.viewport_x) / self.width) * 2 - 1
  local ny = 1 - ((screen_y - self.viewport_y) / self.height) * 2
  local aspect = self.width / (self.height > 0 and self.height or 1)
  local rx, ry, rz = self:right()
  local ux, uy, uz = self:up()
  local fx, fy, fz = self:forward()
  if self.projection_kind == "ortho" then
    local half = self.size / 2
    local ox, oy = nx * half * aspect, ny * half
    return self.x + rx * ox + ux * oy, self.y + ry * ox + uy * oy, self.z + rz * ox + uz * oy, fx, fy, fz
  end
  local t = tan(self.fov / 2)
  local sx, sy = nx * t * aspect, ny * t
  local dx, dy, dz = vec3.normalize(fx + rx * sx + ux * sy, fy + ry * sx + uy * sy, fz + rz * sx + uz * sy)
  return self.x, self.y, self.z, dx, dy, dz
end

return Camera3D
