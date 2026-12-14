-- fx.transition: the change from one finished picture to another, as a shader over two canvases of the same size.
--
--   local transition = Transition.new()
--   transition:draw("glitch", from_canvas, to_canvas, progress, t)      -- progress 0..1, at 0, 0
--
-- "flicker" swaps hard a few times with dips to dark; none of the kinds strobes white.
local Transition = {}
Transition.__index = Transition

Transition.KINDS = { "glitch", "flicker", "scan", "blocks" }

local CODE = [[
extern Image next_frame;
extern float p;        // 0..1
extern float t;
extern float cell_size;
extern int kind;       // 1 glitch, 2 flicker, 3 scan, 4 blocks
extern vec3 glow;
float hash(vec2 v) { return fract(sin(dot(v, vec2(127.1, 311.7))) * 43758.5453); }
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  vec3 c;
  float mid = 1.0 - abs(p * 2.0 - 1.0);              // strongest half way
  if (kind == 1) {
    float tick = floor(t * 24.0);
    float band = floor(uv.y * mix(9.0, 34.0, hash(vec2(tick, 2.0))));
    float shift = (hash(vec2(band, tick)) - 0.5) * 0.22 * mid * step(0.45, hash(vec2(band, tick + 7.0)));
    vec2 q = uv + vec2(shift, 0.0);
    float pick = step(hash(vec2(band, tick + 3.0)), p);
    float split = 0.014 * mid;
    vec3 a = vec3(Texel(tex, q + vec2(split, 0.0)).r, Texel(tex, q).g, Texel(tex, q - vec2(split, 0.0)).b);
    vec3 b = vec3(Texel(next_frame, q + vec2(split, 0.0)).r, Texel(next_frame, q).g, Texel(next_frame, q - vec2(split, 0.0)).b);
    c = mix(a, b, pick);
  } else if (kind == 2) {
    float step_ = floor(p * 9.0);
    float on = step(hash(vec2(step_, 5.0)) * 0.8 + 0.1, p);
    c = mix(Texel(tex, uv).rgb, Texel(next_frame, uv).rgb, on);
    c *= 1.0 - 0.6 * mid * step(0.55, hash(vec2(step_, 9.0)));
    c += glow * 0.3 * mid * step(0.6, hash(vec2(step_, 11.0)));
  } else if (kind == 3) {
    float edge = p * 1.2 - 0.1;
    c = uv.y < edge ? Texel(next_frame, uv).rgb : Texel(tex, uv).rgb;
    float d = abs(uv.y - edge);
    c += glow * (exp(-d * 160.0) + 0.25 * exp(-d * 18.0)) * step(0.001, mid);
  } else {
    vec2 cell = floor(sc / cell_size);
    float when = hash(cell) * 0.7 + 0.15 * uv.x;
    float age = p - when;
    c = age > 0.0 ? Texel(next_frame, uv).rgb : Texel(tex, uv).rgb;
    vec2 f = fract(sc / cell_size);
    float rim = step(0.93, max(max(f.x, 1.0 - f.x), max(f.y, 1.0 - f.y)));
    float lit = exp(-abs(age) * 22.0) * mid;
    c += glow * lit * (0.25 + rim);
  }
  return vec4(c, 1.0) * color;
}
]]

--- opts: glow = { r, g, b }, cell = size of a block in pixels (80).
function Transition.new(opts)
  opts = opts or {}
  return setmetatable({ shader = love.graphics.newShader(CODE), glow = opts.glow or { 0.25, 0.87, 1.0 },
    cell = opts.cell or 80 }, Transition)
end

function Transition:draw(kind, from, to, progress, t)
  local number
  for i, name in ipairs(Transition.KINDS) do if name == kind then number = i end end
  assert(number, "unknown transition " .. tostring(kind))
  local g = love.graphics
  g.push("all")
  g.setShader(self.shader)
  self.shader:send("next_frame", to)
  self.shader:send("p", progress)
  self.shader:send("t", t or 0)
  self.shader:send("kind", number)
  self.shader:send("cell_size", self.cell)
  self.shader:send("glow", self.glow)
  g.setColor(1, 1, 1, 1)
  g.draw(from, 0, 0)
  g.pop()
end

function Transition:release() self.shader:release() end

return Transition
