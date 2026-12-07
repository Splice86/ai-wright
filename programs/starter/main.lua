-- A starter desktop application built on ai-wright.desktop.
--
-- It is deliberately a program, not a demo page: menus, a toolbar, a sidebar, three pages,
-- dialogs, toasts, keyboard shortcuts, focus and an optional accessibility bridge all go
-- through the same frame loop a larger application uses.

-- Run in place from the repo root: `love programs/starter`. LÖVE only looks for modules inside the program's own
-- directory, so `modules.core` is found through the working directory instead, which a child process launched by a
-- plan (`drive.lua`) inherits. `tools/run-program.sh` stages the whole `modules/` tree and needs none of this.
package.path = package.path .. ";./?/init.lua"

local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend.love")
local host = require("modules.core.host")
local view = require("modules.core.view")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local select = require("modules.core.select")
local spinner = require("modules.core.spinner")
local icons = require("modules.core.icons")
local loop = require("modules.core.loop")

local program = {
  page = 1,
  name = "Untitled project",
  email = "you@example.com",
  role = "Designer",
  count = 3,
  recent = {
    { label = "Read the toolkit notes", detail = "today" },
    { label = "Sketch the first screen", detail = "yesterday" },
    { label = "Try the accessibility bridge", detail = "2 days ago" },
  },
  activity = {
    { label = "Application started", detail = "just now" },
  },
  status = "Ready.",
}

local desktop
local handlers

-- Log, crash handler, flags, exit funnel and deadline, in one call (`modules/core/host.lua`). Every run is observable
-- (`--log-file`) and ends: an error exits 70 with its message, `--drive` and `--shot` runs have a default
-- `--timeout` (exit 71), and `run.quit(code, reason)` logs why before it ends the process.
local run = host.start({ argv = arg })
local dev            -- the development layer, installed at the end of this file
local flags = run.flags
program.page = tonumber(view.option(arg, "--page")) or program.page

-- The plan runner (`AUTOMATION.md`): `host.driver` runs `--drive plan.json` over this shell's ui, and
-- `host.shooter` takes `--shot FILE`. Both are shared with every other program.
local driver
local shooter = host.shooter({ path = flags.shot, capture = backend.capture, quit = run.quit })

local function log(line)
  table.insert(program.activity, 1, { label = line, detail = "just now" })
  program.status = line
  desktop:notify(line, "ok")
end

