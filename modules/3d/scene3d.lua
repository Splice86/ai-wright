-- scene3d: one frame of a 3D world, as data.
--
-- The game does not draw. Each frame it says what is in view: meshes at places, sprites
-- that face the camera, lights, and the sky they sit under. A renderer
-- (`modules.3d.render3d`) draws that list; a test reads the same list with no window and
-- no GPU and asserts what the player would have seen.
--
--   local Scene3D = require("modules.3d.scene3d")
--   local scene = Scene3D.new()
--   scene:set_environment({
--     sun = { direction = { -0.4, -1, -0.3 }, color = { 1.0, 0.95, 0.85 }, shadows = true },
--     ambient = { 0.20, 0.22, 0.28 },
--     fog = { color = { 0.5, 0.6, 0.7 }, near = 20, far = 90,
--             base = 0, thins = 0.15 },      -- optional: thickest at and below `base`, thinning above it
--     sky = { top = { 0.25, 0.45, 0.8 }, horizon = { 0.7, 0.8, 0.9 } },
--   })
--
--   -- every frame
--   scene:clear()
--   scene:set_camera(camera)                                   -- a modules.3d.camera3d
--   scene:mesh("level:brick", 0, 0, 0)                         -- a registered mesh, at a place
--   scene:mesh("crate", 4, 0, -2, { yaw = 0.3, scale = 1.5, tint = { 1, 0.8, 0.8 }, radius = 1.2 })
--   scene:mesh("ship", x, y, z, { rotation = { qx, qy, qz, qw } })   -- anything that tilts
--   scene:billboard("grunt", x, y, z, 1.0, 1.8, { frame = anim:frame() })     -- a sprite standing at x, y, z
--   scene:light(x, y, z, 1, 0.6, 0.2, 6)                       -- colour, radius in metres
--   scene:light(x, y, z, 1.4, 0.9, 0.5, 10, { shadow = true }) -- a torch: it casts shadows
--   scene:viewmodel("blaster", 0.25, -0.22, -0.5)              -- held in front of the eye
--   scene:line(ax, ay, az, bx, by, bz, 1, 0, 0)                -- debug
--
--   renderer:draw(scene, x, y, width, height)
--
--   -- and in a test
--   t.eq(scene:count("billboard"), 3)
--   t.ok(scene:find("boss").visible)
--
-- Names like "level:brick" and "grunt" are ids the renderer was given meshes and textures
-- for; the scene only carries them. Positions are metres, Y up (`modules.3d.math3d`).
--
-- `radius` is the size of a sphere around the item: with it, `scene:cull()` marks what the
-- camera cannot see and the renderer skips it. Without it the item is always drawn (right
-- for a whole level, wrong for a thousand props).
--
-- Items are reused from frame to frame, so a steady scene allocates nothing; do not keep a
-- reference to an item past the next `clear()`.
--
-- Boundaries: pure Lua, no LÖVE. It never draws and knows nothing about what an id means.
local math3d = require("modules.3d.math3d")
local mat4, quat, vec3 = math3d.mat4, math3d.quat, math3d.vec3

local Scene3D = {}
Scene3D.__index = Scene3D

local sqrt = math.sqrt
local KINDS = { "mesh", "billboard", "light", "line", "viewmodel" }

local function default_environment()
  return {
    sun = { direction = { -0.4, -1.0, -0.3 }, color = { 1.0, 0.96, 0.88 }, shadows = true },
    ambient = { 0.22, 0.24, 0.30 },
    fog = false,
    sky = { top = { 0.22, 0.42, 0.78 }, horizon = { 0.70, 0.80, 0.92 } },
  }
end

function Scene3D.new()
  local self = setmetatable({ env = default_environment(), items = {}, counts = {}, camera = nil, culled = 0 }, Scene3D)
  for _, kind in ipairs(KINDS) do self.items[kind], self.counts[kind] = {}, 0 end
  return self
end

--- Change the light, fog and sky. Only the keys given are replaced: `sun`, `ambient`,
--- `fog` (false for none), `sky`. It stays until changed; `clear()` does not reset it.
function Scene3D:set_environment(env)
  for key, value in pairs(env or {}) do self.env[key] = value end
  return self
