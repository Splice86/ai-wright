-- The retro landscape: an endless neon mountain range rolling towards a striped sun (rules/landscape).
-- The ground scrolls slowly between kicks and rushes on them. Past kicks (heard.hist) travel away down the
-- terrain as a bass wave, the audio waveform bends the road and rides the horizon, the sun and camera
-- pulse on the snap. Settings: speed, height, bass ripple, road bend, horizon wave, wire/solid ground,
-- grid, fog, sun style/size/stripes, sky, stars, floating pyramids, lightning, camera bob and roll.
local Landscape = require("modules.visuals.rules.landscape")
local Jitter = require("modules.fx.jitter")
local Pulse = require("modules.fx.pulse")
local Palette = require("modules.fx.palette")

local Visual = {}
Visual.__index = Visual

local HEIGHT_UNITS = 7        -- how tall height 1 is, in world units
local EYE = 2.6               -- how high the eye is above the road
local BEND_UNITS = 6          -- how far the waveform can push the far road sideways

local function pal(name, t, k)
  local r, g, b = Palette.color(name, t)
  k = k or 1
  return r * k, g * k, b * k
end

function Visual:update(dt, heard)
  self.heard = heard
  self.age = self.age + dt
  local s = self.settings
  self.land:update(dt * s:get("landscape.speed"), heard.energy, heard.pace)
  self.jitter:step(dt, heard.wobble, heard.shake)
  self.pulse:update(dt, heard)
  self.tall = s:get("landscape.height")
  self.snap = heard.snap or 0
  self.bobv = self.bobv + (self.snap - self.bobv) * math.min(1, dt * 18)
  if heard.beat and (heard.strength or 0) > 0.6 and s:get("landscape.lightning") and (heard.fx or 1) > 0.01 then
    local rng = self.rng
    local x, pts = rng:range(0.15, 0.85), {}
    for k = 0, 8 do
      x = x + rng:range(-0.05, 0.05)
      pts[#pts + 1] = x
      pts[#pts + 1] = k / 8
    end
    self.bolt = { pts = pts, life = 1 }
  end
  if self.bolt then
    self.bolt.life = self.bolt.life - dt * 5
    if self.bolt.life <= 0 then self.bolt = nil end
  end
end

local function bands(g, w, y0, y1, r0, g0, b0, r1, g1, b1, count)
  for i = 0, count - 1 do
    local t = i / (count - 1)
    g.setColor(r0 + (r1 - r0) * t, g0 + (g1 - g0) * t, b0 + (b1 - b0) * t, 1)
    g.rectangle("fill", 0, y0 + (y1 - y0) * i / count, w, (y1 - y0) / count + 1)
  end
end

local function sun(g, cx, cy, r, style, stripes, p, hue, energy)
  local tr, tg, tb = pal(p, hue + 0.13)
  local br, bgc, bb = pal(p, hue + 0.93)
  if style == "rings" then
    for k = 5, 1, -1 do
      local t = k / 5
      g.setColor(tr + (br - tr) * (1 - t), tg + (bgc - tg) * (1 - t), tb + (bb - tb) * (1 - t), 1)
      g.circle(k % 2 == 0 and "fill" or "line", cx, cy, r * t)
      if k % 2 == 1 then g.setLineWidth(3); g.circle("line", cx, cy, r * t) end
    end
  else
    for y = -r, r, 2 do
      local half = math.sqrt(math.max(0, r * r - y * y))
      local t = (y + r) / (2 * r)                                   -- 0 at the top of the sun, 1 at the bottom
      local visible = true
      if style == "striped" and t > 0.5 then
        local stripe = (t - 0.5) * 2                                -- the lower half is cut into stripes that thicken downwards
        local period = r / stripes
        visible = (((y + r) % period) / period) > stripe * 0.75
      elseif style == "blinds" then
        local period = r / stripes
        visible = (((y + r) % period) / period) > 0.35
      end
      if visible and half > 0 then
        g.setColor(tr + (br - tr) * t, tg + (bgc - tg) * t, tb + (bb - tb) * t, 1)
        g.rectangle("fill", cx - half, cy + y, half * 2, 2)
      end
    end
  end
  g.setColor(tr, tg, tb, 0.12 + 0.3 * energy)
  g.circle("fill", cx, cy, r * 1.35)
end

local function pyramids(g, w, horizon, age, snap, p, hue, fx)
  for k = 1, 4 do
    local px = w * (0.12 + 0.25 * (k - 1) + 0.03 * math.sin(age * 0.3 + k))
    local size = horizon * (0.05 + 0.02 * (k % 2)) * (1 + 0.35 * snap)
    local py = horizon * (0.18 + 0.1 * ((k * 3) % 4)) + math.sin(age * 0.8 + k * 1.7) * horizon * 0.025 - snap * horizon * 0.02
    local sway = math.sin(age * 0.5 + k) * size * 0.3
    local r1, g1, b1 = pal(p, hue + 0.2 * k, 0.9)
    g.setColor(r1 * 0.35, g1 * 0.35, b1 * 0.35, 0.9)
    g.polygon("fill", px, py - size, px - size + sway, py + size * 0.7, px + sway * 0.2, py + size * 0.9)
    g.setColor(r1, g1, b1, 0.95)
    g.polygon("fill", px, py - size, px + sway * 0.2, py + size * 0.9, px + size + sway, py + size * 0.7)
    g.setColor(1, 1, 1, 0.5 * math.min(fx, 1.5))
    g.setLineWidth(1)
    g.polygon("line", px, py - size, px - size + sway, py + size * 0.7, px + sway * 0.2, py + size * 0.9, px + size + sway, py + size * 0.7)
  end
end

function Visual:draw(w, h)
  local g = love.graphics
  local s = self.settings
  local heard = self.heard or {}
  local fx = math.max(0, (heard.fx or 1))
  local energy = heard.energy or 0
  local snap = self.snap
  local hue = heard.hue or 0.8
  local p = heard.palette or "neon"
  local bg = heard.bg or { 0.03, 0.01, 0.06 }
  local jit, pulse, land = self.jitter, self.pulse, self.land
  local hist, wave = heard.hist, heard.wave
  local style, sky_style = s:get("landscape.style"), s:get("landscape.sky")
  local fog_amt = s:get("landscape.fog")
  g.push("all")
  g.setBlendMode("alpha")

  -- roll round the middle of the screen, a little more on every kick
  g.translate(w / 2 + jit.x * 6 * fx, h / 2 + jit.y * 4 * fx)
  if fx > 0.01 then g.rotate(pulse.spin * 0.05 * s:get("landscape.roll") * math.min(fx, 1.5)) end
  g.translate(-w / 2, -h / 2)

  local horizon = h * 0.42
  local f = h * 0.62
  local cx = w / 2
  local eye = EYE + self.bobv * s:get("landscape.bob") * 1.2     -- the camera lifts on every kick

  -- sky: the backdrop colour at the top, a hot glow at the horizon
  local lr0, lg0, lb0 = pal(p, hue + 0.08, 0.30 + 0.45 * energy)
  g.setScissor(-w, -h, w * 3, h * 3)
  if sky_style == "flat" then
    g.setColor(lr0 * 0.6 + bg[1] * 0.4, lg0 * 0.6 + bg[2] * 0.4, lb0 * 0.6 + bg[3] * 0.4, 1)
    g.rectangle("fill", -w * 0.1, -h * 0.1, w * 1.2, horizon + h * 0.1)
  else
    bands(g, w * 1.2, -h * 0.1, horizon, bg[1] * 0.6, bg[2] * 0.6, bg[3] * 0.6, lr0, lg0, lb0, sky_style == "banded" and 9 or 36)
  end
  if self.bolt and fx > 0.01 then
    g.setColor(1, 1, 1, 0.25 * self.bolt.life * math.min(fx, 1.5))
    g.rectangle("fill", -w * 0.1, -h * 0.1, w * 1.2, horizon + h * 0.1)
  end
  if s:get("landscape.stars") then
    for _, star in ipairs(self.stars) do
      local twinkle = 0.5 + 0.5 * math.sin(self.age * star.rate + star.phase)
      g.setColor(1, 1, 1, 0.8 * twinkle * jit.flicker * (1 - star.y))
      g.rectangle("fill", star.x * w, star.y * horizon, 2, 2)
    end
  end
  g.setScissor()

  if s:get("landscape.pyramids") and fx > 0.01 then pyramids(g, w, horizon, self.age, snap, p, hue, fx) end

  -- the sun, pulsing on the kick
  local r = h * 0.17 * s:get("landscape.sunsize") * (1 + 0.1 * energy + 0.16 * snap)
  local sun_y = horizon - r * 0.5
  local sun_style = s:get("landscape.sun")
  if sun_style ~= "none" then sun(g, cx, sun_y, r, sun_style, s:get("landscape.stripes"), p, hue, energy) end
  if fx > 0.01 then
    local rr, rg, rb = pal(p, hue + 0.5)
    for _, ring in ipairs(pulse.rings) do
      g.setLineWidth(2 + 6 * ring.strength)
      g.setColor(rr, rg, rb, (1 - ring.age) * 0.6 * math.min(fx, 1.5))
      g.circle("line", cx, sun_y, r + ring.r * h * 0.45)
    end
  end

  -- lightning
  if self.bolt and fx > 0.01 then
    local pts, c = self.pts_bolt, self.bolt.pts
    for k = 1, #c, 2 do pts[k], pts[k + 1] = c[k] * w, c[k + 1] * horizon end
    for k = #c + 1, #pts do pts[k] = nil end
    g.setLineJoin("bevel")
    g.setLineWidth(5)
    g.setColor(0.6, 0.7, 1, 0.4 * self.bolt.life)
    g.line(pts)
    g.setLineWidth(2)
    g.setColor(1, 1, 1, self.bolt.life)
    g.line(pts)
  end

  -- the waveform rides the horizon
  local hz = s:get("landscape.horizon")
  if hz > 0.01 and wave and #wave > 1 then
    local wp, n = self.pts_wave, #wave
    local amp = h * 0.05 * hz * (0.5 + energy)
    for k = 1, n do
      wp[k * 2 - 1], wp[k * 2] = (k - 1) / (n - 1) * w, horizon - 2 - math.abs(wave[k]) * amp
    end
    local wr, wg, wb = pal(p, hue + 0.4)
    g.setLineJoin("none")
    g.setLineWidth(2)
    g.setColor(wr, wg, wb, 0.85)
    g.line(wp)
  end

  -- the ground, far to near, each row hiding what is behind it
  local energy_glow = 0.07 + 0.05 * energy
  local cols = land.cols
  local swell = HEIGHT_UNITS * self.tall * (0.45 + 0.95 * energy)
  local ripple = s:get("landscape.ripple")
  local bend = s:get("landscape.bend")
  local grid = s:get("landscape.grid")
  local jump = jit.shift * 0.12                                  -- a wobble jolts the ground forward and back
  local prev_x, prev_y = self.prev_x, self.prev_y
  local havePrev = false
  g.setLineJoin("none")
  for i = land.rows - 1, 0, -1 do
    local z = i + 1 - land.offset + jump
    if z >= 0.3 then
      local heights = land:row(i)
      local fog = math.max(0, math.min(1, 1 - fog_amt * (z / land.rows) ^ 0.8 * 1.15))
      local lt = hue + i * 0.014 + self.age * 0.02
      local lr, lg, lb = pal(p, lt)
      local fr, fg, fb
      if style == "solid" then
        fr, fg, fb = pal(p, lt + 0.15, 0.16 + 0.1 * energy)
      else
        fr, fg, fb = pal(p, hue + 0.7, energy_glow)              -- the ground stays dark however the sky flashes
      end
      local rip = Landscape.ripple(hist, i, land.rows) * ripple * 1.3
      local shift = Landscape.bend(wave, i, land.rows) * bend * BEND_UNITS
      for j = 1, cols do
        local X = Landscape.column_x(j, cols) + shift
        local Y = heights[j] * swell + rip * (0.4 + 0.6 * math.min(1, math.abs(Landscape.column_x(j, cols)) / 6))
        self.cur_x[j], self.cur_y[j] = cx + X / z * f, horizon + (eye - Y) / z * f
      end
      -- connectors from the row behind
      if havePrev and grid then
        g.setLineWidth(1)
        g.setColor(lr, lg, lb, 0.35 * fog * jit.flicker)
        for j = 1, cols do g.line(prev_x[j], prev_y[j], self.cur_x[j], self.cur_y[j]) end
      end
      -- hide what is behind this row: everything below its ridge
      local vertices = self.mesh_data
      local bottom = style == "solid" and 0.45 or 1
      for j = 1, cols do
        vertices[j * 2 - 1] = { self.cur_x[j], self.cur_y[j], 0, 0, fr, fg, fb, 1 }
        vertices[j * 2] = { self.cur_x[j], h + 4, 0, 0, fr * bottom, fg * bottom, fb * bottom, 1 }
      end
      self.mesh:setVertices(vertices)
      g.setColor(1, 1, 1, 1)
      g.draw(self.mesh)
      -- the ridge line
      local pts = self.pts
      for j = 1, cols do pts[j * 2 - 1], pts[j * 2] = self.cur_x[j], self.cur_y[j] end
      g.setLineWidth(1 + 2.2 / math.max(z, 0.7))
      g.setColor(lr, lg, lb, fog * jit.flicker)
      g.line(pts)
      for j = 1, cols do prev_x[j], prev_y[j] = self.cur_x[j], self.cur_y[j] end
      havePrev = true
    end
  end

  -- haze hugging the horizon
  if fog_amt > 0.01 then
    local hr, hg, hb = pal(p, hue + 0.08, 0.5 + 0.4 * energy)
    for k = 0, 11 do
      g.setColor(hr, hg, hb, fog_amt * 0.32 * (1 - k / 12))
      g.rectangle("fill", -w, horizon + k * h * 0.012, w * 3, h * 0.012 + 1)
    end
  end
  g.pop()

  if fx > 0.01 and pulse.flash > 0.02 then
    g.push("all")
    g.setBlendMode("add")
    local fr, fg, fb = pal(p, hue)
    g.setColor(fr, fg, fb, pulse.flash * 0.3 * math.min(fx, 1.5))
    g.rectangle("fill", 0, 0, w, h)
    g.pop()
  end
end

function Visual:release()
  self.mesh:release()
end

local function num(id, label, min, max, step, default) return { id = "landscape." .. id, label = label, type = "number", min = min, max = max, step = step, default = default } end
local function choice(id, label, default, options)
  local o = {}
  for k, v in ipairs(options) do o[k] = { value = v[1], label = v[2] } end
  return { id = "landscape." .. id, label = label, type = "choice", default = default, options = o }
end
local function bool(id, label, default) return { id = "landscape." .. id, label = label, type = "boolean", default = default } end

return {
  id = "landscape", label = "Retro Landscape", order = 40,
  traits = { calm = 0.7, groove = 0.7, wobble = 0.2, fast = 0.3, intense = 0.4 },
  settings = {
    num("speed", "Travel speed", 0.25, 3, 0.05, 1),
    num("height", "Mountain height", 0, 2, 0.05, 1),
    num("ripple", "Bass wave in the hills", 0, 2, 0.05, 1),
    num("bend", "Road bends with the sound", 0, 2, 0.05, 0.6),
    num("horizon", "Waveform on the horizon", 0, 2, 0.05, 0.8),
    choice("style", "Ground", "wire", { { "wire", "Wireframe" }, { "solid", "Solid" } }),
    bool("grid", "Grid lines", true),
    num("fog", "Fog", 0, 1, 0.05, 0.5),
    choice("sun", "Sun", "striped", { { "striped", "Striped" }, { "solid", "Solid" }, { "rings", "Rings" }, { "blinds", "Blinds" }, { "none", "None" } }),
    num("sunsize", "Sun size", 0.4, 1.8, 0.05, 1),
    num("stripes", "Sun stripe count", 2, 14, 1, 6),
    choice("sky", "Sky", "gradient", { { "gradient", "Smooth gradient" }, { "banded", "Banded" }, { "flat", "Flat" } }),
    bool("stars", "Stars", true),
    bool("pyramids", "Floating pyramids", false),
    bool("lightning", "Lightning on hard kicks", false),
    num("bob", "Camera lift on kick", 0, 2, 0.05, 1),
    num("roll", "Roll", 0, 2, 0.05, 1),
  },
  new = function(ctx)
    local rng = ctx.rng
    local land = Landscape.new({ rng = rng })
    local self = setmetatable({
      settings = ctx.settings, land = land, age = 0, tall = 1, snap = 0, bobv = 0, rng = rng,
      jitter = Jitter.new(rng), pulse = Pulse.new(rng), stars = {},
      prev_x = {}, prev_y = {}, cur_x = {}, cur_y = {}, pts = {}, pts_wave = {}, pts_bolt = {}, mesh_data = {},
    }, Visual)
    self.mesh = love.graphics.newMesh(land.cols * 2, "strip", "stream")
    for i = 1, 70 do
      self.stars[i] = { x = rng:float(), y = rng:float() ^ 1.5, rate = rng:range(1, 4), phase = rng:angle() }
    end
    return self
  end,
}
