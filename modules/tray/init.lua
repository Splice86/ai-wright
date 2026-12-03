-- modules.tray: a system-tray icon with a menu, through a small helper process. Optional, and
-- a sibling of `modules/core`, not part of it: a program that wants a tray icon copies
-- `modules/tray` beside `core`. Linux only so far (the helper is a second
-- LÖVE process with no window, using the system's GIO libraries); see docs/TRAY.md.
--
--   local Tray = require("modules.tray")
--   local tray = Tray.new({ id = "notes", title = "Notes", menu = { { id = "quit", label = "Quit" } } })
--   tray:available()          -- nil, then true | false after an update
--   tray:start()
--   for _, event in ipairs(tray:update()) do ... end      -- every frame
--   tray:shutdown()           -- on quit
--
-- The pieces:
--   Tray.new (tray.tray)        the main-thread API: start, set, set_menu, show, hide, update, status, stop, shutdown
--   Tray.Protocol (tray.protocol)  the JSON-lines protocol as data: command, menu, decode
--   Tray.Host (tray.host)       the process on the tray's thread: launcher, spawn, write, poll, stop, probe
--
-- Boundaries: this file only gives access to the pieces. It holds no state.
local Tray = require("modules.tray.tray")

local PIECES = { Protocol = "modules.tray.protocol", Host = "modules.tray.host" }

return setmetatable({ new = Tray.new, platform = Tray.platform, Tray = Tray },
  { __index = function(self, name)
    if not PIECES[name] then return nil end
    local value = require(PIECES[name])
    rawset(self, name, value)
    return value
  end })
