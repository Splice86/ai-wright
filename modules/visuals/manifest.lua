-- Machine-readable index of modules.visuals, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.visuals.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "visuals"

Manifest.modules = {
  {
    name = "visuals", path = "modules/visuals/init.lua", kind = "adapter", deterministic = false,
    summary = "Entry point and player: any effect by id, plain options, any rectangle, optional mask shape.",
    entry = "Visuals.new(id, opts) -> player|nil, why; Visuals.ids; Visuals.def(id); player:update(dt, heard), draw(x,y,w,h,alpha), set, get, options, mask(data, place), release",
    dependencies = { "modules.fx", "modules.3d (pipes only)" }, tests = "modules/visuals/tests/player_suite.lua",
  },
  {
    name = "visuals.heard", path = "modules/visuals/heard.lua", kind = "pure", deterministic = true,
    summary = "Fills in what an effect is told: detector output, or nothing, or a self-made tempo.",
    entry = "Heard.new(); update(dt, input|nil, {tempo, tightness}) -> heard",
    dependencies = { "none" }, tests = "modules/visuals/tests/player_suite.lua",
  },
}

return Manifest
