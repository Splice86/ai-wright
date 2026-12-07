-- A desktop application shell: menubar, optional toolbar, sidebar, content, status bar,
-- dialogs, toasts, shortcuts and an optional accessibility bridge.
--
--   local Desktop = require("modules.core.desktop")
--   local desktop = Desktop.new({
--     backend = backend, title = "Notes",
--     sidebar = { { label = "Inbox" }, { label = "Archive" } },
--     build = function(ui, content, desktop) --[[ draw the page into `content` ]] end,
--     status = function(desktop) return { left = "Ready", right = "v1" } end,
--     actions = { save = function(desktop) desktop:notify("Saved", "ok") end },
--   })
--   local h = desktop:handlers()                  -- LÖVE callbacks, ready to splice in
--   function love.load() h.load() end
--   function love.update(dt) h.update(dt) end
--   function love.draw() h.draw() end
--
-- The shell is the same immediate-mode contract as the widgets: `update` begins the frame,
-- `draw` builds it (`paint`) and ends it, input callbacks only queue events on `desktop.ui`.
-- A host that owns the begin/end pair itself (the plan runner) calls `paint` alone. Actions
-- from menus, toolbar and shortcuts go through `perform`: the program's `actions` table first,
-- then the shell's own (quit, about, toggle_sidebar, toggle_theme, dark, light, theme:<id>). The shell
-- binds mod+q, f1 and mod+b. `chrome = false` drops all of that chrome: see `Desktop.new`.
--
-- Boundaries: it never calls `love.*`; the backend is passed in, and every host effect
-- (title, quit, cursor position) is an optional backend function. The program owns its pages
-- and their state; the shell owns the chrome, the open dialogs and the toast. The starter
-- program in `programs/starter` is the executable example.

local Ui = require("modules.core")
local debughook = require("modules.core.debughook")
local themelib = require("modules.core.theme")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local list = require("modules.core.list")
local menu = require("modules.core.menu")
local dialog = require("modules.core.dialog")
local icons = require("modules.core.icons")
local a11y = require("modules.core.a11y")
local osk = require("modules.core.osk")

local Desktop = {}
-- `desktop.theme` is always the ui's theme, never a copy: `ui:set_scale` and `ui:scale_to`
-- replace `ui.theme`, and a second reference would go stale.
Desktop.__index = function(self, key)
  if key == "theme" then return rawget(self, "ui").theme end
  return Desktop[key]
end

local function value_of(value, self, ...)
  if type(value) == "function" then return value(self, ...) end
  return value
end

local function pointer_event(backend, kind, x, y, button)
  if backend.pointer_event then return backend.pointer_event(kind, x, y, button) end
  return { type = kind, x = x, y = y, button = button }
end

local function key_event(backend, key, repeatp)
  if backend.key_event then return backend.key_event(key, repeatp) end
  return { type = "key", key = key, repeatp = repeatp, mods = backend.mods and backend.mods() or {} }
end

local function text_event(backend, content)
  if backend.text_event then return backend.text_event(content) end
  return { type = "text", text = content }
end

local function wheel_event(backend, x, y, dx, dy)
  if backend.wheel_event then return backend.wheel_event(x, y, dx, dy) end
  return { type = "wheel", x = x, y = y, dx = dx, dy = dy }
end

local function touch_event(backend, kind, id, x, y)
  if backend.touch_event then return backend.touch_event(kind, id, x, y) end
  return { type = kind, id = id, x = x, y = y }
end

-- A file or directory dropped on the window, as a `file_drop` event: the OS path as a string, at the
-- pointer (a drop carries no position of its own).
local function drop_event(backend, ui, dropped, directory)
  if backend.drop_event then return backend.drop_event(dropped, directory) end
  local path = type(dropped) == "string" and dropped or dropped:getFilename()
  local x, y
  if backend.mouse_position then x, y = backend.mouse_position() end
  if x == nil then x, y = ui.pointer.x, ui.pointer.y end
  return { type = "file_drop", path = path, directory = directory == true, x = x, y = y }
end

