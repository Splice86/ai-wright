-- fx.post: full-screen effects applied to whatever was drawn. Guide: docs/FX.md.
--
--   local Post = require("modules.fx.post")
--   local post = Post.new()
--   post:begin(w, h)               -- the visual draws from here into an off-screen picture
--   ... draw the picture ...
--   post:finish(p, heard)          -- draws it to the screen with the effects in `p` switched on
--
-- p (all 0 = off): mirror (0 none, 1 two-way, 2 four-way, 3 kaleidoscope), pixelate 0..1, chroma 0..1 (colour split),
-- glitch 0..1, scanlines 0..1, hue (degrees/360 added), trails 0..1 (smear of the previous frames),
-- glow 0..2 (bloom), `flash` 0..1 (white added), zoom, swirl, ripple, tile (repeats), invert 0..1, poster (colour levels),
-- and lens = { image, cx, cy, size, color, alpha, rot, yaw } (a white-on-clear mask that bends and lights the picture).
-- `heard` is optional: its `snap` or `energy` (0..1) makes the effects hit harder on the beat.
-- The result is drawn at 0,0 of whatever target was current at `begin`.
-- Boundaries: adapter (LÖVE canvases and shaders). Main thread only.
local Bloom = require("modules.fx.bloom")

local Post = {}
Post.__index = Post

