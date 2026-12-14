# HUD: a science-fiction display

`modules/hud` draws over anything: a target lock, tick rings, readout panels whose digits spin before settling,
rulers, a boot or login terminal, and captions. Optional; copy `modules/hud` beside `core`. Every call takes a time
or an age, so the same moment always looks the same (it works in a video render and in a test).

## The quickest start

```lua
local Hud = require("modules.hud")
local hud = Hud.Draw.new({ width = 1920, height = 1080,
  font = function(size, bold) return love.graphics.newFont("assets/fonts/mono.ttf", size) end })

hud:ring(x, y, age)
hud:reticle(x, y, age, "SITE A", "48.8584° N")
hud:readout(1420, 36, 460, "TARGET LOCK",
  { { "LAT", "048.8584 N", settle }, { "RANGE", "00042 m", settle } },
  { tick = math.floor(t * 30), progress = t / 6 })
```

The frame size is the size of what you draw on; draw into a canvas of that size and scale the canvas to the window.
`colors = { main, lock, good, text, back }` changes the look.

| call | draws |
|---|---|
| `reticle(x, y, age, label, detail, {guides})` | brackets that close on a point, then pulse; a name plate |
| `ring(x, y, age, radius)` | a turning ring of ticks |
| `zoom_box(x, y, scale, tick)` | a flickering box round the area about to be zoomed into |
| `readout(x, y, w, title, rows, {tick, color, progress})` | a panel of `{ name, value, settle }` rows |
| `rulers(sx, sy)`, `hex_column(x, y, t)` | edge scales that run with a scroll position; filler hex |
| `caption(t, title, lines)` | credits and sources at the bottom left |
| `panel`, `brackets`, `text`, `center`, `color`, `font` | the parts, for your own |

```lua
Hud.Terminal.draw(hud, { duration = 1.6, banner = "ACCESS GRANTED",
  lines = { "ARCHIVE TERMINAL", "> link ........ OK", "> user: ANALYST" } }, t)
```

`Hud.Text` (pure) has `typed`, `scramble` and `hex`.

## Keep it honest

A scrambled readout always ends on the exact value you gave, and `hex` is decoration: do not feed viewers made-up
numbers as data. Do not style a terminal as a real organisation's system. Flickering can trigger seizures: keep
it brief.
