-- A loop the JIT compiles: the guard's hook never runs in it, so only the watchdog thread sees it.
-- The process must end itself (exit 70, error file, a "hang" record) instead of freezing.
local crash = require("modules.core.crash")
local Watchdog = require("modules.core.dev.watchdog")
local view = require("modules.core.view")
local dog = Watchdog.start({ dir = view.option(arg, "--dir"), run = "spec", hang_seconds = 0.2, grace = 0,
  exit_seconds = 0.8, poll = 0.05, error_file = crash.error_file(arg) })

function love.update()
  dog:enter("update")
  local i = 0
  while true do i = i + 1 end
end
