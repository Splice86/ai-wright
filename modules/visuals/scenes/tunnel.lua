-- Warp Tunnel: an infinite tunnel in polar coordinates (GLSL). It creeps forward between kicks and lunges on each kick;
-- the audio waveform is mapped around the angle (a wavy tube) and the kick history along the depth (rings bulge with past kicks).
local Palette = require("modules.fx.palette")

local SRC = [[
extern Image tex;          // 128x2: row 0 = waveform, row 1 = kick history (both 0..1 encoded)
extern vec2 res;
extern float dist, twist, roll, fov, radius, deform, fog, density, glow, pulseAmt, snap, energy, strobe, wob, time;
extern float pattern;
extern vec3 pa, pb, pc, pd, bgc;
const float PI = 3.14159265;
vec3 pal(float t) { return clamp(pa + pb * cos(6.28318 * (pc * t + pd)), 0.0, 1.0); }
float wave(float a) { return texture2D(tex, vec2(fract(a), 0.25)).r * 2.0 - 1.0; }
float hist(float k) { return texture2D(tex, vec2(clamp(k, 0.0, 1.0), 0.75)).r; }
vec4 effect(vec4 col, Image t, vec2 uv, vec2 sc) {
  vec2 p = (sc - 0.5 * res) / (0.5 * res.y);
  p += vec2(sin(time * 61.0), cos(time * 53.0)) * wob * 0.04;
  float cr = cos(roll), sr = sin(roll);
  p = mat2(cr, -sr, sr, cr) * p;
  float r = max(length(p), 0.0005);
  float ang = atan(p.y, p.x) / (2.0 * PI) + 0.5;
  float d0 = radius / (r * fov);
  float h = hist(1.0 - d0 * 0.06);
  float w = wave(ang) + wave(1.0 - ang) * 0.0;
  float R = radius * (1.0 + deform * 0.15 * w + h * 0.3 * deform + snap * 0.08);
  float d = R / (r * fov);
  float z = d + dist;
  float a = ang + twist * z * 0.02 + 0.0;
  float seg = 12.0;
  float v = 0.0; float edge = 0.0;
  if (pattern < 0.5) {            // checker
    vec2 c = vec2(a * seg, z * density * 0.5);
    float ck = mod(floor(c.x) + floor(c.y), 2.0);
    vec2 f = abs(fract(c) - 0.5);
    v = ck; edge = smoothstep(0.42, 0.5, max(f.x, f.y));
  } else if (pattern < 1.5) {     // grid
    vec2 c = vec2(a * seg, z * density * 0.5);
    vec2 f = abs(fract(c) - 0.5);
    edge = smoothstep(0.4, 0.5, max(f.x, f.y)); v = 0.15;
  } else if (pattern < 2.5) {     // rings
    float f = abs(fract(z * density * 0.25) - 0.5);
    edge = smoothstep(0.3, 0.5, f); v = 0.1 + 0.4 * step(0.5, fract(a * seg));
  } else {                        // hex
    vec2 q = vec2(a * seg * 1.1547, z * density * 0.5);
    q.x += 0.5 * floor(q.y);
    vec2 f = abs(fract(q) - 0.5);
    float hx = max(f.x * 0.866 + f.y * 0.5, f.y);
    edge = smoothstep(0.4, 0.5, hx); v = 0.1 + 0.3 * fract(floor(q.x) * 0.37 + floor(q.y) * 0.61);
  }
  float fade = exp(-d * fog * 0.15);
  float tcol = z * 0.04 + a * 0.5 + time * 0.02;
  vec3 c = pal(tcol) * (v * 0.8 + edge * 1.1);
  // light pulses travelling down the tube, brighter on kicks
  float band = pulseAmt * smoothstep(0.85, 1.0, sin((z - dist * 0.0) * 1.3 - time * 3.0) * 0.5 + 0.5);
  c += pal(tcol + 0.5) * band * (0.4 + snap * 1.5);
  c *= (0.7 + energy * 0.6 + h * 0.5);
  c = mix(bgc, c, fade);
  // inner glow at the vanishing point
  float g = glow * (0.02 / (r * r + 0.02)) * (0.4 + energy * 1.4);
  c += pal(time * 0.05 + 0.3) * g * 0.6;
  c += vec3(strobe);
  return vec4(c, 1.0) * col;
}
]]

local function clamp(x, a, b) return x < a and a or (x > b and b or x) end

local Visual = {}
Visual.__index = Visual

