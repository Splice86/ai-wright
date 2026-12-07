-- modules.kiosk: run an ai-wright program on an unattended touch panel (a dashboard on a wall). Optional, and a
-- sibling of `modules/core`, not part of it: a program that is a kiosk copies `modules/kiosk` beside `core`
-- (and `tools/kiosk-run.sh`, `tools/kiosk-install.sh`, `tools/kiosk-gen/`); one that is not carries nothing.
--
--   local Kiosk = require("modules.kiosk")
--   local kiosk = Kiosk.install({ idle = { dim_after = 120, blank_after = 600 },
--                                 admin = { corner = "top_left", taps = 5, pin = "2468" }, backend = backend })
--
-- The pieces (see docs/KIOSK.md):
--   Idle, Cursor, Window, Admin, Autostart           pure Lua: time and data in, decisions out
--   Pin                                              the PIN entry (presentation)
--   Adapter (Kiosk.install)                          the LÖVE edge: wraps the program's callbacks
--   Cli                                              the generator behind tools/kiosk-install.sh
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state.
local Kiosk = {}

local MODULES = {
  Idle = "modules.kiosk.idle", Cursor = "modules.kiosk.cursor", Window = "modules.kiosk.window",
  Admin = "modules.kiosk.admin", Autostart = "modules.kiosk.autostart", Pin = "modules.kiosk.pin",
  Adapter = "modules.kiosk.adapter", Cli = "modules.kiosk.cli",
}

--- Install the kiosk over the program's LÖVE callbacks (`adapter.lua`). Returns the kiosk.
function Kiosk.install(opts)
  return require("modules.kiosk.adapter").install(opts)
end

--- Why the previous run ended, from the supervisor's reason file, or nil (`Adapter.last_exit`).
function Kiosk.last_exit(getenv, read)
  return require("modules.kiosk.adapter").last_exit(getenv, read)
end

setmetatable(Kiosk, { __index = function(self, name)
  local path = MODULES[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })

return Kiosk
