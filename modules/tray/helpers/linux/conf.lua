-- The tray helper never opens a window: it is a stdio and D-Bus process that LÖVE happens to run.
function love.conf(t)
  t.identity = "ai_wright-tray-helper"
  t.window = false
  for _, name in ipairs({ "window", "graphics", "audio", "sound", "joystick", "physics", "touch", "video",
    "image", "font", "mouse", "keyboard", "system", "math", "event", "thread", "timer" }) do
    t.modules[name] = false
  end
end
