-- modules.video: live video in a program or a tool. Optional, and a sibling of `modules/core`,
-- not part of it: a program that shows an IP camera copies `modules/video` beside `core`; a program
-- that does not carries nothing.
--
--   local video = require("modules.video")
--   local cam = assert(video.Stream.new({ jobs = jobs, url = "rtsp://192.168.1.64/stream2",
--     width = 640, height = 360, fps = 15 }))
--   -- each frame: jobs:update(); cam:update(); then, while drawing
--   video.widget(ui, { id = "cam:door", rect = r, stream = cam })
--   -- once, for a thumbnail
--   local job = video.snapshot(jobs, { url = "rtsp://...", width = 320, height = 180 })
--
-- It needs the `ffmpeg` program (docs/VIDEO.md). The pieces:
--   Ffmpeg    pure: the command line, redaction, what ffmpeg's messages mean
--   Feed      the worker: runs ffmpeg, reads frames, reconnects
--   Process   start, signal and reap ffmpeg
--   Stream    the program's handle: update(), image(), status(), close()
--   widget    draw a stream in a rect
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state.
local video = {}

local PIECES = {
  Ffmpeg = "modules.video.ffmpeg", Feed = "modules.video.feed", Process = "modules.video.process",
  Stream = "modules.video.stream", widget = "modules.video.widget",
}

--- Start a job that grabs one frame: job.result = { width, height, data = ImageData } or
--- { error = reason }. opts as for Stream.new (url | input, width, height, ffmpeg, ...).
function video.snapshot(jobs, opts, job_opts)
  local args = {}
  for k, v in pairs(opts or {}) do args[k] = v end
  return jobs:run("modules.video.feed", "snapshot", args, job_opts or { timeout = 20 })
end

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
return setmetatable(video, { __index = function(self, name)
  local path = PIECES[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })
