-- Fire: a heat grid (rules/fire) uploaded as a texture, coloured + tone-mapped in a shader, with kick jets, a history wave,
-- ember particles, heat shimmer, a glowing floor, and several styles (flames / bonfire / lava / ring / skyline).
local ffi = require("ffi")
local Fire = require("modules.visuals.rules.fire")
local Palette = require("modules.fx.palette")
local Shape = require("modules.fx.shape")

local Visual = {}
Visual.__index = Visual

local NP = 420 -- ember pool
local BINS = 16
local FLAME_SHADER = [[
uniform vec3 ramp[6];
uniform float time;
uniform float mode;      // 0 flames, 1 reflection
uniform float floorY;
uniform float refl;
uniform float gain;
vec3 rampAt(float v) {
  vec3 c = mix(ramp[0], ramp[1], smoothstep(0.0, 0.2, v));
  c = mix(c, ramp[2], smoothstep(0.2, 0.4, v));
  c = mix(c, ramp[3], smoothstep(0.4, 0.62, v));
  c = mix(c, ramp[4], smoothstep(0.62, 0.82, v));
  c = mix(c, ramp[5], smoothstep(0.82, 1.0, v));
  return c;
}
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
vec4 effect(vec4 col, Image tex, vec2 uv, vec2 sc) {
  float fade = 1.0;
  if (mode > 0.5) {
    float d = (sc.y - floorY) / max(1.0, refl);
    if (d < 0.0 || d > 1.0) return vec4(0.0);
    uv.x += sin(sc.y * 0.35 + time * 3.0) * 0.004 * d;
    fade = pow(1.0 - d, 1.6) * 0.5;
  }
  float h = Texel(tex, uv).r;
  h += (hash(floor(sc * 0.5) + floor(time * 24.0)) - 0.5) * 0.04;
  h = clamp((h - 0.05) / 0.92, 0.0, 1.0);
  h = pow(h, 1.45) * gain;
  vec3 c = rampAt(min(h, 1.0));
  c = c / (1.0 + 0.22 * c) * 1.22;      // soft shoulder so cores stay coloured
  return vec4(c * fade, 1.0);
}
]]
local SHIMMER_SHADER = [[
uniform Image heat;
uniform float amt;
uniform float time;
uniform float floorY;
uniform vec2 size;
vec4 effect(vec4 col, Image tex, vec2 uv, vec2 sc) {
  vec2 hv = vec2(uv.x, clamp(sc.y / floorY + 0.12, 0.0, 1.0));
  float s = smoothstep(0.08, 0.55, Texel(heat, hv).r);
  vec2 d = vec2(sin(sc.y * 0.05 - time * 7.0 + sin(sc.x * 0.021 + time) * 2.5),
                0.5 * sin(sc.y * 0.033 - time * 4.0 + sc.x * 0.017)) * amt * s / size;
  return Texel(tex, uv + d) * col;
}
]]

local function get(self, id) return self.settings:get("fire." .. id) end
local function clamp(v, a, b) return v < a and a or (v > b and b or v) end

function Visual:rebuild(cols, rows)
  self.cols, self.rows = cols, rows
  self.fire = Fire.new({ rng = self.rng, cols = cols, rows = rows })
  self.data = love.image.newImageData(cols, rows)
  self.ptr = ffi.cast("uint8_t*", self.data:getFFIPointer())
  self.image = love.graphics.newImage(self.data)
  self.image:setFilter("linear", "linear")
  self.image:setWrap("clamp", "clamp")
  self.profile = {}
end

-- mask-local coverage grid (built once): box-averaged mask, zero-padded, so a bilinear lookup is smooth-edged
local GW, GH = 112, 97
function Visual:buildCoverage()
  local mw, mh = self.mask:getDimensions()
  local grid = Shape.grid(self.mask, GW, GH)
  local cov = {}
  local stride = GW + 2
  for i = 1, (GW + 2) * (GH + 2) do cov[i] = 0 end
  for gy = 0, GH - 1 do
    for gx = 0, GW - 1 do cov[(gy + 1) * stride + gx + 2] = grid[gy * GW + gx + 1] end
  end
  self.cov, self.mAspect = cov, mw / mh