end

--- Forget this frame's items. The environment and the camera stay.
function Scene3D:clear()
  for _, kind in ipairs(KINDS) do self.counts[kind] = 0 end
  self.culled = 0
  return self
end

--- The eye this frame is seen from (`modules.3d.camera3d`).
function Scene3D:set_camera(camera)
  self.camera = camera
  return self
end

local function take(self, kind)
  local list, n = self.items[kind], self.counts[kind] + 1
  local item = list[n]
  if not item then
    item = { kind = kind }
    list[n] = item
  end
  self.counts[kind] = n
  item.visible, item.id = true, nil
  return item
end

local function set_tint(item, tint)
  if tint then item.r, item.g, item.b, item.a = tint[1], tint[2], tint[3], tint[4] or 1
  else item.r, item.g, item.b, item.a = 1, 1, 1, 1 end
end

local function place(item, x, y, z, opts)
  local m = item.matrix
  if not m then m = mat4.new(); item.matrix = m end
  if opts and opts.matrix then
    mat4.copy(m, opts.matrix)
  elseif opts and opts.rotation then
    local q, s = opts.rotation, opts.scale
    if type(s) == "table" then mat4.compose(m, x, y, z, q[1], q[2], q[3], q[4], s[1], s[2], s[3])
    else mat4.compose(m, x, y, z, q[1], q[2], q[3], q[4], s or 1) end
  elseif opts and type(opts.scale) == "table" then
    local qx, qy, qz, qw = quat.from_euler(opts.yaw or 0, 0, 0)
    mat4.compose(m, x, y, z, qx, qy, qz, qw, opts.scale[1], opts.scale[2], opts.scale[3])
  else
    mat4.place(m, x, y, z, opts and opts.yaw or 0, opts and opts.scale or 1)
  end
end

--- A mesh at a place. For a model with moving parts, `pose` is its node matrices at this
--- moment (`Gltf.pose(model, "walk", time, pose)`). opts: `yaw` (upright things), or `rotation = { qx, qy, qz, qw }`, or
--- a whole `matrix`; `scale` (a number, or { sx, sy, sz }); `tint = { r, g, b, a }`;
--- `radius` (for culling) and `center = { x, y, z }` (the middle of what it draws, when
--- that is not where it is placed); `shadow = false` (do not cast one); `emissive` (0..1: how much
--- it ignores the lighting); `id` (to find it again). Returns the item.
function Scene3D:mesh(mesh, x, y, z, opts)
  local item = take(self, "mesh")
  item.mesh, item.x, item.y, item.z = mesh, x or 0, y or 0, z or 0
  place(item, item.x, item.y, item.z, opts)
  set_tint(item, opts and opts.tint)
  item.radius = opts and opts.radius or nil
  -- where the mesh really is, when that is not its origin (terrain built in world coordinates)
  local center = opts and opts.center
  if center then item.cx, item.cy, item.cz = center[1], center[2], center[3] else item.cx, item.cy, item.cz = item.x, item.y, item.z end
  item.shadow = not (opts and opts.shadow == false)
  item.emissive = opts and opts.emissive or 0
  item.pose = opts and opts.pose or nil               -- a model's node matrices at this moment (modules.3d.gltf)
  item.id = opts and opts.id or nil
  return item
end

