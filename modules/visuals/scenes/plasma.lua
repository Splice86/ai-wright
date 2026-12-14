-- Old-school plasma: a full-screen GLSL sum of sines on a warped, rotating domain, coloured by the cosine palette.
-- Time creeps between kicks and surges on them; warp follows snap; wobble jumps/flickers the domain; the audio `wave`
-- bends the pattern along one axis and `hist` (last 4 s of kicks) modulates it by distance from the centre.
local Palette = require("modules.fx.palette")

local SRC = [[
extern vec2 res;
extern float t, scale, warp, layers, shift, contrast, pix, rot, vig, sym, meta, waveAmt, wob, flick, rings;
extern vec3 pa, pb, pc, pd;
extern vec3 bg;
extern vec2 ring[4];
extern Image mask;
extern vec4 lrect; // mask placement in pixels: centre x, centre y, w, h
extern float lrot, lyaw; // mask tip (clockwise rad) and yaw swing
extern float maskAmt, maskPulse, maskWob;
extern Image audio; // 128x2: row 0 wave, row 1 hist (kick envelope, oldest first)

vec2 rotate(vec2 p, float a) { float c = cos(a), s = sin(a); return vec2(c * p.x - s * p.y, s * p.x + c * p.y); }

float lmask(vec2 q) {
  vec2 d = rotate(q - lrect.xy, -lrot);
  d.x /= max(0.15, cos(lyaw * 1.2));
  vec2 u = d / lrect.zw + 0.5;
  if (u.x < 0.0 || u.y < 0.0 || u.x > 1.0 || u.y > 1.0) return 0.0;
  return texture2D(mask, u).a;
}

vec4 effect(vec4 col, Image tex, vec2 uv, vec2 sc) {
  vec2 fc = sc;
  if (pix > 1.0) fc = floor(sc / pix) * pix + 0.5 * pix;
  vec2 p = (fc - 0.5 * res) / min(res.x, res.y);
  float r0 = length(p);
  float lm = 0.0, lf = 0.0; vec2 lg = vec2(0.0);
  if (maskAmt > 0.001) {
    float R = 0.14 * lrect.w;
    lm = lmask(fc);
    float acc = lm * 2.0, wsum = 2.0;
    for (int i = 0; i < 8; i++) {
      float a = float(i) * 0.7853982 + 0.3;
      vec2 d = vec2(cos(a), sin(a));
      float m1 = lmask(fc + d * R * 0.5), m2 = lmask(fc + d * R);
      acc += m1 + m2; wsum += 2.0;
      lg += d * (m1 * 0.5 + m2);
    }
    lf = acc / wsum;
    lg = lg / 8.0 / min(res.x, res.y);
  }
  p = rotate(p, rot);
  if (sym > 0.5 && sym < 1.5) p.x = abs(p.x);
  else if (sym > 1.5) {
    float a = atan(p.y, p.x), k = 6.2831853 / 6.0;
    a = abs(mod(a, k) - 0.5 * k);
    p = r0 * vec2(cos(a), sin(a));
  }
  p *= scale;
  if (maskAmt > 0.001) {
    // domain bends toward / swirls around the mask mass, harder on kicks, jittering on wobble
    float k = maskAmt * (1.4 + 2.0 * maskPulse);
    vec2 g = rotate(lg, rot);
    p -= g * k * scale * 2.0;
    p += vec2(-g.y, g.x) * k * scale * (1.0 + maskWob * 4.0 * sin(t * 40.0));
  }
  p += vec2(wob * 0.4, -wob * 0.3);
  float w = texture2D(audio, vec2(clamp(0.5 + 0.5 * p.y / scale, 0.0, 1.0), 0.25)).r * 2.0 - 1.0;
  float h = texture2D(audio, vec2(clamp(r0 * 1.2, 0.0, 1.0), 0.75)).r;
  p.x += w * waveAmt * 1.5;
  float v = 0.0;
  vec2 q = p;
  for (int i = 0; i < 6; i++) {
    if (float(i) >= layers) break;
    float fi = float(i);
    q += warp * vec2(sin(q.y * (1.3 + 0.4 * fi) + t * (0.7 + 0.2 * fi)), cos(q.x * (1.1 + 0.3 * fi) - t * (0.6 + 0.15 * fi)));
    v += sin(q.x * (1.0 + 0.5 * fi) + t * (1.0 + 0.3 * fi));
    v += sin((q.y * (0.8 + 0.4 * fi) + t * 0.7) * 1.0 + 0.5 * sin(q.x * 0.5 + t));
    v += sin(length(q + vec2(sin(t * 0.3 + fi), cos(t * 0.4 + fi * 1.7)) * 2.0) * (1.2 + 0.3 * fi) - t * 1.3);
  }
  v /= max(layers, 1.0) * 3.0;
  if (meta > 0.5) {
    float m = 0.0;
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      vec2 c = 1.6 * vec2(sin(t * 0.5 + fi * 1.9), cos(t * 0.37 + fi * 2.3)) / scale * 1.0;
      m += 0.35 / (0.15 + dot(p / scale - c, p / scale - c) * 4.0);
    }
    v += m * 0.5;
  }
  v += (h - 0.2) * 0.6 * waveAmt * sin(r0 * 8.0 - t);
  for (int i = 0; i < 4; i++) {
    vec2 rg = ring[i];
    if (rg.y > 0.0) v += rg.y * 0.8 * exp(-pow((r0 - rg.x) * 14.0, 2.0)) * (1.0 - rg.x * 0.8);
  }
  float sh2 = shift;
  if (maskAmt > 0.001) {
    // metaball-like field: bright blob with a hot core, palette phase shifted inside the silhouette
    float field = smoothstep(0.05, 0.6, lf);
    v += maskAmt * field * (0.5 + 0.7 * maskPulse);
    // kick ripples leave the edge: rings of constant blurred field value expanding outward
    for (int i = 0; i < 4; i++) {
      vec2 rg = ring[i];
      if (rg.y > 0.0) v += maskAmt * rg.y * 1.2 * exp(-pow((lf - (0.5 - rg.x * 0.5)) * 9.0, 2.0)) * step(0.001, lf);
    }
    sh2 += maskAmt * (0.35 * lm + 0.15 * field);
    v += maskAmt * lm * 0.25 * (1.0 - maskWob * (0.5 + 0.5 * sin(t * 37.0 + fc.y * 0.05)));
  }
  float x = v * contrast * 0.5 + 0.5;
  vec3 c = pa + pb * cos(6.2831853 * (pc * (x + sh2) + pd));
  c = mix(c, c * (0.5 + 0.5 * x), 0.3);
  if (maskAmt > 0.001) c += (pa + pb) * lm * maskAmt * (0.12 + 0.35 * maskPulse);
  c *= flick;
  c = max(c, bg);
  c *= 1.0 - vig * smoothstep(0.35, 1.0, r0 * 1.15);
  return vec4(c, 1.0) * col;
}
]]

