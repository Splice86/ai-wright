-- An in-window file dialog, because a desktop program cannot ship without one.
--
-- The host lists directories (`backend.list_directory`); the toolkit owns the navigation,
-- selection, keyboard and layout. A native dialog is preferable when a platform offers one,
-- and that is a capability, not a rewrite: this is the portable fallback and the thing an
-- automation plan can actually drive.
--
--   filedialog.open(ui, "open", {
--     mode = "open",                       -- "open" | "save" | "directory"
--     path = os.getenv("HOME"),
--     filter = function(name) return name:match("%.lua$") end,
--     on_result = function(result) ... end,
--   })
--   -- every frame:
--   local result = filedialog.draw(ui, "open")
--
-- A result is `{ path, name, cancelled, reason }`. Escape and a click outside cancel.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local icons = require("modules.core.icons")
local Guard = require("modules.core.guard")

local filedialog = {}

local function state_of(ui, id)
  return ui:state("filedialog:" .. tostring(id))
end

local function join(path, name)
  if path:sub(-1) == "/" then return path .. name end
  return path .. "/" .. name
end

local function parent(path)
  local trimmed = path:gsub("/+$", "")
  if trimmed == "" or trimmed == "/" then return "/" end
  local up = trimmed:match("^(.*)/[^/]+$")
  if not up or up == "" then return "/" end
  return up
end

local function sort_names(names)
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

