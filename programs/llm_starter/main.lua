-- An LLM program starter: a chat with the default provider, and modules/llm's settings screen to choose one. No key
-- is in the code: providers are kept in the program's save directory and keys in the system keychain (or a private
-- file there when the machine has none). With no provider yet it opens on the settings screen. This file is the
-- host adapter; the screen is modules/program/ui.lua and the conversation modules/program/chat.lua.
--
--   love .                       run it (in the toolkit repository: love programs/llm_starter)
--   love . --test                every suite on worker threads, no window, no network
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
local LLM = require("modules.llm")
local Panel = require("modules.llm.ui.providers")
local Chat = require("modules.program.chat")
local View = require("modules.program.ui")

local run, shooter, driver, desktop, handlers, jobs
local program = {}

-- Collect what the worker threads have produced. Nothing here waits.
local function poll()
  program.panel:update()
  program.chat:update()
  if program.chat:busy() or program.panel:busy() then desktop:invalidate() end   -- an answer is arriving: keep drawing
end

function love.load()
  run = host.start({ argv = arg })
  shooter = host.shooter({ path = run.flags.shot, capture = backend.capture, quit = run.quit })
  jobs = Jobs.new()
  program.kit = LLM.setup({ dir = assert(Persist.save_path("llm")), jobs = jobs })
  program.chat = Chat.new({ kit = program.kit })
  program.panel = Panel.new({ kit = program.kit })
  program.page = program.kit.providers:default() and "chat" or "settings"

  desktop = Desktop.new({
    backend = backend, title = "ai-wright LLM starter", width = love.graphics.getWidth(),
    height = love.graphics.getHeight(), sidebar = false,
    build = function(ui, content) View.draw(ui, content, program) end,
    status = function()
      local default = program.kit.providers:default()
      return { left = default and ("default: " .. default.label) or "no provider",
        right = (program.chat:busy() or program.panel:busy()) and "working" or "` dev panel" }
    end,
    on_quit = function() run.quit(0, "window closed") end,
  })
  desktop:load()
  handlers = desktop:handlers()

  if run.flags.drive then
    local why
    -- The plan's bot owns the frame, so it polls and paints in one step.
    driver, why = host.driver({ ui = desktop.ui, build = function() poll(); desktop:paint() end,
      path = run.flags.drive, quit = run.quit, shots = run.shots })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end

  -- The development layer: the ` panel and the agent's tools. It wraps the love.* callbacks defined below this
  -- function (they exist by the time love.load runs). Gone from a packaged build and from automated runs.
  host.dev({ backend = backend, title = "llm", ui = desktop.ui,
    state = function()
      local default = program.kit.providers:default()
      return { program = "llm", page = program.page, providers = #program.kit.providers:list(),
        default = default and default.id, waiting = program.chat:busy(), lines = #program.chat.lines }
    end })
end

function love.update(dt)
  run.watchdog:tick()
  if driver and driver:active() then return end
  poll()
  handlers.update(dt)
end

function love.draw()
  if driver and driver:step() then return end
  handlers.draw()
  shooter:tick()
end

function love.quit() jobs:shutdown() end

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
