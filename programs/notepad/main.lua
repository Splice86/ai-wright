-- Notepad: the goto example for a ai-wright desktop application.
--
-- It is deliberately small and complete: a menubar, a toolbar, one editor, real files, a save
-- dialog, an unsaved-changes guard, a status bar, theme switching and an automation plan. Every
-- layer a larger program uses is here, and nothing is a mock. Read this after `programs/starter`
-- when you want the smallest thing that behaves like a program rather than a gallery.
--
--   love programs/notepad
--   tools/run-program.sh programs/notepad
--   tools/run-program.sh programs/notepad --drive programs/notepad/plan.json
--
-- Files are real paths, read and written with `io` (LÖVE's `love.filesystem` is sandboxed and
-- would make a notepad that cannot open a notepad). The save dialog starts in `$TMPDIR`/`/tmp`
-- so the example never writes into the repository by accident.

-- Run in place from the repo root: `love programs/notepad`. LÖVE only looks for modules inside the program's own
-- directory, so `modules.core` is found through the working directory instead, which a child process launched by a
-- plan (`drive.lua`) inherits. `tools/run-program.sh` stages the whole `modules/` tree and needs none of this.
package.path = package.path .. ";./?/init.lua"

local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend.love")
local host = require("modules.core.host")
local view = require("modules.core.view")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local field = require("modules.core.field")
local filedialog = require("modules.core.filedialog")
local icons = require("modules.core.icons")
local utf8x = require("modules.core.utf8x")
local loop = require("modules.core.loop")
local syntax = require("modules.core.syntax")

local DEFAULT_DIR = os.getenv("TMPDIR") or "/tmp"

local program = {
  text = "",
  saved = "",
  path = nil,
  dir = DEFAULT_DIR,
  wrap = true,
  line_numbers = true,
  syntax = true,
  language = "text",
  title = "untitled.txt",
}

local desktop
local handlers

-- Log, crash handler, flags, exit funnel and deadline in one call (`modules/core/host.lua`): every run is observable
-- (`--log-file`) and ends. An error exits 70 with its message, `--drive` and `--shot` runs have a default
-- `--timeout` (exit 71), and `run.quit(code, reason)` logs why before it ends the process.
local run = host.start({ argv = arg })
local dev            -- the development layer, installed at the end of this file
local flags = run.flags
local file_path = view.option(arg, "--file")

local driver
local shooter = host.shooter({ path = flags.shot, capture = backend.capture, quit = run.quit })

-- -- the document ---------------------------------------------------------

local function dirty()
  return program.text ~= program.saved
end

local function basename(path)
  return path and path:match("[^/]+$") or "untitled.txt"
end

local function read_file(path)
  local handle = io.open(path, "rb")
  if not handle then return nil, "cannot open " .. tostring(path) end
  local body = handle:read("*a")
  handle:close()
  if body == nil then return nil, "cannot read " .. tostring(path) end
  if body:find("\0", 1, true) then return nil, "not a text file: " .. tostring(path) end
  return (body:gsub("\r\n", "\n"):gsub("\r", "\n"))
end

local function write_file(path, body)
  local handle = io.open(path, "wb")
  if not handle then return false, "cannot write " .. tostring(path) end
  local ok, err = handle:write(body)
  handle:close()
  if not ok then return false, err or ("cannot write " .. tostring(path)) end
  return true
end

local function plural(count, word)
  return string.format("%d %s%s", count, word, count == 1 and "" or "s")
end

local function status_line()
  local lines = 1
  for _ in program.text:gmatch("\n") do lines = lines + 1 end
  local words = 0
  for _ in program.text:gmatch("%S+") do words = words + 1 end
  return string.format("%s  ·  %s  ·  %s  ·  %s chars  ·  %s  ·  %s",
    program.path or "no file", plural(lines, "line"), plural(words, "word"),
    utf8x.len(program.text), program.language or "text", dirty() and "modified" or "saved")
end

local function refresh_title(shell)
  local title = basename(program.path)
  if dirty() then title = title .. " *" end
  if title ~= program.title then
    program.title = title
    shell:set_title(title)
  end
end

-- -- commands -------------------------------------------------------------

local function focus_editor(shell)
  shell.ui:focus_on("notepad:editor")
end

local function confirm_discard(shell, then_fn)
  if not dirty() then
    then_fn()
    return
  end
  shell:open_dialog("notepad:discard", {
    title = "Discard changes?",
    body = basename(program.path) .. " has unsaved changes.",
    buttons = {
      { label = "Cancel", value = false, key = "esc" },
      { label = "Discard", value = true, kind = "danger" },
    },
    on_result = function(result)
      focus_editor(shell)
      if result.value then then_fn() end
    end,
  })
end

local function queue_key(shell, key, mods)
  shell.ui:focus_on("notepad:editor")
  shell.ui:queue_event({ type = "key", key = key, mods = mods or {} })
end

local function save_to(shell, path, name)
  local ok, err = write_file(path, program.text)
  if not ok then
    shell:notify(err or "save failed", "bad", 5)
    focus_editor(shell)
    return false
  end
  program.path = path
  program.saved = program.text
  program.dir = path:match("^(.*)/[^/]+$") or "/"
  refresh_title(shell)
  shell:notify("Saved " .. (name or basename(path)), "ok")
  focus_editor(shell)
  return true
end

local function save_as(shell)
  filedialog.open(shell.ui, "notepad:save", {
    mode = "save",
    path = program.dir,
    name = basename(program.path),
    title = "Save file",
    ok_label = "Save",
    on_result = function(result)
      if result.cancelled or not result.path then
        focus_editor(shell)
        return
      end
      save_to(shell, result.path, result.name)
    end,
  })
end

local function save(shell)
  if program.path then
    save_to(shell, program.path)
  else
    save_as(shell)
  end
end

local function new_file(shell)
  confirm_discard(shell, function()
    program.text = ""
    program.saved = ""
    program.path = nil
    program.dir = DEFAULT_DIR
    program.title = ""
    refresh_title(shell)
    shell:notify("New file", "ok")
    shell.ui:focus_on("notepad:editor")
  end)
end

local function open_file(shell)
  confirm_discard(shell, function()
    filedialog.open(shell.ui, "notepad:open", {
      mode = "open",
      path = program.dir,
      title = "Open a text file",
      on_result = function(result)
        if result.cancelled or not result.path then
          focus_editor(shell)
          return
        end
        local body, err = read_file(result.path)
        if not body then
          shell:notify(err or "cannot read that file", "bad", 5)
          focus_editor(shell)
          return
        end
        program.text = body
        program.saved = body
        program.path = result.path
        program.dir = result.path:match("^(.*)/[^/]+$") or "/"
        program.title = ""
        refresh_title(shell)
        shell:notify("Opened " .. (result.name or basename(result.path)), "ok")
        focus_editor(shell)
      end,
    })
  end)
end

local function quit(shell)
  if not dirty() then
    run.quit(0, "window closed")
    return
  end
  shell:open_dialog("notepad:quit", {
    title = "Discard changes?",
    body = basename(program.path) .. " has unsaved changes.",
    buttons = {
      { label = "Cancel", value = false, key = "esc" },
      { label = "Discard", value = true, kind = "danger" },
    },
    on_result = function(result)
      if result.value then
        run.quit(0, "window closed, changes discarded")
      else
        focus_editor(shell)
      end
    end,
  })
end

-- -- the shell ------------------------------------------------------------

local function build(ui, content, shell)
  local t = ui.theme
  program.language = syntax.language_for_path(program.path or "untitled.txt") or "text"
  local highlight = program.syntax and syntax.for_path(program.path or "untitled.txt") or nil
  program.text = field.widget(ui, {
    id = "notepad:editor",
    rect = rect.new(content.x, content.y, content.w, content.h),
    value = program.text,
    multiline = true,
    wrap = program.wrap,
    gutter = program.line_numbers,
    highlight = highlight,
    font = t.font.mono,
    placeholder = "Start writing…",
  }) or program.text

  refresh_title(shell)

  -- A machine-readable state, beside the human status line. `notepad:status` carries the whole
  -- sentence; `notepad:state` is the one word an automation plan can assert exactly.
  local state = dirty() and "modified" or "saved"
  ui:zone({
    id = "notepad:status", rect = rect.new(content.x, content.y, 1, 1),
    role = "status", label = status_line(), value = state,
  })

  filedialog.draw(ui, "notepad:save")
  filedialog.draw(ui, "notepad:open")
end

local function toolbar(ui, area, shell)
  local t = ui.theme
  local size = t.control
  local x = area.x
  local function button(id, icon, label, action)
    local clicked = icons.button(ui, {
      id = id, rect = rect.new(x, area.y + (area.h - size) / 2, size, size),
      icon = icon, label = label,
    })
    x = x + size + 2
    return clicked and shell:perform(action)
  end
  button("toolbar:new", "plus", "New", "new")
  button("toolbar:open", "folder", "Open", "open")
  button("toolbar:save", "file", "Save", "save")
  button("toolbar:undo", "chevron-left", "Undo", "undo")
  button("toolbar:redo", "chevron-right", "Redo", "redo")
  button("toolbar:theme", "gear", "Toggle theme", "toggle_theme")
  text.draw(ui.backend, "Notepad", area.x,
    area.y + (area.h - text.line_height(t.font.small)) / 2,
    { font = t.font.small, color = t.color.mute, align = "right", width = area.w - 6 })
end