--- `opts`:
---   backend (required), width, height, title, version
---   palette = a theme id ("dark", "light", any id in `theme.list()`), scale, font, fallbacks,
---   theme (a built theme table)
---   sidebar = { {label, hint, icon?}, ... } or false
---   sidebar_view = function(ui, rect, desktop) -> content rect | nil
---       Draw the sidebar yourself, instead of the default one-row list. The function owns the whole column
---       (including whether it is open) and answers the rectangle the content gets -- or nil to take no space.
---       For a sidebar that needs more than a row per entry: a delete button, a disclosure arrow, a header.
---   page = index, page_changed = function(index)
---   menus = table or function(self) -> menu.bar items
---   toolbar = function(ui, rect, desktop), build = function(ui, content, desktop)
---   status = string or function(self) -> string | {left, right}
---   actions = { [name] = function(desktop, value) }, on_quit
---   accessibility = { path, actions } or false
---   continuous = false | true | fps   redraw every wake (or at `fps`) for the whole program. OFF by default: an idle
---                                     window draws nothing. Prefer `ui:continuous(reason)` inside the one element
---                                     that animates, so the rest of the program can still sleep; use this for an
---                                     program that is one big canvas (a program view). `desktop:set_continuous(on)`
---                                     changes it later.
---   keyboard = "touch" | "focus" | "always" | false
---                                     the built-in on-screen keyboard (`osk.lua`): "touch" (default) shows it
---                                     when a finger taps a field and the platform has no keyboard of its own;
---                                     "focus" whenever a field has focus (a kiosk whose touch panel reports as a
---                                     mouse); false never. The content area shrinks to stay above it.
---   keyboard_layout = "qwerty" | "numeric" | a layout table
---   density = "normal" | "touch"      rows and controls sized for fingers (`theme.build`)
---   chrome = false                    no menubar, title, status bar or default sidebar, and no shell shortcuts
---                                     (mod+q, f1, mod+b): `build` gets the whole window, edge to edge. For a kiosk,
---                                     a program view, a full-screen program. The program's own shortcuts still work;
---                                     `toolbar`, `sidebar_view`, dialogs, toasts and the keyboard are unchanged.
function Desktop.new(opts)
  opts = opts or {}
  local backend = assert(opts.backend, "Desktop.new needs a backend")
  local width = opts.width or 1180
  local height = opts.height or 760
  local theme = opts.theme or themelib.build({
    backend = backend,
    palette = opts.palette or "dark",
    scale = opts.scale or 1,
    font = opts.font,
    fallbacks = opts.fallbacks,
    density = opts.density,
  })
  local ui = Ui.new({
    backend = backend, theme = theme, width = width, height = height,
    platform = opts.platform, accessibility = opts.accessibility ~= false,
    mod_key = opts.mod_key, clock = opts.clock,
  })
  local self = setmetatable({
    backend = backend, ui = ui,
    title = opts.title or "Application",
    version = opts.version or "1.0",
    palette = opts.palette or "dark",
    keyboard = opts.keyboard == nil and "touch" or opts.keyboard,
    keyboard_layout = opts.keyboard_layout,
    chrome = opts.chrome ~= false,
    menu_height = opts.chrome == false and 0 or (opts.menu_height or 30),
    continuous = opts.continuous or false,
    toolbar_height = opts.toolbar and (opts.toolbar_height or 42) or 0,
    status_height = opts.chrome == false and 0 or (opts.status_height or 26),
    sidebar_width = opts.sidebar_width or 240,
    sidebar_open = opts.sidebar_open ~= false,
    sidebar = opts.sidebar ~= false and (opts.sidebar or {}) or {},
    -- A caller-drawn sidebar. `false` means "use the row list above"; a function means "this program owns the column",
    -- which is the difference between a list of pages and a list of things you can act on.
    sidebar_view = opts.sidebar_view,
    page = opts.page or 1,
    page_changed = opts.page_changed,
    menus = opts.menus,
    toolbar = opts.toolbar,
    build = opts.build,
    status = opts.status,
    actions = opts.actions or {},
    on_quit = opts.on_quit,
    about = opts.about,
    dialogs = {},
    toast = nil,
    bridge = nil,
  }, Desktop)
  if opts.accessibility and opts.accessibility.path then
    self.bridge = a11y.install(ui, opts.accessibility)
  end
  -- The debug hook (`debughook.lua`): `--debug PREFIX` on the command line, or `opts.debug` (the paths, or
  -- false to forbid it). Read-only; absent unless asked for.
  local debug_paths = opts.debug
  if debug_paths == nil then debug_paths = require("modules.core.host").debug(arg) end
  if debug_paths and debug_paths.path then
    self.hook = debughook.install(ui, debug_paths)
  end
  if self.chrome then
    ui:shortcut("mod+q", function() self:perform("quit") end)
    ui:shortcut("f1", function() self:perform("about") end)
    ui:shortcut("mod+b", function() self:perform("toggle_sidebar") end)
  end
  return self
