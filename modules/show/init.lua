-- show: a program that switches between scenes (screensavers, dashboard pages, visuals). Guide: docs/SHOW.md.
--
--   local Show = require("modules.show")
--   Show.Registry   drop-a-file scenes found in a folder
--   Show.Profiles   settings remembered per scene, with a temporary override layer
--   Show.Director   picks the scene that suits the music
--   Show.Drift      wanders a scene's settings around the saved values
local paths = { Registry = "registry", Profiles = "profiles", Director = "director", Drift = "drift" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require("modules.show." .. paths[key])
  rawset(self, key, value)
  return value
end })
