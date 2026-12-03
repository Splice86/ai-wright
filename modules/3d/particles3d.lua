-- particles3d: dust, sparks, smoke, blood, embers. Many small short-lived sprites in 3D.
--
-- An effect is data: how many, how long they live, which way and how fast they fly, how
-- gravity and drag act on them, and how their size and colour change over their life. The
-- game says where an effect happens; this module moves the particles and hands them to a
-- scene as sprites that face the camera.
--
--   local Particles3D = require("modules.3d.particles3d")
--   local particles = Particles3D.new({ rng = rng })               -- a modules.core.rng, or its own
--   particles:define("dust", {
--     texture = "puff",                       -- an image id (modules.core.assets)
--     count = 14,                             -- per burst
--     life = { 0.4, 0.9 },                    -- seconds, anywhere in the range
--     speed = { 1, 3.5 },                     -- metres per second
--     spread = 0.9,                           -- radians either side of the direction (3.15: every way)
--     gravity = -6, drag = 2,                 -- per second
--     size = { 0.15, 0.6 },                   -- metres: at birth, at death
--     color = { 0.6, 0.5, 0.4, 0.8 }, fade = { 0.6, 0.5, 0.4, 0 },   -- at birth, at death
--     blend = true,                           -- soft and see-through (false: hard-edged pixels)
--   })
--
--   particles:burst("dust", x, y, z, { direction = { nx, ny, nz } })   -- once, here, flying that way
--   local smoke = particles:emitter("smoke", x, y, z, { rate = 12 })   -- a steady stream; move it, stop it
--   smoke.x = smoke.x + 1; smoke:stop()
--
--   particles:update(dt)                      -- every frame
--   particles:draw(scene)                     -- adds them to a modules.3d.scene3d
--
-- Effects belong to presentation: a rule says "the ground was dug here" and the presentation
-- layer answers with a burst. Nothing in the simulation should depend on a particle, which
-- is why this can use its own random numbers without disturbing a replay.
--
-- 2D games use LÖVE's own `ParticleSystem`, which is built for it.
--
-- Cost: each particle is one sprite in the scene, and the renderer draws sprites one at a
-- time (about 2 microseconds each in Lua), so a thousand at once is about 2 ms. `max`
-- (default 2000) bounds it: when full, new particles are dropped, never old ones stalled.
--
-- Boundaries: pure Lua, no LÖVE. The scene is anything with `billboard(texture, x, y, z, w,
-- h, opts)`. State is flat arrays of numbers; nothing is allocated per particle or per
-- frame once the arrays have grown.
local RNG = require("modules.core.rng")

local Particles3D = {}
Particles3D.__index = Particles3D

local sqrt, sin, cos, pi, exp = math.sqrt, math.sin, math.cos, math.pi, math.exp

--- opts.rng (anything with :float() and :range(a, b); default a `modules.core.rng` of its
--- own), opts.max (most particles alive at once, default 2000).
function Particles3D.new(opts)
  opts = opts or {}
  return setmetatable({
    rng = opts.rng or RNG.new(opts.seed or 1), max = opts.max or 2000,
    effects = {}, emitters = {}, n = 0, dropped = 0,
    -- one entry per particle, in step
    x = {}, y = {}, z = {}, vx = {}, vy = {}, vz = {}, age = {}, life = {}, effect = {},
    scratch = { anchor = "center", upright = false, shadow = false, tint = { 1, 1, 1, 1 } },
  }, Particles3D)
end

local function pair(value, fallback_a, fallback_b)
  if type(value) == "table" then return value[1], value[2] or value[1] end
  if type(value) == "number" then return value, value end
  return fallback_a, fallback_b
end

