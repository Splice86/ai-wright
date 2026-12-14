-- hud: a science-fiction display drawn over anything: target locks, panels of spinning readouts, rulers, a boot
-- terminal and captions. Guide: docs/HUD.md.
--
--   local Hud = require("modules.hud")
--   Hud.Text                                   pure
--   Hud.Draw, Hud.Terminal                     LÖVE drawing
local paths = { Text = "text", Draw = "draw", Terminal = "terminal" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require("modules.hud." .. paths[key])
  rawset(self, key, value)
  return value
end })
