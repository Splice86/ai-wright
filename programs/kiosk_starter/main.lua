-- A kiosk starter: a full-screen touch panel with one big button. modules/kiosk fills the display, hides the
-- cursor for fingers, dims and blanks when idle, and refuses to quit unless an admin taps the top-left corner
-- five times within three seconds and types the PIN. This file is the host adapter; the screen is
-- modules/program/ui.lua.
--
--   love .                       run it (in the toolkit repository: love programs/kiosk_starter)
--   love . --test                every suite on worker threads, no window
--   love . --shot /abs/out.png   one frame, then exit (the kiosk leaves automated runs alone)
--   tools/kiosk-run.sh .         run it supervised: restarted after a crash or a hang (docs/KIOSK.md)

-- Run in place from the toolkit's root: modules.core is found through the working directory.
package.path = package.path .. ";./?/init.lua"

local has_tests, TestRun = pcall(require, "modules.core.dev.testrun")
if has_tests and TestRun.requested() then return TestRun.main() end

local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend.love")
local host = require("modules.core.host")
local Kiosk = require("modules.kiosk")
local View = require("modules.program.ui")

-- The kiosk's settings. Change the PIN before the panel goes on a wall, and keep the program directory readable only
-- by the panel's user: the PIN is plain text here (docs/KIOSK.md, "Security notes").
local KIOSK = {
  window = { display = 1 },
  idle = { dim_after = 120, blank_after = 600 },
  cursor = "auto",
  admin = { corner = "top_left", size = View.CORNER, taps = 5, within = 3, pin = "2468" },
}

local run, shooter, driver, desktop, handlers, kiosk
local program = { presses = 0 }

function love.load()
  run = host.start({ argv = arg })
  shooter = host.shooter({ path = run.flags.shot, capture = backend.capture, quit = run.quit })
  -- First, so the shell below is built at the full-screen size. The kiosk sits in front of the love.* callbacks
  -- defined at the end of this file (they exist by the time love.load runs).
  kiosk = Kiosk.install({ window = KIOSK.window, idle = KIOSK.idle, cursor = KIOSK.cursor, admin = KIOSK.admin,
    backend = backend })

  -- The shell without chrome: no menubar, status bar or sidebar, and none of the shell's own shortcuts; the screen
  -- gets the whole window. Finger-sized controls.
  desktop = Desktop.new({
    backend = backend, title = "ai-wright kiosk starter", width = love.graphics.getWidth(),
    height = love.graphics.getHeight(), chrome = false, density = "touch", keyboard = false,
    build = function(ui, content) View.draw(ui, content, program) end,
    on_quit = function() run.quit(0, "window closed") end,
  })
  desktop:load()
  handlers = desktop:handlers()

  if run.flags.drive then
    local why
    driver, why = host.driver({ ui = desktop.ui, build = function() desktop:paint() end,
      path = run.flags.drive, quit = run.quit, shots = run.shots })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end

  -- The development layer sits in front of the kiosk, so ` still opens the dev panel in a development run.
  host.dev({ backend = backend, title = "kiosk", ui = desktop.ui,
    state = function() return { program = "kiosk", presses = program.presses, kiosk = kiosk:snapshot() } end })
end

function love.update(dt)
  run.watchdog:tick()
  if driver and driver:active() then return end
  handlers.update(dt)
end

function love.draw()
  if driver and driver:step() then return end
  handlers.draw()
  shooter:tick()
end

function love.resize(w, h) handlers.resize(w, h) end
function love.mousemoved(x, y, dx, dy) handlers.mousemoved(x, y, dx, dy) end
function love.mousepressed(x, y, button) handlers.mousepressed(x, y, button) end
function love.mousereleased(x, y, button) handlers.mousereleased(x, y, button) end
function love.wheelmoved(dx, dy) handlers.wheelmoved(dx, dy) end
function love.keypressed(key, scancode, isrepeat) handlers.keypressed(key, scancode, isrepeat) end
function love.textinput(content) handlers.textinput(content) end
function love.touchpressed(id, x, y) handlers.touchpressed(id, x, y) end
function love.touchmoved(id, x, y) handlers.touchmoved(id, x, y) end
function love.touchreleased(id, x, y) handlers.touchreleased(id, x, y) end
