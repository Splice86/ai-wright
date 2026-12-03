-- charts.plot: the drawing shared by the line chart and the sparkline. Which samples are in
-- view, the value range, a series traced into a rect (downsampled to its pixel width), and the
-- hover readout.
--
-- A "view" is { rect, t0, t1, lo, hi }: the plot area and the time and value it spans.
--
-- Boundaries: draws only through `ui.backend` and reads `ui.theme`; no love.*.
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local Series = require("modules.charts.series")
local Scale = require("modules.charts.scale")

local Plot = {}

--: Theme colours given to series in order, before they repeat.
Plot.palette = { "accent", "info", "warn", "violet", "bad", "ink_dim" }

--- The colour of the i-th series: `colors[i]` when the caller gave one, else the theme's.
function Plot.color(theme, i, colors)
  if colors and colors[i] then return colors[i] end
  return theme.color[Plot.palette[(i - 1) % #Plot.palette + 1]]
end

--- `series` may be one Series or a list of them. Always returns a list.
function Plot.list(series)
  if series == nil then return {} end
  if getmetatable(series) == Series then return { series } end
  return series
end

--- The time window shown: o.t0/o.t1 when given; else the last `o.window` seconds up to the
--- newest sample (or o.now); else everything held. Never empty.
function Plot.window(list, o)
  local newest, oldest = nil, nil
  for _, s in ipairs(list) do
    local a, b = s:span()
    if a then
      oldest = oldest and math.min(oldest, a) or a
      newest = newest and math.max(newest, b) or b
    end
  end
  local t1 = o.t1 or o.now or newest or 0
  local t0 = o.t0 or (o.window and t1 - o.window) or oldest or (t1 - 1)
  if t1 <= t0 then t0 = t1 - 1 end
  return t0, t1
end

--- Each series' stats over [t0, t1].
function Plot.stats(list, t0, t1)
  local out = {}
  for i, s in ipairs(list) do out[i] = s:stats(t0, t1) end
  return out
end

--- The value range of the data in view, or o.min/o.max where given. Returns lo, hi (lo < hi).
function Plot.range(stats, o)
  local lo, hi
  for _, s in ipairs(stats) do
    if s.count > 0 then
      lo = lo and math.min(lo, s.min) or s.min
      hi = hi and math.max(hi, s.max) or s.max
    end
  end
  lo, hi = o.min or lo or 0, o.max or hi or 1
  if hi < lo then lo, hi = hi, lo end
  if hi == lo then
    local pad = lo == 0 and 1 or math.abs(lo) * 0.1
    lo, hi = lo - pad, hi + pad
  end
  return lo, hi
end

--- Trace one series into the view in `color`. A series with more than two samples per
--- pixel column is reduced to min/max buckets first and drawn as one column per pixel, so
--- 10 000 samples cost what the width does, and a one-sample spike still shows.
--- opts.area: also fill down to the bottom of the view.
--- Returns the number of samples in view.
function Plot.trace(ui, series, view, color, opts)
  local b = ui.backend
  local r = view.rect
  local t0, t1, lo, hi = view.t0, view.t1, view.lo, view.hi
  local a, z = series:range(t0, t1)
  local shown = z - a + 1
  if shown <= 0 or r.w <= 0 or r.h <= 0 then return 0 end
  local area = opts and opts.area
  local fill = area and { color[1], color[2], color[3], (color[4] or 1) * 0.18 } or nil
  local x_scale, y_scale = r.w / (t1 - t0), r.h / (hi - lo)
  local left, bottom = r.x, r.y + r.h
  local function y_of(v) return bottom - (v - lo) * y_scale end
  local columns = math.max(1, math.floor(r.w))

  if shown <= columns * 2 then
    -- Up to two samples a column: draw them as they are, with one neighbour each side so the line runs off the
    -- edge of a sliding window instead of stopping short of it (the clip trims it).
    a, z = math.max(1, a - 1), math.min(series:count(), z + 1)
    local px, py
    for i = a, z do
      local t, v = series:at(i)
      local x, y = left + (t - t0) * x_scale, y_of(v)
      if px then
        if fill then
          b.set_color(fill)
          b.polygon("fill", { px, bottom, px, py, x, y, x, bottom })
        end
        b.set_color(color)
        b.line(px, py, x, y)
      end
      px, py = x, y
    end
    if a == z then
      b.set_color(color)
      b.circle("fill", px, py, 2)
    end
    return shown
  end

  -- Many samples: one bucket per pixel column, drawn as one column from the bucket's min to its
  -- max, stretched to meet the previous column's last value. At this density that is exactly
  -- what the line looks like, and it is one draw call per column instead of two.
  local buckets = series:buckets(t0, t1, columns)
  local count, low, high, last = buckets.count, buckets.min, buckets.max, buckets.last
  local step = r.w / columns
  local plast
  if fill then
    b.set_color(fill)
    for k = 1, columns do
      if count[k] > 0 then
        local ytop = y_of(high[k])
        b.rect("fill", left + (k - 1) * step, ytop, step, bottom - ytop)
      end
    end
  end
  b.set_color(color)
  for k = 1, columns do
    if count[k] > 0 then
      local ytop, ylow = y_of(high[k]), y_of(low[k])
      if plast then
        if plast < ytop then ytop = plast elseif plast > ylow then ylow = plast end
      end
      b.rect("fill", left + (k - 1) * step, ytop - 0.5, math.max(1, step), math.max(1, ylow - ytop + 1))
      plast = y_of(last[k])
    end
  end
  return shown
end

--- The time under x in the view.
function Plot.time_at(view, x)
  return Scale.map(x, view.rect.x, view.rect.x + view.rect.w, view.t0, view.t1)
end

--- When the pointer is over the view, the nearest sample of each series to the time under it:
--- { t, label, values = { { name, value, t, color } } }, and the crosshair and readout drawn.
--- nil when the pointer is elsewhere or nothing is in view.
function Plot.hover(ui, id, list, view, colors, o)
  if not ui:is_hovered(id) then return nil end
  local px, py = ui:pointer_at()
  local r = view.rect
  if not rect.contains(r, px, py) then return nil end
  local t = Plot.time_at(view, px)
  local readout = { t = t, values = {} }
  for i, s in ipairs(list) do
    local a, z = s:range(view.t0, view.t1)
    if a <= z then
      local value, at = s:nearest(math.max(view.t0, math.min(view.t1, t)))
      if at >= view.t0 and at <= view.t1 then
        readout.values[#readout.values + 1] = { name = s.name, value = value, t = at, color = colors[i] }
      end
    end
  end
  if #readout.values == 0 then return nil end
  readout.t = readout.values[1].t
  readout.label = Scale.time_label(readout.t, o.step or 1, o.label_opts)

  local th = ui.theme
  local b = ui.backend
  local x = r.x + (readout.t - view.t0) * r.w / (view.t1 - view.t0)
  b.set_color(th.color.line_strong)
  b.line(x, r.y, x, r.y + r.h)
  for _, entry in ipairs(readout.values) do
    b.set_color(entry.color)
    b.circle("fill", r.x + (entry.t - view.t0) * r.w / (view.t1 - view.t0),
      r.y + r.h - (entry.value - view.lo) * r.h / (view.hi - view.lo), 3)
  end

  -- The box: the time, then one line per series. It sits beside the pointer, inside the rect.
  local font = th.font.tiny
  local lh = text.line_height(font)
  local lines = { readout.label }
  for _, entry in ipairs(readout.values) do
    lines[#lines + 1] = (entry.name and (entry.name .. " ") or "") .. Scale.format(entry.value, o.decimals)
  end
  local w = 0
  for _, line in ipairs(lines) do w = math.max(w, text.width(font, line)) end
  local pad = th.space.xs
  local bw, bh = math.ceil(w) + pad * 2, #lines * lh + pad * 2
  local bx = px + th.space.sm
  if bx + bw > r.x + r.w then bx = px - th.space.sm - bw end
  local by = math.max(r.y, math.min(r.y + r.h - bh, py - bh / 2))
  b.set_color(th.color.raised)
  b.rect("fill", bx, by, bw, bh, th.radius_sm)
  b.set_color(th.color.line_strong)
  b.rect("line", bx + 0.5, by + 0.5, bw - 1, bh - 1, th.radius_sm)
  for i, line in ipairs(lines) do
    local color = i == 1 and th.color.mute or readout.values[i - 1].color
    text.draw(b, line, bx + pad, by + pad + (i - 1) * lh, { font = font, color = color })
  end
  return readout
end

return Plot
