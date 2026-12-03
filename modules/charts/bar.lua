-- charts.bar: a bar chart of labelled values (rooms, devices, categories). Bars rise from zero,
-- or fall below it for negative values.
--
--   Charts.bar(ui, { id = "rooms", rect = r, label = "rooms", unit = "°C",
--     bars = { { label = "room1", value = 21.5 }, { label = "hall", value = 19.0 } } })
--
-- The zone (role "image") carries the label and "rooms (°C): room1 21.5, hall 19.0", and
-- while a bar is hovered, "...; hover room1 21.5". Returns the hovered bar's index, or nil.
--
-- o: id, rect, bars = { { label, value, color? } }, label, unit, min, max (fix the axis),
--    axes (default true), grid (default true), values (draw each value over its bar,
--    default true), color (all bars), decimals (default 1), hover (default true).
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local Scale = require("modules.charts.scale")
local Plot = require("modules.charts.plot")
local Describe = require("modules.charts.describe")

local Bar = {}

function Bar.widget(ui, o)
  assert(o and o.id ~= nil and o.rect, "charts.bar: needs an id and a rect")
  local th = ui.theme
  local b = ui.backend
  local r = o.rect
  local bars = o.bars or {}
  local font = th.font.tiny
  local lh = text.line_height(font)
  local axes = o.axes ~= false

  local lo, hi = 0, 0
  for _, bar in ipairs(bars) do
    if bar.value then lo, hi = math.min(lo, bar.value), math.max(hi, bar.value) end
  end
  lo, hi = o.min or lo, o.max or hi
  if hi <= lo then hi = lo + 1 end

  local top = r.y + (o.values ~= false and (lh + th.space.xs) or 0)
  local bottom = r.y + r.h - lh - th.space.xs
  local left = r.x
  local ticks = nil
  if axes then
    ticks = Scale.ticks(lo, hi, math.max(2, math.floor((bottom - top) / (lh * 2.5))))
    if o.min == nil then lo = ticks.lo end
    if o.max == nil then hi = ticks.hi end
    local widest = 0
    for _, v in ipairs(ticks.ticks) do widest = math.max(widest, text.width(font, Scale.format(v, ticks.decimals))) end
    left = r.x + math.ceil(widest) + th.space.sm
  end
  local plot = rect.new(left, top, math.max(0, r.x + r.w - left), math.max(0, bottom - top))
  local function y_of(v) return Scale.map(math.max(lo, math.min(hi, v)), lo, hi, plot.y + plot.h, plot.y) end

  if axes then
    for _, v in ipairs(ticks.ticks) do
      if v >= lo and v <= hi then
        local y = math.floor(y_of(v)) + 0.5
        if o.grid ~= false then
          b.set_color(th.color.line)
          b.line(plot.x, y, plot.x + plot.w, y)
        end
        text.draw(b, Scale.format(v, ticks.decimals), r.x, y - lh / 2,
          { font = font, color = th.color.faint, align = "right", width = left - r.x - th.space.sm })
      end
    end
  end

  local hovered = nil
  local px, py = ui:pointer_at()
  local over = o.hover ~= false and ui:is_hovered(o.id)
  local n = #bars
  local slot = n > 0 and plot.w / n or 0
  local width = math.max(1, math.floor(slot * 0.7))
  local base = y_of(math.max(lo, math.min(hi, 0)))
  for i, bar in ipairs(bars) do
    local x = plot.x + (i - 1) * slot
    local hot = over and px >= x and px < x + slot and py >= r.y and py < r.y + r.h
    if hot then hovered = i end
    local color = bar.color or o.color or Plot.color(th, 1)
    if hot then color = th.mix(color, th.color.ink, 0.25) end
    local bx = math.floor(x + (slot - width) / 2)
    if bar.value then
      local y = y_of(bar.value)
      local y0, y1 = math.min(y, base), math.max(y, base)
      b.set_color(color)
      b.rect("fill", bx, y0, width, math.max(1, y1 - y0), math.min(th.radius_sm, width / 2))
      if o.values ~= false then
        local shown = Scale.format(bar.value, o.decimals)
        local ty = bar.value >= 0 and (y0 - lh - 2) or (y1 + 2)
        text.draw(b, text.ellipsize(shown, font, slot), x, math.max(r.y, ty),
          { font = font, color = hot and th.color.ink or th.color.mute, align = "center", width = slot })
      end
    end
    text.draw(b, text.ellipsize(tostring(bar.label or i), font, slot), x, bottom + th.space.xs,
      { font = font, color = hot and th.color.ink or th.color.faint, align = "center", width = slot })
  end
  b.set_color(th.color.line_strong)
  b.line(plot.x, math.floor(base) + 0.5, plot.x + plot.w, math.floor(base) + 0.5)

  local value = Describe.bars(o.label, bars, o.unit, o.decimals)
  if hovered then
    local bar = bars[hovered]
    value = value .. "; hover " .. tostring(bar.label or hovered) .. " "
      .. (bar.value and Scale.format(bar.value, o.decimals) or "no data")
  end
  ui:zone({ id = o.id, rect = r, role = "image", label = o.label or "bars", value = value })
  return hovered
end

return Bar
