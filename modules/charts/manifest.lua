-- Machine-readable index of modules.charts, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.charts.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "ui" (draws through the ai-wright backend; no love.*)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "charts"

Manifest.modules = {
  {
    name = "charts", path = "modules/charts/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the chart pieces (Charts.Series, Charts.line and the rest).",
    entry = "Charts.Series / Scale; Charts.line / bar / sparkline / gauge (ui, o)",
    dependencies = { "none" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
  {
    name = "charts.series", path = "modules/charts/series.lua", kind = "pure", deterministic = true,
    summary = "A rolling time series: bounded ring buffer of (t, value), range queries, stats, min/max downsampling.",
    entry = "Series.new{capacity, name, unit}; push(t, v); at(i); last(); span(); range(t0, t1); slice; stats(t0, t1); nearest(t); buckets(t0, t1, n)",
    dependencies = { "none" }, tests = "modules/charts/tests/series_suite.lua",
  },
  {
    name = "charts.scale", path = "modules/charts/scale.lua", kind = "pure", deterministic = true,
    summary = "Axis arithmetic: nice-number ticks, time ticks and labels in seconds, value-to-pixel mapping.",
    entry = "Scale.ticks(lo, hi, n); Scale.time_ticks(t0, t1, n); Scale.time_label(t, step, {origin, offset}); Scale.map(v, d0, d1, r0, r1); Scale.format(v, decimals)",
    dependencies = { "none" }, tests = "modules/charts/tests/scale_suite.lua",
  },
  {
    name = "charts.describe", path = "modules/charts/describe.lua", kind = "pure", deterministic = true,
    summary = "A chart as text: the value summary a chart's zone carries for automation and accessibility.",
    entry = "Describe.series(s, stats, decimals); lines; readout; bars; gauge",
    dependencies = { "charts.scale" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
  {
    name = "charts.plot", path = "modules/charts/plot.lua", kind = "ui", deterministic = true,
    summary = "Shared drawing: window and range of the data in view, a series traced at pixel resolution, the hover readout.",
    entry = "Plot.window(list, o); Plot.range(stats, o); Plot.trace(ui, s, view, color, {area}); Plot.hover(...)",
    dependencies = { "core.rect", "core.text", "charts.series", "charts.scale" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
  {
    name = "charts.line", path = "modules/charts/line.lua", kind = "ui", deterministic = true,
    summary = "Line (or area) chart of one or more series, with axes, gridlines, legend and hover readout.",
    entry = "Charts.line(ui, {id, rect, series, label, window|t0,t1, min, max, area, axes, grid, legend, colors, decimals, relative}) -> readout|nil",
    dependencies = { "charts.plot", "charts.describe" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
  {
    name = "charts.sparkline", path = "modules/charts/sparkline.lua", kind = "ui", deterministic = true,
    summary = "One series as a small trace with no axes and a dot at the newest value.",
    entry = "Charts.sparkline(ui, {id, rect, series, window, area, color}) -> readout|nil",
    dependencies = { "charts.plot", "charts.describe" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
  {
    name = "charts.bar", path = "modules/charts/bar.lua", kind = "ui", deterministic = true,
    summary = "Bar chart of labelled values, from zero, with axis, values and hover.",
    entry = "Charts.bar(ui, {id, rect, bars = {{label, value}}, label, unit, min, max}) -> hovered index|nil",
    dependencies = { "charts.scale", "charts.describe" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
  {
    name = "charts.gauge", path = "modules/charts/gauge.lua", kind = "ui", deterministic = true,
    summary = "One value against its range as an open arc with the value in the middle.",
    entry = "Charts.gauge(ui, {id, rect, value, min, max, label, unit, tone})",
    dependencies = { "charts.scale", "charts.describe" }, tests = "modules/charts/tests/widgets_suite.lua",
  },
}

return Manifest
