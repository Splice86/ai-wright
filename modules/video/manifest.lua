-- Machine-readable index of modules.video, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.video.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (processes, threads, the GPU), "ui"
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "video"

Manifest.modules = {
  {
    name = "video", path = "modules/video/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the video pieces, and video.snapshot(jobs, opts) for one frame.",
    entry = "video.Stream / widget / Ffmpeg / Feed / Process; video.snapshot(jobs, {url=, width=, height=})",
    dependencies = { "none" }, tests = "modules/video/tests/live_suite.lua",
  },
  {
    name = "video.ffmpeg", path = "modules/video/ffmpeg.lua", kind = "pure", deterministic = true,
    summary = "The ffmpeg command line for a source (rtsp, http, file, v4l2, or raw input args), credential redaction, and reading ffmpeg's stderr.",
    entry = "Ffmpeg.args(opts); Ffmpeg.frame_bytes(w, h); Ffmpeg.redact(text); Ffmpeg.reason(stderr); Ffmpeg.source_info(stderr); Ffmpeg.check(opts)",
    dependencies = { "none" }, tests = "modules/video/tests/ffmpeg_suite.lua",
  },
  {
    name = "video.process", path = "modules/video/process.lua", kind = "adapter", deterministic = false,
    summary = "Start ffmpeg with stdout on a pipe and stderr in a private bounded file, know its pid, kill and reap it. POSIX.",
    entry = "Process.spawn(argv) -> { pid, read(n), log(), close() }; Process.kill(pid); Process.alive(pid)",
    dependencies = { "video.ffmpeg", "sh, kill" }, tests = "modules/video/tests/live_suite.lua",
  },
  {
    name = "video.feed", path = "modules/video/feed.lua", kind = "adapter", deterministic = false,
    summary = "One source that stays up, on a worker: ffmpeg to whole RGBA frames in pooled ImageData, latest frame only, reconnect with backoff, status events over Channels.",
    entry = "Feed.run(args, ctx) (a job); Feed.snapshot(args) (a job); Feed.new(opts):step() / command(cmd) / close()",
    dependencies = { "video.ffmpeg", "video.process", "love.image", "ffmpeg (program)" }, tests = "modules/video/tests/feed_suite.lua",
  },
  {
    name = "video.stream", path = "modules/video/stream.lua", kind = "adapter", deterministic = false,
    summary = "The program's non-blocking handle on a live source: update() takes the newest frame into one Image (replacePixels), status(), stall watchdog, close().",
    entry = "Stream.new{jobs=, url=|input=, width=, height=, fps=, ...}; update() -> events; image(); imagedata(); status(); describe(); close()",
    dependencies = { "core.jobs", "video.feed", "video.process" }, tests = "modules/video/tests/live_suite.lua",
  },
  {
    name = "video.widget", path = "modules/video/widget.lua", kind = "ui", deterministic = true,
    summary = "Draw a stream's newest frame fitted in a rect, or its state; a zone with role image, label and value (state + resolution).",
    entry = "video.widget(ui, {id=, rect=, stream=, fit='contain'|'cover'|'stretch', alt=})",
    dependencies = { "core.image", "core.widgets" }, tests = "modules/video/tests/widget_suite.lua",
  },
}

return Manifest
