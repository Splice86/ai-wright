-- modules.charts: charts for dashboards and tools. Optional, and a sibling of `modules/core`,
-- not part of it: a program or tool that shows values over time (sensor readings, frame times,
-- an economy) copies `modules/charts` beside `core`; one that does not carries nothing.
--
--   local Charts = require("modules.charts")
--   local temp = Charts.Series.new({ name = "temperature", unit = "°C", capacity = 3600 })
--   temp:push(now, 21.5)
--   Charts.line(ui, { id = "temp", rect = r, series = temp, window = 300 })
--
-- The pieces (see docs/CHARTS.md):
--   Charts.Series, Charts.Scale                      pure: the data and the axis arithmetic
--   Charts.line, .bar, .sparkline, .gauge (ui, o)    widgets: explicit rect, an id, one zone
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state.
local Charts = {}

local MODULES = {
  Series = "modules.charts.series", Scale = "modules.charts.scale",
  Describe = "modules.charts.describe", Plot = "modules.charts.plot",
}
local WIDGETS = {
  line = "modules.charts.line", bar = "modules.charts.bar",
  sparkline = "modules.charts.sparkline", gauge = "modules.charts.gauge",
}

-- Load a piece the first time it is asked for, so requiring the module costs nothing. A widget
-- is its module's `widget` function, called as Charts.line(ui, o).
setmetatable(Charts, { __index = function(self, name)
  local value
  if MODULES[name] then
    value = require(MODULES[name])
  elseif WIDGETS[name] then
    value = require(WIDGETS[name]).widget
  else
    return nil
  end
  rawset(self, name, value)
  return value
end })

return Charts
