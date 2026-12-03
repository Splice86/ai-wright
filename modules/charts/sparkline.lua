-- charts.sparkline: one series as a small trace with no axes, ending in a dot at the newest
-- value. For a row in a table, a tile on a dashboard, a corner of a HUD.
--
--   Charts.sparkline(ui, { id = "spark:room1", rect = r, series = room1, window = 120 })
--
-- The zone (role "image") carries the label (the series name by default) and the summary,
-- "room1 (°C): last 21.5, min 19.0, max 23.1", plus the readout while hovered.
-- Returns the readout table while hovered, else nil.
--
-- o: id, rect, series, label, window | t0, t1 | now, min, max, area, color, decimals,
--    hover (default true).
local rect = require("modules.core.rect")
local Plot = require("modules.charts.plot")
local Describe = require("modules.charts.describe")

local Sparkline = {}

function Sparkline.widget(ui, o)
  assert(o and o.id ~= nil and o.rect, "charts.sparkline: needs an id and a rect")
  local th = ui.theme
  local r = o.rect
  local series = o.series
  local list = Plot.list(series)
  local color = o.color or Plot.color(th, 1)
  local t0, t1 = Plot.window(list, o)
  local stats = Plot.stats(list, t0, t1)
  local lo, hi = Plot.range(stats, o)
  -- Inset by the dot's radius so the newest value and the extremes are not cut off.
  local plot = rect.new(r.x + 3, r.y + 3, math.max(0, r.w - 6), math.max(0, r.h - 6))
  local view = { rect = plot, t0 = t0, t1 = t1, lo = lo, hi = hi }

  if list[1] then
    Plot.trace(ui, list[1], view, color, { area = o.area })
    local s = stats[1]
    if s.count > 0 then
      ui.backend.set_color(color)
      ui.backend.circle("fill",
        plot.x + (s.last_t - t0) * plot.w / (t1 - t0),
        plot.y + plot.h - (s.last - lo) * plot.h / (hi - lo), 2.5)
    end
  end

  local readout = nil
  if o.hover ~= false then readout = Plot.hover(ui, o.id, list, view, { color }, { decimals = o.decimals }) end
  local value = list[1] and Describe.series(list[1], stats[1], o.decimals) or "no data"
  if readout then value = value .. "; " .. Describe.readout(readout, o.decimals) end
  ui:zone({ id = o.id, rect = r, role = "image",
    label = o.label or (list[1] and list[1].name) or "sparkline", value = value })
  return readout
end

return Sparkline
