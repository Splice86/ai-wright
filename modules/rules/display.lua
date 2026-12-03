-- Display: what flows show, kept apart from how it is drawn. Named slots (a text, an image,
-- a status) that a widget draws, notifications waiting to be shown as toasts, and a short
-- log. The ui.* actions of `modules.rules.library` write here; `modules.rules.ui.flows`
-- draws it.
--
--   local display = Display.new()
--   display:set("site", { text = "Yes, a red car.", status = "done" }, now)
--   display:get("site")                 -- { text, image?, status, at, seq }
--   display:notify("Done", { level = "info" }, now)
--   display:latest_toast()                  -- { seq, text, level, seconds, at }
--
-- Boundaries: pure Lua, no love.*. Presentation state, not program rules: an image here is
-- whatever the camera step returned (an ImageData), drawn by the widget.
local Display = {}
Display.__index = Display

--- opts.log (entries kept, default 50), opts.toasts (default 20)
function Display.new(opts)
  opts = opts or {}
  return setmetatable({ slots = {}, toasts = {}, logs = {}, seq = 0,
    log_capacity = opts.log or 50, toast_capacity = opts.toasts or 20 }, Display)
end

local function bump(self)
  self.seq = self.seq + 1
  return self.seq
end

--- Merge fields (text, image, status, error, run, ...) into a slot. `false` clears a field.
function Display:set(slot, fields, now)
  local entry = self.slots[slot] or {}
  for key, value in pairs(fields or {}) do
    if value == false then entry[key] = nil else entry[key] = value end
  end
  entry.at = now or entry.at
  entry.seq = bump(self)
  self.slots[slot] = entry
  return entry
end

function Display:get(slot) return self.slots[slot] end

function Display:clear(slot)
  self.slots[slot] = nil
  bump(self)
end

--- Queue a notification. opts.level ("info" | "good" | "warn" | "bad"), opts.seconds.
function Display:notify(text, opts, now)
  opts = opts or {}
  local toast = { seq = bump(self), text = tostring(text), level = opts.level or "info", seconds = opts.seconds, at = now }
  self.toasts[#self.toasts + 1] = toast
  if #self.toasts > self.toast_capacity then table.remove(self.toasts, 1) end
  return toast
end

--- The newest notification, or nil.
function Display:latest_toast() return self.toasts[#self.toasts] end

function Display:log(level, text, now)
  self.logs[#self.logs + 1] = { seq = bump(self), level = level or "info", text = tostring(text), at = now }
  if #self.logs > self.log_capacity then table.remove(self.logs, 1) end
end

return Display