local function navigate(ui, state, path)
  local backend = ui.backend
  if not backend.list_directory then
    state.error = "This host cannot list folders."
    return
  end
  local listing = backend.list_directory(path)
  if not listing then
    state.error = "Cannot read " .. tostring(path)
    return
  end
  state.path = listing.path or path
  state.entries = {}
  for _, name in ipairs(sort_names(listing.dirs or {})) do
    state.entries[#state.entries + 1] = { name = name, dir = true, path = join(state.path, name) }
  end
  local files = {}
  for _, name in ipairs(listing.files or {}) do
    if not state.spec.filter or state.spec.filter(name) then files[#files + 1] = name end
  end
  for _, name in ipairs(sort_names(files)) do
    state.entries[#state.entries + 1] = { name = name, dir = false, path = join(state.path, name) }
  end
  state.selected = nil
  state.error = nil
  -- Navigation is a new page. A click from the previous page must not pair with a click on
  -- the same row index in this one and open a folder nobody double-clicked.
  --
  -- The list's scroll and cursor are kept under `list_id`, so without resetting them the
  -- folder you just entered opens scrolled to wherever the folder you left was -- a list that
  -- looks wheeled-down for no reason, and a cursor pointing at a row that no longer means the
  -- same thing. A new page starts at the top, with no remembered row.
  if state.list_id then
    local list_state = ui:state(state.list_id)
    list_state.activation_click = nil
    list_state.cursor = nil
    list_state.scroll = nil
  end
end

local function finish(ui, id, state, result)
  if state.finished then return end
  state.finished = true
  state.spec = nil
  state.result = result
  if state.on_result then state.on_result(result) end
end

function filedialog.open(ui, id, spec)
  local state = state_of(ui, id)
  ui:invalidate()
  state.spec = spec or {}
  state.on_result = state.spec.on_result
  -- A host with a native dialog should be allowed to use it. The in-window browser is the
  -- portable fallback and the one automation can drive, so `native` is opt-in. The native dialog
  -- blocks until the person answers, so the dev layer's hang checks stand down for it (`Guard.blocking`).
  if state.spec.native and ui.backend.native_file_dialog then
    local path = Guard.blocking(ui.backend.native_file_dialog, {
      mode = state.spec.mode or "open",
      path = state.spec.path,
      title = state.spec.title,
      filter = state.spec.filter_name,
    })
    state.spec = nil
    state.result = path and { path = path, cancelled = false } or { cancelled = true }
    if state.on_result then state.on_result(state.result) end
    return state
  end
  state.list_id = "fd:" .. tostring(id) .. ":list"
  state.mode = state.spec.mode or "open"
  state.name = state.spec.name or ""
  state.result = nil
  state.finished = false
  state.opened = true
  state.selected = nil
  navigate(ui, state, state.spec.path or os.getenv("HOME") or "/")
  return state
end

function filedialog.is_open(ui, id)
  return state_of(ui, id).spec ~= nil
end

--- Re-read the current folder (or `path`) and optionally select one entry by name. An action
--- row calls this after creating, trashing or initialising a folder.
function filedialog.refresh(ui, id, path, select_name)
  local state = state_of(ui, id)
  if not state.spec then return false end
  navigate(ui, state, path or state.path)
  if select_name then
    for index, entry in ipairs(state.entries or {}) do
      if entry.name == select_name then
        state.selected = index
        break
      end
    end
  end
  return true
end

function filedialog.close(ui, id, result)
  local state = state_of(ui, id)
  if state.spec then finish(ui, id, state, result or { cancelled = true }) end
end

local function chosen_path(state)
  if state.mode == "directory" then return state.path end
  if state.mode == "save" then
    if state.name == "" then return nil end
    return join(state.path, state.name)
  end
  local entry = state.selected and state.entries and state.entries[state.selected]
  if entry and not entry.dir then return entry.path end
  return nil
end

--- Draw the dialog if it is open. Returns its result on the frame it closes.
function filedialog.draw(ui, id)
  local state = state_of(ui, id)
  if state.result then
    local result = state.result
    state.result = nil
    return result
  end
  local spec = state.spec
  if not spec then return nil end

  local t = ui.theme
  local pad = t.space.lg
  local width = math.min(spec.width or 620, ui.width - t.space.xl * 2)
  local height = math.min(spec.height or 470, ui.height - t.space.xl * 2)
  local panel = rect.align(ui:root(), width, height, 0.5, 0.5)
  local list_id = "fd:" .. tostring(id) .. ":list"

  ui.backend.set_color(t.color.overlay)
  ui.backend.rect("fill", 0, 0, ui.width, ui.height)

  ui:begin_layer({
    id = "filedialog:" .. tostring(id),
    rect = panel,
    capture = true,
    modal = true,
    keyboard = true,
    dismiss = function(reason)
      finish(ui, id, state, { cancelled = true, reason = reason, path = state.path })
    end,
  })

  widgets.fill(ui, rect.new(panel.x + 2, panel.y + 4, panel.w, panel.h), t.alpha(t.color.shadow, 0.5),
    t.radius + 2)
  widgets.fill(ui, panel, t.color.panel, t.radius + 2)
  widgets.stroke(ui, panel, t.color.line_strong, t.radius + 2)

  local title = spec.title or (state.mode == "save" and "Save file"
    or state.mode == "directory" and "Choose a folder" or "Open file")
  text.draw(ui.backend, title, panel.x + pad, panel.y + pad,
    { font = t.font.title, color = t.color.ink })

  local row_y = panel.y + pad + text.line_height(t.font.title) + t.space.sm
  local up_id = "fd:" .. tostring(id) .. ":up"
  -- Sized from the theme, so the button is a target at every scale; the path follows it.
  local up_w = t.control + t.space.xs
  if icons.button(ui, { id = up_id, rect = rect.new(panel.x + pad, row_y, up_w, t.control),
    icon = "chevron-up", label = "Parent folder" }) then
    navigate(ui, state, parent(state.path))
  end
  text.draw(ui.backend, state.path, panel.x + pad + up_w + t.space.sm, text.middle(row_y, t.control, t.font.body), {
    font = t.font.body, color = t.color.mute,
  })

  local actions = spec.actions or {}
  local action_h = #actions > 0 and (t.control + t.space.sm) or 0
  local save_h = state.mode == "save" and (t.control + t.space.sm) or 0
  local error_h = state.error and (text.line_height(t.font.small) + t.space.xs) or 0
  local button_y = panel.y + panel.h - pad - t.control
  local action_y = button_y - action_h
  local save_y = (action_h > 0 and action_y or button_y) - save_h
  local list_bottom = (save_h > 0 and save_y or action_y or button_y) - error_h - t.space.sm
  local list_rect = rect.new(panel.x + pad, row_y + t.control + t.space.sm,
    panel.w - pad * 2, list_bottom - (row_y + t.control + t.space.sm))

  -- A file list is a well, not a page: give it a frame so the rows read as a bounded area and
  -- the border survives the selected/hover row fills.
  ui.backend.set_color(t.color.sunk)
  ui.backend.rect("fill", list_rect.x, list_rect.y, list_rect.w, list_rect.h, t.radius_sm)
  local selected, activated = list.widget(ui, {
    id = list_id, rect = list_rect, items = state.entries or {},
    selected = state.selected, row_height = t.row, label_of = function(item) return item.name end,
    empty = { text = "This folder is empty", hint = "Use the up arrow to go back" },
    render = function(item, row, index, on)
      icons.draw(ui, item.dir and "folder" or "file",
        rect.new(row.x + t.space.xs, row.y + 3, 20, 20), on and t.color.accent or t.color.mute)
      text.draw(ui.backend, item.name, row.x + 30,
        text.middle(row.y, row.h, t.font.body),
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
    end,
  })
  ui.backend.set_color(t.color.line)
  ui.backend.rect("line", list_rect.x + 0.5, list_rect.y + 0.5,
    list_rect.w - 1, list_rect.h - 1, t.radius_sm)
  state.selected = selected

  local entry = selected and state.entries[selected]
  if activated and entry then
    if entry.dir then
      navigate(ui, state, entry.path)
    elseif state.mode == "open" then
      finish(ui, id, state, { path = entry.path, name = entry.name, cancelled = false })
    elseif state.mode == "save" then
      state.name = entry.name
      ui:focus_on("fd:" .. tostring(id) .. ":name")
    end
  end

  if state.mode == "save" then
    local name_id = "fd:" .. tostring(id) .. ":name"
    local name_rect = rect.new(panel.x + pad, save_y,
      panel.w - pad * 2 - 220, t.control)
    state.name = (field.widget(ui, {
      id = name_id, rect = name_rect, value = state.name, placeholder = "filename",
    }))
    text.draw(ui.backend, state.path, name_rect.x + name_rect.w + t.space.sm,
      text.middle(name_rect.y, name_rect.h, t.font.small),
      { font = t.font.small, color = t.color.faint })
  end

  if state.error then
    text.draw(ui.backend, state.error, panel.x + pad, list_bottom + 2,
      { font = t.font.small, color = t.color.bad })
  end

  local action_ctx = { path = state.path, selected = entry, entries = state.entries }
  local action_x = panel.x + pad
  for index, action in ipairs(actions) do
    local enabled = action.enabled
    if type(enabled) == "function" then enabled = enabled(action_ctx) end
    local label = action.label or action.id or ("Action " .. index)
    local width = math.max(112, t.font.body:getWidth(label) + t.space.lg * 2)
    local action_id = "fd:" .. tostring(id) .. ":action:" .. tostring(action.id or index)
    if widgets.button(ui, {
      id = action_id, rect = rect.new(action_x, action_y, width, t.control),
      label = label, kind = action.kind, enabled = enabled ~= false,
    }) then
      if action.run then action.run(action_ctx) end
    end
    action_x = action_x + width + t.space.sm
  end

  local chosen = chosen_path(state)
  local show_ok = spec.ok ~= false
  local ok_enabled = spec.ok_enabled
  if type(ok_enabled) == "function" then ok_enabled = ok_enabled(action_ctx) end
  if ok_enabled == nil then ok_enabled = true end
  local ok_id = "fd:" .. tostring(id) .. ":ok"
  local cancel_id = "fd:" .. tostring(id) .. ":cancel"
  local ok_width = 110
  -- When the caller hides OK (a chooser whose decision lives in action buttons), Cancel takes
  -- the right-hand slot by itself; otherwise Cancel sits left of OK as it always did.
  local cancel_x = show_ok and (panel.x + panel.w - pad - ok_width * 2 - t.space.sm)
    or (panel.x + panel.w - pad - ok_width)
  if widgets.button(ui, { id = cancel_id,
    rect = rect.new(cancel_x, button_y, ok_width, t.control),
    label = "Cancel", closes = true }) then
    finish(ui, id, state, { cancelled = true, path = chosen or state.path })
  end
  if show_ok then
    if widgets.button(ui, { id = ok_id,
      rect = rect.new(panel.x + panel.w - pad - ok_width, button_y, ok_width, t.control),
      label = spec.ok_label or (state.mode == "save" and "Save" or "Choose"), kind = "primary",
      enabled = ok_enabled ~= false and chosen ~= nil }) then
      finish(ui, id, state, { path = chosen, name = state.name, cancelled = false })
    end
  end

  if state.opened then
    state.opened = false
    ui:focus_on(list_id)
  end

  ui:end_layer()
  if state.result then
    local result = state.result
    state.result = nil
    return result
  end
  return nil
end

return filedialog
