-- First, before anything can fail: an error ends the process (stderr, exit 70, optional --error-file) instead of
-- opening LÖVE's window that waits for a click (`modules/core/crash.lua`). This covers errors in conf.lua, in main.lua and in
-- a `require` that cannot find its module: the failures a handler installed later in main.lua never sees.
do
  local chunk = love.filesystem.load("modules/core/crash.lua")   -- staged next to the program, or the gallery's own tree
  if not chunk then chunk = loadfile("modules/core/crash.lua") end  -- run in place from the repo root
  if chunk then
    chunk().install()
  else
    -- ai-wright is not reachable at all (wrong working directory?): still never wait for a click.
    love.errorhandler = function(message)
      io.stderr:write("ai-wright crashed: " .. tostring(message) .. "\n(exit 70; modules/core/crash.lua was not found)\n")
      os.exit(70)
    end
  end
end

function love.conf(t)
  t.identity = "ai_wright-notepad"
  t.version = "11.5"
  t.window.title = "Notepad"
  t.window.width = 980
  t.window.height = 680
  t.window.minwidth = 640
  t.window.minheight = 420
  t.window.highdpi = true
  t.window.msaa = 2
  t.modules.joystick = false
  t.modules.physics = false
end