--- Describe an effect (see the top of the file). Unknown fields are refused, so a typo in
--- a content file is found when it is defined rather than by a missing puff of smoke.
function Particles3D:define(name, spec)
  local known = { texture = true, count = true, life = true, speed = true, spread = true, gravity = true, drag = true,
    size = true, color = true, fade = true, blend = true, emissive = true, rate = true, direction = true, upright = true }
  for key in pairs(spec) do
    if not known[key] then error("particles3d: effect '" .. tostring(name) .. "' has an unknown field '" .. tostring(key) .. "'", 2) end
  end
  local life_a, life_b = pair(spec.life, 0.5, 1)
  local speed_a, speed_b = pair(spec.speed, 1, 2)
  local size_a, size_b = pair(spec.size, 0.2, 0.2)
  local color = spec.color or { 1, 1, 1, 1 }
  local fade = spec.fade or { color[1], color[2], color[3], 0 }
  local direction = spec.direction or { 0, 1, 0 }
  self.effects[name] = {
    name = name, texture = spec.texture, count = spec.count or 10, rate = spec.rate or 10,
    life_a = life_a, life_b = life_b, speed_a = speed_a, speed_b = speed_b, spread = spec.spread or 0.5,
    gravity = spec.gravity or 0, drag = spec.drag or 0, size_a = size_a, size_b = size_b,
    r0 = color[1], g0 = color[2], b0 = color[3], a0 = color[4] or 1, r1 = fade[1], g1 = fade[2], b1 = fade[3], a1 = fade[4] or 0,
    blend = spec.blend ~= false, emissive = spec.emissive or 0, upright = spec.upright == true,
    dx = direction[1], dy = direction[2], dz = direction[3],
  }
  return self
end

-- One new particle of an effect at a place, flying within the effect's spread of (dx, dy, dz).
local function spawn(self, effect, x, y, z, dx, dy, dz)
  if self.n >= self.max then
    self.dropped = self.dropped + 1
    return
  end
  local rng = self.rng
  local length = sqrt(dx * dx + dy * dy + dz * dz)
  if length < 1e-9 then dx, dy, dz, length = 0, 1, 0, 1 end
  dx, dy, dz = dx / length, dy / length, dz / length
  -- two axes across the direction, to tilt it by a random angle within the spread
  local ax, ay, az = 0, 1, 0
  if dy > 0.9 or dy < -0.9 then ax, ay, az = 1, 0, 0 end
  local ux, uy, uz = dy * az - dz * ay, dz * ax - dx * az, dx * ay - dy * ax
  local ulen = sqrt(ux * ux + uy * uy + uz * uz)
  ux, uy, uz = ux / ulen, uy / ulen, uz / ulen
  local wx, wy, wz = dy * uz - dz * uy, dz * ux - dx * uz, dx * uy - dy * ux
  local tilt, around = rng:float() * effect.spread, rng:float() * 2 * pi
  local across, along = sin(tilt), cos(tilt)
  local ca, sa = cos(around) * across, sin(around) * across
  local speed = rng:range(effect.speed_a, effect.speed_b)
  local n = self.n + 1
  self.n = n
  self.x[n], self.y[n], self.z[n] = x, y, z
  self.vx[n] = (dx * along + ux * ca + wx * sa) * speed
  self.vy[n] = (dy * along + uy * ca + wy * sa) * speed
  self.vz[n] = (dz * along + uz * ca + wz * sa) * speed
  self.age[n], self.life[n], self.effect[n] = 0, rng:range(effect.life_a, effect.life_b), effect
end

--- Set an effect off once at a place. opts.direction ({ x, y, z }: which way it flies,
--- default the effect's own, up), opts.count (instead of the effect's). Returns how many
--- particles are alive afterwards.
function Particles3D:burst(name, x, y, z, opts)
  local effect = self.effects[name]
  if not effect then error("particles3d: no effect named '" .. tostring(name) .. "' (define it first)", 2) end
  local direction = opts and opts.direction
  local dx, dy, dz = effect.dx, effect.dy, effect.dz
  if direction then dx, dy, dz = direction[1], direction[2], direction[3] end
  for _ = 1, opts and opts.count or effect.count do spawn(self, effect, x, y, z, dx, dy, dz) end
  return self.n
