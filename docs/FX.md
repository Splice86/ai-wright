# FX: screen effects and helpers

`modules/fx` (optional) is a full-screen effects pass and the small pieces behind beat-driven
graphics. It works on whatever you draw: a game, a slideshow, a camera feed. Copy `modules/fx`
beside `modules/core` (the tests also use `modules/core`'s rng).

## Post effects

```lua
local Post = require("modules.fx.post")
local post = Post.new()                -- once

-- in draw:
local w, h = love.graphics.getDimensions()
post:begin(w, h)
draw_the_game()
post:finish({ glow = 0.6, scanlines = 0.3 }, heard)    -- heard is optional
-- on the way out: post:release()
```

The result is drawn at 0,0 of whatever target was current at `begin`. Inside a UI frame, do the
whole begin/finish pair inside `ui:raw`. Every parameter is off at 0 or nil:

| Parameter | Effect |
|---|---|
| `glow` 0..2 | bloom round bright things |
| `mirror` 1, 2, 3 | left/right, four-way, kaleidoscope |
| `pixelate` 0..1 | chunky pixels |
| `chroma` 0..1 | red/blue colour split |
| `glitch` 0..1 | torn horizontal bands |
| `scanlines` 0..1 | CRT lines |
| `trails` 0..1 | smear of earlier frames |
| `hue` 0..1 | turn the colours round the wheel |
| `zoom`, `swirl`, `ripple` | punch in or out, twist, water |
| `tile` n | repeat the picture n times each way |
| `invert` 0..1, `poster` levels | negative; few flat colours |
| `flash` 0..1 | white added |
| `lens` | `{ image, cx, cy, size, alpha, color, rot, yaw }`: a white-on-clear shape that bends and lights the picture |

`heard.snap` or `heard.energy` makes `chroma`, `glitch`, `zoom`, `swirl` and `ripple` hit harder
on a beat. `post:freeze()` keeps a still of the last picture and `post:draw_frozen(alpha)` draws
it: a crossfade between two screens.

`modules.fx.bloom` is the glow alone: `bloom:begin(w, h)`, draw, `bloom:finish(amount)`.

## Transitions and the scanner grade

```lua
local transition = Fx.Transition.new()                 -- opts: glow = { r, g, b }, cell = 80
transition:draw("glitch", from_canvas, to_canvas, progress, t)   -- "glitch", "flicker", "scan", "blocks"

local grade = Fx.Grade.new()
grade:draw(canvas, 0, 0, { time = t })                 -- three-colour look, lit edges, sweep, scan lines
```

`Grade` takes `dark`, `mid`, `light`, `edge_color` (colours), `edge`, `sweep`, `lines`, `vignette`, `strength` (0 is
the plain picture) and `kick` (0..1, tears rows and splits colour: set it just after a jump and let it fall). Both
draw from the arguments alone, so they suit a video render (`FILM.md`).

## Looks

`Looks.at(seconds, first)` returns a parameter table for `post:finish`, morphing through eight
looks. Pass your own list as a third argument. Multiply or merge the values to taste.

```lua
post:finish(Looks.at(love.timer.getTime(), 0), heard)
```

## Helpers (pure, testable)

| Module | For |
|---|---|
| `palette` | named colour ramps: `Palette.color("ocean", t) -> r, g, b`, wraps at 1; `params(name)` for a shader |
| `jitter` | shake and flicker: `j:step(dt, amount)`, then `j.x`, `j.y`, `j.shift`, `j.flicker` (screen shake on damage works too: pass 1, then 0) |
| `pulse` | `p:update(dt, { beat = true, strength = 1 })`: expanding `rings`, `spin`, `flash`, `symmetry` |
| `backdrop` | a background colour that brightens and changes hue on beats: `b.color` |
| `shape` | what an image's alpha looks like as data: `points`, `grid`, `outline`, `place` |

`shape` is how effects form pictures: spawn particles on `Shape.points(data, rng)`, fill cells
from `Shape.grid(data, cols, rows)`, or draw `Shape.outline(data)` as lines; `Shape.place` puts a
point on screen. These read pixels one at a time: do it when the image changes, not per frame.

## Checking it

The pure helpers have worker suites (`love . --test`). `post` and `bloom` need a window: take a
screenshot and look. Flashing and strobing can trigger seizures; keep them optional.
