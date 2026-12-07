# Charts: values over time

`modules/charts` draws values for dashboards and tools: a sensor's temperature over the last
ten minutes, a frame-time trace, the rooms of a house side by side, one value on a dial. It
is optional and separate from `modules/core`. A program or tool that wants it copies
`modules/charts` beside `core`; one that does not carries nothing.

It has two halves:

- **Data, pure Lua.** `Series` is a rolling time series: a bounded ring buffer of
  `(t, value)` samples with range queries, stats and min/max downsampling. `Scale` is the axis
  arithmetic: nice ticks, time ticks and labels, value-to-pixel mapping. Both run in a test, a
  worker thread or a rule with no window.
- **Widgets**, drawn through the ai-wright backend with theme colours, in the same shape as
  every other widget: `Charts.line(ui, o)` with an explicit `rect` and a stable `id`. Each
  registers one zone, role `"image"`, whose `value` is the chart as text, so automation, a
  test or a screen reader can read it without pixels:

  ```text
  room1 (°C): last 21.5, min 19.0, max 23.1; hall (°C): last 19.2, min 18.1, max 19.8
  ```

## The quickest start

```lua
local Charts = require("modules.charts")

-- program state, made once
program.room1 = Charts.Series.new({ name = "room1", unit = "°C", capacity = 3600 })

-- whenever a reading arrives (t in seconds, any clock that does not go back)
program.room1:push(now, 21.5)

-- in the frame
Charts.line(ui, { id = "temps", rect = r, label = "temperatures",
  series = program.room1, window = 600 })                     -- the last ten minutes
```

## From an MQTT stream to a chart

A device publishes `home/<room>/temperature` with a number as its payload. The message enters
the program as a command (`docs/IOT.md`); the command's rule appends to the room's series. The
series is program state, so a replay that feeds the same commands draws the same chart.

```lua
local Jobs = require("modules.core.jobs")
local MQTT = require("modules.iot.mqtt.client")
local Charts = require("modules.charts")

local Commands = require("modules.core.commands")
local commands = Commands.new({ state = program })
local jobs = Jobs.new()
local mqtt = assert(MQTT.new({ jobs = jobs, host = "192.168.1.10", client_id = "dashboard" }))
mqtt:subscribe("home/+/temperature")

program.rooms = {}                                              -- room -> Series

-- the command: validate, then append
commands:define("reading", { apply = function(program, cmd)
  local value = tonumber(cmd.payload)
  if not value then return nil, "not a number" end
  local series = program.rooms[cmd.room]
  if not series then
    series = Charts.Series.new({ name = cmd.room, unit = "°C", capacity = 3600 })
    program.rooms[cmd.room] = series
  end
  local ok, why = series:push(cmd.t, value)                 -- refuses NaN and time going back
  if not ok then return nil, why end
end })

-- every frame, in update
jobs:update()
for _, e in ipairs(mqtt:receive()) do
  if e.type == "message" then
    local room = e.topic:match("^home/([^/]+)/temperature$")
    if room then commands:dispatch("reading", { room = room, payload = e.payload, t = clock.now }) end
  end
end

-- in the frame
local list = {}
for _, name in ipairs({ "room1", "hall" }) do list[#list + 1] = program.rooms[name] end
Charts.line(ui, { id = "temps", rect = r, label = "temperatures", series = list, window = 600 })
Charts.gauge(ui, { id = "room1:now", rect = g, label = "room1", unit = "°C",
  value = program.rooms.room1 and program.rooms.room1:last(), min = 0, max = 40 })
```

`clock.now` is whatever clock the program already uses for time (`modules.core.time`, or
`os.time()` for wall-clock labels). The time axis labels a time as a clock of the day: pass
`offset` (seconds, a time zone) to `Charts.line`, or `relative = true` for "-30s", "-5m".

## The widgets

Every widget takes `ui` and a table with `id` and `rect`, draws inside the rect, registers one
zone (role `"image"`, `label`, `value` as text), and returns what a caller might act on.

| Call | Draws | Returns |
|---|---|---|
| `Charts.line(ui, o)` | one or more series as lines (or areas), axes, grid, legend, hover readout | the readout while hovered, else nil |
| `Charts.sparkline(ui, o)` | one series, no axes, a dot on the newest value | the readout while hovered, else nil |
| `Charts.bar(ui, o)` | labelled values as bars from zero, the value over each | the hovered bar's index, or nil |
| `Charts.gauge(ui, o)` | one value against `min`..`max` as an open arc | nothing |

`Charts.line` options:

| Option | Default | What |
|---|---|---|
| `series` | | one `Series` or a list; each gets the next theme colour (accent, info, warn, violet, bad, ink_dim) |
| `label` | the series names | the zone's label |
| `window` | everything held | show the last `window` seconds up to the newest sample (or `now`) |
| `t0`, `t1` | | a fixed time window instead |
| `min`, `max` | from the data, widened to nice ticks | fix the value axis |
| `area` | false | fill under each line |
| `axes`, `grid` | true | tick labels and the axis; gridlines |
| `legend` | when more than one series | swatches and names above the plot |
| `colors` | theme | `{ {r,g,b,a}, ... }`, one per series |
| `decimals` | 1 | places in summaries and the readout |
| `relative`, `offset` | | time labels as "-30s"; seconds added to clock labels |
| `hover` | true | crosshair, dots and a readout box under the pointer |

`Charts.sparkline` takes `series`, `window`/`t0`/`t1`, `min`/`max`, `area`, `color`,
`decimals`, `hover`. `Charts.bar` takes `bars = { { label, value, color? } }`, `label`,
`unit`, `min`/`max`, `axes`, `grid`, `values`, `color`, `decimals`, `hover`. `Charts.gauge`
takes `value`, `min` (0), `max` (100), `label`, `unit`, `tone`, `decimals`.

**Hover.** While the pointer is over a line chart or sparkline, the nearest sample of each
series to the time under it is marked and read out in a box, and appended to the zone's value:
`"...; at 14:05:30: room1 21.4, hall 19.2"`. A bar chart appends `"; hover room1 21.5"`.

## Many samples

A series with more than two samples per pixel column is reduced before drawing:
`series:buckets(t0, t1, width)` keeps the **min and max** of each column, not an average, so
a one-sample spike survives any reduction, and each column is drawn with one rectangle. The
cost follows the chart's width, not the number of samples. The buckets are cached on the
series until it changes.

An 800-pixel-wide line chart over 10,000 samples costs under a millisecond of CPU a frame, a
little more when the series changed (re-bucketing) or with `area = true`. Fewer samples than that
are drawn as plain line segments.

## Series

```lua
local s = Charts.Series.new({ capacity = 3600, name = "room1", unit = "°C" })
s:push(t, value)          -- true, or false and why (NaN, infinite, time went back); full drops the oldest
s:count(); s:capacity()
s:at(i)                   -- t, value; 1 is the oldest
s:last(); s:first()       -- value, t
s:span()                  -- oldest t, newest t
s:range(t0, t1)           -- first, last index with t0 <= t <= t1
s:slice(t0, t1)           -- { t = {...}, v = {...} }
s:stats(t0, t1)           -- { count, min, max, first, last, mean, min_t, max_t, first_t, last_t }
s:min(); s:max()
s:nearest(t)              -- value, t, index
s:buckets(t0, t1, n)      -- { n, count = {}, min = {}, max = {}, first = {}, last = {} }; read-only
s:clear()
```

## Scale

```lua
Scale.ticks(lo, hi, n)            -- { lo, hi, step, ticks, decimals }: nice numbers, range widened to whole steps
Scale.time_ticks(t0, t1, n)       -- { step, ticks }: 1 s, 5 s, 1 min, 15 min, 1 h ... steps; window not widened
Scale.time_label(t, step, opts)   -- "14:05:30", "14:05", "day 3"; opts.offset; opts.origin -> "-30s", "now"
Scale.map(v, d0, d1, r0, r1)      -- linear; swap the pairs to invert
Scale.format(v, decimals)         -- never "-0.0"
```

## Testing a screen with a chart

Charts are widgets: `Testkit.screen` draws them on the headless backend and the zone is the
assertion.

```lua
local screen = Testkit.screen(function(ui, program)
  Charts.line(ui, { id = "temps", rect = rect.new(0, 0, 400, 200), series = program.room1 })
end, { program = { room1 = room1 } })
screen.frame(2)
t.ok(screen.bot:check("#temps", { value = "room1 (°C): last 21.5, min 19.0, max 23.1" }))
```

`modules/charts/tests/` has a case for every widget, the press-everything test, and the
downsampling tests.

## Not supported

Scatter and stacked charts, a logarithmic axis, horizontal bars,
gaps in a line where samples are missing, zoom and pan, thick lines (the backend draws
hairlines today).

## The pieces

| Module | Kind | What |
|---|---|---|
| `charts.series` | pure | the rolling time series |
| `charts.scale` | pure | ticks, time labels, mapping |
| `charts.describe` | pure | a chart as text: the zones' values |
| `charts.plot` | ui | shared drawing: window, range, a trace at pixel resolution, the hover readout |
| `charts.line`, `.sparkline`, `.bar`, `.gauge` | ui | the widgets |

`modules/charts/manifest.lua` lists them as data.
