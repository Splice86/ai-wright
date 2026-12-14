-- sfx: interface sound effects made in code (beeps, whooshes, impacts, ambient hum) and a mixer that places them
-- on a timeline. No sample files, so nothing to license. Guide: docs/SFX.md.
--
--   local Sfx = require("modules.sfx")
--   Sfx.Synth, Sfx.Mix       pure
--   Sfx.Play                 LÖVE sources
local paths = { Synth = "synth", Mix = "mix", Play = "play" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require("modules.sfx." .. paths[key])
  rawset(self, key, value)
  return value
end })
