# Visuals: ready-made animated effects

`modules/visuals` (optional) has ten animated effects that draw into any rectangle: a full-screen
screensaver, the background of a menu or title screen, a panel on a dashboard, a win animation.
They react to music if you feed them a beat (`BEAT.md`), run on a tempo of their own, or just
drift. Do not add one unless the human asked for it ("Stay in scope", `AGENTS.md`).

Copy `modules/visuals`, `modules/fx` and `modules/beat` beside `modules/core`; `pipes` also needs
`modules/3d`. Main thread only.

| id | What it looks like | Forms a shape |
|---|---|---|
| `pipes` | 3D pipes growing through a cube (needs `modules/3d`) | |
| `stars` | a starfield, streaks, comets, constellations | yes, stars gather into it |
| `mystify` | bouncing polygons leaving trails | |
| `landscape` | a retro wireframe flight toward a sun | |
| `matrix` | falling digital rain | yes, faint in a small rectangle |
| `fire` | flames, bonfire, lava and other styles, embers | yes, the shape burns |
| `plasma` | demoscene plasma | yes, the field bends round it |
| `tunnel` | a warp tunnel | |
| `fractal` | a zooming fractal | |
| `scope` | oscilloscope traces of the audio | yes, the beam traces its outline |

## Use one

```lua
local Visuals = require("modules.visuals")

local fire = assert(Visuals.new("fire", { tempo = 100 }))   -- tempo: stays alive with no audio

fire:update(dt)              -- or fire:update(dt, heard) with a beat.detector result
fire:draw(x, y, w, h)        -- default: the whole window
fire:release()               -- when you are done with it
```

Inside a `modules.core` UI frame (a `Desktop` `build` function, a screen's draw), draw through
`ui:raw`, so it lands in order with the widgets:

```lua
ui:raw(function() fire:draw(content.x, content.y, content.w, content.h) end)
```

Create players once (in `install` or `love.load`), update them in `love.update`, draw them in
draw. Never create one per frame.

## Options and settings

`Visuals.new(id, opts)`; `palette`, `bg`, `hue`, `intensity`, `shake`, `glow`, `tempo` and
`tightness` are also plain fields you can change later.

| opts | Meaning |
|---|---|
| `options` | the effect's own settings by short name: `{ speed = 2 }` |
| `seed` | random seed |
| `palette` | `neon fire ocean acid ice sunset toxic mono rainbow` (`fx.palette`) |
| `bg`, `hue` | colour behind the effect; 0..1 colour offset |
| `intensity` | 0..2: how much of the extras (flashes, shockwaves, roll). 0 is calm |
| `shake` | jitter on a bass wobble |
| `tempo` | bpm of self-made kicks while no `heard` is given |
| `settings` | instead of `options`: anything with `get(id)`, such as `show.profiles`' reader |

Each effect has at least 8 settings of its own. Read them as data rather than guessing names:

```lua
for _, spec in ipairs(fire:options()) do print(spec.id, spec.type, spec.min, spec.max, spec.default) end
assert(fire:set("speed", 1.5))        -- nil/false and a reason for a wrong name or value
```

## Laying one over something else

```lua
draw_the_scene()
stars:draw(0, 0, w, h, 0.8, "add")    -- alpha, then "add": only the effect's light is added
```

For effects on top of your own picture (glow, glitch, kaleidoscope, a shaped lens), use
`fx.post` (`FX.md`), which works on anything you draw.

## Forming a shape

The effects marked above can form the shape in any image's alpha: an icon, a silhouette, a word.

```lua
local word = Visuals.text_shape("WINNER")             -- call outside draw
assert(fire:mask(word, { size = 0.6 }))               -- or fire:mask("assets/images/star.png")
fire:mask(nil)                                        -- stop
```

`place` is `{ cx, cy, size, rot, yaw, color, alpha, pulse }`: centre as fractions of the
rectangle, height as a fraction of it. Change `fire.shape.cx` and the rest at any time to move
it. An effect that cannot form shapes returns `false` and says so; put the `lens` of `fx.post`
over it instead. Use white shapes on a transparent background.

## A rotating show

Each file in `modules/visuals/scenes/` is a scene definition (`id`, `label`, `settings`, `traits`,
`new`), so `modules/show` can list them, remember their settings and switch between them by the
music: see `SHOW.md`.

## Flashing

`fire`, `stars`, `tunnel` and others flash on hard beats, and holding a `beat.hit` key strobes.
Rapid flashing can trigger seizures. Start gentle (`intensity` 1 or less), give the person a
setting to turn it down (`intensity = 0`), and do not add strobing they did not ask for.

## Checking it

Logic is covered by `love . --test`. Appearance needs a window: run the program with
`--shot /abs/out.png` and look at the file. Some effects only show themselves after a second or
two, so judge a later frame (`host.shooter({ frames = 200, ... })`, or take `program_screenshot`
from the running program).