end

--- Set the window title (if the backend has `set_title`) and call `actions.ready(desktop)`
--- if the program defined one. Returns the desktop.
function Desktop:load()
  if self.backend.set_title then self.backend.set_title(self.title) end
  if self.actions.ready then self.actions.ready(self) end
  return self
end

--- Begin the frame: `ui:begin_frame` with `dt` capped at 0.1 seconds (nil is 0).
function Desktop:update(dt)
  self.dt = math.min(dt or 0, 0.1)
  self.ui:begin_frame(self.dt)
end

--- One whole frame for a caller with no host of its own: `update(dt)` then `draw()`.
function Desktop:frame(dt)
  self:update(dt)
  self:draw()
end

--- Queue a resize event for the next frame.
function Desktop:resize(width, height)
  self.ui:queue_event({ type = "resize", width = width, height = height })
end

--- Queue a pointer move. Ignored while touch input is driving the pointer
--- (`ui:mouse_blocked()`: a touch is down or ended under 0.35 s ago).
function Desktop:mouse_moved(x, y)
  if self.ui:mouse_blocked() then return end
  self.ui:queue_event(pointer_event(self.backend, "pointer_move", x, y))
end

--- Queue a pointer press. Ignored while `ui:mouse_blocked()`, as for `mouse_moved`.
function Desktop:mouse_pressed(x, y, button)
  if self.ui:mouse_blocked() then return end
  self.ui:queue_event(pointer_event(self.backend, "pointer_down", x, y, button))
end

--- Queue a pointer release. Ignored while `ui:mouse_blocked()`, as for `mouse_moved`.
function Desktop:mouse_released(x, y, button)
  if self.ui:mouse_blocked() then return end
  self.ui:queue_event(pointer_event(self.backend, "pointer_up", x, y, button))
end

--- Queue a wheel event at `x, y`; with no position, at the backend's `mouse_position()`,
--- else at the last known pointer. Ignored while `ui:mouse_blocked()`, as for `mouse_moved`.
function Desktop:wheel_moved(dx, dy, x, y)
  if self.ui:mouse_blocked() then return end
  -- A touchpad wheel often arrives with no position, and `ui.pointer` is only as fresh as the
  -- last mouse move. Ask the host where the cursor is now; fall back to the last pointer only
  -- when the backend has no answer.
  if x == nil and self.backend.mouse_position then x, y = self.backend.mouse_position() end
  if x == nil then x, y = self.ui.pointer.x, self.ui.pointer.y end
  self.ui:queue_event(wheel_event(self.backend, x, y, dx, dy))
end

--- The cursor left the window, or the window lost focus.
---
--- Hover is recomputed every frame from the last pointer position -- that is what makes a stationary mouse hover the
--- button under it -- so a window that loses focus would otherwise keep hovering whatever was under the cursor when
--- it went away. A menu submenu opened by that stale hover is the visible symptom: it shows for, and can act on, a
--- row the cursor is no longer on. `router` parks the pointer off-screen on `pointer_leave`, so nothing is hovered
--- until a real move arrives.
function Desktop:mouse_left()
  self.ui:queue_event({ type = "pointer_leave" })
end

