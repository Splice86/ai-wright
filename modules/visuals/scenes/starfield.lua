-- The starfield screensaver: stars fly at you, and a hard kick throws them forward (rules/starfield).
-- Own settings: speed, density, size, shape, colour source, streak length (drawn from the kick history),
-- ribbon bend (the waveform bends the field), beat size pops, warp tunnel, constellation lines, comet bursts.
-- Dressed with (all scaled by the "Extra effects" setting, `heard.fx`):
--   glow         near stars get a halo, bigger on the kick
--   shockwaves   a ring leaves the centre on every kick
--   roll         the whole sky rolls a little on every kick, left then right
--   hyperflash   a hard kick flashes the screen
--   colour split red and blue copies slide apart while the bass wobbles
local Starfield = require("modules.visuals.rules.starfield")
local Jitter = require("modules.fx.jitter")
local Pulse = require("modules.fx.pulse")
local Backdrop = require("modules.fx.backdrop")
local Palette = require("modules.fx.palette")
local Shape = require("modules.fx.shape")

local hsv = Backdrop.hsv
local MAX_STARS = 1200
local MAX_COMETS = 6
local MAX_CONST = 70
local MAX_TARGETS = 450

-- Sample the mask once into target points (x, y in -0.5..0.5 of the mask height; x scaled by aspect).
local Visual = {}
Visual.__index = Visual

function Visual:update(dt, heard)
  self.heard = heard
  self.t = self.t + dt
  local s = self.settings
  local snap = heard.snap or 0
  self.snap = snap
  self.count = math.floor(MAX_STARS * s:get("stars.density"))
  -- the kick envelope and the sharp snap both throw the field forward
  self.field:update(dt * s:get("stars.speed"), math.max(heard.energy or 0, snap * 0.8), heard.pace)
  self.jitter:step(dt, heard.wobble, heard.shake)
  self.pulse:update(dt, heard)
  -- comets
  local comets = self.comets
  for i = #comets, 1, -1 do
    local c = comets[i]
    c.age = c.age + dt
    c.r = c.r + c.v * dt * (0.6 + 1.5 * snap)
    if c.age > c.life then table.remove(comets, i) end
  end
  if heard.beat and s:get("stars.comets") and (heard.strength or 1) > 0.35 and #comets < MAX_COMETS then
    local rng = self.rng
    comets[#comets + 1] = { a = rng:range(0, 6.2832), r = 0.05, v = rng:range(0.8, 1.5), spin = rng:range(-0.8, 0.8),
      life = rng:range(0.8, 1.4), age = 0, tone = rng:float() }
  end
end

-- where a star at depth z lands, relative to the screen centre (before the roll)
local function project(self, s, z, scale, wave, ribbon, tunnel, shift)
  local sx, sy = s.x, s.y
  if tunnel then
    -- push the stars out to a ring, so the middle is empty and you fly down a tube
    local r = math.sqrt(sx * sx + sy * sy) + 1e-6
    local r2 = 0.45 + 0.4 * math.min(r, 1)
    sx, sy = sx / r * r2, sy / r * r2
  end
  local k = scale * 0.25 / z
  local x, y = sx * k, sy * k
  if ribbon > 0 and wave then
    local idx = math.floor((sx + 1) * 0.5 * 127) + 1
    y = y + (wave[idx] or 0) * scale * 0.35 * ribbon * (1 - z)
  end
  return x, y
end

local function tint(self, s, near, hr, hg, hb, mode, pal, phase)
  if mode == "depth" then
    return Palette.color(pal, near * 0.7 + phase)
  elseif mode == "random" then
    return Palette.color(pal, s.tone + phase)
  end
  return 0.75 * (0.85 + 0.15 * s.tone), 0.82, 1
end

local function shape(g, kind, x, y, px, py, size)
  if kind == "dot" then
    g.circle("fill", x, y, size)
  elseif kind == "cross" then
    g.line(x - size * 1.4, y, x + size * 1.4, y)
    g.line(x, y - size * 1.4, x, y + size * 1.4)
  elseif kind == "diamond" then
    g.polygon("fill", x, y - size * 1.5, x + size, y, x, y + size * 1.5, x - size, y)
  else
    g.line(px, py, x, y)
  end
end

