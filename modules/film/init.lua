-- film: render a video from LÖVE, frame by exact frame: a timeline with transitions, framing for stills, clips,
-- typeset text pages, and an ffmpeg export. Guide: docs/FILM.md.
--
--   local Film = require("modules.film")
--   Film.Timeline, Film.Framing, Film.Ffmpeg        pure
--   Film.Export, Film.Clip, Film.Page               LÖVE (and ffmpeg for Export and Clip)
local paths = { Timeline = "timeline", Framing = "framing", Ffmpeg = "ffmpeg", Export = "export", Clip = "clip", Page = "page" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require("modules.film." .. paths[key])
  rawset(self, key, value)
  return value
end })
