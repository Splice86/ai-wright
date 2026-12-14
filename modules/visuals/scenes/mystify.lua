-- The Mystify screensaver: bouncing polygons that leave a trail of outlines (rules/mystify).
-- Beyond the classic look (all extras scaled by the "Extra effects" setting, `heard.fx`):
--   waveform   every outline is cut into `detail` points per edge and pushed sideways by heard.wave,
--              so the polygons turn into the waveform; older outlines read older stretches of it
--   history    "echo rings": copies of the newest outline that grow outwards, each sized by an older
--              slice of heard.hist, so the kick history is graphed as concentric shapes
--   palette    trails run through the palette (heard.palette) and the palette turns with time
--   pop        the whole picture scales up on every kick (heard.snap)
--   wobble     the newest outlines jump back and forth, the picture shakes, brightness flickers
--   shockwaves / roll / fill / mirror / flash   as before, each can be switched off
local Mystify = require("modules.visuals.rules.mystify")
local Jitter = require("modules.fx.jitter")
local Pulse = require("modules.fx.pulse")
local Palette = require("modules.fx.palette")

local floor, min, max, sqrt = math.floor, math.min, math.max, math.sqrt

local Visual = {}
Visual.__index = Visual

local function get(self, id, default)
  local v = self.settings and self.settings:get("mystify." .. id)
  if v == nil then return default end
  return v
end

function Visual:rebuild(shapes, corners)
  self.shape_count, self.corner_count = shapes, corners
  self.m = Mystify.new({ rng = self.rng, shapes = shapes, corners = corners, trail = self.trail })
end

function Visual:update(dt, heard)
  self.heard = heard
  self.age = self.age + dt
  local shapes, corners = floor(get(self, "shapes", 2)), floor(get(self, "corners", 4))
  if shapes ~= self.shape_count or corners ~= self.corner_count then self:rebuild(shapes, corners) end
  self.trail = floor(get(self, "trail", 28))
  self.m.trail_length = self.trail
  for _, shape in ipairs(self.m.shapes) do
    while #shape.trail > self.trail do table.remove(shape.trail, 1) end
  end
  self.m:update(dt * get(self, "speed", 1), heard.energy, heard.pace)
  self.jitter:step(dt, heard.wobble, heard.shake)
  self.pulse:update(dt, heard)
end

-- Turn one outline (normalised corners) into pixel points in self.points, subdivided and pushed by the waveform.
-- Returns the number of numbers written.
local function build(self, outline, w, h, detail, amp, wave, offset, dx, dy, back)
  local pts = self.points
  local n = #outline / 2
  local count = 0
  local total = n * detail
  local size = min(w, h) * 0.12 * amp
  for e = 1, n do
    local nx = e % n + 1
    local x1, y1 = (outline[e * 2 - 1] + back) * w, (outline[e * 2] + back) * h
    local x2, y2 = (outline[nx * 2 - 1] + back) * w, (outline[nx * 2] + back) * h
    local ex, ey = x2 - x1, y2 - y1
    local len = sqrt(ex * ex + ey * ey)
    local px, py = 0, 0
    if len > 0 then px, py = -ey / len, ex / len end
    for s = 0, detail - 1 do
      local t = s / detail
      local x, y = x1 + ex * t + dx, y1 + ey * t + dy
      if wave and amp > 0 then
        local k = (floor(((e - 1) * detail + s) / total * 127) + offset) % 128 + 1
        local v = (wave[k] or 0) * size
        x, y = x + px * v, y + py * v
      end
      pts[count + 1], pts[count + 2] = x, y
      count = count + 2
    end
  end
  for i = count + 1, #pts do pts[i] = nil end
  return count
end