local SHADER = [[
extern float mirror; extern float pixel; extern float chroma; extern float glitch; extern float scan;
extern float zoom; extern float swirl; extern float ripple; extern float tile; extern float invert; extern float poster;
extern float hue; extern float flash; extern float t; extern float kick; extern vec2 size;
extern Image lensTex; extern vec4 lensRect; extern float lensAmt; extern vec3 lensCol; extern float lensRot; extern float lensYaw;
float lensMask(vec2 uv) {
  // the mask is turned by lensRot (radians) and swung round its vertical axis by lensYaw (foreshortened width), in pixels
  vec2 d = (uv - lensRect.xy) * size;
  float c = cos(lensRot), s = sin(lensRot);
  d = vec2(c * d.x + s * d.y, -s * d.x + c * d.y);
  d.x /= max(0.15, cos(lensYaw * 1.2));
  vec2 q = d / (lensRect.zw * size) + 0.5;
  if (q.x < 0.0 || q.x > 1.0 || q.y < 0.0 || q.y > 1.0) return 0.0;
  return Texel(lensTex, q).a;
}
vec3 rot(vec3 c, float a) {
  float s = sin(a), k = cos(a);
  mat3 m = mat3(0.299 + 0.701*k + 0.168*s, 0.299 - 0.299*k - 0.328*s, 0.299 - 0.3*k + 1.25*s,
                0.587 - 0.587*k + 0.330*s, 0.587 + 0.413*k + 0.035*s, 0.587 - 0.588*k - 1.05*s,
                0.114 - 0.114*k - 0.497*s, 0.114 - 0.114*k + 0.292*s, 0.114 + 0.886*k - 0.203*s);
  return clamp(m * c, 0.0, 1.0);
}
float hash(float n) { return fract(sin(n * 91.345) * 47453.5453); }
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 px) {
  vec2 p = uv;
  float lm = 0.0, edge = 0.0;
  if (lensAmt > 0.001) {
    // the mask is a lens in the picture: the picture bends a little through it, and is lifted and tinted inside
    vec2 e = vec2(2.0) / size;
    lm = lensMask(uv);
    float gx = lensMask(uv + vec2(e.x, 0.0)) - lensMask(uv - vec2(e.x, 0.0));
    float gy = lensMask(uv + vec2(0.0, e.y)) - lensMask(uv - vec2(0.0, e.y));
    edge = clamp(length(vec2(gx, gy)) * 1.5, 0.0, 1.0);
    p += vec2(gx, gy) * 0.02 * lensAmt;
  }
  if (tile > 0.5) p = fract((p - 0.5) * tile + 0.5);
  if (abs(zoom) > 0.001) p = vec2(0.5) + (p - 0.5) / max(0.2, 1.0 + zoom * (0.4 + 0.6 * kick));
  if (abs(swirl) > 0.001) {
    vec2 asp = vec2(size.x / size.y, 1.0);
    vec2 d = (p - 0.5) * asp;
    float ang = swirl * (1.0 - clamp(length(d), 0.0, 1.0)) * (0.5 + kick);
    d = mat2(cos(ang), -sin(ang), sin(ang), cos(ang)) * d;
    p = d / asp + 0.5;
  }
  if (ripple > 0.001) p += vec2(sin(p.y * 40.0 + t * 8.0), cos(p.x * 40.0 + t * 7.0)) * 0.006 * ripple * (1.0 + 3.0 * kick);
  if (pixel > 0.01) { float cells = mix(400.0, 24.0, pixel); vec2 g = vec2(cells, cells * size.y / size.x); p = (floor(p * g) + 0.5) / g; }
  if (mirror > 0.5) {
    if (mirror < 1.5) p.x = 0.5 - abs(p.x - 0.5);
    else if (mirror < 2.5) p = vec2(0.5) - abs(p - 0.5);
    else {
      vec2 d = (p - 0.5) * vec2(size.x / size.y, 1.0);
      float a = atan(d.y, d.x), r = length(d);
      float seg = 6.2831853 / 6.0;
      a = abs(mod(a, seg) - seg * 0.5) + t * 0.05;
      d = vec2(cos(a), sin(a)) * r; p = d / vec2(size.x / size.y, 1.0) + 0.5;
    }
  }
  if (glitch > 0.01) {
    float band = floor(p.y * mix(8.0, 40.0, hash(floor(t * 9.0))) );
    float on = step(1.0 - glitch * (0.15 + 0.6 * kick), hash(band + floor(t * 12.0)));
    p.x += on * (hash(band * 3.1 + floor(t * 12.0)) - 0.5) * 0.12 * glitch;
  }
  vec2 off = (p - 0.5) * chroma * (0.012 + 0.03 * kick);
  vec3 c = vec3(Texel(tex, p + off).r, Texel(tex, p).g, Texel(tex, p - off).b);
  if (hue > 0.001) c = rot(c, hue * 6.2831853);
  if (poster > 0.5) c = floor(c * poster + 0.5) / poster;
  if (invert > 0.001) c = mix(c, 1.0 - c, invert);
  if (lensAmt > 0.001) {
    float k = lm * lensAmt;
    vec3 lit = c * 0.55 + lensCol * (0.55 + 0.35 * kick) + dot(c, vec3(0.33)) * 0.25;
    c = mix(c * (1.0 - 0.35 * lensAmt * (1.0 - lm)), lit, k);        // dims the picture a touch round it so the mask reads
    c += lensCol * edge * lensAmt * (0.6 + 0.8 * kick);               // a bright rim, bigger on the kick
  }
  if (scan > 0.01) c *= 1.0 - scan * (0.35 + 0.15 * sin(px.y * 3.14159)) * step(0.5, fract(px.y * 0.5));
  c += flash;
  return vec4(c, 1.0) * color;
}
]]

local TRAIL = [[
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 px) { return Texel(tex, uv) * color; }
]]

function Post.new()
  return setmetatable({ bloom = Bloom.new(), clock = 0 }, Post)
end

function Post:ensure(w, h)
  if self.w == w and self.h == h then return end
  self:release_canvases()
  self.w, self.h = w, h
  local function canvas() local c = love.graphics.newCanvas(w, h); c:setFilter("linear", "linear"); return c end
  self.scene, self.memory, self.mixed = canvas(), canvas(), canvas()
  self.shader = self.shader or love.graphics.newShader(SHADER)
  if not self.white then local d = love.image.newImageData(1, 1); d:setPixel(0, 0, 1, 1, 1, 0); self.white = love.graphics.newImage(d) end
  self.fade = self.fade or love.graphics.newShader(TRAIL)
  self.fresh = true
end

function Post:begin(w, h)
  self:ensure(w, h)
  love.graphics.push("all")
  love.graphics.setCanvas(self.scene)
  love.graphics.clear(0, 0, 0, 1)
end

