-- The MCP bridge never opens a window: it is a stdio process that LÖVE happens to run.
-- It needs filesystem (its own source), thread (the stdin reader), timer and data (base64).
function love.conf(t)
  t.identity = "ai_wright-bridge"
  t.window = false
  for _, name in ipairs({ "window", "graphics", "audio", "sound", "joystick", "physics", "touch", "video",
    "image", "font", "mouse", "keyboard", "system", "math", "event" }) do
    t.modules[name] = false
  end
end
