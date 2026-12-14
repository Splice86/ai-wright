-- maps: web map tiles, and a camera that flies down to a place without ever stretching a picture. Guide: docs/MAPS.md.
--
--   local Maps = require("modules.maps")
--   Maps.Mercator, Maps.Sources, Maps.Flight      pure
--   Maps.Tiles                                    downloads and draws tiles (LÖVE, curl, modules/proc)
local paths = { Mercator = "mercator", Sources = "sources", Flight = "flight", Tiles = "tiles" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require("modules.maps." .. paths[key])
  rawset(self, key, value)
  return value
end })
