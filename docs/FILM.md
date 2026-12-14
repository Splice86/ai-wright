# Film: render a video from LÖVE

`modules/film` turns a function "draw time t" into an MP4: a timeline with transitions, framing for stills and long
pages, parts of video files, typeset text, and the export itself. Optional; copy `modules/film` beside `core`. The
export and clips need `ffmpeg` and `ffprobe`, and run on Linux and macOS (a POSIX shell). It draws nothing of its
own: pair it with `modules/fx` (transitions), `modules/hud`, `modules/maps` and `modules/sfx` as wanted.

## The quickest start

```lua
local Film = require("modules.film")

local canvas = love.graphics.newCanvas(1920, 1080, { dpiscale = 1 })
local export = assert(Film.Export.new({
  path = "out/video.mp4", width = 1920, height = 1080, fps = 30, frames = 300,
  render = function(t, index)
    love.graphics.push("all"); love.graphics.setCanvas(canvas); draw(t); love.graphics.pop()
    return canvas                       -- or: return nil, "why this frame cannot be drawn"
  end,
  sounds = { { file = "/real/path/effects.wav", from = 0, length = 10, at = 0, fade = false } },
}))

love.window.setVSync(0)                 -- a hidden window would otherwise stall every update
function love.update()
  local status, why = export:step(0.5)  -- "running", "done" or "failed"
end
```

**Draw from `t` alone.** Frames are asked for by number, so anything that reads the clock, `love.timer.getDelta` or
`math.random` differs between runs. Step a simulation up to `t` with a fixed step, and hash for noise.
(`modules/fx`'s `Post` uses `getDelta` for its animation clock.)

The file appears at `path` only when complete, with every frame. A `render` that returns nil stops the export: a
video with a hole in it is worse than none. `codec = "h264_nvenc"` uses an NVIDIA encoder.

## Timeline

```lua
local timeline = Film.Timeline.build({
  { duration = 2, name = "intro" },
  { duration = 5, name = "map", transition = "glitch" },   -- overlaps the one before by 0.4 s
})
local at = Film.Timeline.at(timeline, t)
-- at.current.scene, at.time; during a change also at.before, at.before_time, at.progress
```

Draw `before` and `current` into two canvases and hand them to `Fx.Transition:draw` (`FX.md`).

## Framing stills and pages

`Film.Framing.view(spec, t, iw, ih, w, h)` returns `scale, cx, cy`. It never scales above 1 (the picture's own
pixels) unless `spec.enlarge`; `held` (the fourth value) says a focus wanted more than the pixels allow. `focus =
{ x, y, zoom }` moves in on part of a picture; `scroll = true` pans a long page top to bottom.

## Clips and text pages

```lua
local clip = Film.Clip.new({ file = "assets/video/a.mp4", from = 12, length = 4, fps = 30 })
assert(clip:prepare())                  -- takes the frames out once; it waits
love.graphics.draw(clip:frame(t), x, y)

local page = Film.Page.render("# Title\n\nWords...", { font = my_font })   -- a canvas
```

A clip has no sound of its own here: give the file to the export's `sounds`. A typeset page is not the original
record; say so on screen when the text is quoted from one.
