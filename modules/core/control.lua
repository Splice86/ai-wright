-- AI control state for a window: lock the player out, or warn that input is shared.
--
-- A window can be driven by a person, by an agent, or by both. This module makes that
-- explicit at the input boundary. It wraps `ui:queue_event` and drops events without
-- `source = "agent"` while the window is locked. Automation, accessibility and remote
-- drivers tag their events; host input is untagged and therefore human.
--
--   local control = require("modules.core.control").new({
--     ui = ui,
--     mode = "locked",             -- "locked" | "warn" | "off"
--     label = "AI CONTROL",
--     message = "Chat and tools are driving this window.",
--     gameinput = keys,            -- optional: disables program input while locked
--     on_change = function(mode) program:pause(mode == "locked") end,
--   }):install()
--
-- `warn` lets the person keep working and shows a warning banner. `locked` blocks human
-- input and shows a strong banner. The banner is drawn last through `ui:defer`, so it
-- appears over the whole interface. Agent/accessibility events continue to work.
local rect = require("modules.core.rect")
local text = require("modules.core.text")

local Control = {}
Control.__index = Control

local MODES = { locked = true, warn = true, off = true }

--- opts.ui (required), opts.mode, opts.label, opts.message, opts.dim,
--- opts.gameinput (a GameInput), opts.on_change(mode)
function Control.new(opts)
  opts = opts or {}
  return setmetatable({
    ui = assert(opts.ui, "Control.new needs a ui"),
    mode = MODES[opts.mode or "locked"] and (opts.mode or "locked") or "locked",
    label = opts.label or "AI CONTROL",
    message = opts.message or "This window is being driven by an AI agent.",
    dim = opts.dim ~= false,
    gameinput = opts.gameinput,
    on_change = opts.on_change,
    blocked = 0,
    warned = 0,
    installed = false,
  }, Control)
end

--- Mode queries: `is_active` (locked or warn), `is_locked`, `is_warning`, and `mode_name`
--- ("locked" | "warn" | "off").
function Control:is_active() return self.mode ~= "off" end
function Control:is_locked() return self.mode == "locked" end
function Control:is_warning() return self.mode == "warn" end
function Control:mode_name() return self.mode end

local function apply_gameinput(self)
  if self.gameinput and self.gameinput.set_enabled then
    self.gameinput:set_enabled(not self:is_locked())
  end
end

--- Change mode. Returns the previous mode.
function Control:set_mode(mode)
  assert(MODES[mode], "control mode must be locked, warn or off")
  local previous = self.mode
  if previous == mode then return previous end
  self.mode = mode
  apply_gameinput(self)
  if self.on_change then pcall(self.on_change, mode, previous) end
  self.ui:invalidate()
  return previous
end

--- Shorthands for `set_mode`: `lock` ("locked"), `warn` ("warn"), `unlock` ("off"). Each
--- returns the previous mode.
function Control:lock() return self:set_mode("locked") end
function Control:warn() return self:set_mode("warn") end
function Control:unlock() return self:set_mode("off") end

--- A source is agent input when it names an agent or the system. Host input has no
--- source, which is human input.
function Control:accepts(event)
  if not self:is_active() then return true end
  local source = event and event.source
  return source == "agent" or source == "system"
end

--- Draw the banner. Normally called automatically from the wrapped `ui:end_frame`;
--- call it yourself only if you install the input hook another way.
function Control:draw()
  if not self:is_active() then return end
  local ui = self.ui
  local t = ui.theme
  local root = ui:root()
  local locked = self:is_locked()
  local color = locked and (t.color.bad or t.color.warn or t.color.accent) or (t.color.warn or t.color.accent)
  if self.dim then
    ui.backend.set_color({ 0, 0, 0, locked and 0.28 or 0.12 })
    ui.backend.rect("fill", root.x, root.y, root.w, root.h, 0)
  end
  local label = tostring(self.label) .. (locked and "  —  INPUT LOCKED" or "  —  INPUT SHARED")
  local msg = tostring(self.message or "")
  local font = t.font.small or t.font.body
  local title_w = text.width(font, label)
  local msg_w = text.width(font, msg)
  local width = math.min(root.w - 24, math.max(title_w, msg_w) + t.space.lg * 2)
  local h = text.line_height(font) * (msg ~= "" and 2 or 1) + t.space.sm * 2
  local r = rect.new(math.floor((root.w - width) / 2), t.space.sm, width, h)
  ui.backend.set_color({ 0.03, 0.05, 0.07, 0.94 })
  ui.backend.rect("fill", r.x, r.y, r.w, r.h, t.radius_sm)
  ui.backend.set_color(color)
  ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, t.radius_sm)
  text.draw(ui.backend, label, r.x + t.space.md, r.y + t.space.sm, { font = font, color = color })
  if msg ~= "" then
    text.draw(ui.backend, msg, r.x + t.space.md, r.y + t.space.sm + text.line_height(font),
      { font = font, color = t.color.ink_dim or t.color.ink })
  end
  ui:zone({ id = "control:status", rect = r, role = "status", label = label, value = self.mode })
end

--- Install the input gate and the automatic banner. Safe to call twice.
function Control:install()
  if self.installed then return self end
  local control = self
  local ui = self.ui
  local queue_event = ui.queue_event
  function ui:queue_event(event)
    if control:accepts(event) then return queue_event(self, event) end
    control.blocked = control.blocked + 1
    if control.mode == "warn" then
      control.warned = control.warned + 1
      -- A warning does not block; the person can keep working.
      return queue_event(self, event)
    end
    return false
  end

  local end_frame = ui.end_frame
  function ui:end_frame()
    if control:is_active() then
      self:defer(function() control:draw() end)
    end
    return end_frame(self)
  end
  apply_gameinput(self)
  self.installed = true
  return self
end

return Control
