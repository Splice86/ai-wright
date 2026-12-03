-- Drag and drop: a payload, a ghost, and a target that says whether it accepts.
--
-- The source widget starts the drag once the pointer has moved a few pixels:
--
--   if ui:is_dragging(row_id) and not ui:is_dragging_payload() then
--     if moved_enough then ui:begin_drag({ kind = "row", from = i }, { label = "row" }) end
--   end
--
-- A target declares `accepts(payload)` on its zone and calls `ui:dropped_on(id)` while
-- drawing. The core resolves the drop on release against the frame the person saw, which is
-- the same rule clicks use -- so a drop cannot land on a row that was drawn after the release.

local rect = require("modules.core.rect")
local text = require("modules.core.text")

local dragdrop = {}

function dragdrop.begin(ui, payload, opts)
  if ui.dnd or payload == nil then return false end
  opts = opts or {}
  ui.dnd = {
    payload = payload,
    label = opts.label,
    zone = ui.press_id,
    from_x = ui.pointer.x,
    from_y = ui.pointer.y,
  }
  ui.cursor_kind = "hand"
  return true
end

function dragdrop.cancel(ui)
  ui.dnd = nil
  ui.drop_hover = nil
  -- A cancelled drag is not also a click: let go of the press as well.
  ui.drag = nil
  ui.press_id = nil
end

function dragdrop.draw_ghost(ui)
  local t = ui.theme
  local label = ui.dnd.label
  if not label or label == "" then return end
  local font = t.font.small
  local width = font:getWidth(label) + t.space.lg * 2
  local height = font:getHeight() + t.space.md
  local box = rect.clamp_inside(
    rect.new(ui.pointer.x + 14, ui.pointer.y + 12, width, height), ui:root())
  ui.backend.set_color(t.alpha(t.color.shadow, 0.6))
  ui.backend.rect("fill", box.x + 2, box.y + 3, box.w, box.h, t.radius_sm)
  ui.backend.set_color(t.color.panel2)
  ui.backend.rect("fill", box.x, box.y, box.w, box.h, t.radius_sm)
  ui.backend.set_color(t.color.accent)
  ui.backend.rect("line", box.x + 0.5, box.y + 0.5, box.w - 1, box.h - 1, t.radius_sm)
  text.draw(ui.backend, label, box.x, box.y + t.space.sm / 2,
    { font = font, color = t.color.ink })
end

return dragdrop
