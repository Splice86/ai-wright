do
  local chunk = love.filesystem.load("modules/core/crash.lua")
  if not chunk then chunk = loadfile("modules/core/crash.lua") end
  if chunk then chunk().install() end
end

function love.conf(t)
  t.identity = "ai_wright-dev-console"
  t.version = "11.5"
  -- `love . --test`: no window and no GPU; main.lua runs the suites on worker threads.
  -- The flag is read here because LÖVE creates the window before main.lua runs.
  -- A packaged build has no dev layer, so the require is allowed to find nothing.
  local has_tests, TestRun = pcall(require, "modules.core.dev.testrun")
  if has_tests and TestRun.conf(t) then return end
  t.window.title = "ai-wright dev console"
  t.window.width = 1080
  t.window.height = 700
  t.window.minwidth = 720
  t.window.minheight = 480
  t.window.resizable = true
  t.window.highdpi = true
  t.modules.joystick = false
  t.modules.physics = false
end
