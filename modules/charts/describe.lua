-- charts.describe: a chart as text. The value a chart's zone carries, so automation, tests and
-- a screen reader can read what is plotted without pixels:
--   "temperature (°C): last 21.5, min 19.0, max 23.1"
--
-- Boundaries: pure Lua, no love.*. Formats numbers with charts.scale.
local Scale = require("modules.charts.scale")

local Describe = {}

local function name_of(label, unit)
  label = label or "value"
  if unit and unit ~= "" then return label .. " (" .. unit .. ")" end
  return label
end

--- One series over a window: `stats` is `series:stats(t0, t1)`.
function Describe.series(series, stats, decimals, index)
  local name = name_of(series.name or ("series " .. (index or 1)), series.unit)
  if not stats or stats.count == 0 then return name .. ": no data" end
  return string.format("%s: last %s, min %s, max %s", name,
    Scale.format(stats.last, decimals), Scale.format(stats.min, decimals), Scale.format(stats.max, decimals))
end

--- Several series, joined with "; ".
function Describe.lines(list, stats, decimals)
  local parts = {}
  for i, series in ipairs(list) do parts[i] = Describe.series(series, stats[i], decimals, i) end
  return table.concat(parts, "; ")
end

--- A hover readout as text: "at 14:05:30: temperature 21.5, humidity 40.0".
function Describe.readout(readout, decimals)
  if not readout then return nil end
  local parts = {}
  for i, entry in ipairs(readout.values) do
    parts[i] = (entry.name or ("series " .. i)) .. " " .. Scale.format(entry.value, decimals)
  end
  return "at " .. readout.label .. ": " .. table.concat(parts, ", ")
end

--- Bars: "rooms (°C): room1 21.5, hall 19.0".
function Describe.bars(label, bars, unit, decimals)
  local parts = {}
  for i, bar in ipairs(bars) do
    parts[i] = tostring(bar.label or i) .. " " .. (bar.value and Scale.format(bar.value, decimals) or "no data")
  end
  if #parts == 0 then return name_of(label, unit) .. ": no data" end
  return name_of(label, unit) .. ": " .. table.concat(parts, ", ")
end

--- One value against its range: "temperature: 21.5 °C (range 0.0 to 40.0)".
function Describe.gauge(label, value, lo, hi, unit, decimals)
  local u = (unit and unit ~= "") and (" " .. unit) or ""
  local range = string.format(" (range %s to %s)", Scale.format(lo, decimals), Scale.format(hi, decimals))
  if value == nil then return (label or "value") .. ": no data" .. range end
  return (label or "value") .. ": " .. Scale.format(value, decimals) .. u .. range
end

return Describe