-- one pass over the stars; (cr,cg,cb) overrides the colour for the colour-split copies
local function pass(self, g, o, dx, alpha, cr, cg, cb)
  local stars, jit = self.field.stars, self.jitter
  local hist, wave = o.hist, o.wave
  local nh = hist and #hist or 0
  for i = 1, self.count do
    local s = stars[i]
    local sh = 1 - jit.shift * 0.35
    local z = math.max(0.02, s.z * sh)
    local near = 1 - s.z
    local x, y = project(self, s, z, o.scale, wave, o.ribbon, o.tunnel)
    -- streak: the far end reaches back by an amount read off the kick history (far stars show older kicks)
    local px, py = x, y
    if o.shape == "streak" then
      local pz = math.max(0.02, s.pz * sh)
      local hv = nh > 0 and (hist[math.max(1, math.min(nh, nh - math.floor(near * (nh - 1))))] or 0) or 0
      local back = z + (pz - z) * (1 + o.streak * 3) + o.streak * hv * 0.12 * (0.3 + near)
      back = math.min(1.2, back)
      px, py = project(self, s, back, o.scale, wave, o.ribbon, o.tunnel)
    end
    local r, gg, b
    if cr then r, gg, b = cr, cg, cb else r, gg, b = tint(self, s, near, o.hr, o.hg, o.hb, o.colour, o.pal, o.phase) end
    -- mask gathering: the first stars are drawn pulled toward their mask point (staggered, scattered by wobble)
    local bk = 0
    local tg = o.bk > 0 and i <= self.ngather and self.targets[i]
    if tg then
      local u = o.bk * 1.7 - (i / self.ngather) * 0.7
      bk = u < 0 and 0 or (u > 1 and 1 or u)
      bk = bk * bk * (3 - 2 * bk)
      if bk > 0 then
        local sc = o.bh * (1 + self.snap * 0.04 * o.bamt)
        local ph = self.t * 28 + i * 1.7
        -- mask-local point -> screen: foreshorten (yaw), rotate (rot), translate, then undo the sky roll
        local lx = tg[1] * sc * o.byaw + math.sin(ph) * o.bwob * o.bh * 0.12
        local ly = tg[2] * sc + math.cos(ph * 1.3) * o.bwob * o.bh * 0.12
        local sx = o.bx + lx * o.bcos - ly * o.bsin
        local sy = o.by + lx * o.bsin + ly * o.bcos
        local tx = sx * o.rcos - sy * o.rsin
        local ty = sx * o.rsin + sy * o.rcos
        x, y = x + (tx - x) * bk, y + (ty - y) * bk
        px, py = px + (tx - px) * bk, py + (ty - py) * bk
        near = near + (1 - near) * bk
        if not cr then
          r, gg, b = r + (o.br - r) * bk * 0.6, gg + (o.bg - gg) * bk * 0.6, b + (o.bb - b) * bk * 0.6
        end
      end
    end
    g.setColor(r, gg, b, (0.25 + 0.75 * near) * jit.flicker * alpha)
    local size = (0.6 + 2.2 * near) * o.size * (1 + self.snap * (o.pop * 1.6 + bk * 1.5 * o.bamt))
    g.setLineWidth(math.max(0.5, size * (o.shape == "streak" and 1.1 or 0.6)))
    -- a streak that has arrived has no length, and a zero-length line draws nothing: show it as a dot
    shape(g, (o.shape == "streak" and bk > 0.6) and "dot" or o.shape, x + dx, y, px + dx, py, size)
  end
end

local function constellations(self, g, o, fx)
  local stars, n, pts = self.field.stars, 0, self.pts
  for i = 1, math.min(self.count, 400) do
    local s = stars[i]
    if s.z < 0.6 and s.z > 0.08 and n < MAX_CONST then
      n = n + 1
      local p = pts[n]
      if not p then p = {}; pts[n] = p end
      p.x, p.y = project(self, s, s.z, o.scale, o.wave, o.ribbon, o.tunnel)
      p.near = 1 - s.z
    end
  end
  local lim = o.scale * (0.16 + 0.1 * self.snap)
  local lim2 = lim * lim
  g.setLineWidth(1)
  for i = 1, n - 1 do
    local a = pts[i]
    for j = i + 1, n do
      local b = pts[j]
      local dx, dy = a.x - b.x, a.y - b.y
      local d2 = dx * dx + dy * dy
      if d2 < lim2 then
        local r, gg, bb = Palette.color(o.pal, 0.3 + o.phase)
        g.setColor(r, gg, bb, (1 - d2 / lim2) * 0.45 * math.min(a.near, b.near) * 1.6 * math.min(fx, 1.5))
        g.line(a.x, a.y, b.x, b.y)
      end
    end
  end