--- A sprite that turns to face the camera: a monster, a pickup, a tree, a puff of smoke.
--- x, y, z is where it stands (the middle of its bottom edge); w and h are its size in
--- metres. opts: `frame` (a frame of the texture's sprite sheet, as `modules.core.anim`
--- gives it; the renderer knows the sheets), or `uv = { u0, v0, u1, v1 }` for a part of
--- the texture chosen by hand;
--- `anchor = "center"` (x, y, z is its middle); `upright = false` (tilt with the camera
--- too, as a particle does); `tint`; `blend = true` (soft edges, drawn back to front;
--- otherwise pixels are either there or not, which is what pixel art wants); `emissive`;
--- `shadow = false` (do not cast one); `id`. Returns the item.
function Scene3D:billboard(texture, x, y, z, w, h, opts)
  local item = take(self, "billboard")
  item.texture, item.x, item.y, item.z, item.w, item.h = texture, x, y, z, w or 1, h or 1
  local uv = opts and opts.uv
  if uv then item.u0, item.v0, item.u1, item.v1 = uv[1], uv[2], uv[3], uv[4]
  else item.u0, item.v0, item.u1, item.v1 = 0, 0, 1, 1 end
  item.frame = opts and opts.frame or nil
  item.anchor = opts and opts.anchor or "bottom"
  item.upright = not (opts and opts.upright == false)
  item.blend = opts and opts.blend == true or false
  item.emissive = opts and opts.emissive or 0
  set_tint(item, opts and opts.tint)
  item.radius = (item.w > item.h and item.w or item.h)
  item.shadow = not (opts and opts.shadow == false)
  item.id = opts and opts.id or nil
  return item
end

--- A point light: position, colour (may be brighter than 1) and how far it reaches.
--- opts.shadow = true makes it cast shadows: a torch, a lamp, a fire. The renderer gives
--- shadows to two such lights a frame (the nearest), because each costs six views of the
--- scene around it.
function Scene3D:light(x, y, z, r, g, b, radius, opts)
  local item = take(self, "light")
  item.x, item.y, item.z, item.r, item.g, item.b, item.radius = x, y, z, r or 1, g or 1, b or 1, radius or 8
  item.shadow = opts and opts.shadow == true or false
  return item
end

--- A line between two points, drawn over everything: for debugging.
function Scene3D:line(ax, ay, az, bx, by, bz, r, g, b, a)
  local item = take(self, "line")
  item.ax, item.ay, item.az, item.bx, item.by, item.bz = ax, ay, az, bx, by, bz
  item.r, item.g, item.b, item.a = r or 1, g or 1, b or 1, a or 1
  return item
end

--- A mesh held in front of the eye: a weapon, a tool, hands. x, y, z are in *view* space
--- (x right, y up, -z ahead, metres), so it stays put as the camera turns. It is drawn
--- last and never pokes through walls. opts as for `mesh`, plus `fov` (radians) to draw it
--- with its own lens.
function Scene3D:viewmodel(mesh, x, y, z, opts)
  local item = take(self, "viewmodel")
  item.mesh, item.x, item.y, item.z = mesh, x or 0, y or 0, z or 0
  place(item, item.x, item.y, item.z, opts)
  set_tint(item, opts and opts.tint)
  item.emissive = opts and opts.emissive or 0
  item.fov = opts and opts.fov or nil
  item.cx, item.cy, item.cz = 0, 0, 0
  item.id = opts and opts.id or nil
  return item
end

--- How many items of a kind this frame has: "mesh", "billboard", "light", "line", "viewmodel".
function Scene3D:count(kind)
  return self.counts[kind] or 0
end

--- The items of a kind and how many are in use: `for i = 1, n do local item = list[i] ...`.
--- The list may be longer than n (old items kept for reuse).
function Scene3D:list(kind)
  return self.items[kind], self.counts[kind]
end

--- The item given this `id` this frame, or nil.
function Scene3D:find(id)
  for _, kind in ipairs(KINDS) do
    local list = self.items[kind]
    for index = 1, self.counts[kind] do
      if list[index].id == id then return list[index] end
    end
  end
  return nil
end

--- Mark what the camera cannot see (`item.visible = false`) for meshes and billboards that
--- gave a `radius`. Returns how many were culled. The renderer calls this.
function Scene3D:cull()
  local camera = self.camera
  self.culled = 0
  if not camera then return 0 end
  for _, kind in ipairs({ "mesh", "billboard" }) do
    local list = self.items[kind]
    for index = 1, self.counts[kind] do
      local item = list[index]
      if item.radius then
        if kind == "mesh" then
          item.visible = camera:sees_sphere(item.cx, item.cy, item.cz, item.radius)
        else
          local y = item.y
          if item.anchor == "bottom" then y = y + item.h / 2 end
          item.visible = camera:sees_sphere(item.x, y, item.z, item.radius)
        end
        if not item.visible then self.culled = self.culled + 1 end
      else
        item.visible = true
      end
    end
  end
  return self.culled