function Post:finish(p, heard)
  local g = love.graphics
  g.setCanvas()
  g.pop()
  local target = g.getCanvas()        -- nil for the screen, or the caller's canvas
  p, heard = p or {}, heard or {}
  self.clock = self.clock + (love.timer.getDelta() or 0)
  g.push("all")
  g.setColor(1, 1, 1, 1)
  local source = self.scene
  -- trails: keep a fading copy of the last frame and lay the new picture over it
  local trails = p.trails or 0
  if trails > 0.01 then
    g.setCanvas(self.mixed)
    if self.fresh then g.clear(0, 0, 0, 1) end
    g.setBlendMode("alpha")
    g.setColor(0, 0, 0, 1 - trails * 0.93)       -- darken what was there a little, then add this frame lightened
    g.rectangle("fill", 0, 0, self.w, self.h)
    g.setBlendMode("lighten", "premultiplied")
    g.setColor(1, 1, 1, 1)
    g.draw(self.scene, 0, 0)
    g.setBlendMode("alpha")
    g.setCanvas(target)
    source = self.mixed
  else
    self.fresh = true
  end
  if trails > 0.01 then self.fresh = false end
  local kick = math.max(0, math.min(1, heard.snap or heard.energy or 0))
  local s = self.shader
  local function send(name, value) if s:hasUniform(name) then s:send(name, value) end end
  if not self.logo_ready then self.logo_ready = true; if s:hasUniform("lensTex") then s:send("lensTex", self.white) end end
  send("mirror", p.mirror or 0); send("pixel", p.pixelate or 0); send("chroma", p.chroma or 0)
  send("zoom", p.zoom or 0); send("swirl", p.swirl or 0); send("ripple", p.ripple or 0); send("tile", p.tile or 0)
  send("invert", p.invert or 0); send("poster", p.poster or 0)
  send("glitch", p.glitch or 0); send("scan", p.scanlines or 0); send("hue", p.hue or 0)
  send("flash", p.flash or 0); send("t", self.clock); send("kick", kick); send("size", { self.w, self.h })
  local lens = p.lens
  if lens and lens.alpha > 0.01 and lens.image then
    local iw, ih = lens.image:getDimensions()
    local hh = lens.size
    local ww = hh * (iw / ih) * self.h / self.w
    send("lensTex", lens.image); send("lensRect", { lens.cx, lens.cy, ww, hh })
    send("lensAmt", lens.alpha); send("lensCol", lens.color or { 1, 1, 1 }); send("lensRot", lens.rot or 0); send("lensYaw", lens.yaw or 0)
  else
    send("lensAmt", 0)
  end
  local glow = p.glow or 0
  if glow > 0.01 then
    -- draw the effect result into a canvas so the bloom can see it
    g.setCanvas(self.memory); g.clear(0, 0, 0, 1)
    g.setShader(s); g.draw(source, 0, 0); g.setShader(); g.setCanvas(target)
    self.bloom:begin(self.w, self.h)
    g.setColor(1, 1, 1, 1); g.draw(self.memory, 0, 0)
    self.bloom:finish(glow * 0.9)
  else
    g.setShader(s); g.draw(source, 0, 0); g.setShader()
  end
  g.pop()
end

--- Keep a still of the last picture drawn (before the effects), to fade out over the next picture.
function Post:freeze()
  if not self.scene then return false end
  local g = love.graphics
  if not self.still or self.still:getWidth() ~= self.w or self.still:getHeight() ~= self.h then
    if self.still then self.still:release() end
    self.still = g.newCanvas(self.w, self.h)
  end
  g.push("all"); g.setCanvas(self.still); g.clear(0, 0, 0, 1); g.setColor(1, 1, 1, 1); g.draw(self.scene, 0, 0); g.pop()
  return true
end

--- Draw the frozen still over the screen at this opacity.
function Post:draw_frozen(alpha)
  if not self.still or alpha <= 0.01 then return end
  love.graphics.push("all"); love.graphics.setColor(1, 1, 1, alpha); love.graphics.draw(self.still, 0, 0); love.graphics.pop()
end

function Post:release_canvases()
  for _, name in ipairs({ "scene", "memory", "mixed", "still" }) do
    if self[name] then self[name]:release(); self[name] = nil end
  end
  self.w, self.h = nil, nil
end

function Post:release()
  self:release_canvases()
  self.bloom:release()
end

return Post
