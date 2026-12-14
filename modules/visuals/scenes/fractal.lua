-- Fractal zoom: a full-screen Julia / Mandelbrot / burning-ship explorer in a shader.
-- It creeps inward between kicks and dives on each kick. When the depth limit is reached it eases back out and hops to
-- another preset point. The Julia constant orbits and is nudged by `wave` and `hist`; wobble jitters it.
-- Colour is the smooth iteration count through the palette; the palette phase steps on every beat.
-- Extra effects (scaled by `heard.fx`): orbit-trap glow, kick pulse of the iteration count, wobble jump.
local Palette = require("modules.fx.palette")

local SRC = [[
extern vec2 res; extern vec2 center; extern float scale; extern float rot; extern vec2 cc; extern vec2 z0;
extern int ftype; extern int maxIter; extern float pal; extern float bands; extern float sym; extern float trapAmt;
extern vec3 pa; extern vec3 pb; extern vec3 pc; extern vec3 pd; extern vec3 inner; extern vec3 bgc; extern float energy;
vec4 effect(vec4 col, Image tex, vec2 tc, vec2 sc) {
  vec2 p = (sc - 0.5 * res) / res.y;
  if (sym > 1.5) {
    float a = atan(p.y, p.x), r = length(p);
    float seg = 6.2831853 / sym;
    a = abs(mod(a, seg) - 0.5 * seg);
    p = r * vec2(cos(a), sin(a));
  }
  float cr = cos(rot), sr = sin(rot);
  p = vec2(cr * p.x - sr * p.y, sr * p.x + cr * p.y) * scale + center;
  vec2 z, c;
  if (ftype == 0) { z = p; c = cc; } else { z = z0; c = p; }
  float trap = 1e9; int n = 0; bool esc = false; float m2 = 0.0;
  for (int i = 0; i < 600; i++) {
    if (i >= maxIter) break;
    if (ftype == 2) z = abs(z);
    z = vec2(z.x * z.x - z.y * z.y, 2.0 * z.x * z.y) + c;
    m2 = dot(z, z);
    if (m2 < 16.0) trap = min(trap, abs(sqrt(m2) - 0.7));
    n = i;
    if (m2 > 256.0) { esc = true; break; }
  }
  vec3 outc = inner;
  if (esc) {
    float mu = float(n) + 1.0 - log2(log2(m2) * 0.5);
    if (bands > 1.5) mu = floor(mu * bands * 0.25) / (bands * 0.25);
    float t = sqrt(mu) * 0.22 + pal;
    outc = pa + pb * cos(6.2831853 * (pc * t + pd));
    
  }
  outc += trapAmt * 0.4 * exp(-trap * 60.0) * (pa + pb * cos(6.2831853 * (pc * (pal + 0.5) + pd))) * (0.6 + energy);
  return vec4(outc + bgc * 0.15, 1.0);
}
]]

-- preset targets per type: x, y, max log-zoom depth (float precision limits how far we can go)
local PRESETS = {
  [0] = { { 0.0, 0.0, 4.0 }, { 0.0, 0.0, 3.0 }, { 0.0, 0.0, 5.0 } },
  [1] = { { -0.7436, 0.1318, 8.0 }, { -0.16, 1.0375, 7.5 }, { -1.7499, 0.0, 7.0 }, { 0.2549, 0.0005, 7.0 } },
  [2] = { { -1.7443, -0.0173, 6.5 }, { -1.62, -0.03, 5.5 }, { -1.86, -0.005, 6.5 } },
}
local TYPES = { julia = 0, mandel = 1, ship = 2 }
local TWO_PI = math.pi * 2

local Visual = {}
Visual.__index = Visual