--- The cursor came back, or the window regained focus.
---
--- **This is the other half of `pointer_leave`.** Parking the pointer on the way out is right; nothing else
--- puts it back, and the host is not obliged to send a `mousemoved` for a cursor that is already where it is.
--- Without this a window would not hover again until the cursor happened to cross a zone boundary. So on
--- re-entry ask the host where the pointer is and seed it, which is what a `mousemoved` would have done. A
--- backend with no `mouse_position` keeps the parked pointer and waits for the move: it is the best that can
--- be done without the answer.
function Desktop:mouse_entered()
  local x, y
  if self.backend.mouse_position then x, y = self.backend.mouse_position() end
  if x == nil then return end
  self.ui:queue_event(pointer_event(self.backend, "pointer_move", x, y))
end

--- The window lost focus: queue `focus_lost` for the ui.
function Desktop:focus_lost()
  self.ui:queue_event({ type = "focus_lost" })
end

--- Focus came back. Same question as `mouse_entered`, for the same reason: the pointer was parked while the window
--- was away, and the cursor has not necessarily moved since.
function Desktop:focus_gained()
  self:mouse_entered()
end

--- Queue a key event (the backend's `key_event` builds it when it has one, with modifiers).
function Desktop:key_pressed(key, repeatp)
  self.ui:queue_event(key_event(self.backend, key, repeatp))
end

--- Queue typed text.
function Desktop:text_input(content)
  self.ui:queue_event(text_event(self.backend, content))
end

--- Queue a touch event; `kind` is "touch_down", "touch_move" or "touch_up".
function Desktop:touch(kind, id, x, y)
  self.ui:queue_event(touch_event(self.backend, kind, id, x, y))
end

--- Queue a file (a love.filedropped File, or a path) or, with `directory`, a directory dropped on the window.
function Desktop:file_dropped(dropped, directory)
  self.ui:queue_event(drop_event(self.backend, self.ui, dropped, directory))
end

--- LÖVE callbacks, ready to splice into the host:
---   local h = desktop:handlers()
---   function love.update(dt) h.update(dt) end
function Desktop:handlers()
  local self_ = self
  return {
    load = function() self_:load() end,
    update = function(dt) self_:update(dt) end,
    draw = function() self_:draw() end,
    resize = function(w, h) self_:resize(w, h) end,
    mousemoved = function(x, y) self_:mouse_moved(x, y) end,
    mousepressed = function(x, y, b) self_:mouse_pressed(x, y, b) end,
    mousereleased = function(x, y, b) self_:mouse_released(x, y, b) end,
    wheelmoved = function(dx, dy, x, y) self_:wheel_moved(dx, dy, x, y) end,
    mousefocus = function(focused)
      if focused then self_:mouse_entered() else self_:mouse_left() end
    end,
    focus = function(focused)
      if focused then self_:focus_gained() else self_:focus_lost() end
    end,
    keypressed = function(key, _, repeatp) self_:key_pressed(key, repeatp) end,
    textinput = function(content) self_:text_input(content) end,
    touchpressed = function(id, x, y) self_:touch("touch_down", id, x, y) end,
    touchmoved = function(id, x, y) self_:touch("touch_move", id, x, y) end,
    touchreleased = function(id, x, y) self_:touch("touch_up", id, x, y) end,
    filedropped = function(file) self_:file_dropped(file, false) end,
    directorydropped = function(path) self_:file_dropped(path, true) end,
  }
end

--- Run an action from a menu, toolbar or shortcut. Program actions win; shell actions fill in.
function Desktop:perform(name, value)
  local action = self.actions[name]
  if action then return action(self, value) end
  if name == "quit" then
    if self.on_quit then return self.on_quit(self) end
    if self.backend.quit then return self.backend.quit() end
    return false
  elseif name == "about" then
    return self:show_about()
  elseif name == "toggle_sidebar" then
    self.sidebar_open = not self.sidebar_open
    return true
  elseif name == "toggle_theme" then
    return self:set_palette(self.palette == "dark" and "light" or "dark")
  elseif name == "dark" or name == "light" then
    return self:set_palette(name)
  elseif name:match("^theme:") and themelib.palettes[name:sub(7)] then
    return self:set_palette(name:sub(7))
  elseif name == "focus_content" then
    return true
  end
  return false
end

--- Switch to a theme by id (any in `theme.list()`, a program's registered ones included; the
--- View menu lists them all and performs `theme:<id>`): rebuilds the ui's current theme from the options
--- it was built with (`theme.options`: font, fallbacks, density, a custom `opts.theme`'s own)
--- at the ui's current scale, with only the palette swapped, and installs it on the ui.
--- Fields the program set on the theme that the build does not produce (`transition`) carry over.
--- Returns true.
function Desktop:set_palette(name)
  self:invalidate()
  self.palette = name
  local current = self.ui.theme
  local opts = {}
  for key, value in pairs(current.options or {}) do opts[key] = value end
  opts.backend = self.backend
  opts.palette = name
  opts.scale = current.scale or self.ui.scale
  self.ui.theme = themelib.carry(current, themelib.build(opts))
  if self.backend.set_title then self.backend.set_title(self.title) end
  return true
end

--- Change the title (drawn at the right of the menubar, and the window title when the
--- backend has `set_title`).
function Desktop:set_title(title)
  self.title = tostring(title)
  if self.backend.set_title then self.backend.set_title(self.title) end
  self:invalidate()
end

--- Show a toast. `tone` is a theme colour name or a colour; `seconds` defaults to 3 (in
--- `dialog.toast`). Every call is a new request: a different text replaces the toast on
--- screen, and the same text as the current (or just expired) one shows again for its
--- full time.
function Desktop:notify(text, tone, seconds)
  self.toast = { text = tostring(text), tone = tone, seconds = seconds, fresh = true }
  self:invalidate()
end

--- The on-demand loop's two questions. `invalidate` is for a state change the toolkit cannot
--- see (a socket message, a job finishing); `needs_frame` includes the widgets' own deadlines.
function Desktop:invalidate()
  self.ui:invalidate()
end

--- Turn whole-program continuous redraw on (`true`, or an fps number) or off. Off is the default and the norm.
function Desktop:set_continuous(on)
  self.continuous = on or false
  self.ui:invalidate()
end

--- True when a frame should be drawn now: a request is waiting in the accessibility bridge or
--- the debug hook, or the ui has pending work or a deadline (`ui:needs_frame(now)`).
function Desktop:needs_frame(now)
  -- A request waiting in the bridge's file is a change the toolkit cannot see; without this an idle window
  -- (the on-demand loop draws nothing while nothing changes) would never apply it.
  if self.bridge and self.bridge.wants_frame() then return true end
  if self.hook and self.hook.wants_frame() then return true end
  return self.ui:needs_frame(now)
end

--- Open a `modules.core.dialog` dialog under `id`; the shell draws it each frame until it
--- closes, in open order (the one opened last is on top; opening an open id again raises it).
--- Returns the dialog's state table.
function Desktop:open_dialog(id, spec)
  self.dialog_seq = (self.dialog_seq or 0) + 1
  self.dialogs[id] = self.dialog_seq
  self:invalidate()
  return dialog.open(self.ui, id, spec)
end

--- Open the "about" dialog: `opts.about` (a string, or a table with `body`), else a default
--- body naming the version.
function Desktop:show_about()
  local info = self.about
  local body
  if type(info) == "table" then
    body = info.body or ""
  elseif info then
    body = tostring(info)
  else
    body = "Built with ai-wright, a portable immediate-mode desktop toolkit for LÖVE.\n\n"
      .. "Version " .. tostring(self.version) .. "."
  end
  self:open_dialog("about", {
    title = "About " .. self.title,
    body = body,
    width = 460,
    buttons = { { label = "Close", value = true, kind = "primary", default = true,
      key = "esc" } },
  })
end

--- The menubar's items: `opts.menus` (a table, or a function of the desktop), else the
--- default File / View / Help menus.
function Desktop:menu_items()
  if self.menus then return value_of(self.menus, self) end
  local themes = {}
  for _, entry in ipairs(themelib.list()) do
    themes[#themes + 1] = { label = entry.name, checked = function() return self.palette == entry.id end,
      action = function() self:perform("theme:" .. entry.id) end }
  end
  return {
    { label = "File", items = {
      { label = "Quit", key = "mod+q", action = function() self:perform("quit") end },
    } },
    { label = "View", items = {
      { label = "Sidebar", key = "mod+b", checked = function() return self.sidebar_open end,
        action = function() self:perform("toggle_sidebar") end },
      { label = "Theme", items = themes },
    } },
    { label = "Help", items = {
      { label = "About", key = "f1", action = function() self:perform("about") end },
    } },
  }
end

local function draw_sidebar(self, ui, area)
  if not self.sidebar_open or #self.sidebar == 0 then return nil end
  local t = ui.theme
  local left, right = rect.split_x(area, self.sidebar_width, 1)
  ui.backend.set_color(t.color.panel)
  ui.backend.rect("fill", left.x, left.y, left.w, left.h)
  ui.backend.set_color(t.color.line)
  ui.backend.rect("fill", left.x + left.w - t.hairline, left.y, t.hairline, left.h)
  local nav = rect.inset(left, 8)
  local selected = list.widget(ui, {
    id = "desktop:sidebar", rect = nav, items = self.sidebar,
    selected = self.page, row_height = 38, label = "Sections",
    render = function(item, row, index, on)
      local indent = item.icon and 28 or 10
      if item.icon then
        icons.draw(ui, item.icon, rect.new(row.x + 8, row.y + 9, 18, 18),
          on and t.color.accent or t.color.mute)
      end
      text.draw(ui.backend, item.label, row.x + indent, row.y + 4,
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
      if item.hint then
        text.draw(ui.backend, item.hint, row.x + indent, row.y + 21,
          { font = t.font.tiny, color = t.color.faint })
      end
    end,
  })
  if selected and selected ~= self.page then
    self.page = selected
    if self.page_changed then self.page_changed(self, selected) end
  end
  return right
end

--- Draw into a frame the host has already begun, without ending it.
---
--- For a host that owns the begin/end pair -- the plan runner does (`automation.Bot:step` begins,
--- calls `build`, then ends), because it controls time. Ending the frame here too closes one that is
--- about to be built again, which loses the click that just happened: the sidebar has a press it
--- never sees resolved. `draw` is this plus the end, which is the pair a window's loop wants.
---
--- The bridge is polled here rather than in `update` so that one frame polls it exactly once,
--- whichever host owns the frame.
function Desktop:paint()
  local ui = self.ui
  if self.continuous then
    ui:continuous("desktop", type(self.continuous) == "number" and self.continuous or nil)
  end
  if self.bridge then self.bridge.poll() end
  local t = ui.theme
  ui.backend.clear(t.color.bg)
  local root = ui:root()
  local menu_h = self.menu_height
  local menu_rect = rect.new(root.x, root.y, root.w, menu_h)
  if self.chrome then
    ui.backend.set_color(t.color.panel)
    ui.backend.rect("fill", menu_rect.x, menu_rect.y, menu_rect.w, menu_rect.h)
    -- The menus own the left edge. The open file's name is drawn on the right, from the width
    -- the menus actually used, so it cannot overlap them.
    local bar_x = menu_rect.x + t.space.sm
    local _, menu_used = menu.bar(ui, {
      id = "desktop", rect = rect.new(bar_x, menu_rect.y,
        menu_rect.w - (bar_x - menu_rect.x), menu_h),
      items = self:menu_items(),
    })
    local title_left = bar_x + (menu_used or 0) + t.space.md
    local title_right = menu_rect.x + menu_rect.w - t.space.md
    local title_w = math.max(0, title_right - title_left)
    if title_w > 0 and self.title and self.title ~= "" then
      text.draw(ui.backend, text.ellipsize(self.title, t.font.ui, title_w),
        title_left, text.middle(menu_rect.y, menu_rect.h, t.font.ui),
        { font = t.font.ui, color = t.color.accent, align = "right", width = title_w })
    end
    -- The border goes down last so no menu item's fill can ever cover it.
    ui.backend.set_color(t.color.line)
    ui.backend.rect("fill", menu_rect.x, menu_rect.y + menu_rect.h - t.hairline,
      menu_rect.w, t.hairline)
  end

  local y = root.y + menu_h
  if self.toolbar then
    local toolbar = rect.new(root.x, y, root.w, self.toolbar_height)
    ui.backend.set_color(t.color.panel2)
    ui.backend.rect("fill", toolbar.x, toolbar.y, toolbar.w, toolbar.h)
    ui.backend.set_color(t.color.line)
    ui.backend.rect("fill", toolbar.x, toolbar.y + toolbar.h - t.hairline,
      toolbar.w, t.hairline)
    self.toolbar(ui, rect.inset(toolbar, t.space.sm, 0), self)
    y = y + toolbar.h
  end

  local status = rect.new(root.x, root.y + root.h - self.status_height, root.w,
    self.status_height)
  local body_bottom = status.y
  -- An on-screen keyboard is up: the content ends above it, so a field can be seen as it is typed.
  local cover = self.keyboard and ui:keyboard_cover()
  if cover then body_bottom = math.max(y, math.min(body_bottom, cover.y)) end
  local body = rect.new(root.x, y, root.w, body_bottom - y)
  -- A caller-drawn sidebar owns the column and answers what is left. It is asked before the default one so a program
  -- that has its own does not pay for building a row list it will not draw.
  local content
  if type(self.sidebar_view) == "function" then
    content = self.sidebar_view(ui, body, self)
  end
  if content == nil then
    content = self.chrome and draw_sidebar(self, ui, body) or body
  end
  if self.chrome then content = rect.inset(content, t.space.md, t.space.md, t.space.md, t.space.md) end
  if self.build then self.build(ui, content, self) end

  if self.chrome then
    ui.backend.set_color(t.color.panel)
    ui.backend.rect("fill", status.x, status.y, status.w, status.h)
    ui.backend.set_color(t.color.line)
    ui.backend.rect("fill", status.x, status.y, status.w, t.hairline)
    local left, right = nil, nil
    if self.status then
      local status_value = value_of(self.status, self)
      if type(status_value) == "table" then
        left, right = status_value.left, status_value.right
      else
        left = status_value
      end
    end
    left = left or (self.sidebar[self.page] and self.sidebar[self.page].label) or self.title
    text.draw(ui.backend, text.ellipsize(tostring(left), t.font.small,
      math.max(0, status.w - 24)), status.x + t.space.md,
      text.middle(status.y, status.h, t.font.small),
      { font = t.font.small, color = t.color.mute })
    if right then
      text.draw(ui.backend, text.ellipsize(tostring(right), t.font.small,
        math.max(0, status.w - 24)), status.x, status.y + 5,
        { font = t.font.small, color = t.color.faint, align = "right", width = status.w - 12 })
    end
  end

  if self.toast then
    local tone = self.toast.tone
    if type(tone) == "string" then tone = t.color[tone] or t.color.ink end
    -- The text goes to `dialog.toast` only on the frame after `notify`: passed on every frame,
    -- a repeat of the same text would read as the old toast continuing, not a new one.
    dialog.toast(ui, { id = "desktop:toast", text = self.toast.fresh and self.toast.text or nil,
      tone = tone, seconds = self.toast.seconds })
    self.toast.fresh = nil
  end
  -- In open order, from a snapshot: a dialog's on_result may open (or close) dialogs while
  -- this draws, and those take effect from the next frame.
  local order = {}
  for id in pairs(self.dialogs) do order[#order + 1] = id end
  local dialogs = self.dialogs
  table.sort(order, function(a, b) return dialogs[a] < dialogs[b] end)
  local seq = {}
  for index, id in ipairs(order) do seq[index] = dialogs[id] end
  for _, id in ipairs(order) do
    if dialog.is_open(ui, id) then dialog.draw(ui, id) end
  end
  for index, id in ipairs(order) do
    -- A closed one is forgotten, unless it was opened again meanwhile under the same id.
    if dialogs[id] == seq[index] and not dialog.is_open(ui, id) then dialogs[id] = nil end
  end
  if self.keyboard then
    osk.widget(ui, { when = self.keyboard, layout = self.keyboard_layout })
  end
end

--- The window path: `update` (begin), `paint`, end -- one frame, one pair.
function Desktop:draw()
  self:paint()
  self.ui:end_frame()
end

return Desktop
