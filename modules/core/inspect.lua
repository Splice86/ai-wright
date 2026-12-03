-- Seeing the frame from outside: the snapshot, the semantics tree, and a zone lookup.
--
-- These functions are how a test, a screenshot harness or an accessibility bridge asks what
-- the UI *is* without reading pixels. They are separated from `init.lua` because they are
-- read-only views over state the core owns, and because a port's conformance check is one of
-- them: run a frame on two backends, diff `snapshot()`.

local rect = require("modules.core.rect")

local inspect = {}

--: The actions a role implies. A screen reader asks "what can I do here?" and gets a list,
--: not a guess based on the widget's class.
local ROLE_ACTIONS = {
  button = { "press" }, tab = { "press" }, menuitem = { "press" }, link = { "press" },
  checkbox = { "press" }, switch = { "press" }, radio = { "press" }, option = { "press" },
  row = { "press" }, treeitem = { "press" }, columnheader = { "press" },
  combobox = { "press" }, textbox = { "set_value" },
  slider = { "increment", "decrement" }, spinbutton = { "increment", "decrement" },
}

--- Every zone in the last frame, in draw order, with its role, label, value and focus.
--- Tests assert on this instead of on pixels; a port diffs it against the reference build.
function inspect.snapshot(ui)
  local zones = {}
  for _, zone in ipairs(ui.prev_zones) do
    zones[#zones + 1] = {
      id = zone.id,
      role = zone.role,
      label = zone.label,
      rect = rect.copy(zone.rect),
      layer = zone.layer,
      focusable = zone.focusable or false,
      focused = zone.id == ui.focus,
      hovered = zone.id == ui.hover_id,
      value = zone.value,
      disabled = zone.disabled == true,
    }
  end
  local layers = {}
  for index, layer in ipairs(ui.prev_layers) do
    layers[index] = { id = layer.id, rect = rect.copy(layer.rect), capture = layer.capture }
  end
  return {
    frame = ui.frame,
    focus = ui.focus,
    pointer = { x = ui.pointer.x, y = ui.pointer.y },
    zones = zones,
    layers = layers,
  }
end

--- The accessibility shape of the last frame: every zone that says what it is. A screen
--- reader bridge, or a UI test, walks this, not the pixels. `value` is the program's value,
--- never the caret or the scroll offset.
function inspect.semantics(ui, zones)
  local out = {}
  for _, zone in ipairs(zones or ui.prev_zones) do
    if zone.role then
      out[#out + 1] = {
        id = zone.id,
        role = zone.role,
        label = zone.label,
        value = zone.value,
        -- A ranged value's bounds and step (a slider, a stepper), for a reader's Value interface.
        min = zone.min, max = zone.max, step = zone.step,
        rect = rect.copy(zone.rect),
        layer = zone.layer,
        focusable = zone.focusable or false,
        focused = zone.id == ui.focus,
        disabled = zone.disabled == true,
        haspopup = zone.haspopup,
        selected = zone.selected or nil,
        truncated = zone.truncated or nil,
        draggable = zone.draggable or nil,
        -- A zone that offers a context menu: it says so (`context_menu = true`), or it asked
        -- `ui:right_clicked` (or `ui:clicked(id, 2)`) on the frame these zones are from.
        context_menu = zone.context_menu or (ui.context_asked and ui.context_asked[zone.id])
          or (ui.prev_context and ui.prev_context[zone.id]) or nil,
        closes = zone.closes or nil,
        secret = zone.secret or nil,
        accepts_files = zone.accepts_files or nil,
        actions = (function()
          local actions = {}
          if zone.focusable then actions[#actions + 1] = "focus" end
          for _, name in ipairs(zone.actions or ROLE_ACTIONS[zone.role] or {}) do
            actions[#actions + 1] = name
          end
          return actions
        end)(),
      }
    end
  end
  return out
end

--- The current frame's zone, falling back to the previous frame's. Used by tests and by
--- code that needs to anchor a popup to the control it belongs to.
function inspect.find_zone(ui, id)
  for _, zone in ipairs(ui.zones) do
    if zone.id == id then return zone end
  end
  for _, zone in ipairs(ui.prev_zones) do
    if zone.id == id then return zone end
  end
  return nil
end

return inspect
