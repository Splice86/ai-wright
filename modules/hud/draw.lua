-- hud.draw: the pieces of the display. Make one with your fonts and colours; every call takes its time or age as an
-- argument, so the same moment always draws the same.
--
--   local hud = Draw.new({ width = 1920, height = 1080, font = function(size, bold) return fonts[...] end })
--   hud:reticle(x, y, age, "SITE A", "33.39° N")
--   hud:readout(1420, 36, 460, "TARGET LOCK", { { "LAT", "33.3943 N", settle } }, { tick = math.floor(t * 30) })
local Text = require("modules.hud.text")

local Draw = {}
Draw.__index = Draw

Draw.COLORS = {
  main = { 0.35, 0.9, 1.0 }, lock = { 1.0, 0.72, 0.25 }, good = { 0.4, 1.0, 0.65 },
  text = { 0.92, 0.97, 1.0 }, back = { 0.0, 0.025, 0.06 },
}

local function unit(x) return x < 0 and 0 or (x > 1 and 1 or x) end
local function smooth(x) x = unit(x); return x * x * (3 - 2 * x) end

--- opts: width, height (of the frame drawn on), font = function(size, bold), colors (overrides Draw.COLORS).
function Draw.new(opts)
  opts = opts or {}
  local colors = {}
  for k, v in pairs(Draw.COLORS) do colors[k] = v end
  for k, v in pairs(opts.colors or {}) do colors[k] = v end
  return setmetatable({ width = opts.width or 1920, height = opts.height or 1080, make_font = opts.font,
    colors = colors, fonts = {} }, Draw)
end

function Draw:font(size, bold)
  local key = size .. (bold and "b" or "")
  if not self.fonts[key] then
    self.fonts[key] = self.make_font and self.make_font(size, bold) or love.graphics.newFont(size)
  end
  return self.fonts[key]
end

--- color: a name from self.colors, or { r, g, b }.
function Draw:color(color, alpha)
  local c = type(color) == "table" and color or self.colors[color or "text"]
  love.graphics.setColor(c[1], c[2], c[3], alpha or 1)
end

function Draw:text(text, x, y, size, color, alpha, bold)
  love.graphics.setFont(self:font(size, bold))
  self:color(color, alpha)
  love.graphics.print(text, math.floor(x), math.floor(y))
end

function Draw:center(text, x, y, size, color, alpha, bold)
  self:text(text, x - self:font(size, bold):getWidth(text) / 2, y, size, color, alpha, bold)
end

--- Corner brackets round a rectangle, in the current colour.
function Draw:brackets(x, y, w, h, len, width)
  local g = love.graphics
  g.setLineWidth(width or 3)
  for _, c in ipairs({ { x, y, 1, 1 }, { x + w, y, -1, 1 }, { x, y + h, 1, -1 }, { x + w, y + h, -1, -1 } }) do
    g.line(c[1] + c[3] * len, c[2], c[1], c[2], c[1], c[2] + c[4] * len)
  end
end

function Draw:panel(x, y, w, h)
  self:color("back", 0.82)
  love.graphics.rectangle("fill", x, y, w, h)
  self:color("main", 0.9)
  love.graphics.rectangle("fill", x, y, w, 2)
  self:brackets(x, y, w, h, 14, 2)
end

--- A reticle that closes on x, y over half a second and then pulses, with an optional name plate. age < 0 draws
--- nothing. opts.guides = false leaves out the lines running in from the edges.
function Draw:reticle(x, y, age, label, detail, opts)
  if age < 0 then return end
  local g = love.graphics
  local k = smooth(age / 0.55)
  local locked = age >= 0.55
  local color = locked and "lock" or "main"
  local radius = 62 * (1 + 4 * (1 - k))
  g.push("all")
  if not opts or opts.guides ~= false then
    g.setLineWidth(1.5)
    self:color(color, 0.45 * k)
    local gap = radius + 24
    g.line(0, y, x - gap, y); g.line(x + gap, y, self.width, y)
    g.line(x, 0, x, y - gap); g.line(x, y + gap, x, self.height)
  end
  self:color(color, k)
  self:brackets(x - radius, y - radius, radius * 2, radius * 2, radius * 0.45, 4)
  g.setLineWidth(3)
  for i = 0, 5 do
    local a = age * 1.4 + i * math.pi / 3
    g.arc("line", "open", x, y, radius * 0.66, a, a + 0.6)
  end
  g.circle("fill", x, y, 4)
  if locked then
    local pulse = ((age - 0.55) % 1.2) / 1.2
    self:color(color, (1 - pulse) * 0.7)
    g.circle("line", x, y, radius * (0.7 + pulse * 1.1))
  end
  if label and age > 0.45 then
    local width = math.max(self:font(34, true):getWidth(label), detail and self:font(22):getWidth(detail) or 0) + 40
    local right = x + radius + 70 + width < self.width
    local bx = right and (x + radius + 70) or (x - radius - 70 - width)
    local by = math.max(30, y - radius - 80)
    self:color(color, 0.9)
    g.setLineWidth(2)
    g.line(x + (right and radius or -radius) * 0.8, y - radius * 0.8, right and bx or bx + width, by + 40)
    self:color("back", 0.85)
    g.rectangle("fill", bx, by, width, detail and 84 or 54)
    self:color(color)
    g.rectangle("fill", bx, by, width, 3)
    self:text(Text.typed(label, age - 0.45, 45), bx + 20, by + 10, 34, "text", 1, true)
    if detail then self:text(Text.typed(detail, age - 0.75, 60), bx + 20, by + 52, 22, color) end
  end
  g.pop()