end

local function comets(self, g, o, fx)
  for _, c in ipairs(self.comets) do
    local fade = 1 - c.age / c.life
    local a = c.a + c.spin * c.age
    local ca, sa = math.cos(a), math.sin(a)
    local seg = 14
    local head = c.r * o.scale
    local tail = head * 0.5 + 40
    local r, gg, b = Palette.color(o.pal, c.tone + o.phase)
    for k = 0, seg - 1 do
      local t0, t1 = k / seg, (k + 1) / seg
      local d0, d1 = head - tail * t0, head - tail * t1
      g.setColor(r, gg, b, (1 - t0) * fade * 0.8 * math.min(fx, 1.5))
      g.setLineWidth((1 - t0) * (3 + 3 * self.snap))
      g.line(ca * d0, sa * d0, ca * d1, sa * d1)
    end
    g.setColor(1, 1, 1, fade * 0.9)
    g.circle("fill", ca * head, sa * head, 2.5 + 2 * self.snap)
  end
end

function Visual:draw(w, h)
  local g = love.graphics
  local heard = self.heard or {}
  local s = self.settings
  local fx = math.max(0, heard.fx or 1)
  local jit, pulse = self.jitter, self.pulse
  local bg = heard.bg or { 0, 0, 0.02 }
  local hue = heard.hue or 0.6
  local energy = heard.energy or 0
  local hr, hg, hb = hsv(hue + 0.05, 0.7, 1)
  local o = self.o
  o.scale = math.max(w, h) * 0.5
  o.hist, o.wave = heard.hist, heard.wave
  o.shape, o.colour, o.pal = s:get("stars.shape"), s:get("stars.colour"), heard.palette or "neon"
  o.size, o.pop, o.streak = s:get("stars.size"), s:get("stars.pop"), s:get("stars.streak")
  o.ribbon = s:get("stars.ribbon") * math.min(fx, 1.5)
  o.tunnel = s:get("stars.tunnel")
  o.hr, o.hg, o.hb = hr, hg, hb
  o.bk, o.bamt = 0, s:get("stars.mask")
  local br = heard.mask
  if br and br.data ~= self.target_data then
    self.target_data, self.targets = br.data, br.data and Shape.points(br.data, self.rng, { count = MAX_TARGETS }) or nil
  end
  if br and br.image and self.targets and br.alpha > 0.01 and o.bamt > 0 then
    o.bk = math.min(1, br.alpha * o.bamt)
    o.bh = br.size * h
    o.bx, o.by = (br.cx - 0.5) * w, (br.cy - 0.5) * h
    local rot = br.rot or 0
    o.bcos, o.bsin = math.cos(rot), math.sin(rot)
    o.byaw = math.max(0.15, math.cos((br.yaw or 0) * 1.2))
    local roll = fx > 0.01 and -(pulse.spin * 0.25 * math.min(fx, 1.5)) or 0
    o.rcos, o.rsin = math.cos(roll), math.sin(roll)
    local c = br.color or { 1, 1, 1 }
    o.br, o.bg, o.bb = c[1], c[2], c[3]
    o.bwob = (heard.wobble or 0) * br.alpha
    self.ngather = math.min(#self.targets, self.count)
  end
  o.phase = (heard.phase or 0) * 0.15 + hue

  g.push("all")
  g.clear(bg[1], bg[2], bg[3])
  g.translate(w / 2, h / 2)
  if fx > 0.01 then g.rotate(pulse.spin * 0.25 * math.min(fx, 1.5)) end
  g.setBlendMode("add")

  pass(self, g, o, 0, 1)
  if s:get("stars.constellations") then constellations(self, g, o, math.max(fx, 0.5)) end
  if s:get("stars.comets") then comets(self, g, o, math.max(fx, 0.5)) end

  if fx > 0.01 then
    local split = math.max(math.abs(jit.x), math.abs(jit.shift)) * 10 * fx
    if split > 0.5 then
      pass(self, g, o, -split, 0.5, 1, 0.1, 0.1)
      pass(self, g, o, split, 0.5, 0.1, 0.2, 1)
    end
    -- halo on the near stars
    local stars = self.field.stars
    for i = 1, self.count do
      local st = stars[i]
      local near = 1 - st.z
      if near > 0.85 then
        local z = math.max(0.02, st.z * (1 - jit.shift * 0.35))
        local x, y = project(self, st, z, o.scale, o.wave, o.ribbon, o.tunnel)
        local size = (1.5 + near * 4) * (1 + energy * 1.5 * fx) * o.size
        local r, gg, b = Palette.color(o.pal, near * 0.7 + o.phase)
        g.setColor(r, gg, b, 0.12 * math.min(fx, 1.5) * jit.flicker)
        g.circle("fill", x, y, size * 2)
        g.setColor(1, 1, 1, 0.5 * jit.flicker)
        g.circle("fill", x, y, size * 0.35)
      end
    end
    local rr, rg, rb = Palette.color(o.pal, o.phase + 0.5)
    for _, ring in ipairs(pulse.rings) do
      g.setLineWidth(2 + 7 * ring.strength)
      g.setColor(rr, rg, rb, (1 - ring.age) * (0.35 + 0.5 * ring.strength) * math.min(fx, 1.5))
      g.circle("line", 0, 0, ring.r * h * 0.5)
    end
  end
  g.pop()

  if fx > 0.01 and pulse.flash > 0.02 then
    g.push("all")
    g.setBlendMode("add")
    g.setColor(hr, hg, hb, pulse.flash * 0.35 * math.min(fx, 1.5))
    g.rectangle("fill", 0, 0, w, h)
    g.pop()
  end
end

return {
  id = "stars", label = "Starfield", order = 20, forms = true,
  traits = { calm = 0.3, groove = 0.5, wobble = 0.5, fast = 0.8, intense = 0.7 },
  settings = {
    { id = "stars.speed", label = "Fly speed", type = "number", min = 0.25, max = 3, step = 0.05, default = 1 },
    { id = "stars.density", label = "Star count", type = "number", min = 0.1, max = 1, step = 0.05, default = 0.45 },
    { id = "stars.size", label = "Star size", type = "number", min = 0.3, max = 3, step = 0.05, default = 1 },
    { id = "stars.shape", label = "Star shape", type = "choice", default = "streak", options = {
      { value = "streak", label = "Streaks" }, { value = "dot", label = "Dots" },
      { value = "cross", label = "Crosses" }, { value = "diamond", label = "Diamonds" } } },
    { id = "stars.colour", label = "Colour by", type = "choice", default = "depth", options = {
      { value = "depth", label = "Palette depth" }, { value = "random", label = "Palette random" },
      { value = "white", label = "Blue-white" } } },
    { id = "stars.streak", label = "Streak history", type = "number", min = 0, max = 2, step = 0.05, default = 0.6 },
    { id = "stars.ribbon", label = "Wave ribbon bend", type = "number", min = 0, max = 2, step = 0.05, default = 0 },
    { id = "stars.pop", label = "Beat size pop", type = "number", min = 0, max = 2, step = 0.05, default = 0.6 },
    { id = "stars.tunnel", label = "Warp tunnel", type = "boolean", default = false },
    { id = "stars.constellations", label = "Constellation lines", type = "boolean", default = false },
    { id = "stars.comets", label = "Comet bursts", type = "boolean", default = true },
    { id = "stars.mask", label = "Form the mask shape", type = "number", min = 0, max = 1.5, step = 0.05, default = 1 },
  },
  new = function(ctx)
    return setmetatable({
      t = 0, ngather = 0, settings = ctx.settings, rng = ctx.rng, snap = 0, count = 500, comets = {}, pts = {}, o = {},
      field = Starfield.new({ rng = ctx.rng, count = MAX_STARS }), jitter = Jitter.new(ctx.rng), pulse = Pulse.new(ctx.rng),
    }, Visual)
  end,
}
