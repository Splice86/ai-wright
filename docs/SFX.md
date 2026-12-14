# SFX: interface sounds made in code

`modules/sfx` synthesises beeps, whooshes, impacts and an ambient hum, places them on a timeline and writes a WAV.
No sample files, so nothing to download or license. Optional; copy `modules/sfx` beside `core`.

## The quickest start

```lua
local Sfx = require("modules.sfx")

-- one sound in a program
local click = Sfx.Play.source(Sfx.Synth.make("blip", { freq = 1400 }))
click:play()

-- a soundtrack
local buffer = Sfx.Mix.render({
  { at = 0,   sound = "hum", length = 30, gain = 0.13, fade_in = 0.6, fade_out = 1.5 },
  { at = 0.2, sound = "chatter", length = 0.15, gain = 0.3 },
  { at = 1.2, sound = "confirm", gain = 0.5 },
}, 30)
file:write(Sfx.Mix.wav(buffer))        -- or Sfx.Play.source(buffer)
```

| sound | what it is | options |
|---|---|---|
| `blip` | a tiny tick, for typing or a button | `freq`, `length` |
| `beep`, `boop` | a clear tone; a low falling one | `freq`, `length` |
| `chatter` | a run of random tones: working | `length`, `speed`, `seed` |
| `lock` | two short notes and a held one | `freq`, `length` |
| `confirm` | a rising chord | `freq`, `length` |
| `whoosh` | air rushing past | `length`, `top`, `seed` |
| `riser` | a climbing tone | `from`, `to`, `length` |
| `thump` | a low hit | `freq`, `length`, `seed` |
| `zap` | a falling electric chirp, for a hard cut or jump | `freq`, `length` |
| `static` | broken signal | `length`, `seed` |
| `hum` | equipment in a room; repeats every 10 s without a seam | `freq`, `length`, `seed` |

`Synth` and `Mix` are pure and repeatable. Output is mono, 48 kHz. Rendering waits and holds the whole soundtrack in
memory: about 3 s and 600 MB for ten minutes on a desktop, so make long ones on a worker or once.
