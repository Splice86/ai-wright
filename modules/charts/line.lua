-- charts.line: a line chart of one or more time series, with optional area fill, axes,
-- gridlines, a legend and a hover readout.
--
--   Charts.line(ui, {
--     id = "temps", rect = r, label = "temperatures",
--     series = { room1, hall },      -- charts.series; one Series is fine too
--     window = 300,                    -- the last five minutes (or t0 = , t1 = ; default: all)
--   })
--
-- The zone (role "image") carries the label and a summary of what is in view, e.g.
-- "room1 (°C): last 21.5, min 19.0, max 23.1; hall (°C): ...", and while hovered, the
-- readout: "...; at 14:05:30: room1 21.4, hall 19.2". Returns the readout table while the
-- pointer is over the plot, else nil.
--
-- o: id, rect, series, label, window | t0, t1 | now, min, max (fix the value axis),
--    area, axes (default true), grid (default true), legend (default: when >1 series),
--    colors = { {r,g,b,a}, ... }, decimals (default 1), relative (time labels as "-30s"),
--    offset (seconds added to clock labels: a time zone), hover (default true).
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local Scale = require("modules.charts.scale")
local Plot = require("modules.charts.plot")
local Describe = require("modules.charts.describe")

local Line = {}

function Line.widget(ui, o)
  assert(o and o.id ~= nil and o.rect, "charts.line: needs an id and a rect")
  local th = ui.theme
  local b = ui.backend
  local r = o.rect
  local list = Plot.list(o.series)
  local colors = {}
  for i = 1, #list do colors[i] = Plot.color(th, i, o.colors) end
  local t0, t1 = Plot.window(list, o)
  local stats = Plot.stats(list, t0, t1)
  local lo, hi = Plot.range(stats, o)

  local font = th.font.tiny
  local lh = text.line_height(font)
  local axes = o.axes ~= false
  local legend = o.legend
  if legend == nil then legend = #list > 1 end

  local top = r.y + (legend and (lh + th.space.xs) or 0) + (axes and math.floor(lh / 2) or 0)
  local bottom = r.y + r.h - (axes and (lh + th.space.xs) or 0)
  local y_ticks = nil
  local left = r.x
  if axes then
    y_ticks = Scale.ticks(lo, hi, math.max(2, math.floor((bottom - top) / (lh * 2.5))))
    if o.min == nil then lo = y_ticks.lo end
    if o.max == nil then hi = y_ticks.hi end
    local widest = 0
    for _, v in ipairs(y_ticks.ticks) do
      widest = math.max(widest, text.width(font, Scale.format(v, y_ticks.decimals)))
    end
    left = r.x + math.ceil(widest) + th.space.sm
  end
  local plot = rect.new(left, top, math.max(0, r.x + r.w - left - (axes and th.space.xs or 0)), math.max(0, bottom - top))
  local view = { rect = plot, t0 = t0, t1 = t1, lo = lo, hi = hi }
  local label_opts = o.relative and { origin = t1 } or { offset = o.offset }
  local x_ticks = Scale.time_ticks(t0, t1, math.max(1, math.floor(plot.w / 80)))

  if axes then
    local grid = o.grid ~= false
    for _, v in ipairs(y_ticks.ticks) do
      if v >= lo and v <= hi then
        local y = math.floor(Scale.map(v, lo, hi, plot.y + plot.h, plot.y)) + 0.5
        if grid then
          b.set_color(th.color.line)
          b.line(plot.x, y, plot.x + plot.w, y)
        end
        text.draw(b, Scale.format(v, y_ticks.decimals), r.x, y - lh / 2,
          { font = font, color = th.color.faint, align = "right", width = left - r.x - th.space.sm })
      end
    end
    for _, tick in ipairs(x_ticks.ticks) do
      local x = math.floor(Scale.map(tick, t0, t1, plot.x, plot.x + plot.w)) + 0.5
      if grid then
        b.set_color(th.color.line)
        b.line(x, plot.y, x, plot.y + plot.h)
      end
      local label = Scale.time_label(tick, x_ticks.step, label_opts)
      local w = text.width(font, label)
      local lx = math.max(r.x, math.min(r.x + r.w - w, x - w / 2))
      text.draw(b, label, lx, bottom + th.space.xs, { font = font, color = th.color.faint })
    end
    b.set_color(th.color.line_strong)
    b.line(plot.x, plot.y + plot.h + 0.5, plot.x + plot.w, plot.y + plot.h + 0.5)
  end

  if legend then
    local x = plot.x
    for i, s in ipairs(list) do
      local name = s.name or ("series " .. i)
      b.set_color(colors[i])
      b.rect("fill", x, r.y + math.floor((lh - 8) / 2), 8, 8, 2)
      text.draw(b, name, x + 8 + th.space.xs, r.y, { font = font, color = th.color.mute })
      x = x + 8 + th.space.xs + text.width(font, name) + th.space.md
    end
  end

  if plot.w > 0 and plot.h > 0 then
    b.push_clip(plot.x, plot.y, plot.w, plot.h)
    for i, s in ipairs(list) do Plot.trace(ui, s, view, colors[i], { area = o.area }) end
    b.pop_clip()
  end

  local readout = nil
  if o.hover ~= false then
    readout = Plot.hover(ui, o.id, list, view, colors,
      { step = math.min(x_ticks.step, 1), label_opts = label_opts, decimals = o.decimals })
  end

  local value = Describe.lines(list, stats, o.decimals)
  if readout then value = value .. "; " .. Describe.readout(readout, o.decimals) end
  local names = {}
  for i, s in ipairs(list) do names[i] = s.name or ("series " .. i) end
  ui:zone({ id = o.id, rect = r, role = "image", label = o.label or table.concat(names, ", "), value = value })
  return readout
end

return Line