local function menus(shell)
  return {
    { label = "File", items = {
      { label = "New", key = "mod+n", action = function() shell:perform("new") end },
      { label = "Open…", key = "mod+o", action = function() shell:perform("open") end },
      { label = "Save", key = "mod+s", action = function() shell:perform("save") end },
      { label = "Save As…", key = "mod+shift+s", action = function() shell:perform("save_as") end },
      { separator = true },
      { label = "Quit", key = "mod+q", action = function() shell:perform("quit") end },
    } },
    { label = "Edit", items = {
      { label = "Undo", key = "mod+z", action = function() shell:perform("undo") end },
      { label = "Redo", key = "mod+shift+z", action = function() shell:perform("redo") end },
      { separator = true },
      { label = "Cut", key = "mod+x", action = function() shell:perform("cut") end },
      { label = "Copy", key = "mod+c", action = function() shell:perform("copy") end },
      { label = "Paste", key = "mod+v", action = function() shell:perform("paste") end },
      { label = "Select All", key = "mod+a", action = function() shell:perform("select_all") end },
    } },
    { label = "View", items = {
      { label = "Line numbers", checked = function() return program.line_numbers end,
        action = function() shell:perform("toggle_line_numbers") end },
      { label = "Syntax highlighting", checked = function() return program.syntax end,
        action = function() shell:perform("toggle_syntax") end },
      { label = "Word wrap", checked = function() return program.wrap end,
        action = function() shell:perform("toggle_wrap") end },
      { separator = true },
      { label = "Dark", checked = function() return shell.palette == "dark" end,
        action = function() shell:perform("dark") end },
      { label = "Light", checked = function() return shell.palette == "light" end,
        action = function() shell:perform("light") end },
    } },
    { label = "Help", items = {
      { label = "About", key = "f1", action = function() shell:perform("about") end },
    } },
  }
end

function love.load()
  if file_path then
    local body, err = read_file(file_path)
    if body then
      program.text = body
      program.saved = body
      program.path = file_path
      program.dir = file_path:match("^(.*)/[^/]+$") or "/"
      program.title = basename(file_path)
    else
      io.stderr:write("notepad: " .. tostring(err) .. "\n")
    end
  end

  desktop = Desktop.new({
    backend = backend,
    title = program.title,
    width = love.graphics.getWidth(),
    height = love.graphics.getHeight(),
    sidebar = false,
    build = build,
    toolbar = toolbar,
    menus = menus,
    status = function()
      return { left = status_line(), right = "Ctrl+S save  ·  Ctrl+Z undo  ·  Ctrl+O open" }
    end,
    about = {
      body = "Notepad, the goto example for ai-wright.\n\n"
        .. "One editor, real files, a save dialog, an unsaved-changes guard and an automation "
        .. "plan. The window is LÖVE; every control is a ai-wright widget.",
    },
    actions = {
      new = new_file,
      open = open_file,
      save = save,
      save_as = save_as,
      quit = quit,
      undo = function(shell) queue_key(shell, "z", { ctrl = true }) end,
      redo = function(shell) queue_key(shell, "z", { ctrl = true, shift = true }) end,
      cut = function(shell) queue_key(shell, "x", { ctrl = true }) end,
      copy = function(shell) queue_key(shell, "c", { ctrl = true }) end,
      paste = function(shell) queue_key(shell, "v", { ctrl = true }) end,
      select_all = function(shell) queue_key(shell, "a", { ctrl = true }) end,
      toggle_wrap = function(shell)
        program.wrap = not program.wrap
        shell:notify(program.wrap and "Word wrap on" or "Word wrap off", "info")
      end,
      toggle_line_numbers = function(shell)
        program.line_numbers = not program.line_numbers
        shell:notify(program.line_numbers and "Line numbers on" or "Line numbers off", "info")
      end,
      toggle_syntax = function(shell)
        program.syntax = not program.syntax
        shell:notify(program.syntax and "Syntax highlighting on" or "Syntax highlighting off", "info")
      end,
    },
    on_quit = quit,
    accessibility = host.accessibility(arg),
  })
  handlers = desktop:handlers()
  handlers.load()
  desktop:set_title(program.title)
  desktop.ui:focus_on("notepad:editor")

  if flags.drive then
    local why
    driver, why = host.driver({
      ui = desktop.ui, build = function() desktop:paint() end, path = flags.drive, shots = run.shots,
      quit = run.quit,
    })
    if not driver then
      print(why)
      run.quit(host.EXIT.broken, why)
    end
  end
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

-- Draw when something changed. The notepad has no socket; the loop sleeps on a 16ms wake cap
-- for input latency, and the toolkit's own deadlines (caret blink, toast expiry) decide when a
-- frame is actually worth drawing. A `--drive` run and a `--shot` capture always need frames.
local function needs_frame(_, now)
  if run.watchdog:tick() then return true end
  if driver and driver:active() then return true end
  if shooter:pending() then return true end
  if dev and dev:wants_frame() then return true end       -- the ` panel is open, or the agent asked for something
  return desktop and desktop:needs_frame(now) or false
end

function love.run()
  -- LÖVE 11 calls `love.load` from its *default* `love.run`; a replaced one has to do it,
  -- and it has to return a function: the boot loop calls what `love.run` returns.
  love.load()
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
dev = host.dev({ backend = backend, title = "notepad",
  state = function() return { program = "notepad", title = program.title, page = program.page } end })
