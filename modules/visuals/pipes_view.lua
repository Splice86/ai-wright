-- pipes_view: the pipes simulation as a 3D scene.
--
--   PipesView.install(renderer)                    -- once per renderer: the two shapes
--   PipesView.environment(scene)                   -- once: the light and the dark
--   PipesView.frame(scene, camera, sim, colors, seconds, jitter, look)   -- each frame
--       jitter: rules.jitter (optional). look: { fade, glow, zoom, move }, all optional:
--         fade  seconds a pipe takes to fade out (0 or nil: it never does); the sim should `expire` the same time.
--               The fade is real transparency (tint alpha, items drawn far to near so they blend properly).
--         glow  how much the pipes ignore the lighting (the bloom pass is the host's)
--         zoom  0..1, how far the camera dives in and out; move 0..1, how much it wanders and orbits; roll 0..1 camera roll
--         thickness  pipe radius multiplier; joint "sphere" | "cube" | "none"
--         color "classic" (the content colours) | "palette" (one palette colour per pipe) | "flow" (palette along the pipe's age);
--               palette (name), hue (0..1 offset)
--         pulse 0..1: pipes swell where the kick history (hist, 4 s) and the waveform (wave) are high; snap 0..1 swells all
--         hist, wave: the heard.hist / heard.wave arrays (optional)
--
-- A run of pipe is one cylinder, a bend or end one ball, both placed from the sim's cells.
-- This reads the simulation and changes nothing in it.
--
-- Boundaries: presentation. Needs modules.3d; calls no love.* itself (the renderer does).
local MeshGen = require("modules.3d.meshgen")
local Palette = require("modules.fx.palette")

local PipesView = {}
local REST = { shift = 0, x = 0, y = 0, flicker = 1 }
local PIPE_RADIUS, BALL_RADIUS = 0.2, 0.3
local cos, sin, acos, sqrt, pi = math.cos, math.sin, math.acos, math.sqrt, math.pi
local floor, abs, max = math.floor, math.abs, math.max

function PipesView.install(renderer)
  local rod = MeshGen.new()
  rod:color(1, 1, 1)
  rod:cylinder(0, 0, 0, 1, 1, { segments = 20 })
  renderer:set_mesh("pipes:rod", rod)
  local ball = MeshGen.new()
  ball:color(1, 1, 1)
  ball:sphere(0, 0, 0, 1, { segments = 16 })
  renderer:set_mesh("pipes:ball", ball)
  local cube = MeshGen.new()
  cube:color(1, 1, 1)
  cube:box(-1, -1, -1, 1, 1, 1)
  renderer:set_mesh("pipes:cube", cube)
end

local SKY = { top = { 0, 0, 0 }, horizon = { 0, 0, 0 } }

--- The sky is the backdrop colour (`rules.backdrop`): the horizon is the colour, the top darker.
function PipesView.sky(scene, bg)
  local top, horizon = SKY.top, SKY.horizon
  horizon[1], horizon[2], horizon[3] = bg[1], bg[2], bg[3]
  top[1], top[2], top[3] = bg[1] * 0.45, bg[2] * 0.45, bg[3] * 0.45
  scene:set_environment({ sky = SKY })
end

function PipesView.environment(scene)
  scene:set_environment({
    sun = { direction = { -0.5, -0.8, -0.35 }, color = { 1.0, 0.97, 0.9 }, shadows = false },
    ambient = { 0.32, 0.34, 0.40 },
    fog = false,
    sky = { top = { 0.0, 0.0, 0.02 }, horizon = { 0.02, 0.02, 0.06 } },
  })
end

--- Where the camera is at `seconds`: it dives in and out of the cube and wanders round it, slowly.
function PipesView.orbit(camera, size, seconds, jitter, look)
  local j = jitter or REST
  look = look or {}
  local zoom, move = look.zoom or 0, look.move or 0
  local far, near = size * 1.65, size * 0.45
  local breathe = 0.5 - 0.5 * cos(seconds * 2 * pi / 50)          -- 0 far, 1 close, a slow 50 second cycle
  local distance = far - (far - near) * zoom * breathe
  local yaw = seconds * (0.03 + 0.17 * move) + j.x * 0.015
  local pitch = -0.42 + sin(seconds * 0.05) * 0.38 * move + j.y * 0.015
  local roll = (look.roll or 0) * (0.55 * sin(seconds * 0.17) + 0.25 * sin(seconds * 0.41 + 2) + (look.snap or 0) * 0.08 * sin(seconds * 3)) + j.x * 0.004
  local tx, ty, tz = sin(seconds * 0.11) * 0.35 * size * move * 0.5 + j.x * 0.12, sin(seconds * 0.07 + 1) * 0.2 * size * move * 0.5 + j.y * 0.12,
    cos(seconds * 0.09) * 0.35 * size * move * 0.5
  distance = distance + j.shift * 0.8
  camera:set_angles(yaw, -pitch, roll)
  local fx, fy, fz = camera:forward()
  camera.x, camera.y, camera.z = tx - fx * distance, ty - fy * distance, tz - fz * distance
  camera.dirty = true
end

-- the rotation that turns a rod standing along +Y to the unit vector d, as a quaternion { x, y, z, w }
local function turn_to(dx, dy, dz, into)
  local ax, az = dz, -dx                                  -- +Y cross d
  local s = sqrt(ax * ax + az * az)
  into = into or {}
  if s < 1e-6 then
    if dy > 0 then into[1], into[2], into[3], into[4] = 0, 0, 0, 1
    else into[1], into[2], into[3], into[4] = 1, 0, 0, 0 end
    return into
  end
  local half = acos(math.max(-1, math.min(1, dy))) / 2
  local k = sin(half) / s
  into[1], into[2], into[3], into[4] = ax * k, 0, az * k, cos(half)
  return into
end

local tint = {}   -- one colour table, refilled for every item (the scene copies it at once)
local function tint_of(look, colors, pipe, born, alpha)
  local mode = look.color
  local r, g, b
  if mode == "palette" and look.palette then
    r, g, b = Palette.color(look.palette, pipe * 0.21 + (look.hue or 0))
  elseif mode == "flow" and look.palette then
    r, g, b = Palette.color(look.palette, born * 0.045 + (look.hue or 0))
  else
    local c = colors[(pipe - 1) % #colors + 1]
    r, g, b = c[1], c[2], c[3]
  end
  local f = look.flicker
  tint[1], tint[2], tint[3], tint[4] = r * f, g * f, b * f, alpha
  return tint
end

-- 1 while young, falling to 0 as the pipe reaches `fade` seconds old: the tint alpha
local function alpha_of(sim, born, fade)
  if not fade or fade <= 0 then return 1 end
  local u = (sim.time - born) / fade
  if u <= 0 then return 1 end
  if u >= 1 then return 0 end
  return 1 - u ^ 1.5
end

-- the radius of a pipe born at `born`: the kick history (a bulge travels along the pipes), the waveform (a ripple) and the kick itself swell it
local function radius_at(look, sim, born)
  local base = PIPE_RADIUS * (look.thickness or 1)
  local pulse = look.pulse or 0
  if pulse <= 0 then return base end
  local swell = 0.25 * (look.snap or 0)
  local hist = look.hist
  if hist then
    local at = floor(#hist - (sim.time - born) * (#hist / 4))
    if at >= 1 and hist[at] then swell = swell + 1.1 * hist[at] end
  end
  local wave = look.wave
  if wave and #wave > 0 then swell = swell + 0.4 * abs(wave[floor(born * 40) % #wave + 1] or 0) end
  return base * (1 + pulse * swell)
end

local headq = {}
local rod = { 0, 0, 0 }
local order = {}

local function by_distance(a, b) return a.d2 > b.d2 end

-- transparent things must be drawn far to near, or a near one hides the far ones behind it
local function sort_far_to_near(scene, camera)
  local list, n = scene.items.mesh, scene.counts.mesh
  local cx, cy, cz = camera.x, camera.y, camera.z
  for i = 1, n do
    local item = list[i]
    local dx, dy, dz = item.cx - cx, item.cy - cy, item.cz - cz
    item.d2 = dx * dx + dy * dy + dz * dz
    order[i] = item
  end
  for i = n + 1, #order do order[i] = nil end
  table.sort(order, by_distance)
  for i = 1, n do list[i] = order[i] end
end

function PipesView.frame(scene, camera, sim, colors, seconds, jitter, look)
  local jit = jitter or REST
  look = look or {}
  local fade = look.fade
  local emissive = math.min(0.9, (look.glow or 0) * 0.45)
  look.flicker = jit.flicker
  PipesView.orbit(camera, sim.size, seconds, jit, look)
  scene:clear()
  scene:set_camera(camera)
  local c = sim.size / 2
  local joint_mesh = look.joint == "cube" and "pipes:cube" or "pipes:ball"
  local fading = false
  for _, seg in ipairs(sim.segments) do
    local a = alpha_of(sim, seg.born, fade)
    if a > 0.02 then
      if a < 1 then fading = true end
      local r = radius_at(look, sim, seg.born)
      rod[1], rod[2], rod[3] = r, 1, r
      local q = seg.q
      if not q then q = turn_to(seg.dx, seg.dy, seg.dz); seg.q = q end
      scene:mesh("pipes:rod", seg.x - c, seg.y - c, seg.z - c, { rotation = q, scale = rod, tint = tint_of(look, colors, seg.pipe, seg.born, a),
        radius = 1.1, center = { seg.x - c + seg.dx * 0.5, seg.y - c + seg.dy * 0.5, seg.z - c + seg.dz * 0.5 }, shadow = false, emissive = emissive })
    end
  end
  -- the growing end jumps back and forth along its run while the bass wobbles
  for _, head in ipairs(sim.heads) do
    local t = math.max(0, math.min(1, head.t + jit.shift * 0.6))
    head.drawn = t
    if t > 0 then
      local r = radius_at(look, sim, sim.time)
      rod[1], rod[2], rod[3] = r, t, r
      scene:mesh("pipes:rod", head.x - c, head.y - c, head.z - c, { rotation = turn_to(head.dx, head.dy, head.dz, headq), scale = rod,
        tint = tint_of(look, colors, head.pipe, sim.time, 1), radius = 1.1, shadow = false, emissive = emissive,
        center = { head.x - c + head.dx * t * 0.5, head.y - c + head.dy * t * 0.5, head.z - c + head.dz * t * 0.5 } })
    end
  end
  if look.joint ~= "none" then
    for _, joint in ipairs(sim.joints) do
      local a = alpha_of(sim, joint.born, fade)
      if a > 0.02 then
        if a < 1 then fading = true end
        local r = radius_at(look, sim, joint.born)
        local size = max(BALL_RADIUS * (look.thickness or 1), r * 1.45)
        if joint.pop then size = size * (1 + 0.9 * math.exp(-(sim.time - joint.born) * 7)) end
        if joint_mesh == "pipes:cube" then size = size * 0.8 end
        scene:mesh(joint_mesh, joint.x - c, joint.y - c, joint.z - c,
          { scale = size, tint = tint_of(look, colors, joint.pipe, joint.born, a), radius = 0.6, shadow = false, emissive = emissive })
      end
    end
  end
  for _, head in ipairs(sim.heads) do
    local t = head.drawn or head.t
    local r = radius_at(look, sim, sim.time) * 1.35 * (1 + 0.6 * (look.snap or 0))
    scene:mesh("pipes:ball", head.x - c + head.dx * t, head.y - c + head.dy * t, head.z - c + head.dz * t,
      { scale = r, tint = tint_of(look, colors, head.pipe, sim.time, 1), radius = 0.6, shadow = false, emissive = emissive })
  end
  if fading then sort_far_to_near(scene, camera) end
end

return PipesView