local function overview(ui, content, shell)
  local t = ui.theme
  local panel = widgets.panel(ui, {
    rect = content, title = "Overview", right = "page 1 of 3",
  })
  local y = panel.y
  widgets.heading(ui, { rect = rect.new(panel.x, y, panel.w, 30), text = "Starter application" })
  y = y + 32
  text.paragraph(ui.backend,
    "A desktop shell with a menubar, toolbar, sidebar, status bar, dialogs and toasts. "
      .. "Every control here is a ai-wright widget; the window is LÖVE.",
    panel.x, y, panel.w, { font = t.font.body, color = t.color.ink_dim })
  y = y + text.line_height(t.font.body) * 3 + 10

  local gap = t.space.sm
  local button_w = math.floor((panel.w - gap * 2) / 3)
  if widgets.button(ui, {
    id = "overview:save", rect = rect.new(panel.x, y, button_w, t.control),
    label = "Save project", kind = "primary",
  }) then log("Saved " .. program.name) end
  if widgets.button(ui, {
    id = "overview:new", rect = rect.new(panel.x + button_w + gap, y, button_w, t.control),
    label = "New project",
  }) then
    program.name = "Untitled project"
    log("Started a new project")
  end
  if widgets.button(ui, {
    id = "overview:theme", rect = rect.new(panel.x + (button_w + gap) * 2, y, button_w, t.control),
    label = "Toggle theme", kind = "ghost",
  }) then shell:perform("toggle_theme") end
  y = y + t.control + t.space.lg

  widgets.rule(ui, { rect = rect.new(panel.x, y, panel.w, 1) })
  y = y + t.space.md
  text.draw(ui.backend, "Recent", panel.x, y, { font = t.font.small, color = t.color.mute })
  y = y + 20
  local selected = list.widget(ui, {
    id = "overview:recent", rect = rect.new(panel.x, y, panel.w, panel.y + panel.h - y),
    items = program.recent, selected = program.recent_selected, row_height = 32,
    render = function(item, row, index, on)
      text.draw(ui.backend, item.label, row.x + 10, row.y + 5,
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
      text.draw(ui.backend, item.detail, row.x, row.y + 5,
        { font = t.font.small, color = t.color.faint, align = "right", width = row.w - 10 })
    end,
  })
  program.recent_selected = selected
end

local function details(ui, content)
  local t = ui.theme
  local panel = widgets.panel(ui, {
    rect = content, title = "Details", right = "page 2 of 3",
  })
  local y = panel.y + 4
  local label_h = 18
  text.draw(ui.backend, "Name", panel.x, y, { font = t.font.small, color = t.color.mute })
  y = y + label_h
  program.name = field.widget(ui, {
    id = "details:name", rect = rect.new(panel.x, y, panel.w, t.control), value = program.name,
  }) or program.name
  y = y + t.control + t.space.md

  text.draw(ui.backend, "Email", panel.x, y, { font = t.font.small, color = t.color.mute })
  y = y + label_h
  program.email = field.widget(ui, {
    id = "details:email", rect = rect.new(panel.x, y, panel.w, t.control), value = program.email,
  }) or program.email
  y = y + t.control + t.space.md

  local half = math.floor((panel.w - t.space.md) / 2)
  text.draw(ui.backend, "Role", panel.x, y, { font = t.font.small, color = t.color.mute })
  text.draw(ui.backend, "Counter", panel.x + half + t.space.md, y,
    { font = t.font.small, color = t.color.mute })
  y = y + label_h
  program.role = select.widget(ui, {
    id = "details:role", rect = rect.new(panel.x, y, half, t.control), value = program.role,
    options = { "Designer", "Engineer", "Writer", "Researcher" },
  }) or program.role
  program.count = spinner.widget(ui, {
    id = "details:count", rect = rect.new(panel.x + half + t.space.md, y, half, t.control),
    value = program.count, min = 0, max = 99,
  }) or program.count
  y = y + t.control + t.space.lg

  if widgets.button(ui, {
    id = "details:save", rect = rect.new(panel.x, y, 160, t.control),
    label = "Save details", kind = "primary",
  }) then log("Saved details for " .. program.name) end
  text.draw(ui.backend, "Tab moves focus; Enter activates; Ctrl+B hides the sidebar.",
    panel.x, y + 8, { font = t.font.small, color = t.color.faint, align = "right",
      width = panel.w })
end

local function activity(ui, content, shell)
  local t = ui.theme
  local panel = widgets.panel(ui, {
    rect = content, title = "Activity", right = "page 3 of 3",
  })
  local y = panel.y
  if widgets.button(ui, {
    id = "activity:add", rect = rect.new(panel.x, y, 150, t.control),
    label = "Add activity", kind = "primary",
  }) then log("Added an activity") end
  if widgets.button(ui, {
    id = "activity:clear", rect = rect.new(panel.x + 162, y, 150, t.control),
    label = "Clear", kind = "ghost",
  }) then
    program.activity = {}
    shell:notify("Activity cleared", "warn")
  end
  y = y + t.control + t.space.md

  local selected = list.widget(ui, {
    id = "activity:list", rect = rect.new(panel.x, y, panel.w, panel.y + panel.h - y),
    items = program.activity, selected = program.activity_selected, row_height = 36,
    render = function(item, row, index, on)
      text.draw(ui.backend, item.label, row.x + 10, row.y + 5,
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
      text.draw(ui.backend, item.detail, row.x, row.y + 5,
        { font = t.font.small, color = t.color.faint, align = "right", width = row.w - 10 })
    end,
  })
  program.activity_selected = selected
end

local function build(ui, content, shell)
  if shell.page == 1 then overview(ui, content, shell)
  elseif shell.page == 2 then details(ui, content)
  else activity(ui, content, shell) end
end

local function toolbar(ui, area, shell)
  local t = ui.theme
  local size = t.control
  local x = area.x
  local function button(id, icon, label)
    local clicked = icons.button(ui, {
      id = id, rect = rect.new(x, area.y + (area.h - size) / 2, size, size),
      icon = icon, label = label,
    })
    x = x + size + 2
    return clicked
  end
  if button("toolbar:new", "plus", "New project") then shell:perform("new") end
  if button("toolbar:save", "file", "Save project") then shell:perform("save") end
  if button("toolbar:theme", "gear", "Toggle theme") then shell:perform("toggle_theme") end
  text.draw(ui.backend, program.name, area.x,
    area.y + (area.h - text.line_height(t.font.small)) / 2,
    { font = t.font.small, color = t.color.mute, align = "right", width = area.w - 6 })
end

local function menus(shell)
  return {
    { label = "File", items = {
      { label = "New", key = "mod+n", action = function() shell:perform("new") end },
      { label = "Save", key = "mod+s", action = function() shell:perform("save") end },
      { separator = true },
      { label = "Quit", key = "mod+q", action = function() shell:perform("quit") end },
    } },
    { label = "Edit", items = {
      { label = "Undo", key = "mod+z", enabled = false },
      { label = "Redo", key = "mod+shift+z", enabled = false },
      { separator = true },
      { label = "Copy", key = "mod+c", action = function() shell:notify("Copy is program-specific") end },
      { label = "Paste", key = "mod+v", action = function() shell:notify("Paste is program-specific") end },
    } },
    { label = "View", items = {
      { label = "Sidebar", key = "mod+b", checked = function() return shell.sidebar_open end,
        action = function() shell:perform("toggle_sidebar") end },
      { separator = true },
      { label = "Dark", checked = function() return shell.palette == "dark" end,
        action = function() shell:perform("dark") end },
      { label = "Light", checked = function() return shell.palette == "light" end,
        action = function() shell:perform("light") end },
    } },
    { label = "Help", items = {
      { label = "About", key = "f1", action = function() shell:perform("about") end },
      { label = "Why LÖVE", action = function()
        shell:notify("LÖVE: one binary, LuaJIT, SDL and OpenGL on four platforms.", "info", 5)
      end },
    } },
  }
end

function love.load()
  desktop = Desktop.new({
    backend = backend,
    title = "ai-wright starter",
    width = love.graphics.getWidth(),
    height = love.graphics.getHeight(),
    page = program.page,
    page_changed = function(_, page) program.page = page end,
    sidebar = {
      { label = "Overview", hint = "what this is", icon = "info" },
      { label = "Details", hint = "fields and controls", icon = "gear" },
      { label = "Activity", hint = "a live log", icon = "file" },
    },
    build = build,
    toolbar = toolbar,
    menus = menus,
    status = function()
      return { left = program.status, right = "F1 about  ·  Ctrl+B sidebar" }
    end,
    about = {
      body = "A starter desktop application built with ai-wright on LÖVE 11.5.\n\n"
        .. "LÖVE gives one small runtime, LuaJIT, SDL and OpenGL on Windows, macOS and Linux; "
        .. "ai-wright gives explicit rects, stable ids, one input model and a replaceable backend.",
    },
    actions = {
      new = function(shell)
        program.name = "Untitled project"
        program.count = 0
        shell:set_title("ai-wright starter")
        log("New project")
      end,
      save = function(shell) log("Saved " .. program.name) end,
    },
    on_quit = function() run.quit(0, "window closed") end,
    accessibility = host.accessibility(arg),
  })
  handlers = desktop:handlers()
  handlers.load()

  if flags.drive then
    local why
    -- `build` draws into the frame the bot has already begun: `paint`, not `update`+`draw`. The
    -- bot owns the begin/end pair, and closing its frame twice loses the click it just sent.
    driver, why = host.driver({
      ui = desktop.ui, build = function() desktop:paint() end, path = flags.drive,
      quit = run.quit, shots = run.shots,
    })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end
end

function love.update(dt)
  run.watchdog:tick()
  if driver and driver:active() then return end   -- the bot pumps its own frames
  handlers.update(dt)
end

function love.draw()
  if driver and driver:step() then return end
  handlers.draw()
  shooter:tick()
end

-- Only draw when something changed; the toolkit's deadlines cover the caret and toasts.
local function needs_frame(_, now)
  if run.watchdog:tick() then return true end
  if driver and driver:active() then return true end
  if shooter:pending() then return true end
  if dev and dev:wants_frame() then return true end       -- the ` panel is open, or the agent asked for something
  return desktop and desktop:needs_frame(now) or false
end

function love.run()
  love.load()
  -- The boot loop calls what `love.run` returns; a custom run must return a function.
  return function()
    return loop.run({
      frame = function(_, now, dt)
        love.update(dt)
        love.draw()
      end,
      needs_frame = needs_frame,
      clear_color = desktop.theme.color.bg,
    })
  end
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
dev = host.dev({ backend = backend, title = "starter",
  state = function() return { program = "starter", title = program.title, page = program.page } end })
