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

-- Two modes in one tree: the gallery (a window) and the specs (no window at all).
-- The spec flag must be read here: LÖVE creates the graphics context before main.lua runs.

local wants_specs = false
for _, value in ipairs(arg or {}) do
  if value == "--spec" then wants_specs = true end
end

function love.conf(t)
  t.identity = "ai_wright"
  t.version = "11.4"
  t.console = false

  -- `love . --test`: the worker-thread suites of sibling modules (modules/<name>/tests),
  -- with no window. The toolkit's own specs are `--spec`, below.
  if not wants_specs and require("modules.core.dev.testrun").conf(t) then return end

  if wants_specs then
    -- A toolkit's logic does not need a GPU. Disabling these also makes `love . --spec`
    -- work over ssh, in CI, and on a machine with no display at all.
    t.modules.window = false
    t.modules.graphics = false
    t.modules.audio = false
    t.modules.sound = false
    t.modules.joystick = false
    t.modules.physics = false
    t.modules.touch = false
    t.modules.video = false
    return
  end

  t.window.title = "ai-wright — a portable widget gallery"
  t.window.width = 1180
  t.window.height = 760
  t.window.minwidth = 900
  t.window.minheight = 560
  t.window.resizable = true
  t.window.highdpi = true
  t.window.vsync = 1
end
