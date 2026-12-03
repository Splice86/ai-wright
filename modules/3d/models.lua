-- models: the `modules.core.assets` loader for 3D models (.obj, .gltf, .glb).
--
--   local Assets = require("modules.core.assets")
--   local Models = require("modules.3d.models")
--   local assets = Assets.new({ loaders = Models.loaders() })   -- LÖVE's loaders, plus "model"
--   assets:scan("assets")                                       -- assets/models/crate.obj is model "crate"
--
-- A model is geometry (plain data), not a GPU object: it loads with no window, and
-- `modules.3d.render3d` uploads it when it first draws it.
--
-- An adapter: it reads files with love.filesystem.
local Obj = require("modules.3d.obj")
local Gltf = require("modules.3d.gltf")

local Models = {}

--- The loader for the "model" kind: entry -> model, or an error naming the problem.
--- nil when there is no love.filesystem to read with.
function Models.loader()
  if not (love and love.filesystem and love.filesystem.read) then return nil end
  return function(entry)
    local text, why = love.filesystem.read(entry.path)
    if not text then error(why, 0) end
    local model, problem
    if entry.path:match("%.obj$") then
      model, problem = Obj.parse(text, entry)
    else
      -- glTF: a .gltf may keep its data in a .bin beside it
      local folder = entry.path:match("^(.*)/[^/]*$") or "."
      model, problem = Gltf.parse(text, { scale = entry.scale,
        read = function(uri) return (love.filesystem.read(folder .. "/" .. uri)) end })
    end
    if not model then error(problem, 0) end
    return model
  end
end

--- `Assets.love_loaders()` with the model loader added.
function Models.loaders()
  local loaders = require("modules.core.assets").love_loaders()
  loaders.model = Models.loader()
  return loaders
end

return Models
