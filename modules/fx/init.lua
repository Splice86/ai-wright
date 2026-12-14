-- fx: full-screen effects and the small state behind beat-driven visuals. Guide: docs/FX.md.
--
--   local Fx = require("modules.fx")
--   Fx.Post, Fx.Bloom, Fx.Transition, Fx.Grade            LÖVE canvases and shaders (main thread)
--   Fx.Palette, Fx.Jitter, Fx.Pulse, Fx.Backdrop, Fx.Looks, Fx.Shape   pure
local paths = { Post = "post", Bloom = "bloom", Palette = "palette", Jitter = "jitter", Pulse = "pulse",
  Backdrop = "backdrop", Looks = "looks", Shape = "shape",
  Transition = "transition", Grade = "grade" }

return setmetatable({}, { __index = function(self, key)
  if not paths[key] then return nil end
  local value = require("modules.fx." .. paths[key])
  rawset(self, key, value)
  return value
end })
