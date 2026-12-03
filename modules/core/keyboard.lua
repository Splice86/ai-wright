-- Keyboard policy, in one place.
--
-- A control is operable without a pointer if three things are true: Tab reaches it, Enter or
-- Space activates it, and the arrows adjust it. Those are not per-widget opinions; they are
-- the contract a person (and a screen reader) already knows. This module holds the shared
-- verbs so a widget says *what* it is, not *which key* means "open" this week.

local keyboard = {}

--- Enter or Space, only while `id` has focus and the keyboard reaches it (not behind an open
--- menu or dialog). Consumes the key so a shortcut cannot also fire it.
function keyboard.activate(ui, id)
  if not ui:has_keyboard(id) then return false end
  if ui:take_key("enter") then return true end
  if ui:take_key("space") then return true end
  return false
end

--- Enter, Space or Down, only while focused. This is "open the thing" for a combo box, a
--- calendar or a colour popup.
function keyboard.open(ui, id)
  if not ui:has_keyboard(id) then return false end
  if ui:take_key("enter") then return true end
  if ui:take_key("space") then return true end
  if ui:take_key("down") then return true end
  return false
end

--- A consistent focus ring. Widgets with a stronger visual identity can ignore it; the point
--- is that no focusable control is invisible to a keyboard user.
function keyboard.focus_ring(ui, id, r, radius)
  if not ui:is_focused(id) then return false end
  local t = ui.theme
  ui.backend.set_color(t.alpha(t.color.accent, 0.8))
  ui.backend.rect("line", r.x - 2.5, r.y - 2.5, r.w + 5, r.h + 5, radius or t.radius_sm + 2)
  return true
end

--- Move a 1-based selection with the arrows, wrapping. Returns the new index.
function keyboard.cycle(index, count, direction)
  if count <= 0 then return index end
  return ((index - 1 + direction) % count) + 1
end

return keyboard