function Visual:preset()
  local list = PRESETS[self.ftype]
  self.pi = (self.pi % #list) + 1
  local p = list[self.pi]
  self.cx, self.cy, self.maxz = p[1], p[2], p[3]
end

local function get(self, id) return self.s:get("fractal." .. id) end

function Visual:update(dt, heard)
  self.heard = heard
  local kind = TYPES[get(self, "type")] or 0
  if kind ~= self.ftype then self.ftype = kind; self.pi = 0; self.zoom = 0; self.dir = 1; self:preset() end
  local pace = heard.pace or 1
  self.time = self.time + dt * pace
  local snap, fx = heard.snap or 0, math.max(0, heard.fx or 1)
  local speed, dive = get(self, "speed"), get(self, "dive")

  -- zoom accumulator: slow creep, kick dive; at the depth limit ease back out, then hop to the next preset
  if self.dir > 0 then
    self.zoom = self.zoom + (0.10 * speed + snap * dive * 0.9) * dt * pace
    if self.zoom >= self.maxz then self.dir = -1 end
  else
    self.zoom = self.zoom - math.max(0.6, self.zoom * 0.5) * dt * (0.6 + speed * 0.4)
    if self.zoom <= 0 then self.zoom = 0; self.dir = 1; self:preset() end
  end

  if heard.beat then
    self.palphase = self.palphase + get(self, "cycle") * 0.06 * (0.5 + (heard.strength or 1))
    self.kick = 1
  end
  self.kick = math.max(0, self.kick - dt * 4)
  self.palphase = self.palphase + dt * get(self, "cycle") * 0.02
  self.rotation = self.rotation + dt * get(self, "rotate") * 0.15 * pace + snap * 0.01 * get(self, "rotate")

  -- Julia constant: orbit + audio nudges
  local morph = get(self, "morph")
  local wsum, wabs = 0, 0
  local wave = heard.wave
  if wave then
    for i = 1, #wave, 4 do wsum = wsum + wave[i]; wabs = wabs + math.abs(wave[i]) end
    wsum, wabs = wsum / (#wave / 4), wabs / (#wave / 4)
  end
  local hsum, hn = 0, 0
  local hist = heard.hist
  if hist then
    for i = 1, #hist, 3 do hsum = hsum + hist[i]; hn = hn + 1 end
    hsum = hsum / math.max(1, hn)
  end
  local a = self.time * 0.12
    local nx = morph * (wsum * 0.5 + hsum * 0.12 + snap * 0.02)
  local ny = morph * (wabs * 0.25 - hsum * 0.08)
  local wob = (heard.wobble or 0) * get(self, "jolt") * fx
  self.jx = (self.jx or 0) * 0.7 + 0.3 * wob * 0.03 * math.sin(self.time * 41)
  self.jy = (self.jy or 0) * 0.7 + 0.3 * wob * 0.03 * math.cos(self.time * 53)
  self.ccx = (0.5 * math.cos(a) - 0.25 * math.cos(2 * a)) * 1.04 + nx * 0.3 + self.jx
  self.ccy = (0.5 * math.sin(a) - 0.25 * math.sin(2 * a)) * 1.04 + ny * 0.3 + self.jy
  self.z0x, self.z0y = nx * 0.35 + self.jx, ny * 0.35 + self.jy
end

function Visual:draw(w, h)
  local g = love.graphics
  local heard = self.heard or {}
  local fx = math.max(0, heard.fx or 1)
  local sh = self.shader
  local pp = Palette.params(heard.palette or "neon")
  local iters = get(self, "iterations") * (1 + get(self, "pulse") * self.kick * math.min(fx, 1.5) * 0.6)
  local scale = 1.6 * math.exp(-self.zoom)
  local bg = heard.bg or { 0, 0, 0 }
  local ic = get(self, "inner")
  local inner = ic == "bg" and { bg[1], bg[2], bg[3] } or ic == "white" and { 0.9, 0.9, 0.95 } or { 0.01, 0.01, 0.02 }
  sh:send("res", { w, h })
  local cx, cy = self.cx, self.cy
  if self.ftype == 0 then
    -- Julia: dive towards beta = (1 + sqrt(1 - 4c)) / 2, a point that always lies on the Julia set
    local re, im = 1 - 4 * self.ccx, -4 * self.ccy
    local r = math.sqrt(math.sqrt(re * re + im * im))
    local th = math.atan2(im, re) * 0.5
    local k = 1 - math.exp(-self.zoom * 1.5)
    cx, cy = (0.5 + 0.5 * r * math.cos(th)) * k, (0.5 * r * math.sin(th)) * k
  end
  sh:send("center", { cx, cy })
  sh:send("scale", scale)
  sh:send("rot", self.rotation)
  sh:send("cc", { self.ccx, self.ccy })
  sh:send("z0", { self.z0x, self.z0y })
  sh:send("ftype", self.ftype)
  sh:send("maxIter", math.min(600, math.floor(iters + self.zoom * 18)))
  sh:send("pal", self.palphase)
  sh:send("bands", get(self, "bands"))
  sh:send("sym", get(self, "symmetry"))
  sh:send("trapAmt", get(self, "glow") * math.min(fx, 2) * 0.4)
  sh:send("pa", pp.a); sh:send("pb", pp.b); sh:send("pc", pp.c); sh:send("pd", pp.d)
  sh:send("inner", inner)
  sh:send("bgc", { bg[1], bg[2], bg[3] })
  sh:send("energy", heard.energy or 0)
  g.push("all")
  g.setShader(sh)
  g.setColor(1, 1, 1, 1)
  g.rectangle("fill", 0, 0, w, h)
  g.pop()
end

local function num(id, label, min, max, step, default) return { id = "fractal." .. id, label = label, type = "number", min = min, max = max, step = step, default = default } end

return {
  id = "fractal", label = "Fractal Zoom", order = 90,
  traits = { calm = 0.5, groove = 0.6, wobble = 0.6, fast = 0.4, intense = 0.6 },
  settings = {
    { id = "fractal.type", label = "Fractal", type = "choice", default = "julia",
      options = { { value = "julia", label = "Julia" }, { value = "mandel", label = "Mandelbrot" }, { value = "ship", label = "Burning ship" } } },
    num("iterations", "Iterations", 40, 400, 10, 120),
    num("speed", "Zoom speed", 0, 3, 0.1, 1),
    num("dive", "Kick dive", 0, 3, 0.1, 1),
    num("morph", "Morph amount", 0, 3, 0.1, 1),
    num("cycle", "Palette cycling", 0, 5, 0.1, 1),
    num("bands", "Colour banding (0 = smooth)", 0, 24, 1, 0),
    num("rotate", "Rotation", -3, 3, 0.1, 0.3),
    num("symmetry", "Symmetry folds (0 = off)", 0, 12, 1, 0),
    num("glow", "Orbit-trap glow", 0, 3, 0.1, 1),
    num("pulse", "Kick iteration pulse", 0, 3, 0.1, 1),
    num("jolt", "Wobble jolt", 0, 3, 0.1, 1),
    { id = "fractal.inner", label = "Inner colour", type = "choice", default = "dark",
      options = { { value = "dark", label = "Dark" }, { value = "bg", label = "Backdrop" }, { value = "white", label = "White" } } },
  },
  new = function(ctx)
    local self = setmetatable({
      s = ctx.settings, shader = love.graphics.newShader(SRC), ftype = -1, pi = 0, zoom = 0, dir = 1, time = 0,
      palphase = 0, rotation = 0, kick = 0, cx = 0, cy = 0, maxz = 2, ccx = -0.7, ccy = 0.27, z0x = 0, z0y = 0,
    }, Visual)
    return self
  end,
}