end

-- fuel map: every frame, map each grid cell through the mask's current placement (cx, cy, size, rot, yaw) into the
-- cached mask-local coverage. Reuses its tables, so no allocation and no mask resampling.
function Visual:maskFuel(mask, w, h)
  local fuel = self.fuelMap
  if not fuel then fuel = { idx = {}, w = {}, n = 0 }; self.fuelMap = fuel end
  local idx, wt = fuel.idx, fuel.w
  local cov, stride = self.cov, GW + 2
  local cols, rows, fy = self.cols, self.rows, self.floorY
  local cw, ch = w / cols, fy / rows
  local lh = mask.size * h
  local lw = lh * self.mAspect
  local rot = mask.rot or 0
  local sq = math.max(0.15, math.cos((mask.yaw or 0) * 1.2))
  local cr, sr = math.cos(rot), math.sin(rot)
  local ox, oy = mask.cx * w, mask.cy * h
  -- bounding box of the placed mask, in cells
  local hx, hy = lw * 0.5 * sq, lh * 0.5
  local ex = math.abs(cr) * hx + math.abs(sr) * hy + cw * 2
  local ey = math.abs(sr) * hx + math.abs(cr) * hy + ch * 2
  local c0, c1 = math.max(1, math.floor((ox - ex) / cw)), math.min(cols, math.ceil((ox + ex) / cw) + 1)
  local r0, r1 = math.max(1, math.floor((oy - ey) / ch)), math.min(rows, math.ceil((oy + ey) / ch) + 1)
  local n = 0
  for r = r0, r1 do
    local dy = (r - 0.5) * ch - oy
    for c = c0, c1 do
      local dx = (c - 0.5) * cw - ox
      -- rotate by -rot (clockwise rot), then undo the yaw foreshortening
      local lx = (dx * cr + dy * sr) / sq
      local ly = -dx * sr + dy * cr
      local u, v = lx / lw + 0.5, ly / lh + 0.5
      if u > -0.02 and u < 1.02 and v > -0.02 and v < 1.02 then
        local gx, gy = u * GW - 0.5, v * GH - 0.5
        local ix, iy = math.floor(gx), math.floor(gy)
        local fx, fy2 = gx - ix, gy - iy
        if ix < -1 then ix = -1 elseif ix > GW then ix = GW end
        if iy < -1 then iy = -1 elseif iy > GH then iy = GH end
        local k = (iy + 1) * stride + ix + 2
        local a = cov[k] or 0
        local b2 = (ix < GW and cov[k + 1]) or 0
        local c2 = (iy < GH and cov[k + stride]) or 0
        local d2 = (ix < GW and iy < GH and cov[k + stride + 1]) or 0
        local val = (a * (1 - fx) + b2 * fx) * (1 - fy2) + (c2 * (1 - fx) + d2 * fx) * fy2
        if val > 0.1 then
          n = n + 1
          idx[n] = (r - 1) * cols + c
          wt[n] = val
        end
      end
    end
  end
  fuel.n = n
  return fuel
end

local function spawn(self, x, y, vx, vy, life, size)
  local n = self.pn
  if n >= NP then return end
  n = n + 1
  self.pn = n
  self.px[n], self.py[n], self.vx[n], self.vy[n], self.life[n], self.maxlife[n], self.psize[n] = x, y, vx, vy, life, life, size
end

