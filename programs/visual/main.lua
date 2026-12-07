-- Visual stress gallery: long text, narrow rects, mixed scripts, frozen tables, overlays and
-- floating windows. Run it, capture every page, and look for bleed at the outlined rects.

-- Run in place from the repo root: `love programs/visual`; see `programs/starter/main.lua` for why.
package.path = package.path .. ";./?/init.lua"

local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend.love")
local host = require("modules.core.host")
local view = require("modules.core.view")
local cases = require("cases")

local ORDER = { "text", "bidi", "grid", "controls", "overlays", "dock", "windows", "dialog" }
local program = {
  page = 1,
  rtl = nil,
  table = 1,
  check = true,
  switch = false,
  radio = "One option with a very long name",
  slider = 0.65,
  select = "An option with a very long label",
  spinner = 99,
  tab = 2,
}

local shell, handlers
-- Log, crash handler, flags, exit funnel and deadline (`modules/core/host.lua`); see `programs/starter/main.lua`.
local run = host.start({ argv = arg })
local flags = run.flags
local palette = view.option(arg, "--theme") or "dark"
program.page = tonumber(view.option(arg, "--page")) or program.page

local shooter = host.shooter({ path = flags.shot, capture = backend.capture, quit = run.quit })

local function build(ui, content, frame_shell)
  local name = ORDER[frame_shell.page] or "text"
  cases[name](ui, content, program, frame_shell)
end

local function menus(frame_shell)
  return {
    { label = "File", items = {
      { label = "Quit", key = "mod+q", action = function() frame_shell:perform("quit") end },
    } },
    { label = "View", items = {
      { label = "Sidebar", key = "mod+b", checked = function() return frame_shell.sidebar_open end,
        action = function() frame_shell:perform("toggle_sidebar") end },
      { label = "Dark", checked = function() return frame_shell.palette == "dark" end,
        action = function() frame_shell:perform("dark") end },
      { label = "Light", checked = function() return frame_shell.palette == "light" end,
        action = function() frame_shell:perform("light") end },
    } },
    { label = "Help", items = {
      { label = "About", key = "f1", action = function() frame_shell:perform("about") end },
    } },
  }
end

function love.load()
  shell = Desktop.new({
    backend = backend,
    title = "ai-wright visual tests",
    width = love.graphics.getWidth(),
    height = love.graphics.getHeight(),
    palette = palette,
    page = program.page,
    page_changed = function(_, page) program.page = page end,
    sidebar = cases.names,
    build = build,
    menus = menus,
    status = function()
      return { left = "Stress case: " .. (cases.names[program.page] and cases.names[program.page].label or "?"),
        right = "F1 about  ·  Ctrl+B sidebar" }
    end,
    about = {
      body = "Visual stress cases for ai-wright. Outlined boxes are intentional measurement aids; "
        .. "text painted outside an outline is a bleed bug.",
    },
    on_quit = function() run.quit(0, "window closed") end,
  })
  handlers = shell:handlers()
  handlers.load()
end

function love.update(dt)
  run.watchdog:tick()
  handlers.update(dt)
end
function love.draw()
  handlers.draw()
  shooter:tick()
end
function love.resize(w, h) handlers.resize(w, h) end
function love.mousemoved(x, y) handlers.mousemoved(x, y) end
function love.mousepressed(x, y, button) handlers.mousepressed(x, y, button) end
function love.mousereleased(x, y, button) handlers.mousereleased(x, y, button) end
function love.wheelmoved(dx, dy) handlers.wheelmoved(dx, dy) end
-- Leaving the window, or losing focus, means the window no longer knows where the cursor is. Without these, hover
-- is recomputed from a stale point and an open menu's submenu shows for a row the cursor is not on.
function love.mousefocus(focused) if handlers.mousefocus then handlers.mousefocus(focused) end end
function love.focus(focused) if handlers.focus then handlers.focus(focused) end end
function love.keypressed(key, scancode, isrepeat) handlers.keypressed(key, scancode, isrepeat) end
function love.textinput(content) handlers.textinput(content) end
function love.touchpressed(id, x, y) handlers.touchpressed(id, x, y) end
function love.touchmoved(id, x, y) handlers.touchmoved(id, x, y) end
function love.touchreleased(id, x, y) handlers.touchreleased(id, x, y) end

-- The development layer: the ` panel (pause, pin, log) and the agent's tools. It is here in
-- every development run and gone from a packaged build (`host.dev` returns nil).
host.dev({ backend = backend, title = "visual stress",
  state = function() return { program = "visual", page = program.page } end })
