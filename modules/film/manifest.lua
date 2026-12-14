-- Machine-readable index of modules.film, in the shape of modules/core/manifest.lua.
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "film"

Manifest.modules = {
  { name = "film", path = "modules/film/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the film pieces.", entry = "Film.Timeline / Framing / Ffmpeg / Export / Clip / Page",
    dependencies = { "none" }, tests = "modules/film/tests/film_suite.lua" },
  { name = "film.timeline", path = "modules/film/timeline.lua", kind = "pure", deterministic = true,
    summary = "When each scene is on screen, with overlapping transitions.",
    entry = "Timeline.build(scenes, opts); at(timeline, t); frames(timeline, fps)",
    dependencies = { "none" }, tests = "modules/film/tests/film_suite.lua" },
  { name = "film.framing", path = "modules/film/framing.lua", kind = "pure", deterministic = true,
    summary = "Fits and moves a still or a page without enlarging it past its pixels.",
    entry = "Framing.view(spec, t, iw, ih, w, h) -> scale, cx, cy, held; fit(...)",
    dependencies = { "none" }, tests = "modules/film/tests/film_suite.lua" },
  { name = "film.ffmpeg", path = "modules/film/ffmpeg.lua", kind = "pure", deterministic = true,
    summary = "ffmpeg argument lists: encode raw frames, mix sounds, take frames out of a clip.",
    entry = "encode(o); mix(video, sounds, duration, path); mix_filter(sounds); frames(...); quote; shell",
    dependencies = { "none" }, tests = "modules/film/tests/film_suite.lua" },
  { name = "film.export", path = "modules/film/export.lua", kind = "adapter", deterministic = false,
    summary = "Renders numbered frames to an MP4 with ffmpeg, then adds sounds; no file unless complete.",
    entry = "Export.new(opts); step(seconds) -> running|done|failed, why; cancel()",
    dependencies = { "film.ffmpeg", "love.timer", "ffmpeg", "ffprobe" }, tests = "modules/film/tests/export_suite.lua" },
  { name = "film.clip", path = "modules/film/clip.lua", kind = "adapter", deterministic = true,
    summary = "Frames of part of a video file, drawable at any time.",
    entry = "Clip.new(opts); prepare(); ready(); frame(t); release()",
    dependencies = { "film.ffmpeg", "love.graphics", "ffmpeg" }, tests = "modules/film/tests/export_suite.lua" },
  { name = "film.page", path = "modules/film/page.lua", kind = "adapter", deterministic = true,
    summary = "Typesets plain text as a page canvas.",
    entry = "Page.render(text, opts) -> canvas | nil, why",
    dependencies = { "love.graphics" }, tests = "modules/film/tests/export_suite.lua" },
}

return Manifest