function Visual:genScenery()
  local rng = self.rng
  -- skyline: buildings and speaker stacks across 0..1
  local b, x = {}, -0.01
  while x < 1.01 do
    local bw = 0.045 + rng:float() * 0.07
    local speaker = rng:float() < 0.22
    b[#b + 1] = { x0 = x, x1 = x + bw, top = 0.14 + rng:float() * (speaker and 0.18 or 0.32), speaker = speaker, id = rng:int(1, 999) }
    x = x + bw + (rng:float() < 0.3 and 0.012 or 0)
  end
  self.buildings = b
  -- lava cracks: random-walk polylines (flat arrays, normalised to the lava floor)
  local cr = {}
  for i = 1, 16 do
    local pts = { rng:float(), rng:float() }
    for k = 1, 7 do
      pts[#pts + 1] = clamp(pts[#pts - 1] + rng:range(-0.1, 0.1), 0, 1)
      pts[#pts + 1] = clamp(pts[#pts - 1] + rng:range(-0.04, 0.12), 0, 1)
    end
    cr[i] = pts
  end
  self.cracks = cr
  self.crawl = {}
end

function Visual:update(dt, heard)
  self.heard = heard
  self.dt = dt
  self.t = self.t + dt
  local style = get(self, "style") or "classic"
  local w, h = self.vw, self.vh       -- the size last drawn at, which need not be the window
  self.w, self.h = w, h
  local floorOn = get(self, "floor")
  self.floorY = (floorOn or style == "lava") and h * (style == "lava" and 0.78 or 0.88) or h
  local cols = clamp(math.floor(get(self, "grid") or 200), 60, 360)
  local rows = math.max(12, math.floor(cols * self.floorY / w))
  if cols ~= self.cols or rows ~= self.rows then self:rebuild(cols, rows) end
  cols, rows = self.cols, self.rows
  local f = self.fire
  local fx = math.max(0, heard.fx or 1)
  local energy, snap, wob = heard.energy, heard.snap or 0, heard.wobble or 0
  local pace = heard.pace or 1
  local height = math.max(0.3, get(self, "height") or 1.5)
  local sparks = get(self, "sparks") or 1
  self.sparkRate = sparks

  -- profile: where the fuel is, per style
  local prof = self.profile
  local ringOn = style == "ring"
  for c = 1, cols do
    local u = (c - 0.5) / cols
    local p = 1
    if style == "bonfire" then
      local d = (u - 0.5) / 0.17
      p = math.exp(-d * d) * (0.8 + 0.4 * f:noise(c * 0.3, 7))
    elseif ringOn then
      p = 0.05
    elseif style == "lava" then
      p = 0.45 + 0.4 * f:noise(c * 0.08, 11)
    end
    prof[c] = p
  end

  -- the mask is a heat source: smooth, kick-driven, breaking into blobs on wobble
  local mask = heard.mask
  local amount = get(self, "mask") or 1
  self.maskLevel = 0
  local fuel, level, brk
  if mask and mask.data ~= self.mask then
    self.mask, self.cov = mask.data, nil
    if self.mask then self:buildCoverage() end
  end
  if mask and mask.image and self.mask and mask.alpha > 0.01 and amount > 0 then
    fuel = self:maskFuel(mask, w, h)
    level = math.min(0.78, mask.alpha * amount * (0.4 + 0.2 * energy + 0.25 * (mask.pulse or snap)))
    brk = math.max(0, wob - 0.25) * 0.8
    self.maskLevel = level
  end

  local lash = get(self, "lash") or 1
  local speed = clamp(pace ^ 0.8, 0.4, 1.5)
  local turb = (get(self, "turb") or 1) * (1 + wob * 0.6)
  local cool = (get(self, "cooling") or 1) / height * (style == "lava" and 3 or 1) * (pace < 0.8 and 0.85 or 1)
  local wind = (get(self, "wind") or 0) + wob * lash * 1.6 * math.sin(self.t * 15) + lash * 0.25 * math.sin(self.t * 0.9) * (0.4 + energy)
  f:update(dt, energy, heard.wave, {
    fuel = fuel, fuelLevel = level, fuelBreak = brk,
    cooling = cool, wind = wind, turb = turb * 0.8, profile = prof, speed = speed * (get(self, "speed") or 1),
    wave = get(self, "wave") or 1, sparks = sparks,
    hist = heard.hist, histAmount = (get(self, "histwave") or 1) * 0.8,
    noflecks = style ~= "classic",
  })

  -- kick jets: tall tongues where the waveform is loudest
  local wave = heard.wave
  local beat = heard.beat
  if beat and wave and #wave > 0 and (get(self, "jets") or 1) > 0 then
    local bins, used, n = self.bins, self.used, #wave
    local per = n / BINS
    for b = 1, BINS do
      local s = 0
      for i = math.floor((b - 1) * per) + 1, math.floor(b * per) do s = s + math.abs(wave[i] or 0) end
      bins[b] = s / per * (0.6 + 0.8 * self.rng:float())
      used[b] = false
    end
    local count = (heard.strength or 1) > 1.1 and 3 or 2
    local jets = get(self, "jets") or 1
    local power = math.min(1.6, (0.6 + 0.5 * (heard.strength or 1)) * jets)
    for _ = 1, count do
      local best, bi = -1, 1
      for b = 1, BINS do if not used[b] and bins[b] > best then best, bi = bins[b], b end end
      used[bi] = true
      local col = (bi - 0.5) / BINS * cols
      f:jet(col, power, cols * 0.022)
      if sparks > 0 and fx > 0 then
        for _ = 1, math.floor(9 * sparks * fx * power) do
          spawn(self, (col + self.rng:range(-3, 3)) / cols, self.floorY / h, self.rng:range(-0.22, 0.22), -self.rng:range(0.7, 1.9) * power, self.rng:range(0.8, 1.9), self.rng:range(1.5, 3.2))
        end
      end
    end
  end

  -- style extras that write straight into the heat grid
  local heat = f.heat
  if ringOn then
    self.expand = math.max((self.expand or 0) - dt * 1.6, snap)
    local rr = 0.17 + 0.17 * self.expand
    local cx, cy = cols / 2, rows * 0.58
    local steps = math.floor(cols * 1.4)
    local rx, ry = rr * cols * 0.5 * (h / w * 1.78), rr * rows * 1.1
    for k = 0, steps - 1 do
      local a = k / steps * math.pi * 2
      local c, r = math.floor(cx + math.cos(a) * rx + 0.5), math.floor(cy + math.sin(a) * ry + 0.5)
      if c >= 1 and c <= cols and r >= 1 and r < rows - 1 then
        local v = (0.55 + 0.45 * f:noise(k * 0.3, self.t * 3)) * (0.7 + 0.5 * energy)
        local i = (r - 1) * cols + c
        if v > heat[i] then heat[i] = v > 1 and 1 or v end
      end
    end
  elseif style == "lava" then
    local bl = self.blobs
    if (beat or self.rng:float() < dt * 0.9) and #bl < 14 then
      bl[#bl + 1] = { x = self.rng:range(0.05, 0.95) * cols, y = rows - 2, r = self.rng:range(2.5, 6) * (beat and 1.4 or 1), vy = self.rng:range(4, 9) + (beat and 8 * snap or 0), life = 1 }
    end
    for i = #bl, 1, -1 do
      local b = bl[i]
      b.y = b.y - b.vy * dt * speed
      b.vy = b.vy * (1 - dt * 0.35)
      b.x = b.x + math.sin(self.t * 2 + i) * dt * 3
      b.life = b.life - dt * 0.28
      if b.life <= 0 or b.y < -b.r then
        bl[i] = bl[#bl]; bl[#bl] = nil
      else
        local v = 0.5 + 0.5 * b.life
        for r = math.max(1, math.floor(b.y - b.r)), math.min(rows - 1, math.ceil(b.y + b.r)) do
          for c = math.max(1, math.floor(b.x - b.r)), math.min(cols, math.ceil(b.x + b.r)) do
            local d = ((c - b.x) / b.r) ^ 2 + ((r - b.y) / b.r) ^ 2
            if d < 1 then
              local k = (r - 1) * cols + c
              local hv = v * (1 - d * 0.5)
              if hv > heat[k] then heat[k] = hv end
            end
          end
        end
      end
    end
  end

  -- embers: a steady trickle where the base is hot
  if fx > 0 and (get(self, "embers") ~= false) and sparks > 0 then
    self.acc = self.acc + dt * (14 + 90 * energy) * sparks * fx * (style == "lava" and 0.6 or 1)
    local base = (rows - 2) * cols
    while self.acc >= 1 do
      self.acc = self.acc - 1
      local c = self.rng:int(1, cols)
      if heat[base + c] > 0.3 then
        spawn(self, (c - 0.5) / cols, self.floorY / h * 0.97, self.rng:range(-0.05, 0.05) + wind * 0.04, -self.rng:range(0.25, 0.9) * (0.7 + energy), self.rng:range(1, 2.4), self.rng:range(1, 2.2))
      end
    end
  end
  -- particles: gravity, drift, fade (swap-remove)
  local i = 1
  local g = 1.1 * (pace < 0.8 and 1.4 or 1)
  while i <= self.pn do
    local life = self.life[i] - dt
    if life <= 0 or self.py[i] < -0.1 then
      local n = self.pn
      self.px[i], self.py[i], self.vx[i], self.vy[i] = self.px[n], self.py[n], self.vx[n], self.vy[n]
      self.life[i], self.maxlife[i], self.psize[i] = self.life[n], self.maxlife[n], self.psize[n]
      self.pn = n - 1
    else
      self.life[i] = life
      self.vy[i] = self.vy[i] + g * dt * 0.45
      self.vx[i] = self.vx[i] + (f:noise(self.py[i] * 6, self.t * 2 + i) - 0.5) * dt * (0.8 + wob * 3) + wind * dt * 0.05
      self.px[i] = self.px[i] + self.vx[i] * dt * (h / w)
      self.py[i] = self.py[i] + self.vy[i] * dt
      i = i + 1
    end
  end
end

function Visual:upload()
  local heat, p = self.fire.heat, self.ptr
  for i = 0, self.cols * self.rows - 1 do
    local v = math.floor(heat[i + 1] * 255 + 0.5)
    local o = i * 4
    p[o], p[o + 1], p[o + 2], p[o + 3] = v, v, v, 255
  end
  self.image:replacePixels(self.data)
end

function Visual:updateStops(heard)
  local colors = get(self, "colors") or "flame"
  if colors == "palette" then
    local pal = heard.palette or "fire"
    Fire.stops("palette", function(t) return Palette.color(pal, t) end, 0.0 + (heard.hue or 0) * 0, self.stops)
  else
    Fire.stops(colors == "blue" and "blue" or (colors == "green" and "green" or (colors == "magma" and "magma" or "flame")), nil, nil, self.stops)
  end
end

local function ensureCanvas(self, w, h)
  if not self.canvas or self.cw ~= w or self.ch ~= h then
    self.canvas = love.graphics.newCanvas(w, h)
    self.cw, self.ch = w, h
  end
end

local function setStops(shader, s)
  shader:send("ramp", s[1], s[2], s[3], s[4], s[5], s[6])
end

function Visual:drawFloor(g, w, h, heard, style)
  local fy = self.floorY
  if fy >= h - 1 then return end
  local stops = self.stops
  local heat, cols, rows = self.fire.heat, self.cols, self.rows
  local bed = (rows - 2) * cols
  local energy = heard.energy
  -- dark floor
  g.setBlendMode("alpha")
  if style == "lava" then g.setColor(0.07, 0.015, 0.01, 1) else g.setColor(0.02, 0.015, 0.015, 1) end
  g.rectangle("fill", 0, fy, w, h - fy)
  g.setBlendMode("add")
  -- reflection of the flames
  local refl = (h - fy) * 1.0
  g.setShader(self.shader)
  setStops(self.shader, stops)
  self.shader:send("mode", 1); self.shader:send("refl", refl); self.shader:send("floorY", fy)
  g.setColor(1, 1, 1, 1)
  g.draw(self.image, 0, fy + refl, 0, w / self.cols, -refl / self.rows)
  g.setShader()
  -- glow strip + ember bed
  local N = 56
  for k = 0, N do
    local c = clamp(math.floor(k / N * (cols - 1)) + 1, 1, cols)
    local hb = heat[bed + c]
    local fl = 0.7 + 0.3 * math.sin(self.t * (6 + k % 5) + k * 1.7)
    local b = hb * fl * (0.5 + 0.6 * energy)
    local r, gg, bl = Fire.ramp_color(stops, 0.4 + 0.5 * b)
    g.setColor(r, gg, bl, b * 0.7)
    g.ellipse("fill", (k + 0.5) / N * w, fy + 2, w / N * 0.9, 3 + 9 * b)
  end
  for k = 1, 6 do
    local r, gg, bl = Fire.ramp_color(stops, 0.5)
    g.setColor(r, gg, bl, 0.05 * (0.4 + energy))
    g.rectangle("fill", 0, fy - k * 6, w, k * 12)
  end
  if style == "lava" then
    local fh = h - fy
    for i, pts in ipairs(self.cracks) do
      local n = #pts
      local flat = self.crawl[i]
      if not flat then flat = {}; self.crawl[i] = flat end
      for k = 1, n, 2 do
        flat[k] = pts[k] * w
        flat[k + 1] = fy + (pts[k + 1] ^ 1.3) * fh
      end
      local pulse = 0.35 + 0.45 * energy + 0.2 * math.sin(self.t * 2 + i)
      local r, gg, bl = Fire.ramp_color(stops, 0.55 + 0.3 * pulse)
      g.setColor(r, gg, bl, 0.25 + 0.5 * pulse)
      g.setLineWidth(2 + 2 * pulse)
      g.line(flat)
      g.setColor(1, 0.9, 0.6, 0.35 * pulse)
      g.setLineWidth(1)
      g.line(flat)
    end
  end
end

function Visual:drawForeground(g, w, h, heard, style)
  local fy = self.floorY
  local stops = self.stops
  local snap, energy = heard.snap or 0, heard.energy
  if style == "bonfire" then
    local cx = w / 2
    local span = w * 0.13
    -- coals
    g.setBlendMode("add")
    for k = -5, 5 do
      local fl = 0.6 + 0.4 * math.sin(self.t * 5 + k * 2.3)
      local r, gg, b = Fire.ramp_color(stops, 0.45 + 0.35 * fl * (0.6 + energy))
      g.setColor(r, gg, b, 0.5 * fl)
      g.ellipse("fill", cx + k * span / 5, fy - 4, span / 7, 7)
    end
    -- logs
    g.setBlendMode("alpha")
    local lh = h * 0.035
    for k, a in ipairs({ -0.28, 0.25, -0.05 }) do
      local lx = cx + (k - 2) * span * 0.35
      g.push()
      g.translate(lx, fy - lh * (k == 3 and 1.1 or 0.4))
      g.rotate(a)
      g.setColor(0.06, 0.035, 0.025, 1)
      g.rectangle("fill", -span * 0.55, -lh / 2, span * 1.1, lh, lh / 2)
      local r, gg, b = Fire.ramp_color(stops, 0.5)
      g.setColor(r, gg, b, 0.35 + 0.3 * energy)
      g.setLineWidth(2)
      g.line(-span * 0.5, -lh / 2 + 1, span * 0.5, -lh / 2 + 1)
      g.pop()
    end
  elseif style == "skyline" then
    g.setBlendMode("alpha")
    local bg = heard.bg or { 0, 0, 0 }
    local wob = heard.wobble or 0
    local lit = (get(self, "colors") == "palette") and 0.5 or 0.55
    for _, b in ipairs(self.buildings) do
      local x0, x1 = b.x0 * w, b.x1 * w
      local top = fy - b.top * fy * (1 + 0.04 * snap)
      g.setColor(0.015 + bg[1] * 0.1, 0.012 + bg[2] * 0.1, 0.02 + bg[3] * 0.1, 1)
      g.rectangle("fill", x0, top, x1 - x0, fy - top + 2)
      local r, gg, bl = Fire.ramp_color(stops, lit)
      g.setColor(r, gg, bl, 0.55)
      g.rectangle("fill", x0, top, x1 - x0, 2)
      if b.speaker then
        local cw = x1 - x0
        local rad = cw * 0.3
        local slots = math.max(2, math.floor((fy - top) / (cw * 0.8)))
        for s = 1, slots do
          local cy = top + (s - 0.5) * (fy - top) / slots
          local kick = (s == 1 and 0.6 or 1) * snap
          g.setColor(0.05, 0.05, 0.06, 1)
          g.circle("fill", (x0 + x1) / 2, cy, rad * (1 + 0.12 * kick))
          g.setColor(r, gg, bl, 0.35 + 0.5 * kick)
          g.circle("line", (x0 + x1) / 2, cy, rad * (1 + 0.12 * kick))
          g.circle("fill", (x0 + x1) / 2, cy, rad * 0.3 * (1 + kick))
        end
      else
        local step = math.max(10, math.floor(h / 55))
        for wx = x0 + 6, x1 - 8, step do
          for wy = top + 8, fy - 6, step * 1.4 do
            local hsh = (math.sin(wx * 12.9898 + wy * 78.233 + b.id) * 43758.5453) % 1
            if hsh > 0.62 and (wob < 0.3 or hsh > 0.62 + wob * 0.3 * (0.5 + 0.5 * math.sin(self.t * 20 + wx))) then
              g.setColor(r, gg, bl, 0.25 + 0.35 * hsh)
              g.rectangle("fill", wx, wy, step * 0.45, step * 0.6)
            end
          end
        end
      end
    end
  end
end

function Visual:draw(w, h)
  local g = love.graphics
  local heard = self.heard
  if not heard or not self.image then return end
  self.vw, self.vh = w, h
  local style = get(self, "style") or "classic"
  local bg = heard.bg or { 0, 0, 0 }
  ensureCanvas(self, w, h)
  self:updateStops(heard)
  self:upload()
  local fy = self.floorY
  local prev = g.getCanvas()
  g.push("all")
  g.setCanvas(self.canvas)
  g.clear(bg[1] * 0.4, bg[2] * 0.4, bg[3] * 0.4, 1)
  g.setBlendMode("add")
  g.setShader(self.shader)
  setStops(self.shader, self.stops)
  self.shader:send("mode", 0); self.shader:send("time", self.t); self.shader:send("floorY", fy)
  self.shader:send("refl", 1); self.shader:send("gain", 1.0)
  g.setColor(1, 1, 1, 1)
  g.draw(self.image, 0, 0, 0, w / self.cols, fy / self.rows)
  g.setShader()
  if self.floorOnDraw ~= false then self:drawFloor(g, w, h, heard, style) end
  -- embers: streaks that follow their velocity
  if get(self, "embers") ~= false then
    g.setBlendMode("add")
    g.setLineWidth(1)
    for i = 1, self.pn do
      local k = self.life[i] / self.maxlife[i]
      local r, gg, b = Fire.ramp_color(self.stops, 0.45 + 0.55 * k)
      g.setColor(r, gg, b, math.min(1, k * 1.6))
      local x, y = self.px[i] * w, self.py[i] * h
      local s = self.psize[i] * (0.5 + k * 0.7)
      g.setLineWidth(s)
      g.line(x, y, x - self.vx[i] * h * 0.03, y - self.vy[i] * h * 0.03)
    end
  end
  -- the mask smoulders through the flames
  local mask = heard.mask
  if self.maskLevel > 0.01 and mask and mask.image then
    local iw, ih = mask.image:getDimensions()
    local lh = mask.size * h
    local lw = lh * iw / ih
    local sq = math.max(0.15, math.cos((mask.yaw or 0) * 1.2))
    local r, gg, b = Fire.ramp_color(self.stops, 0.6)
    g.setBlendMode("add")
    g.setColor(r, gg, b, self.maskLevel * 0.1)
    g.draw(mask.image, mask.cx * w, mask.cy * h, mask.rot or 0, lw / iw * sq, lh / ih, iw / 2, ih / 2)
  end
  g.setCanvas(prev)
  g.setBlendMode("alpha", "premultiplied")
  local shim = (get(self, "shimmer") or 1) * (0.6 + 0.8 * (heard.energy or 0) + (heard.wobble or 0)) * 5
  if shim > 0.05 then
    g.setShader(self.shimmer)
    self.shimmer:send("heat", self.image)
    self.shimmer:send("amt", shim)
    self.shimmer:send("time", self.t)
    self.shimmer:send("floorY", fy)
    self.shimmer:send("size", { w, h })
  end
  g.setColor(1, 1, 1, 1)
  g.draw(self.canvas, 0, 0)
  g.setShader()
  g.setBlendMode("alpha")
  self:drawForeground(g, w, h, heard, style)
  g.pop()
end

function Visual:release()
  self.canvas = nil
end

return {
  id = "fire", label = "Fire", order = 60, forms = true,
  traits = { calm = 0.3, groove = 0.7, wobble = 0.6, fast = 0.5, intense = 0.85 },
  settings = {
    { id = "fire.style", label = "Style", type = "choice", default = "classic", options = {
      { value = "classic", label = "Classic flames" }, { value = "bonfire", label = "Bonfire" }, { value = "lava", label = "Lava" },
      { value = "ring", label = "Ring of fire" }, { value = "skyline", label = "Skyline / speaker stacks" } } },
    { id = "fire.colors", label = "Fire colours", type = "choice", default = "flame", options = {
      { value = "flame", label = "Flame" }, { value = "palette", label = "Follow palette" }, { value = "blue", label = "Blue gas" },
      { value = "green", label = "Green toxic" }, { value = "magma", label = "Magma" } } },
    { id = "fire.height", label = "Flame height", type = "number", min = 0.4, max = 3, step = 0.1, default = 1.1 },
    { id = "fire.cooling", label = "Cooling", type = "number", min = 0.3, max = 2.5, step = 0.1, default = 1.3 },
    { id = "fire.turb", label = "Turbulence (tongues)", type = "number", min = 0, max = 1.5, step = 0.1, default = 1 },
    { id = "fire.wind", label = "Wind", type = "number", min = -1, max = 1, step = 0.1, default = 0 },
    { id = "fire.speed", label = "Rise speed", type = "number", min = 0.4, max = 2, step = 0.1, default = 1 },
    { id = "fire.grid", label = "Grid detail (columns)", type = "number", min = 80, max = 320, step = 20, default = 200 },
    { id = "fire.wave", label = "Waveform influence", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "fire.jets", label = "Kick jets", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "fire.histwave", label = "History wave", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "fire.lash", label = "Wobble lashes sideways", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "fire.sparks", label = "Sparks and flecks", type = "number", min = 0, max = 3, step = 0.1, default = 1 },
    { id = "fire.shimmer", label = "Heat shimmer", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "fire.embers", label = "Flying embers", type = "boolean", default = true },
    { id = "fire.floor", label = "Glowing floor and reflection", type = "boolean", default = true },
    { id = "fire.mask", label = "Form the mask shape", type = "number", min = 0, max = 1.5, step = 0.05, default = 1 },
  },
  new = function(ctx)
    local self = setmetatable({
      rng = ctx.rng, settings = ctx.settings, t = 0, dt = 0, maskLevel = 0, acc = 0, expand = 0,
      vw = 800, vh = 600, pn = 0, px = {}, py = {}, vx = {}, vy = {}, life = {}, maxlife = {}, psize = {},
      bins = {}, used = {}, blobs = {}, stops = Fire.stops("flame"), floorY = 0,
    }, Visual)
    for i = 1, NP do self.px[i], self.py[i], self.vx[i], self.vy[i], self.life[i], self.maxlife[i], self.psize[i] = 0, 0, 0, 0, 0, 1, 1 end
    self.shader = love.graphics.newShader(FLAME_SHADER)
    self.shimmer = love.graphics.newShader(SHIMMER_SHADER)
    self:genScenery()
    self:rebuild(200, 100)
    return self
  end,
}
