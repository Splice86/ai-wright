-- fx.bloom: a glow round the bright parts of a picture.
--
--   local bloom = Bloom.new()
--   bloom:begin(w, h)               -- everything drawn from here goes to an off-screen picture
--   ... draw the scene ...
--   bloom:finish(amount)            -- draws it, and the glow over it; amount 0 is no glow, 1 a strong one
--
-- The glow is the bright pixels, shrunk to a quarter, blurred both ways and added back at full size.
--
-- Boundaries: an adapter (LÖVE canvases and shaders). Main thread only. `release` gives the canvases back.
local Bloom = {}
Bloom.__index = Bloom

local BLUR = [[
extern vec2 step;
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 px) {
  vec4 sum = Texel(tex, uv) * 0.2270270270;
  sum += Texel(tex, uv + step * 1.3846153846) * 0.3162162162;
  sum += Texel(tex, uv - step * 1.3846153846) * 0.3162162162;
  sum += Texel(tex, uv + step * 3.2307692308) * 0.0702702703;
  sum += Texel(tex, uv - step * 3.2307692308) * 0.0702702703;
  return sum * color;
}
]]

local BRIGHT = [[
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 px) {
  vec4 c = Texel(tex, uv);
  float peak = max(c.r, max(c.g, c.b));
  float keep = smoothstep(0.30, 0.75, peak);
  return vec4(c.rgb * keep, 1.0) * color;
}
]]

function Bloom.new()
  return setmetatable({}, Bloom)
end

local function canvas(w, h, filter)
  local c = love.graphics.newCanvas(w, h)
  c:setFilter(filter, filter)
  return c
end

function Bloom:ensure(w, h)
  if self.w == w and self.h == h then return end
  self:release()
  self.w, self.h = w, h
  self.sw, self.sh = math.max(1, math.floor(w / 4)), math.max(1, math.floor(h / 4))
  self.scene = canvas(w, h, "linear")
  self.a, self.b = canvas(self.sw, self.sh, "linear"), canvas(self.sw, self.sh, "linear")
  self.blur = self.blur or love.graphics.newShader(BLUR)
  self.bright = self.bright or love.graphics.newShader(BRIGHT)
end

function Bloom:begin(w, h)
  self:ensure(w, h)
  love.graphics.push("all")
  love.graphics.setCanvas(self.scene)
  love.graphics.clear(0, 0, 0, 1)
end

function Bloom:finish(amount)
  local g = love.graphics
  g.setCanvas()
  g.pop()                             -- restores the state `begin` saved, including the target
  local target = g.getCanvas()        -- nil for the screen, or the caller's canvas
  g.push("all")
  g.setColor(1, 1, 1, 1)
  g.draw(self.scene, 0, 0)
  if amount and amount > 0.01 then
    local sx, sy = self.sw / self.w, self.sh / self.h
    g.setCanvas(self.a); g.clear(0, 0, 0, 1)
    g.setShader(self.bright); g.draw(self.scene, 0, 0, 0, sx, sy)
    g.setShader(self.blur)
    for _ = 1, 2 do
      g.setCanvas(self.b); g.clear(0, 0, 0, 1)
      self.blur:send("step", { 1 / self.sw, 0 }); g.draw(self.a, 0, 0)
      g.setCanvas(self.a); g.clear(0, 0, 0, 1)
      self.blur:send("step", { 0, 1 / self.sh }); g.draw(self.b, 0, 0)
    end
    g.setShader()
    g.setCanvas(target)
    g.setBlendMode("add")
    local k = math.min(2.5, amount)
    g.setColor(k, k, k, 1)
    g.draw(self.a, 0, 0, 0, self.w / self.sw, self.h / self.sh)
  end
  g.pop()
end

function Bloom:release()
  for _, name in ipairs({ "scene", "a", "b" }) do
    if self[name] then self[name]:release(); self[name] = nil end
  end
  self.w, self.h = nil, nil
end

return Bloom
