-- A dashboard starter: one line chart fed by a placeholder series, kept on disk by the recorder so the chart
-- opens with its past already drawn. This file is the host adapter (LÖVE, the clock, the disk); the screen is
-- modules/program/ui.lua and the placeholder data modules/program/feed.lua.
--
--   love .                       run it (in the toolkit repository: love programs/dashboard_starter)
--   love . --test                every suite on worker threads, no window
--   love . --shot /abs/out.png   one frame, then exit
--   love . --drive plan.json     drive it with a plan (docs/AUTOMATION.md)

-- Run in place from the toolkit's root: modules.core is found through the working directory.
package.path = package.path .. ";./?/init.lua"

local has_tests, TestRun = pcall(require, "modules.core.dev.testrun")
if has_tests and TestRun.requested() then return TestRun.main() end

local Desktop = require("modules.core.desktop")
local Jobs = require("modules.core.jobs")
local Persist = require("modules.core.persist")
local backend = require("modules.core.backend.love")
local host = require("modules.core.host")
local Charts = require("modules.charts")
local Recorder = require("modules.recorder")
local Feed = require("modules.program.feed")
local View = require("modules.program.ui")

local run, shooter, driver, desktop, handlers, jobs, rec, dev
local program = { series = nil, next_t = nil }

-- Wall-clock seconds that never go back: the recorder keeps history across restarts, so program time (which starts
-- at zero each run) would be refused as "time went backwards".
local started_wall, started_timer
local function now() return started_wall + (love.timer.getTime() - started_timer) end

-- Collect the workers' results and take a reading when one is due. Nothing here waits.
local function tick()
  jobs:update()
  rec:update()
  local t = now()
  if t >= program.next_t then
    local value = Feed.value(t)
    if program.series:push(t, value) then rec:push(program.series.name, t, value) end
    program.next_t = t + Feed.EVERY
  end
end

function love.load()
  run = host.start({ argv = arg })
  shooter = host.shooter({ path = run.flags.shot, capture = backend.capture, quit = run.quit })
  started_wall, started_timer = os.time(), love.timer.getTime()
  program.offset = started_wall - os.time(os.date("!*t", started_wall))   -- the time axis in local time
  program.next_t = now()
  jobs = Jobs.new()
  rec = Recorder.new({ jobs = jobs, dir = assert(Persist.save_path("history")), retention = { days = 30 } })
  program.series = Charts.Series.new({ name = "reading", capacity = 3600 })
  rec:load_into(program.series, { window = 3600 })      -- the last hour from disk, behind the live samples

  desktop = Desktop.new({
    backend = backend, title = "ai-wright dashboard starter", width = love.graphics.getWidth(),
    height = love.graphics.getHeight(), sidebar = false,
    build = function(ui, content) View.draw(ui, content, program) end,
    status = function()
      return { left = rec.ready and ("history: " .. rec:bytes() .. " bytes on disk") or "history: opening",
        right = "` dev panel" }
    end,
    on_quit = function() run.quit(0, "window closed") end,
  })
  desktop:load()
  handlers = desktop:handlers()

  if run.flags.drive then
    local why
    -- The plan's bot owns the frame, so it ticks and paints in one step.
    driver, why = host.driver({ ui = desktop.ui, build = function() tick(); desktop:paint() end,
      path = run.flags.drive, quit = run.quit, shots = run.shots })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end

  -- The development layer: the ` panel and the agent's tools. It wraps the love.* callbacks defined below this
  -- function (they exist by the time love.load runs). Gone from a packaged build and from automated runs.
  dev = host.dev({ backend = backend, title = "dashboard", ui = desktop.ui,
    state = function()
      return { program = "dashboard", samples = program.series:count(), last = program.series:last(),
        history_bytes = rec.ready and rec:bytes() or nil }
    end })
end

function love.update(dt)
  run.watchdog:tick()
  if driver and driver:active() then return end
  tick()
  handlers.update(dt)
end

function love.draw()
  if driver and driver:step() then return end
  handlers.draw()
  shooter:tick()
end

function love.quit()
  rec:close()                                   -- the last write, waited for: quit only
  jobs:shutdown()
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

