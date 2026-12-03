-- charts.gauge: one value against its range, as an open arc with the value in the middle. A
-- temperature, a battery level, a fill.
--
--   Charts.gauge(ui, { id = "temp", rect = r, label = "temperature", unit = "°C",
--     value = 21.5, min = 0, max = 40 })
--
-- The zone (role "image") carries the label and "temperature: 21.5 °C (range 0.0 to 40.0)".
-- A value outside the range is shown as it is and drawn at the end of the arc; nil is
-- "no data". Returns nothing.
--
-- o: id, rect, value, min (default 0), max (default 100), label, unit, tone (the arc's
--    colour, default theme accent), decimals (default 1).
local text = require("modules.core.text")
local Scale = require("modules.charts.scale")
local Describe = require("modules.charts.describe")

local Gauge = {}

--: The arc: 240 degrees, open at the bottom, drawn in this many pieces.
local SWEEP, START, SEGMENTS = math.rad(240), math.rad(150), 48

local function arc(b, cx, cy, outer, inner, from, to)
  if to <= from then return end
  local pieces = math.max(1, math.ceil(SEGMENTS * (to - from) / SWEEP))
  local step = (to - from) / pieces
  for k = 0, pieces - 1 do
    local a0, a1 = from + k * step, from + (k + 1) * step
    local c0, s0, c1, s1 = math.cos(a0), math.sin(a0), math.cos(a1), math.sin(a1)
    b.polygon("fill", {
      cx + c0 * outer, cy + s0 * outer, cx + c1 * outer, cy + s1 * outer,
      cx + c1 * inner, cy + s1 * inner, cx + c0 * inner, cy + s0 * inner,
    })
  end
end

function Gauge.widget(ui, o)
  assert(o and o.id ~= nil and o.rect, "charts.gauge: needs an id and a rect")
  local th = ui.theme
  local b = ui.backend
  local r = o.rect
  local lo, hi = o.min or 0, o.max or 100
  if hi <= lo then hi = lo + 1 end
  local value = o.value
  local small, big = th.font.tiny, th.font.big
  local lh = text.line_height(small)

  -- The arc spans from 1 radius above the centre to sin(30°) = 0.5 below it, then a line for
  -- the label.
  local radius = math.max(4, math.min(r.w / 2 - th.space.xs, (r.h - lh - th.space.xs) / 1.5))
  local thick = math.max(3, math.floor(radius * 0.16))
  local cx, cy = r.x + r.w / 2, r.y + (r.h - lh - th.space.xs - radius * 1.5) / 2 + radius

  b.set_color(th.color.sunk)
  arc(b, cx, cy, radius, radius - thick, START, START + SWEEP)
  if value then
    local ratio = math.max(0, math.min(1, (value - lo) / (hi - lo)))
    b.set_color(o.tone or th.color.accent)
    arc(b, cx, cy, radius, radius - thick, START, START + SWEEP * ratio)
  end

  local shown = value and Scale.format(value, o.decimals) or "--"
  local bh = text.line_height(big)
  text.draw(b, shown, r.x, cy - bh / 2, { font = big, color = th.color.ink, align = "center", width = r.w })
  if o.unit and o.unit ~= "" then
    text.draw(b, o.unit, r.x, cy + bh / 2, { font = small, color = th.color.mute, align = "center", width = r.w })
  end
  local ends_y = cy + radius * 0.5 + 2
  local lo_text, hi_text = Scale.format(lo, o.decimals), Scale.format(hi, o.decimals)
  text.draw(b, lo_text, cx - radius * 0.87 - text.width(small, lo_text) / 2, ends_y, { font = small, color = th.color.faint })
  text.draw(b, hi_text, cx + radius * 0.87 - text.width(small, hi_text) / 2, ends_y, { font = small, color = th.color.faint })
  if o.label then
    text.draw(b, text.ellipsize(o.label, small, r.w), r.x, r.y + r.h - lh,
      { font = small, color = th.color.mute, align = "center", width = r.w })
  end

  ui:zone({ id = o.id, rect = r, role = "image", label = o.label or "gauge",
    value = Describe.gauge(o.label, value, lo, hi, o.unit, o.decimals) })
end

return Gauge
