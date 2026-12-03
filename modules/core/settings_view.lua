-- The settings screen, drawn from a `modules.core.settings` schema.
--
--   local SettingsView = require("modules.core.settings_view")
--   local view = SettingsView.new({ settings = settings, input = keys })     -- keys: a GameInput, optional
--   -- each frame, between ui:begin_frame and ui:end_frame
--   view:draw(ui, rect)
--
--   function love.keypressed(key)
--     if view:keypressed(key) then return end          -- a key is being captured for a rebind
--     ...
--   end
--
-- A number is a slider, a boolean a switch, a choice a combo box. With `input`, a
-- "controls" section lists each action and its first key; pressing the row's button and
-- then a key rebinds it (Escape cancels). Every change goes through `settings:set` or
-- `input:bind` and is saved by `opts.on_changed`, if given.
--
-- Control ids are `settings:<setting id>`, `settings:bind:<action>` and `settings:reset`,
-- so a plan or a headless suite drives the screen.
--
-- Boundaries: presentation only. It owns which rebind is waiting for a key and nothing
-- else; values live in `settings`, bindings in the `GameInput`.
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")
local select = require("modules.core.select")

local View = {}
View.__index = View

--- opts.settings (required), opts.input (a `modules.core.gameinput`, to offer rebinding),
--- opts.on_changed(): called after any change (save here), opts.title_of(section) -> text
function View.new(opts)
  assert(type(opts) == "table" and opts.settings, "SettingsView.new needs opts.settings")
  return setmetatable({ settings = opts.settings, input = opts.input, on_changed = opts.on_changed,
    title_of = opts.title_of, capturing = nil }, View)
end

local function changed(self)
  if self.on_changed then self.on_changed() end
end

--- The action waiting for a key, or nil.
function View:waiting() return self.capturing end

--- Offer a key press. Returns true when it was taken for a rebind (or to cancel one).
function View:keypressed(key)
  if not self.capturing then return false end
  local action = self.capturing
  self.capturing = nil
  if key ~= "escape" then
    local binding = self.input:binding(action)
    self.input:bind(action, key, { context = binding and binding.context, help = binding and binding.help })
    changed(self)
  end
  return true
end

local function title(self, section)
  if self.title_of then return self.title_of(section) end
  return section:sub(1, 1):upper() .. section:sub(2)
end

--- Draw the screen into `area`. Returns the height it needs: when that is more than
--- `area.h`, draw it inside a scroll area (`modules.core.scroll`) or give it more room.
function View:draw(ui, area)
  local t = ui.theme
  local row, gap = t.control, t.space.sm
  local label_w = math.floor(area.w * 0.4)
  local y = area.y
  local settings = self.settings

  for _, section in ipairs(settings:sections()) do
    widgets.heading(ui, { rect = rect.new(area.x, y, area.w, row), text = title(self, section) })
    y = y + row
    for _, spec in ipairs(settings:in_section(section)) do
      local id = "settings:" .. spec.id
      widgets.label(ui, { rect = rect.new(area.x, y + (row - t.row) / 2, label_w - gap, t.row), text = spec.label or spec.id })
      local control = rect.new(area.x + label_w, y, area.w - label_w, row)
      local value, new_value = settings:get(spec.id), nil
      if spec.type == "number" then
        new_value = widgets.slider(ui, { id = id, rect = control, value = value, min = spec.min or 0, max = spec.max or 1,
          step = spec.step, zone_label = spec.label or spec.id })
      elseif spec.type == "boolean" then
        new_value = widgets.toggle(ui, { id = id, rect = rect.new(control.x, control.y, math.min(control.w, 64), row),
          value = value, zone_label = spec.label or spec.id })
      elseif spec.type == "choice" then
        local options = {}
        for index, option in ipairs(spec.options) do
          options[index] = type(option) == "table" and option or { value = option, label = tostring(option) }
        end
        new_value = select.widget(ui, { id = id, rect = control, value = value, options = options, label = spec.label or spec.id })
      else
        widgets.label(ui, { id = id, zone = true, rect = control, text = tostring(value) })
      end
      if new_value ~= nil and new_value ~= value and settings:set(spec.id, new_value) then changed(self) end
      y = y + row + gap
    end
    y = y + gap
  end

  if self.input then
    widgets.heading(ui, { rect = rect.new(area.x, y, area.w, row), text = title(self, "controls") })
    y = y + row
    local actions = {}
    for action in pairs(self.input.bindings) do actions[#actions + 1] = action end
    table.sort(actions)
    for _, action in ipairs(actions) do
      local binding = self.input.bindings[action]
      local waiting = self.capturing == action
      widgets.label(ui, { rect = rect.new(area.x, y + (row - t.row) / 2, label_w - gap, t.row), text = binding.help or action })
      if widgets.button(ui, { id = "settings:bind:" .. action, rect = rect.new(area.x + label_w, y, area.w - label_w, row),
        label = waiting and "Press a key (Esc cancels)" or table.concat(binding.key_texts or {}, ", "),
        kind = waiting and "primary" or "default" }) then
        self.capturing = waiting and nil or action
      end
      y = y + row + gap
    end
    y = y + gap
  end

  local reset_w = widgets.button_width(ui, "Reset to defaults")
  if widgets.button(ui, { id = "settings:reset", rect = rect.new(area.x, y, reset_w, row), label = "Reset to defaults", kind = "ghost" }) then
    settings:reset()
    changed(self)
  end
  return y + row - area.y
end

return View
