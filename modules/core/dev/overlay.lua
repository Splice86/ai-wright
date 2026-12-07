-- The dev panel: what the ` key opens.
--
-- It pauses the program and shows three things: where the program is (paused or running, frame,
-- tick), a log of what has happened (commands, events, errors, reloads, tests, and what the
-- agent did through its tools), and a few actions. The one that matters most is PIN: it
-- captures the moment the human paused on (the frame without this panel, the state, their
-- last actions, an optional note) so the agent working in a terminal beside the program can be
-- told "look at what I pinned" and see exactly that.
--
-- It is not a chat. The agent lives in a real terminal with the tool of the human's choice
-- and reaches the program through the MCP tools; this panel is the human's side of the same
-- program: pause, look, pin, step, reload, test.
--
-- It owns its own Ui, so a program that does not use ai-wright widgets can still open it. While
-- it is open it captures input. It talks to nothing itself: it calls the callbacks that
-- dev/init.lua supplies and draws the records it is handed.
local Ui = require("modules.core")
local theme = require("modules.core.theme")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")
local select = require("modules.core.select")

local Overlay = {}
Overlay.__index = Overlay

local function event_key(backend, key, repeatp)
  if backend.key_event then return backend.key_event(key, repeatp) end
  return { type = "key", key = key, repeatp = repeatp, mods = backend.mods and backend.mods() or {} }
end

local function event_pointer(backend, kind, x, y, button)
  if backend.pointer_event then return backend.pointer_event(kind, x, y, button) end
  return { type = kind, x = x, y = y, button = button }
end

local function event_wheel(backend, x, y, dx, dy)
  if x == nil and backend.mouse_position then x, y = backend.mouse_position() end
  return { type = "wheel", x = x or 0, y = y or 0, dx = dx or 0, dy = dy or 0 }
end

--- What each log filter shows. A record is a ledger record: { level, kind, event, data }.
Overlay.FILTERS = {
  { value = "all", label = "Everything" },
  { value = "problems", label = "Errors and warnings" },
  { value = "agent", label = "What the agent did" },
  { value = "program", label = "Commands and events" },
  { value = "dev", label = "Pins, reloads, tests" },
}

local AGENT_KINDS = { tool_request = true, tool_response = true, agent = true }
local PROGRAM_KINDS = { command = true, event = true }
local DEV_KINDS = { pin = true, reload = true, test = true, screenshot = true, ui = true, session = true }

--- Does a ledger record belong under a log filter ("problems", "agent", "program", "dev", or anything else for all)?
function Overlay.matches(filter, record)
  if filter == "game" then filter = "program" end  -- the deprecated name of the filter "program"
  if filter == "problems" then return record.level == "error" or record.level == "warn" end
  -- The bridge logs a tool call with the level as the kind and the call as the event.
  if filter == "agent" then return AGENT_KINDS[record.kind] or AGENT_KINDS[record.event] or false end
  if filter == "program" then return PROGRAM_KINDS[record.kind] or false end
  if filter == "dev" then return DEV_KINDS[record.kind] or false end
  return true
end

local function brief(value, depth)
  local kind = type(value)
  if kind == "string" then return value end
  if kind ~= "table" then return tostring(value) end
  if (depth or 0) >= 2 then return "{...}" end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for index, key in ipairs(keys) do
    if index > 6 then parts[#parts + 1] = "..." break end
    parts[#parts + 1] = tostring(key) .. "=" .. brief(value[key], (depth or 0) + 1)
  end
  return table.concat(parts, " ")
end

--- One log line for a ledger record: the time of day, what it was, and its data in brief.
function Overlay.line(record)
  local time = type(record.ts) == "string" and record.ts:match("T(%d%d:%d%d:%d%d)") or ""
  local what = tostring(record.kind or "?")
  if record.event and record.event ~= record.kind then what = what .. " " .. tostring(record.event) end
  local detail = brief(record.data or {})
  return (time ~= "" and (time .. "  ") or "") .. what .. (detail ~= "" and ("  " .. detail) or "")
end

--- opts.backend (required), opts.title,
--- opts.on_action(name, value): "open", "close", "pin" (value: the note), "step",
---   "reload", "test",
--- opts.records(limit) -> ledger records, oldest first,
--- opts.status() -> { paused, frame, tick, scene, pins, last_pin, can_step, can_reload }
function Overlay.new(opts)
  opts = opts or {}
  local backend = assert(opts.backend, "Overlay.new needs a backend")
  local built_theme = opts.theme or theme.build({
    backend = backend, palette = opts.palette or "dark", scale = opts.scale or 1, font = opts.font,
  })
  local self = setmetatable({
    backend = backend,
    theme = built_theme,
    title = opts.title or "Program",
    on_action = opts.on_action,
    records = opts.records or function() return {} end,
    status_fn = opts.status or function() return {} end,
    -- No fixed size: the panel's surface is the window, whatever size that is.
    ui = Ui.new({ backend = backend, theme = built_theme }),
    open = false,
    note = "",
    filter = "all",
    message = "",
    selected = nil,
  }, Overlay)
  self.ui:shortcut("`", function() self:toggle() end)
  return self
