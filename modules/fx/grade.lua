-- fx.grade: redraw a picture in a three-colour "scanner" look: tones mapped dark-mid-light, edges lit, a sweep
-- bar, fine lines and darkened corners; `kick` tears rows and splits colour for a moment.
--
--   local grade = Grade.new()
--   grade:draw(canvas, 0, 0, { time = t, kick = 0 })          -- the default is a blue satellite look
local Grade = {}
Grade.__index = Grade

local CODE = [[
extern vec2 px;
extern float time, strength, kick, edge_amount, sweep_amount, line_amount, vignette;
extern vec3 dark, mid, light, edge_color;
float lum(Image tex, vec2 uv) { return dot(Texel(tex, uv).rgb, vec3(0.299, 0.587, 0.114)); }
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  float row = floor(uv.y * 28.0);
  float torn = fract(sin(row * 91.7 + time * 113.0) * 43758.5453);
  uv.x += kick * (torn - 0.5) * 0.05 * step(0.6, torn);
  float l = lum(tex, uv);
  float gx = lum(tex, uv + vec2(px.x * 1.5, 0.0)) - lum(tex, uv - vec2(px.x * 1.5, 0.0));
  float gy = lum(tex, uv + vec2(0.0, px.y * 1.5)) - lum(tex, uv - vec2(0.0, px.y * 1.5));
  float edge = clamp(length(vec2(gx, gy)) * 3.2, 0.0, 1.0);
  float k = smoothstep(0.02, 0.85, l);
  vec3 c = mix(dark, mid, smoothstep(0.0, 0.5, k));
  c = mix(c, light, smoothstep(0.45, 1.0, k));
  c += edge_color * edge * edge_amount;
  float band = exp(-pow((uv.y - fract(time * 0.22)) * 38.0, 2.0));
  c += edge_color * band * (0.08 + edge * 0.45) * sweep_amount;
  c *= 1.0 - 0.1 * line_amount * (1.0 - step(1.0, mod(sc.y, 3.0)));
  vec2 d = uv - 0.5;
  c *= 1.0 - dot(d, d) * vignette;
  vec3 plain = Texel(tex, uv).rgb;
  vec3 result = mix(plain, c, strength);
  float away = kick * 0.012;
  result.r = mix(result.r, mix(Texel(tex, uv + vec2(away, 0.0)).r, result.r, strength * 0.5), kick);
  result.b = mix(result.b, mix(Texel(tex, uv - vec2(away, 0.0)).b, result.b, strength * 0.5), kick);
  result *= 1.0 + kick * 0.35 * sin(time * 90.0);
  return vec4(result, Texel(tex, uv).a) * color;
}
]]

Grade.DEFAULTS = { time = 0, strength = 1, kick = 0, edge = 0.75, sweep = 1, lines = 1, vignette = 0.9,
  dark = { 0.004, 0.025, 0.075 }, mid = { 0.03, 0.22, 0.46 }, light = { 0.45, 0.82, 1.0 }, edge_color = { 0.15, 0.75, 1.0 } }

function Grade.new() return setmetatable({ shader = love.graphics.newShader(CODE) }, Grade) end

--- Draw `picture` at x, y in the look. Any of Grade.DEFAULTS may be given; strength 0 is the plain picture.
function Grade:draw(picture, x, y, params)
  params = params or {}
  local function value(key) if params[key] ~= nil then return params[key] end return Grade.DEFAULTS[key] end
  local g = love.graphics
  local w, h = picture:getDimensions()
  g.push("all")
  g.setShader(self.shader)
  self.shader:send("px", { 1 / w, 1 / h })
  for _, key in ipairs({ "time", "strength", "kick", "vignette", "dark", "mid", "light", "edge_color" }) do
    self.shader:send(key, value(key))
  end
  self.shader:send("edge_amount", value("edge"))
  self.shader:send("sweep_amount", value("sweep"))
  self.shader:send("line_amount", value("lines"))
  g.draw(picture, x or 0, y or 0)
  g.pop()
end

function Grade:release() self.shader:release() end

return Grade
