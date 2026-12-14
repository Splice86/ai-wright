-- beat: react to music. Guide: docs/BEAT.md.
--
--   local Beat = require("modules.beat")
--   Beat.Detector   samples -> kicks, bass level, BPM, wobble   (pure)
--   Beat.Input      recording devices and a fake source         (LÖVE adapter)
--   Beat.Hit        a hand-played tap / hold hit                (pure)
local paths = { Detector = "modules.beat.detector", Input = "modules.beat.input", Hit = "modules.beat.hit" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require(paths[key])
  rawset(self, key, value)
  return value
end })
