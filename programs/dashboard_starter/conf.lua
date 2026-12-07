-- First, before anything can fail: an error ends the process (stderr, exit 70) instead of opening LÖVE's window
-- that waits for a click (`modules/core/crash.lua`). See `programs/starter/conf.lua`.
do
  local chunk = love.filesystem.load("modules/core/crash.lua")   -- the generated project's own copy
  if not chunk then chunk = loadfile("modules/core/crash.lua") end  -- run in place from the repo root
  if chunk then
    chunk().install()
  else
    love.errorhandler = function(message)
      io.stderr:write("ai-wright crashed: " .. tostring(message) .. "\n(exit 70; modules/core/crash.lua was not found)\n")
      os.exit(70)
    end
  end
end

function love.conf(t)
  t.identity = "ai_wright-dashboard-starter"
  t.version = "11.5"
  -- `love . --test`: no window and no GPU; main.lua runs the suites on worker threads. The flag is read here
  -- because LÖVE creates the window before main.lua runs. A packaged build has no dev layer: nothing is found.
  local has_tests, TestRun = pcall(require, "modules.core.dev.testrun")
  if has_tests and TestRun.conf(t) then return end
  t.window.title = "ai-wright dashboard starter"
  t.window.width = 1100
  t.window.height = 720
  t.window.minwidth = 720
  t.window.minheight = 480
  t.window.resizable = true
  t.window.highdpi = true
  t.modules.joystick = false
  t.modules.physics = false
end
