# Beat: react to music

`modules/beat` (optional) turns a stream of audio into kicks, a bass level, a tempo and a
"wobble" amount, for anything that should move with music: visuals, lights, a rhythm toy. Copy
`modules/beat` beside `modules/core`.

```lua
local Beat = require("modules.beat")

local detector = Beat.Detector.new({ sensitivity = 1 })
local input = assert(Beat.Input.open(Beat.Input.prefer(Beat.Input.devices(), { "Monitor of" })))

function love.update(dt)
  local samples, count, rate = input:poll()
  local heard = detector:feed(samples, count, rate)
  if heard.beat then flash = heard.strength end
end
-- on quit: input:close()
```

## What `feed` returns

The same table each time; copy what you keep.

| Field | Meaning |
|---|---|
| `beat` | true on the one chunk where a kick starts |
| `strength` | 0..1, how hard that kick is |
| `energy` | 0..1 kick envelope: jumps on a kick, dies away (faster at faster tempos) |
| `level` | 0..1 bass loudness against the loudest of the last few seconds |
| `bpm`, `interval` | tempo, or nil until two kicks were heard |
| `pace` | 1 at 128 bpm, 2 at twice as fast, 0.5 at half time: multiply animation speed by it |
| `wobble` | 0..1 for a dubstep wub or drum-and-bass grind; 0 for kicks and steady bass |
| `wave` | 128 samples -1..1, oldest first |
| `hist` | 120 values of the kick envelope over the last 4 s, oldest first |

`set_sensitivity(x)` (higher finds softer kicks) and `set_wobble_sensitivity(x)` are what to
expose if the person says it misses beats or reacts to too much. After a loud start it takes
about two seconds to settle.

## Input

`Input.open(name)` falls back to the default device when `name` is gone, and returns `nil, why`
when nothing opens: show that to the person, the program still runs. `input.name` is what opened.

- Linux (PipeWire, PulseAudio): "Monitor of ..." devices carry what an output is playing.
- Following what the computer plays on Windows or macOS needs a loopback device the person installs.
- Microphone permission: macOS needs `NSMicrophoneUsageDescription` in the packaged program's
  Info.plist; Android needs `t.audio.mic = true` in `conf.lua`.

With no microphone, `Beat.Input.synth(128)` plays 4 s of kicks and 4 s of wub, repeating. Use it
for screenshots and for trying things out.

## A hand-played hit

```lua
local hit = Beat.Hit.new()
hit:update(dt, love.keyboard.isDown("space"), heard, { power = 1 })   -- after detector:feed
```

A tap is one extra-hard kick; holding repeats it nine times a second. It sets `heard.beat`, so
whatever reacts to kicks reacts to it. `hit.burst`, `hit.hold`, `hit.held` and `hit.count` drive
extra effects (`fx.looks` takes `hit.held`). Holding strobes: see "Flashing" in `VISUALS.md`.

## Testing

`Detector`, `Hit` and `Input` (with `{ audio = fake }`, `{ clock = fn }`) run in worker suites
with synthetic audio and no window: `modules/beat/tests/` shows how.