local Visual = {}
Visual.__index = Visual

function Visual:update(dt, heard)
  self.heard = heard
  local s = self.settings
  local energy, snap, pace = heard.energy or 0, heard.snap or 0, heard.pace or 1
  local speed = s:get("plasma.speed")
  self.t = self.t + dt * speed * pace * (0.25 + 2.2 * energy * s:get("plasma.surge"))
  self.shift = self.shift + dt * s:get("plasma.cycle") * 0.1
  self.rot = self.rot + dt * s:get("plasma.rotate") * 0.15 * pace
  self.snap = snap
  -- wobble: jump back and forth and flicker
  local wob = heard.wobble or 0
  self.wobt = self.wobt + dt * 30
  self.wob = math.sin(self.wobt) * wob * s:get("plasma.wobble")
  self.flick = 1 - wob * 0.35 * s:get("plasma.wobble") * (0.5 + 0.5 * math.sin(self.wobt * 1.7))
  if heard.beat and s:get("plasma.ripples") then
    local slot = self.nextring
    self.nextring = slot % 4 + 1
    self.rings[slot] = { age = 0, str = 0.4 + 0.6 * (heard.strength or 0.7) }
  end
  for i = 1, 4 do
    local rg = self.rings[i]
    local u = self.ringdata[i]
    if rg then
      rg.age = rg.age + dt * 0.8
      if rg.age > 1 then self.rings[i] = nil; u[1], u[2] = 0, 0
      else u[1], u[2] = rg.age, rg.str * (1 - rg.age) end
    end
  end
  -- audio texture: wave row and hist row
  local wave, hist, img = heard.wave, heard.hist, self.data
  for i = 0, 127 do
    local wv = wave and wave[math.min(#wave, math.floor(i * #wave / 128) + 1)] or 0
    local hv = hist and hist[math.min(#hist, math.floor(i * #hist / 128) + 1)] or 0
    img:setPixel(i, 0, wv * 0.5 + 0.5, 0, 0, 1)
    img:setPixel(i, 1, hv, 0, 0, 1)
  end
  self.image:replacePixels(img)
end

function Visual:draw(w, h)
  local g, s, heard = love.graphics, self.settings, self.heard or {}
  local sh = self.shader
  local pal = Palette.params(heard.palette or "neon")
  local bg = heard.bg or { 0, 0, 0 }
  local fx = math.max(0, math.min(2, heard.fx or 1))
  local symmap = { none = 0, mirror = 1, kaleido = 2 }
  sh:send("res", { w, h })
  sh:send("t", self.t)
  sh:send("scale", s:get("plasma.scale"))
  sh:send("warp", s:get("plasma.warp") * (0.5 + self.snap * 0.9 * s:get("plasma.punch")) )
  sh:send("layers", s:get("plasma.layers"))
  sh:send("shift", self.shift)
  sh:send("contrast", s:get("plasma.contrast"))
  sh:send("pix", s:get("plasma.pixel"))
  sh:send("rot", self.rot)
  sh:send("vig", s:get("plasma.vignette"))
  sh:send("sym", symmap[s:get("plasma.symmetry")] or 0)
  sh:send("meta", s:get("plasma.metaballs") and 1 or 0)
  sh:send("waveAmt", s:get("plasma.audio") * math.min(1.5, 0.3 + fx))
  sh:send("wob", self.wob * fx)
  sh:send("flick", self.flick)
  sh:send("pa", pal.a); sh:send("pb", pal.b); sh:send("pc", pal.c); sh:send("pd", pal.d)
  sh:send("bg", { bg[1] * 0.4, bg[2] * 0.4, bg[3] * 0.4 })
  sh:send("ring", unpack(self.ringdata))
  sh:send("audio", self.image)
  local br, amt = heard.mask, 0
  if br and br.image and (br.alpha or 0) > 0.01 then amt = br.alpha * s:get("plasma.mask") end
  sh:send("maskAmt", amt)
  if amt > 0 then
    local lh = br.size * h
    local iw, ih = br.image:getDimensions()
    local lw = lh * iw / ih
    sh:send("mask", br.image)
    sh:send("lrect", { br.cx * w, br.cy * h, lw, lh })
    sh:send("lrot", br.rot or 0)
    sh:send("lyaw", br.yaw or 0)
    sh:send("maskPulse", br.pulse or 0)
    sh:send("maskWob", (heard.wobble or 0) * fx * 0.5)
  end
  g.push("all")
  g.setShader(sh)
  g.setColor(1, 1, 1, 1)
  g.rectangle("fill", 0, 0, w, h)
  g.pop()
end

function Visual:release()
  self.shader, self.image = nil, nil
end

return {
  id = "plasma", label = "Old-school Plasma", order = 70, forms = true,
  traits = { calm = 0.6, groove = 0.6, wobble = 0.6, fast = 0.4, intense = 0.5 },
  settings = {
    { id = "plasma.scale", label = "Pattern scale", type = "number", min = 1, max = 12, step = 0.5, default = 4 },
    { id = "plasma.speed", label = "Speed", type = "number", min = 0.1, max = 3, step = 0.1, default = 1 },
    { id = "plasma.surge", label = "Kick surge", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "plasma.warp", label = "Warp", type = "number", min = 0, max = 1.5, step = 0.05, default = 0.5 },
    { id = "plasma.punch", label = "Warp kick punch", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "plasma.layers", label = "Layers", type = "number", min = 1, max = 6, step = 1, default = 3 },
    { id = "plasma.cycle", label = "Palette cycling", type = "number", min = 0, max = 3, step = 0.1, default = 0.5 },
    { id = "plasma.contrast", label = "Contrast", type = "number", min = 0.5, max = 4, step = 0.1, default = 1.6 },
    { id = "plasma.pixel", label = "Pixel size", type = "number", min = 1, max = 32, step = 1, default = 1 },
    { id = "plasma.rotate", label = "Rotation", type = "number", min = -2, max = 2, step = 0.1, default = 0.4 },
    { id = "plasma.vignette", label = "Vignette", type = "number", min = 0, max = 1, step = 0.05, default = 0.3 },
    { id = "plasma.audio", label = "Waveform/history influence", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "plasma.wobble", label = "Wobble jitter", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "plasma.symmetry", label = "Symmetry", type = "choice", default = "none",
      options = { { value = "none", label = "None" }, { value = "mirror", label = "Mirror" }, { value = "kaleido", label = "Kaleidoscope" } } },
    { id = "plasma.metaballs", label = "Metaballs", type = "boolean", default = false },
    { id = "plasma.mask", label = "Form the mask shape", type = "number", min = 0, max = 1.5, step = 0.05, default = 1 },
    { id = "plasma.ripples", label = "Kick ripple rings", type = "boolean", default = true },
  },
  new = function(ctx)
    local data = love.image.newImageData(128, 2)
    local image = love.graphics.newImage(data)
    image:setFilter("linear", "linear")
    image:setWrap("clamp", "clamp")
    local ringdata = {}
    for i = 1, 4 do ringdata[i] = { 0, 0 } end
    return setmetatable({
      settings = ctx.settings, shader = love.graphics.newShader(SRC), data = data, image = image,
      t = love.math.random() * 100, shift = 0, rot = 0, snap = 0, wob = 0, wobt = 0, flick = 1,
      rings = {}, ringdata = ringdata, nextring = 1,
    }, Visual)
  end,
}
