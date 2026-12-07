-- The AT-SPI adapter and its probe never open a window: they are D-Bus processes that LÖVE
-- happens to run.
function love.conf(t)
  t.identity = "ai_wright-a11y-atspi"
  t.window = false
  for _, name in ipairs({ "window", "graphics", "audio", "sound", "joystick", "physics", "touch", "video",
    "image", "font", "mouse", "keyboard", "system", "math", "event", "thread", "timer" }) do
    t.modules[name] = false
  end
end
