-- The key queue: what arrived, what a widget consumed, what is left for accelerators.
--
-- Widgets consume keys while they draw, in draw order. Anything still unclaimed at the end of
-- the frame is offered to the shortcut table. That ordering is the whole policy: a focused
-- field owns "q", and a global "q" shortcut only fires when nothing wanted it.
--
-- A take does not ask where the keyboard is: a popup's owner (a combo box, a date picker)
-- draws on the base frame and still owns the keys of the popup it opened. A focused widget
-- asks `ui:has_keyboard(id)` instead of `ui:is_focused(id)` before it takes anything, so
-- one behind an open menu or dialog cannot swallow what was typed into it.

local input = require("modules.core.input")

local keys = {}

function keys.push(ui, event)
  ui.queue:push(event)
  return ui
end

function keys.push_all(ui, events)
  for _, event in ipairs(events or {}) do ui.queue:push(event) end
  return ui
end

--- Consume the first event matching a key name, a binding, or a predicate.
--- `peek` looks without consuming.
function keys.take(ui, matcher, peek)
  for index, event in ipairs(ui.pending_keys) do
    local hit
    if type(matcher) == "function" then
      hit = matcher(event)
    elseif type(matcher) == "table" then
      hit = input.matches(matcher, event.key, event.mods, ui.mod_key)
    else
      hit = event.key == input.key_name(matcher)
    end
    if hit then
      if not peek then table.remove(ui.pending_keys, index) end
      return event
    end
  end
  return nil
end

function keys.text(ui)
  if #ui.pending_text == 0 then return nil end
  return table.remove(ui.pending_text, 1)
end

function keys.has(ui, matcher)
  return keys.take(ui, matcher, true) ~= nil
end

return keys