function Visual:update(dt, heard)
  self.heard = heard
  local s = self.settings
  local speed = s:get("tunnel.speed")
  local pace = heard.pace or 1
  self.time = self.time + dt
  -- creep between kicks, lunge on kicks (snap), jump back and forth with the wobble
  self.dist = self.dist + dt * speed * pace * (0.5 + (heard.energy or 0) * 2) + (heard.snap or 0) * dt * speed * 14 * s:get("tunnel.surge")
  self.roll = self.roll + dt * s:get("tunnel.roll") * (0.3 + (heard.energy or 0))
  self.strobe = (s:get("tunnel.strobe") and heard.beat) and 0.35 * (heard.strength or 1) or self.strobe * math.max(0, 1 - dt * 14)
  local wave, hist, d = heard.wave, heard.hist, self.data
  for i = 0, 127 do
    local wv = wave and wave[i + 1] or 0
    local hv = hist and hist[1 + math.floor(i * 119 / 127)] or 0
    d:setPixel(i, 0, clamp(wv * 0.5 + 0.5, 0, 1), 0, 0, 1)
    d:setPixel(i, 1, clamp(hv, 0, 1), 0, 0, 1)
  end
  self.img:replacePixels(d)
end

function Visual:draw(w, h)
  local g, s, heard = love.graphics, self.settings, self.heard or {}
  local fx = math.max(0, heard.fx or 1)
  local pal = Palette.params(heard.palette)
  local bg = heard.bg or { 0, 0, 0 }
  local sh = self.shader
  local wob = (heard.wobble or 0) * (1 + (heard.shake or 0))
  sh:send("tex", self.img)
  sh:send("res", { w, h })
  sh:send("dist", self.dist + wob * math.sin(self.time * 40) * 0.3)
  sh:send("twist", s:get("tunnel.twist") * (1 + (heard.energy or 0)))
  sh:send("roll", self.roll)
  sh:send("fov", s:get("tunnel.fov"))
  sh:send("radius", s:get("tunnel.radius"))
  sh:send("deform", s:get("tunnel.deform"))
  sh:send("fog", s:get("tunnel.fog"))
  sh:send("density", s:get("tunnel.rings"))
  sh:send("glow", s:get("tunnel.glow") * fx)
  sh:send("pulseAmt", s:get("tunnel.pulse") and clamp(fx, 0, 1.5) or 0)
  sh:send("snap", heard.snap or 0)
  sh:send("energy", heard.energy or 0)
  sh:send("strobe", self.strobe * fx)
  sh:send("wob", wob)
  sh:send("time", self.time)
  sh:send("pattern", ({ checker = 0, grid = 1, rings = 2, hex = 3 })[s:get("tunnel.pattern")] or 0)
  sh:send("pa", pal.a); sh:send("pb", pal.b); sh:send("pc", pal.c); sh:send("pd", pal.d)
  sh:send("bgc", { bg[1] * 0.5, bg[2] * 0.5, bg[3] * 0.5 })
  g.push("all")
  g.setShader(sh)
  g.setColor(1, 1, 1, 1)
  g.rectangle("fill", 0, 0, w, h)
  g.pop()
end

function Visual:release()
  if self.img then self.img:release() end
  if self.shader then self.shader:release() end
end

return {
  id = "tunnel", label = "Warp Tunnel", order = 80,
  traits = { calm = 0.3, groove = 0.7, wobble = 0.6, fast = 0.8, intense = 0.8 },
  settings = {
    { id = "tunnel.speed", label = "Flight speed", type = "number", min = 0, max = 4, step = 0.1, default = 1 },
    { id = "tunnel.surge", label = "Kick lunge", type = "number", min = 0, max = 3, step = 0.1, default = 1 },
    { id = "tunnel.twist", label = "Twist", type = "number", min = -6, max = 6, step = 0.1, default = 1.5 },
    { id = "tunnel.pattern", label = "Wall pattern", type = "choice", default = "checker", options = {
      { value = "checker", label = "Checker" }, { value = "grid", label = "Grid" },
      { value = "rings", label = "Rings" }, { value = "hex", label = "Hex" } } },
    { id = "tunnel.rings", label = "Ring density", type = "number", min = 0.5, max = 6, step = 0.1, default = 2 },
    { id = "tunnel.radius", label = "Tunnel radius", type = "number", min = 0.2, max = 1.5, step = 0.05, default = 0.6 },
    { id = "tunnel.deform", label = "Wave deformation", type = "number", min = 0, max = 2, step = 0.05, default = 1 },
    { id = "tunnel.fog", label = "Depth fade", type = "number", min = 0, max = 4, step = 0.1, default = 1.2 },
    { id = "tunnel.pulse", label = "Light pulse rings", type = "boolean", default = true },
    { id = "tunnel.roll", label = "Roll", type = "number", min = -3, max = 3, step = 0.1, default = 0.2 },
    { id = "tunnel.fov", label = "Field of view", type = "number", min = 0.5, max = 2, step = 0.05, default = 1 },
    { id = "tunnel.strobe", label = "Strobe on kicks", type = "boolean", default = false },
    { id = "tunnel.glow", label = "Inner glow", type = "number", min = 0, max = 2, step = 0.05, default = 0.8 },
  },
  new = function(ctx)
    local data = love.image.newImageData(128, 2)
    local img = love.graphics.newImage(data)
    img:setFilter("linear", "linear")
    img:setWrap("repeat", "clampzero")
    return setmetatable({
      settings = ctx.settings, shader = love.graphics.newShader(SRC), data = data, img = img,
      dist = 0, roll = 0, time = 0, strobe = 0,
    }, Visual)
  end,
}