end

--- The model matrix that stands a billboard's unit quad (x from -0.5 to 0.5, y from 0 to
--- 1) in the world facing the camera. Written into `out` (16 numbers). Pass `face_x,
--- face_z` to make an upright one face along another horizontal direction instead (the
--- renderer does, to cast its shadow from the sun).
function Scene3D:billboard_matrix(item, out, face_x, face_z)
  local camera = self.camera
  local rx, ry, rz, ux, uy, uz
  if face_x then
    -- right is the facing direction turned a quarter turn: looking along -Z, right is +X
    rx, ry, rz, ux, uy, uz = -face_z, 0, face_x, 0, 1, 0
    local length = sqrt(rx * rx + rz * rz)
    if length < 1e-6 then rx, rz = 1, 0 else rx, rz = rx / length, rz / length end
  elseif item.upright then
    rx, ry, rz = camera:right()
    local length = sqrt(rx * rx + rz * rz)
    if length < 1e-6 then rx, rz = 1, 0 else rx, rz = rx / length, rz / length end
    ry, ux, uy, uz = 0, 0, 1, 0
  else
    rx, ry, rz = camera:right()
    ux, uy, uz = camera:up()
  end
  local nx, ny, nz = vec3.cross(rx, ry, rz, ux, uy, uz)
  local w, h = item.w, item.h
  local x, y, z = item.x, item.y, item.z
  if item.anchor == "center" then x, y, z = x - ux * h / 2, y - uy * h / 2, z - uz * h / 2 end
  out[1], out[2], out[3], out[4] = rx * w, ry * w, rz * w, 0
  out[5], out[6], out[7], out[8] = ux * h, uy * h, uz * h, 0
  out[9], out[10], out[11], out[12] = nx, ny, nz, 0
  out[13], out[14], out[15], out[16] = x, y, z, 1
  return out
end

--- Up to `limit` lights, the ones that matter most at a point (usually the camera): those
--- whose reach comes nearest. Written into `out` as items; returns how many.
function Scene3D:nearest_lights(x, y, z, limit, out)
  local list, n = self.items.light, self.counts.light
  local count = 0
  for index = 1, n do
    local light = list[index]
    local dx, dy, dz = light.x - x, light.y - y, light.z - z
    light.score = sqrt(dx * dx + dy * dy + dz * dz) - light.radius
    -- insert in order of score; ties keep the order they were added
    local at = count + 1
    while at > 1 and out[at - 1].score > light.score do at = at - 1 end
    if at <= limit then
      for move = (count < limit and count or limit - 1), at, -1 do out[move + 1] = out[move] end
      out[at] = light
      if count < limit then count = count + 1 end
    end
  end
  for index = count + 1, #out do out[index] = nil end
  return count
end

--- Billboards drawn with `blend`, furthest first, written into `out`; returns how many.
function Scene3D:blended_back_to_front(out)
  local camera, list, n = self.camera, self.items.billboard, self.counts.billboard
  local count = 0
  for index = 1, n do
    local item = list[index]
    if item.blend and item.visible then
      local dx, dy, dz = item.x - camera.x, item.y - camera.y, item.z - camera.z
      item.distance2 = dx * dx + dy * dy + dz * dz
      count = count + 1
      out[count] = item
      local at = count
      while at > 1 and out[at - 1].distance2 < item.distance2 do
        out[at] = out[at - 1]
        at = at - 1
      end
      out[at] = item
    end
  end
  for index = count + 1, #out do out[index] = nil end
  return count
end

--- { mesh =, billboard =, light =, line =, viewmodel =, culled = }
function Scene3D:stats()
  return {
    mesh = self.counts.mesh, billboard = self.counts.billboard, light = self.counts.light,
    line = self.counts.line, viewmodel = self.counts.viewmodel, culled = self.culled,
  }
end

return Scene3D