end

--- A steady source of an effect: a torch's smoke, a leak, a trail. Returns the emitter:
--- set its `x, y, z` to move it, `rate` (particles per second) to change it, and call
--- `emitter:stop()` when it should end (particles already out live on).
function Particles3D:emitter(name, x, y, z, opts)
  local effect = self.effects[name]
  if not effect then error("particles3d: no effect named '" .. tostring(name) .. "' (define it first)", 2) end
  local direction = opts and opts.direction
  local emitter = { effect = effect, x = x, y = y, z = z, rate = opts and opts.rate or effect.rate, owed = 0, stopped = false,
    dx = direction and direction[1] or effect.dx, dy = direction and direction[2] or effect.dy, dz = direction and direction[3] or effect.dz }
  function emitter.stop() emitter.stopped = true end
  self.emitters[#self.emitters + 1] = emitter
  return emitter
end

--- Advance every particle and emitter by dt seconds.
function Particles3D:update(dt)
  -- emitters first: what they owe since last time
  local emitters = self.emitters
  local kept = 0
  for index = 1, #emitters do
    local emitter = emitters[index]
    if not emitter.stopped then
      emitter.owed = emitter.owed + emitter.rate * dt
      while emitter.owed >= 1 do
        emitter.owed = emitter.owed - 1
        spawn(self, emitter.effect, emitter.x, emitter.y, emitter.z, emitter.dx, emitter.dy, emitter.dz)
      end
      kept = kept + 1
      emitters[kept] = emitter
    end
  end
  for index = #emitters, kept + 1, -1 do emitters[index] = nil end

  local x, y, z, vx, vy, vz, age, life, effects = self.x, self.y, self.z, self.vx, self.vy, self.vz, self.age, self.life, self.effect
  local index, n = 1, self.n
  while index <= n do
    local a = age[index] + dt
    if a >= life[index] then
      -- dead: the last one takes its place
      x[index], y[index], z[index], vx[index], vy[index], vz[index] = x[n], y[n], z[n], vx[n], vy[n], vz[n]
      age[index], life[index], effects[index] = age[n], life[n], effects[n]
      effects[n] = nil
      n = n - 1
    else
      local effect = effects[index]
      local slow = effect.drag > 0 and exp(-effect.drag * dt) or 1
      local nvx, nvy, nvz = vx[index] * slow, (vy[index] + effect.gravity * dt) * slow, vz[index] * slow
      x[index], y[index], z[index] = x[index] + nvx * dt, y[index] + nvy * dt, z[index] + nvz * dt
      vx[index], vy[index], vz[index], age[index] = nvx, nvy, nvz, a
      index = index + 1
    end
  end
  self.n = n
  return self
end

--- Add every living particle to a scene as a sprite (`modules.3d.scene3d`).
function Particles3D:draw(scene)
  local opts = self.scratch
  local tint = opts.tint
  for index = 1, self.n do
    local effect = self.effect[index]
    local t = self.age[index] / self.life[index]
    local size = effect.size_a + (effect.size_b - effect.size_a) * t
    tint[1], tint[2], tint[3] = effect.r0 + (effect.r1 - effect.r0) * t, effect.g0 + (effect.g1 - effect.g0) * t, effect.b0 + (effect.b1 - effect.b0) * t
    tint[4] = effect.a0 + (effect.a1 - effect.a0) * t
    opts.blend, opts.emissive, opts.upright = effect.blend, effect.emissive, effect.upright
    scene:billboard(effect.texture, self.x[index], self.y[index], self.z[index], size, size, opts)
  end
  return self.n
end

--- How many particles are alive.
function Particles3D:count() return self.n end

--- Remove every particle and emitter.
function Particles3D:clear()
  for index = 1, self.n do self.effect[index] = nil end
  self.n, self.emitters = 0, {}
  return self
end

return Particles3D