end

--- Is the panel showing?
function Overlay:is_open() return self.open end

--- A line for the human, shown under the buttons until the next one replaces it.
function Overlay:say(message)
  self.message = tostring(message or "")
end

--- Open the panel if it is shut, shut it if it is open.
function Overlay:toggle()
  if self.open then self:close() else self:open_panel() end
end

--- Open the panel. The program is paused while it is open.
function Overlay:open_panel()
  self.open = true
  self.ui:focus_on("dev:note")
  if self.on_action then self.on_action("open") end
end

--- Shut the panel and let the program run.
function Overlay:close()
  self.open = false
  if self.on_action then self.on_action("close") end
end

--- Pin the current moment with whatever is in the note field, and clear the field.
function Overlay:pin()
  local note = (self.note or ""):gsub("^%s+", ""):gsub("%s+$", "")
  self.note = ""
  if self.on_action then self.on_action("pin", note) end
end

--- Show the error screen (`info = { summary, hang }`), or take it away (nil). While it shows, the program
--- is not running: the screen says so in plain words, and R asks to continue (the "resume" action).
function Overlay:set_error(info)
  self.error = info
end

--- LÖVE callbacks. While the panel is open it takes the event and returns true; shut, only its own key (`) is taken
--- (and R, on the error screen).
function Overlay:keypressed(key, scancode, isrepeat)
  if not self.open then
    if key == "`" or key == "~" then self:toggle() return true end
    if self.error and key == "r" and not isrepeat then
      if self.on_action then self.on_action("resume") end
      return true
    end
    return false
  end
  if key == "escape" or key == "`" or key == "~" then self:close() return true end
  self.ui:queue_event(event_key(self.backend, key, isrepeat))
  return true
end

--- A key came up. Taken (true) only while the panel is open, as with all of these.
function Overlay:keyreleased(key)
  if not self.open then return false end
  self.ui:queue_event(event_key(self.backend, key, false))
  return true
end

--- Typed text, for the note field.
function Overlay:textinput(value)
  -- LÖVE emits a textinput event after the keypress that opened or closed the panel. The
  -- toggle key is never text: consume it so it cannot be typed into the note (or leak into
  -- the program when the panel closes).
  if value == "`" or value == "~" then return true end
  if not self.open then return false end
  self.ui:queue_event({ type = "text", text = value })
  return true
end

--- The mouse moved.
function Overlay:mousemoved(x, y, dx, dy)
  if not self.open then return false end
  self.ui:queue_event(event_pointer(self.backend, "pointer_move", x, y))
  return true
end

--- A mouse button went down.
function Overlay:mousepressed(x, y, button)
  if not self.open then return false end
  self.ui:queue_event(event_pointer(self.backend, "pointer_down", x, y, button))
  return true
end

--- A mouse button came up.
function Overlay:mousereleased(x, y, button)
  if not self.open then return false end
  self.ui:queue_event(event_pointer(self.backend, "pointer_up", x, y, button))
  return true
end

--- The wheel turned: scrolls the log.
function Overlay:wheelmoved(dx, dy, x, y)
  if not self.open then return false end
  self.ui:queue_event(event_wheel(self.backend, x, y, dx, dy))
  return true
end

--- The window changed size: the panel lays itself out again.
function Overlay:resize(w, h)
  if not self.open then return false end
  self.ui:queue_event({ type = "resize", width = w, height = h })
  return true
end

--- Once a frame: the panel's own animation and the log's refresh.
function Overlay:update(dt)
  if not self.open and not self.error then return end
  self.ui:begin_frame(math.min(dt or 0, 0.1))
end

--- The error screen: what the human sees while the program is stopped by an error. No traceback: the
--- agent has it. It is drawn in place of the program; the panel still opens over it.
function Overlay:draw_error()
  local t, ui = self.theme, self.ui
  local root = ui:root()
  self.backend.set_color(t.color.bg)
  self.backend.rect("fill", root.x, root.y, root.w, root.h, 0)
  local lines = {
    { id = "dev:error:title", text = self.error.hang and "The program stopped responding. The AI has the details."
      or "The program hit an error. The AI has the details.", font = t.font.title or t.font.body, color = t.color.ink },
    { id = "dev:error:summary", text = tostring(self.error.summary or ""), font = t.font.body, color = t.color.ink_dim },
    { id = "dev:error:next", text = "Tell the AI what you were doing; the program carries on when it is fixed. "
      .. "Press R to try again, ` for the dev panel.", font = t.font.small, color = t.color.ink_dim },
  }
  local width = math.min(760, math.max(200, root.w - t.space.lg * 2))
  local height = #lines * (t.row + t.space.sm)
  local x, y = math.floor((root.w - width) / 2), math.floor((root.h - height) / 2)
  for _, line in ipairs(lines) do
    widgets.label(ui, { id = line.id, zone = true, rect = rect.new(x, y, width, t.row),
      text = text.ellipsize(line.text, line.font, width), color = line.color, font = line.font })
    y = y + t.row + t.space.sm
  end
end

--- The records the current filter lets through, newest last.
function Overlay:visible_records(limit)
  local out = {}
  for _, record in ipairs(self.records(limit or 400)) do
    if Overlay.matches(self.filter, record) then out[#out + 1] = record end
  end
  return out
end

--- Draw the panel over the program, when it is open (and the error screen, while there is one).
function Overlay:draw()
  if not self.open then
    if self.error then
      self:draw_error()
      self.ui:end_frame()
    end
    return
  end
  if self.error then self:draw_error() end
  local t = self.theme
  local ui = self.ui
  local root = ui:root()
  self.backend.set_color({ 0, 0, 0, 0.58 })
  self.backend.rect("fill", root.x, root.y, root.w, root.h, 0)

  local width = math.min(920, math.max(480, root.w - 48))
  local height = math.min(640, math.max(320, root.h - 48))
  local panel_rect = rect.new(math.floor((root.w - width) / 2), math.floor((root.h - height) / 2), width, height)
  ui:begin_layer({ id = "dev", rect = panel_rect, capture = true, modal = true, keyboard = true,
    dismiss = function() self:close() end })

  local status = self.status_fn() or {}
  local right = (status.broken and "STOPPED BY AN ERROR" or status.paused and "PAUSED" or "RUNNING")
    .. "  /  frame " .. tostring(status.frame or 0) .. "  /  tick " .. tostring(status.tick or 0)
  if status.scene then right = right .. "  /  " .. tostring(status.scene) end
  local body = widgets.panel(ui, { rect = panel_rect, title = "DEV  /  " .. tostring(self.title), right = right })

  local gap, row = t.space.sm, t.control
  local y = body.y

  -- The note and the pin: what the human sends to the agent.
  local pin_w = widgets.button_width(ui, "PIN")
  local note, _, submitted = field.widget(ui, {
    id = "dev:note", rect = rect.new(body.x, y, body.w - pin_w - gap, row), value = self.note,
    zone_label = "Note for the agent", placeholder = "A note for the agent (optional), then PIN. Enter pins.",
  })
  self.note = note or self.note
  local pin_pressed = widgets.button(ui, { id = "dev:pin", rect = rect.new(body.x + body.w - pin_w, y, pin_w, row),
    label = "PIN", kind = "primary" })
  if pin_pressed or submitted then self:pin() end
  y = y + row + gap

  -- The actions.
  local buttons = {
    { id = "resume", label = status.paused and "RESUME" or "CLOSE" },
    { id = "step", label = "STEP", enabled = status.can_step ~= false },
    { id = "reload", label = "RELOAD", enabled = status.can_reload ~= false },
    { id = "test", label = "TEST" },
  }
  local button_w = math.floor((body.w * 0.6 - gap * (#buttons - 1)) / #buttons)
  local x = body.x
  for _, item in ipairs(buttons) do
    if widgets.button(ui, { id = "dev:" .. item.id, rect = rect.new(x, y, button_w, row), label = item.label,
      kind = "ghost", enabled = item.enabled, closes = item.id == "resume" or nil }) then
      if item.id == "resume" then self:close()
      elseif self.on_action then self.on_action(item.id) end
    end
    x = x + button_w + gap
  end
  self.filter = select.widget(ui, { id = "dev:filter", rect = rect.new(x, y, body.x + body.w - x, row),
    value = self.filter, options = Overlay.FILTERS, label = "Log filter" })
  y = y + row + gap

  -- One line of feedback: what the last action did, and where the last pin went.
  local feedback = self.message
  if feedback == "" and status.last_pin then feedback = "Last pin: " .. tostring(status.last_pin) end
  widgets.label(ui, { id = "dev:message", zone = true, rect = rect.new(body.x, y, body.w, t.row),
    text = feedback, color = t.color.ink_dim, font = t.font.small })
  y = y + t.row + gap

  -- The log: newest at the bottom, where the eye lands.
  local records = self:visible_records()
  local log_rect = rect.new(body.x, y, body.w, math.max(t.row * 2, body.y + body.h - y))
  local selected = self.selected
  if selected == nil or selected > #records then selected = #records > 0 and #records or nil end
  local picked = list.widget(ui, {
    id = "dev:log", rect = log_rect, items = records, selected = selected, row_height = t.row,
    label = "Log", label_of = function(record) return Overlay.line(record) end,
    empty = { text = "Nothing logged yet", hint = "Commands, events, errors and the agent's tool calls appear here" },
    render = function(record, row_rect)
      local color = record.level == "error" and t.color.bad or record.level == "warn" and t.color.warn or t.color.ink_dim
      text.draw(ui.backend, text.ellipsize(Overlay.line(record), t.font.small, row_rect.w - t.space.sm * 2),
        row_rect.x + t.space.sm, row_rect.y + (row_rect.h - text.line_height(t.font.small)) / 2,
        { font = t.font.small, color = color })
    end,
  })
  if picked ~= selected then self.selected = picked end

  ui:end_layer()
  ui:end_frame()
end

return Overlay
