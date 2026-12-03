-- The demo's content: which kinds of definition exist, and how they are loaded.
--
-- Levels, enemies and weapons are data files under content/<kind>/, one per file. Adding a
-- monster is adding a file and putting its letter on a map; no rule names one of them.
local Content = require("modules.core.content")

local DemoContent = {}

--- Load and validate everything under `root` ("modules/demo3d/content"). `fs` is a
--- `modules.core.fs` table. Returns the content and whether all of it is valid.
function DemoContent.load(fs, root)
  local content = Content.new()
  content:kind("enemy", { fields = {
    name = "string",
    health = { type = "number", min = 1 }, speed = { type = "number", min = 0 }, damage = { type = "number", min = 0 },
    reach = { type = "number", min = 0 }, attack_time = { type = "number", min = 0.05 }, sight = { type = "number", min = 0 },
    radius = { type = "number", min = 0.05 }, height = { type = "number", min = 0.1 },
    sprite = "string", color = { type = "list", of = "number" },
  } })
  content:kind("weapon", { fields = {
    name = "string", damage = { type = "number", min = 0 },
    cooldown = { type = "number", min = 0.01 }, range = { type = "number", min = 1 },
  } })
  content:kind("level", { fields = {
    name = "string", rows = { type = "list", of = "string", optional = true }, legend = { type = "table", default = {} },
    land = { type = "table", optional = true }, cave = { type = "table", optional = true },
    spawns = { type = "list", optional = true }, torch = { type = "table", optional = true },
    building = { type = "table", optional = true }, platforms = { type = "list", optional = true },
    ropes = { type = "list", optional = true }, beacon = { type = "table", optional = true },
    view = { type = "number", min = 10, optional = true }, flags = { type = "list", optional = true },
    cell = { type = "number", min = 0.5, default = 2 }, height = { type = "number", min = 1, default = 3 },
    wall = { type = "string", default = "wall" }, floor = { type = "string", default = "floor" },
    ceiling = { type = "string", default = "ceiling" },
    solids = { type = "list", default = {} },
    terrain = { type = "table", optional = true },
    sun = { type = "table", optional = true }, ambient = { type = "list", of = "number", optional = true },
    fog = { type = "table", optional = true }, sky = { type = "table", optional = true },
  } })
  local pair = { type = "list", of = "number", optional = true }
  content:kind("effect", { fields = {
    texture = "string", count = { type = "number", min = 1, optional = true }, rate = { type = "number", optional = true },
    life = pair, speed = pair, size = pair, color = pair, fade = pair, direction = pair,
    spread = { type = "number", min = 0, optional = true }, gravity = { type = "number", optional = true },
    drag = { type = "number", min = 0, optional = true }, emissive = { type = "number", optional = true },
    blend = { type = "boolean", optional = true }, upright = { type = "boolean", optional = true },
  } })
  content:load_dir("effect", root .. "/effects", fs)
  content:load_dir("enemy", root .. "/enemies", fs)
  content:load_dir("weapon", root .. "/weapons", fs)
  content:load_dir("level", root .. "/levels", fs)
  local ok = content:validate()
  return content, ok and #content:errors() == 0
end

return DemoContent
