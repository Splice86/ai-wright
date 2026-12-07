do
  local chunk = love.filesystem.load("modules/core/crash.lua")
  if not chunk then chunk = loadfile("modules/core/crash.lua") end
  if chunk then chunk().install() end
end

function love.conf(t)
  t.identity = "ai_wright-llm-demo"
  t.version = "11.5"
  t.window.title = "ai-wright LLM demo"
  t.window.width = 1000
  t.window.height = 680
  t.window.minwidth = 760
  t.window.minheight = 560
  t.window.resizable = true
  t.window.highdpi = true
  t.modules.joystick = false
  t.modules.physics = false
end
