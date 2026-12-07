-- The program module: the host adapter. modules/core is the vendored toolkit and is not
-- changed from program to program.
--
--   mechanics     rules.lua          pure Lua, no love.*, knows no particular content
--   content       content/<kind>/    data files, one definition each; content.lua loads them
--   presentation  ui.lua             ai-wright widgets; reloadable
--   tests         tests/*_suite.lua  worker-thread suites: `love . --test`
--   media         assets/<kind>/     images, sounds, music, fonts: by id, never by path
--
-- This file is the only one that touches LÖVE. It wires the layers together and owns none
-- of their decisions.
--
-- main.lua is only a bootstrap: `require("modules.program").install()`.
local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend.love")
local host = require("modules.core.host")
local Fs = require("modules.core.fs")
local ProgramContent = require("modules.program.content")
local rules = require("modules.program.rules")

local Program = {}

local program = {
  value = 3,
  flag = true,
  name = "commander",
  row = 1,
  theme_toggle = false,
  bands = {},          -- from content, loaded in Program.install
}

local view = require("modules.program.ui")
local desktop
local handlers
local dev
local installed = false
local shooter
local driver
local run

--- Called after the changed modules have been dropped from package.loaded: pick up the new
--- ones. Everything the host owns is rebuilt here; the view requires the rules, so it is
--- always rebuilt, and content is data on disk, so it is always loaded again.
local function rebuild()
  rules = require("modules.program.rules")
  view = require("modules.program.ui")
  local Content = require("modules.program.content")
  Program.content = Content.load(Fs.love())
  program.bands = Content.bands(Program.content)
  if desktop then desktop:invalidate() end
end

local function pause(on)
  program.paused = on
end

function Program.state()
  return {
    value = program.value,
    flag = program.flag,
    name = program.name,
    row = program.row,
    label = rules.label(program.value, program.bands),
    paused = program.paused == true,
    content_errors = Program.content and #Program.content:errors() or 0,
  }
end

function Program.install()
  if installed then return Program end
  installed = true
  run = host.start({ argv = arg })
  -- Content is data on disk. A bad file is recorded, not fatal: the program still starts and
  -- `program_state.content_errors` says how many there are.
  Program.content = ProgramContent.load(Fs.love())
  program.bands = ProgramContent.bands(Program.content)
  shooter = host.shooter({ path = run.flags.shot, capture = backend.capture, quit = run.quit })

  desktop = Desktop.new({
    backend = backend,
    title = "ai-wright dev console",
    width = 1080,
    height = 700,
    sidebar = false,
    build = function(ui, content) view.draw(ui, content, program) end,
    status = function()
      return { left = "value " .. tostring(program.value) .. " / " .. rules.label(program.value, program.bands), right = "` dev panel" }
    end,
    actions = {
      toggle_theme = function(shell)
        shell:set_palette(shell.palette == "dark" and "light" or "dark")
      end,
    },
  })
  desktop:load()
  handlers = desktop:handlers()
  if run.flags.drive then
    local why
    driver, why = host.driver({
      ui = desktop.ui, build = function() desktop:paint() end, path = run.flags.drive, shots = run.shots,
      quit = run.quit,
    })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end
  local audit = require("modules.core.audit").new({ ui = desktop.ui, program = "dev_console" })
  audit:install()

  -- Host callbacks live in the program module. The dev layer wraps them (below), so the `
  -- panel takes input while it is open and forwards it when closed.
  function love.update(dt)
    run.watchdog:tick()
    if driver and driver:active() then return end
    if not program.paused then
      if program.theme_toggle then
        desktop:set_palette(desktop.palette == "dark" and "light" or "dark")
        program.theme_toggle = false
      end
    end
    handlers.update(dt)
  end
  function love.draw()
    if driver and driver:step() then return end
    handlers.draw()
    shooter:tick()
  end
  function love.keypressed(key, scancode, repeatp) handlers.keypressed(key, scancode, repeatp) end
  function love.textinput(value) handlers.textinput(value) end
  function love.mousemoved(x, y, dx, dy) handlers.mousemoved(x, y, dx, dy) end
  function love.mousepressed(x, y, button) handlers.mousepressed(x, y, button) end
  function love.mousereleased(x, y, button) handlers.mousereleased(x, y, button) end
  function love.wheelmoved(dx, dy) handlers.wheelmoved(dx, dy) end
  function love.resize(w, h) handlers.resize(w, h) end

  -- The development layer: the ` panel (pause, pin, log) and the agent's tools. host.dev
  -- returns nil in a packaged build and in automated runs, so everything after it checks.
  dev = host.dev({
    backend = backend,
    title = "ai-wright dev console",
    dir = ".ai-wright/run",
    state = Program.state,
    ui = desktop.ui,
    audit = audit,
    control = "off",
    pause = pause,
    reload = {
      rebuild = rebuild,
      -- Everything under modules/program reloads, including content data. The host adapter
      -- (this file) is the one exception: it owns the LÖVE callbacks and this watch list, so
      -- changing it needs a restart. Put behaviour in a module; `all` reloads the modules
      -- together because they require each other.
      watch = { "modules/program/" },
      ignore = { "modules/program/init.lua" },
      all = true,
      snapshot = function() return { value = program.value, flag = program.flag, name = program.name, row = program.row } end,
      restore = function(s) for key, value in pairs(s or {}) do program[key] = value end end,
    },
    -- No `tests` list: the TEST button and program_test run every modules/*/tests/*_suite.lua.
  })
  if dev then dev:context({ scene = "dev_console" }) end

  return Program
end

function Program.dev() return dev end

return Program