-- Draw every shape's trail once, in the current transform (the caller mirrors, rolls and pops).
local function shapes(self, g, w, h, fx, heard, boost)
  local jit = self.jitter
  local wob = get(self, "wobble", 1)
  local dx, dy = jit.x * 0.02 * w * wob, jit.y * 0.02 * h * wob
  local energy = heard.energy or 0
  local e = min(fx, 1.5)
  local detail = floor(get(self, "detail", 3))
  local amp = get(self, "wave", 0.6) * (fx > 0.01 and min(fx, 2) or 0)
  local wave = heard.wave
  local line = get(self, "width", 2)
  local palette = heard.palette or "neon"
  local spread, cycle = get(self, "spread", 0.25), get(self, "cycle", 0.05)
  local fill = get(self, "fill", true) and fx > 0.01
  local rings, hist = floor(get(self, "rings", 3)), heard.hist
  local points = self.points
  for si, shape in ipairs(self.m.shapes) do
    local n = #shape.trail
    local base = shape.hue + self.age * cycle + (heard.hue or 0) * 0.5 * min(fx, 1)
    for index, outline in ipairs(shape.trail) do
      local back = (index > n - 3) and jit.shift * 0.01 * wob or 0
      local count = build(self, outline, w, h, detail, amp, wave, index * 2 + si * 11, dx, dy, back)
      if count >= 6 then
        local along = index / n
        local r, gr, b = Palette.color(palette, base + along * spread + (boost and boost.shift or 0))
        local alpha = (0.12 + 0.88 * along) * (1 - (1 - jit.flicker) * wob)
        if boost then alpha = alpha * boost.boost; g.setLineWidth(line) end
        if not boost then g.setLineWidth(line) end
        g.setColor(r, gr, b, alpha)
        g.polygon("line", points)
        if index == n and not boost then
          if fill then
            g.setColor(r, gr, b, (0.05 + 0.25 * energy) * e)
            g.polygon("fill", points)
            g.setColor(1, 1, 1, 0.8 * jit.flicker)
            for i = 1, count, 2 do g.circle("fill", points[i], points[i + 1], 2 + 5 * energy * fx) end
          end
          -- echo rings: the newest outline, again and again, each as big as an older slice of the kick history
          if rings > 0 and fx > 0.01 and hist and #hist > 0 then
            local gap = floor(#hist / (rings + 1))
            local cx, cy = w / 2, h / 2
            local saved = {}
            for i = 1, count do saved[i] = points[i] end
            for ring = 1, rings do
              local hv = hist[max(1, #hist - (ring - 1) * gap)] or 0
              local grow = 1 + ring * 0.1 + hv * 0.35 * min(fx, 1.5)
              for i = 1, count, 2 do points[i], points[i + 1] = cx + (saved[i] - cx) * grow, cy + (saved[i + 1] - cy) * grow end
              local rr, rg, rb = Palette.color(palette, base + ring * 0.08 + spread)
              g.setColor(rr, rg, rb, (1 - ring / (rings + 1)) * 0.6 * min(fx, 1) * jit.flicker)
              g.polygon("line", points)
            end
          end
        end
      end
    end
  end
end

function Visual:draw(w, h)
  local g = love.graphics
  local heard = self.heard or {}
  local fx = max(0, heard.fx or 1)
  local bg = heard.bg or { 0, 0, 0 }
  local pulse = self.pulse
  local palette = heard.palette or "neon"

  g.push("all")
  g.clear(bg[1], bg[2], bg[3])
  g.translate(w / 2, h / 2)
  if fx > 0.01 and get(self, "roll", true) then g.rotate(pulse.spin * 0.3 * min(fx, 1.5)) end
  local pop = 1 + (heard.snap or 0) * get(self, "pop", 0.5) * 0.15 * min(fx, 1.5)
  g.scale(pop, pop)
  g.translate(-w / 2, -h / 2)
  if fx > 0.01 then g.setBlendMode("add") end

  local mode = get(self, "mirror", "auto")
  local copies = mode == "auto" and ((fx > 0.01) and pulse.symmetry or 1) or tonumber(mode) or 1
  local flips = { { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }
  for c = 1, copies >= 4 and 4 or copies >= 2 and 2 or 1 do
    local f = flips[c]
    g.push()
    g.translate(w / 2, h / 2)
    g.scale(f[1], f[2])
    g.translate(-w / 2, -h / 2)
    shapes(self, g, w, h, fx, heard)
    g.pop()
  end

  if fx > 0.01 and get(self, "shockwaves", true) then
    -- echo shockwaves: the polygons as they are now, thrown outwards from the middle and fading
    for _, ring in ipairs(pulse.rings) do
      local grow = 1 + ring.r * 0.9
      local r, gr, b = Palette.color(palette, self.age * 0.05 + 0.5)
      g.setLineWidth(1 + 4 * ring.strength)
      g.setColor(r, gr, b, (1 - ring.age) * 0.5 * min(fx, 1.5))
      for _, shape in ipairs(self.m.shapes) do
        local pts = self.echo
        for i, corner in ipairs(shape.corners) do
          pts[i * 2 - 1] = w / 2 + (corner.x * w - w / 2) * grow
          pts[i * 2] = h / 2 + (corner.y * h - h / 2) * grow
        end
        for i = #shape.corners * 2 + 1, #pts do pts[i] = nil end
        g.polygon("line", pts)
      end
    end
  end
  g.pop()

  if fx > 0.01 and get(self, "flash", true) and pulse.flash > 0.02 then
    g.push("all")
    g.setBlendMode("add")
    local r, gr, b = Palette.color(palette, 0.3)
    g.setColor(r, gr, b, pulse.flash * 0.3 * min(fx, 1.5))
    g.rectangle("fill", 0, 0, w, h)
    g.pop()
  end
end

return {
  id = "mystify", label = "Mystify", order = 30,
  traits = { calm = 0.5, groove = 0.7, wobble = 0.7, fast = 0.5, intense = 0.6 },
  settings = {
    { id = "mystify.shapes", label = "Polygons", type = "number", min = 1, max = 5, step = 1, default = 2 },
    { id = "mystify.corners", label = "Corners", type = "number", min = 3, max = 8, step = 1, default = 4 },
    { id = "mystify.trail", label = "Trail length", type = "number", min = 4, max = 60, step = 1, default = 28 },
    { id = "mystify.speed", label = "Speed", type = "number", min = 0.2, max = 3, step = 0.1, default = 1 },
    { id = "mystify.width", label = "Line width", type = "number", min = 1, max = 6, step = 0.5, default = 2 },
    { id = "mystify.detail", label = "Points per edge", type = "number", min = 1, max = 16, step = 1, default = 3 },
    { id = "mystify.wave", label = "Waveform bend", type = "number", min = 0, max = 2, step = 0.1, default = 0.6 },
    { id = "mystify.rings", label = "Kick-history rings", type = "number", min = 0, max = 8, step = 1, default = 3 },
    { id = "mystify.pop", label = "Beat scale pop", type = "number", min = 0, max = 2, step = 0.1, default = 0.5 },
    { id = "mystify.wobble", label = "Wobble jump", type = "number", min = 0, max = 2, step = 0.1, default = 1 },
    { id = "mystify.cycle", label = "Palette cycling", type = "number", min = 0, max = 0.5, step = 0.01, default = 0.05 },
    { id = "mystify.spread", label = "Palette spread along trail", type = "number", min = 0, max = 1, step = 0.05, default = 0.25 },
    { id = "mystify.mirror", label = "Mirror copies", type = "choice", default = "auto",
      options = { { value = "auto", label = "Step on kicks" }, { value = "1", label = "None" },
                  { value = "2", label = "2" }, { value = "4", label = "4" } } },
    { id = "mystify.fill", label = "Fill newest outline", type = "boolean", default = true },
    { id = "mystify.roll", label = "Roll on kicks", type = "boolean", default = true },
    { id = "mystify.shockwaves", label = "Shockwave echoes", type = "boolean", default = true },
    { id = "mystify.flash", label = "Flash on hard kicks", type = "boolean", default = true },
  },
  new = function(ctx)
    local self = setmetatable({
      settings = ctx.settings, rng = ctx.rng, age = 0, trail = 28,
      jitter = Jitter.new(ctx.rng), pulse = Pulse.new(ctx.rng), points = {}, echo = {},
    }, Visual)
    self:rebuild(floor(get(self, "shapes", 2)), floor(get(self, "corners", 4)))
    return self
  end,
}
