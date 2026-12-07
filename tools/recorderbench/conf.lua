-- The recorder benchmark needs no window.
function love.conf(t)
  t.identity = "ai_wright_recorderbench"
  t.window = false
  t.modules.audio = false
  t.modules.sound = false
  t.modules.graphics = false
  t.modules.joystick = false
  t.modules.physics = false
end
