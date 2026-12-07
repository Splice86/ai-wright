-- The UI benchmark's window: the gallery's size, vsync off, so a frame costs what it costs.
function love.conf(t)
  t.identity = "ai_wright_uibench"
  t.window.title = "ai-wright uibench"
  t.window.width = 1280
  t.window.height = 720
  t.window.vsync = 0
  t.modules.audio = false
  t.modules.sound = false
  t.modules.joystick = false
  t.modules.physics = false
end
