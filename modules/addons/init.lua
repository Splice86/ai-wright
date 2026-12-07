-- modules.addons: add-on modules a running host switches between without restarting: a manifest format (name,
-- version, labels, entry, what it requires), a loader that reads them fresh from folders, and a slot that runs
-- one at a time with a lifecycle, a state handoff between versions, and containment. Optional, and a sibling of
-- `modules/core`: a host that runs add-ons copies `modules/addons` beside `core`. `docs/ADDONS.md` is the guide.
--
--   local Addons = require("modules.addons")
--   local loader = Addons.Loader.new({ roots = { "programs" }, read = love.filesystem.read,
--                                      list = love.filesystem.getDirectoryItems,
--                                      host = { version = Addons.VERSION, has = Addons.Loader.has_module } })
--   local slot = Addons.Slot.new({ load = loader, context = function(info) return { ui = ui } end })
--   slot:switch("room1", { room = "room1" })
--
-- The pieces:
--   Format   pure: the manifest's fields as data, validate, compatible, matches (format.json mirrors it)
--   Loader   adapter: find add-ons in folders, list them by label, compile their entry fresh
--   Slot     adapter: switch, reload, stop; contained update/draw/input/status; fall back on a failure
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state.
local Addons = {}

--- The add-on API version: what a manifest's `requires.ai_wright` is checked against. The major number changes
--- when an add-on written for the old one would break (the lifecycle, ctx, the manifest's meaning).
Addons.VERSION = "1.0.0"

local MODULES = {
  Format = "modules.addons.format", Loader = "modules.addons.loader", Slot = "modules.addons.slot",
}

setmetatable(Addons, { __index = function(self, name)
  local path = MODULES[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })

return Addons
