-- The generator needs no window: `love tools/kiosk-gen ARGS` runs modules/kiosk/cli.lua and exits.
function love.conf(t)
  t.identity = "ai_wright-kiosk-gen"
  t.console = false
  for _, name in ipairs({ "window", "graphics", "audio", "sound", "joystick", "physics", "touch", "video",
    "keyboard", "mouse", "image", "font" }) do
    t.modules[name] = false
  end
end