end

--- A turning ring of ticks that tightens onto x, y.
function Draw:ring(x, y, age, radius, alpha)
  if age < 0 then return end
  local g = love.graphics
  local k = smooth(age / 0.7)
  local r = (radius or 150) * (1 + 1.7 * (1 - k))
  local turn = (1 - k) * 2.5 + age * 0.12
  alpha = alpha or 1
  g.push("all")
  g.setLineWidth(2)
  for i = 0, 71 do
    local a = turn + i * math.pi / 36
    local inner = r - (i % 6 == 0 and 20 or 8)
    self:color("main", (i % 6 == 0 and 0.95 or 0.5) * k * alpha)
    g.line(x + math.cos(a) * inner, y + math.sin(a) * inner, x + math.cos(a) * r, y + math.sin(a) * r)
  end
  g.setLineWidth(5)
  self:color("lock", 0.8 * k * alpha)
  for i = 0, 2 do
    local a = -age * 2.2 + i * math.pi * 2 / 3
    g.arc("line", "open", x, y, r + 16, a, a + 0.5)
  end
  g.pop()
end

--- A flickering box of the area about to be zoomed into: `scale` of the frame, centred on x, y.
function Draw:zoom_box(x, y, scale, tick)
  if (tick or 0) % 6 >= 4 then return end
  local g = love.graphics
  local w, h = self.width * scale, self.height * scale
  g.push("all")
  self:color("lock", 0.9)
  self:brackets(x - w / 2, y - h / 2, w, h, 60, 4)
  g.setLineWidth(1)
  self:color("lock", 0.45)
  g.rectangle("line", x - w / 2, y - h / 2, w, h)
  g.pop()
end

--- A panel with a status line and rows { name, value, settle 0..1 }: digits spin until settled.
--- opts: tick, color (of the title), progress 0..1.
function Draw:readout(x, y, w, title, rows, opts)
  opts = opts or {}
  local g = love.graphics
  local h = 75 + #rows * 35
  g.push("all")
  self:panel(x, y, w, h)
  self:text(title, x + 22, y + 14, 34, opts.color or "main", 1, true)
  for i, row in ipairs(rows) do
    local ly = y + 66 + (i - 1) * 35
    self:text(row[1], x + 22, ly, 22, "main", 0.8)
    self:text(Text.scramble(row[2], row[3] or 1, opts.tick or 0, i), x + 160, ly - 2, 26, "text", 1, true)
  end
  if opts.progress then
    self:color("main", 0.25); g.rectangle("fill", x, y + h, w, 8)
    self:color(opts.color or "main"); g.rectangle("fill", x, y + h, w * unit(opts.progress), 8)
  end
  g.pop()
  return h
end

--- Tick scales along the top and left that run with a scroll position (any units).
function Draw:rulers(sx, sy, alpha)
  local g = love.graphics
  alpha = alpha or 1
  g.push("all")
  g.setLineWidth(2)
  self:color("main", 0.55 * alpha)
  local first = math.floor(sx / 24)
  for i = 0, math.floor((self.width - 820) / 24) do
    local x = 300 + i * 24 - sx % 24
    g.line(x, 24, x, (i + first) % 5 == 0 and 46 or 34)
  end
  first = math.floor(sy / 24)
  for i = 0, math.floor((self.height - 300) / 24) do
    local y = 120 + i * 24 - sy % 24
    g.line(24, y, (i + first) % 5 == 0 and 46 or 34, y)
  end
  g.pop()
end

--- A scrolling column of filler hex.
function Draw:hex_column(x, y, t, rows, alpha)
  love.graphics.push("all")
  rows = rows or 14
  for i = 0, rows - 1 do
    self:text(Text.hex(math.floor(t * 14) + i, 3), x, y + i * 22, 16, "main", (0.18 + 0.4 * i / rows) * (alpha or 1))
  end
  love.graphics.pop()
end

--- Lines in a box at the bottom left, with an optional title above that types itself. For credits and sources:
--- the lines are there from the first moment.
function Draw:caption(t, title, lines)
  local g = love.graphics
  local x, bottom = 48, self.height - 40
  local font = self:font(18)
  local wrapped = {}
  for _, line in ipairs(lines or {}) do
    local _, parts = font:getWrap(line, self.width - 420)
    for _, part in ipairs(parts) do wrapped[#wrapped + 1] = part end
  end
  local width = 0
  for _, line in ipairs(wrapped) do width = math.max(width, font:getWidth(line)) end
  local height = #wrapped * 24
  g.push("all")
  if #wrapped > 0 then
    self:color("back", 0.82)
    g.rectangle("fill", x - 16, bottom - height - 10, width + 32, height + 20)
    self:color("main")
    g.rectangle("fill", x - 16, bottom - height - 10, 4, height + 20)
    for i, line in ipairs(wrapped) do self:text(line, x, bottom - height + (i - 1) * 24, 18, "text") end
  end
  if title then
    local y = bottom - height - 84
    self:color("back", 0.82 * unit((t - 0.1) / 0.25))
    g.rectangle("fill", x - 16, y, self:font(40, true):getWidth(title) + 32, 60)
    self:text(Text.typed(title, t - 0.25, 40), x, y + 7, 40, "main", 1, true)
  end
  g.pop()
end

return Draw
