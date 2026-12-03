-- charts.scale: axis arithmetic. Nice-number ticks for values, sensible ticks and labels for
-- time in seconds, and linear mapping between a value range and a pixel range.
--
--   local Scale = require("modules.charts.scale")
--   local axis = Scale.ticks(18.3, 23.1, 5)   -- { lo = 18, hi = 24, step = 1, ticks = {18, ..., 24}, decimals = 0 }
--   local y = Scale.map(21.5, axis.lo, axis.hi, bottom, top)
--   local time = Scale.time_ticks(t0, t1, 6)  -- { step = 10, ticks = {...} } inside [t0, t1]
--   Scale.time_label(t, time.step)            -- "14:05:30"; with { origin = t1 }: "-30s"
--
-- Boundaries: pure Lua, no love.*.
local Scale = {}

local floor, ceil, abs, log10 = math.floor, math.ceil, math.abs, math.log10

-- Heckbert's nice number: 1, 2, 5 or 10 times a power of ten, rounded or the next one up.
local function nice(x, round)
  local exponent = floor(log10(x))
  local fraction = x / 10 ^ exponent
  local f
  if round then
    if fraction < 1.5 then f = 1 elseif fraction < 3 then f = 2 elseif fraction < 7 then f = 5 else f = 10 end
  else
    if fraction <= 1 then f = 1 elseif fraction <= 2 then f = 2 elseif fraction <= 5 then f = 5 else f = 10 end
  end
  return f * 10 ^ exponent
end

--- Decimal places a label needs to tell ticks `step` apart.
function Scale.decimals(step)
  if not step or step <= 0 or step >= 1 then return 0 end
  return math.max(0, -floor(log10(step) + 1e-9))
end

--- A number as text with `decimals` places (default 1); never "-0.0".
function Scale.format(value, decimals)
  local s = string.format("%." .. (decimals or 1) .. "f", value)
  if tonumber(s) == 0 then s = s:gsub("^%-", "") end
  return s
end

--- Nice ticks covering [lo, hi], about `count` of them (default 5). The range is widened to
--- whole steps. An empty range (lo == hi) is opened around the value.
--- Returns { lo, hi, step, ticks = {...}, decimals }.
function Scale.ticks(lo, hi, count)
  count = math.max(2, count or 5)
  if hi < lo then lo, hi = hi, lo end
  if hi == lo then
    local pad = lo == 0 and 1 or abs(lo) * 0.1
    lo, hi = lo - pad, hi + pad
  end
  local step = nice(nice(hi - lo, false) / (count - 1), true)
  local first, last = floor(lo / step + 1e-9), ceil(hi / step - 1e-9)
  local ticks = {}
  for k = first, last do ticks[#ticks + 1] = k * step end
  return { lo = first * step, hi = last * step, step = step, ticks = ticks, decimals = Scale.decimals(step) }
end

--- Map `value` from [d0, d1] onto [r0, r1]. Swap the pairs to invert. A zero-width domain maps
--- to the middle of the range.
function Scale.map(value, d0, d1, r0, r1)
  if d1 == d0 then return (r0 + r1) / 2 end
  return r0 + (value - d0) * (r1 - r0) / (d1 - d0)
end

--: Steps a time axis may use, in seconds: whole seconds, minutes, hours, days.
Scale.time_steps = {
  1, 2, 5, 10, 15, 30,
  60, 120, 300, 600, 900, 1800,
  3600, 7200, 10800, 21600, 43200,
  86400, 172800, 604800,
}

--- Ticks for a time axis over [t0, t1] (seconds), about `count` of them (default 6), at
--- multiples of a clock-friendly step. Unlike `ticks`, the range is not widened: a time axis
--- shows exactly its window. Returns { step, ticks = {...} }.
function Scale.time_ticks(t0, t1, count)
  count = math.max(1, count or 6)
  if t1 < t0 then t0, t1 = t1, t0 end
  local span = t1 - t0
  local step
  if span <= 0 then
    step = 1
  elseif span / count < 1 then
    step = nice(span / count, true)            -- under a second: 0.1, 0.2, 0.5
  else
    for _, candidate in ipairs(Scale.time_steps) do
      if span / candidate <= count then step = candidate break end
    end
    step = step or nice(span / count / 86400, false) * 86400
  end
  local ticks = {}
  for k = ceil(t0 / step - 1e-9), floor(t1 / step + 1e-9) do ticks[#ticks + 1] = k * step end
  return { step = step, ticks = ticks }
end

local function duration(seconds, step)
  if step < 1 then return Scale.format(seconds, Scale.decimals(step)) .. "s" end
  seconds = floor(seconds / step + 0.5) * step
  local d, h, m, s = floor(seconds / 86400), floor(seconds % 86400 / 3600), floor(seconds % 3600 / 60), floor(seconds % 60)
  if d > 0 then return h > 0 and string.format("%dd%dh", d, h) or string.format("%dd", d) end
  if h > 0 then return m > 0 and string.format("%dh%02dm", h, m) or string.format("%dh", h) end
  if m > 0 then return s > 0 and string.format("%dm%02ds", m, s) or string.format("%dm", m) end
  return string.format("%ds", s)
end

--- A label for time `t` on an axis with ticks `step` apart.
--- opts.origin: label relative to it ("now", "-30s", "-5m", "-2h", "-1d").
--- Otherwise a clock: t as seconds of the day, plus opts.offset (a time zone, in seconds):
--- "14:05:30" under a minute, "14:05" under a day, "day 3" beyond.
function Scale.time_label(t, step, opts)
  step = step or 1
  opts = opts or {}
  if opts.origin then
    local d = t - opts.origin
    if abs(d) < step / 2 then return "now" end
    return (d < 0 and "-" or "+") .. duration(abs(d), step)
  end
  local clock = t + (opts.offset or 0)
  if step >= 86400 then return "day " .. floor(clock / 86400) end
  local day = clock % 86400
  local h, m, s = floor(day / 3600), floor(day % 3600 / 60), day % 60
  if step >= 60 then return string.format("%02d:%02d", h, m) end
  if step >= 1 then return string.format("%02d:%02d:%02d", h, m, floor(s + 1e-6)) end
  local d = Scale.decimals(step)
  return string.format("%02d:%02d:%0" .. (3 + d) .. "." .. d .. "f", h, m, s)
end

return Scale
