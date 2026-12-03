-- modules/kiosk/pin.lua -- the PIN entry the admin gesture opens: a password field, OK, Cancel, and the
-- on-screen number pad (a panel has no keyboard).
--
--   local action, value = Pin.draw(ui, { value = entry.value, message = admin.message, first = opened })
--   -- action: "submit" (OK, or Enter on the pad) | "cancel" (Cancel, or Escape) | nil; value: the field's text
--
-- Presentation only: what a right PIN does is `admin.lua`'s. Ids: `kiosk:pin` (the field), `kiosk:pin:ok`,
-- `kiosk:pin:cancel`, and the pad's own `osk:key:1` ... (`modules/core/osk.lua`).
local field = require("modules.core.field")
local osk = require("modules.core.osk")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")

local Pin = {}

Pin.TITLE = "Enter the admin PIN to exit"

--- opts: value (the text so far), message (a line under the title: "Wrong PIN."), first (true on the frame it
--- opens: the field takes focus so the pad shows).
function Pin.draw(ui, opts)
  local t = ui.theme
  local root = ui:root()
  -- Escape (or the router's dismiss) arrives while events are routed, before this frame's draw: remember it.
  local layer = ui:state("kiosk:pin:layer")
  local action = layer.dismissed and "cancel" or nil
  layer.dismissed = nil
  ui:begin_layer({ id = "kiosk:pin", rect = root, modal = true,
    dismiss = function(reason) if reason ~= "outside" then layer.dismissed = true end end })
  widgets.panel(ui, { rect = root, fill = { 0, 0, 0, 0.8 }, border = { 0, 0, 0, 0 }, radius = 0 })

  local width = math.min(ui:px(420), root.w - t.space.lg * 2)
  local row = math.max(t.target or t.control, t.control)
  local title_h = text.line_height(t.font.body)
  local height = t.space.md * 5 + title_h * 2 + row * 2
  local box = rect.new(root.x + (root.w - width) / 2, root.y + t.space.lg, width, height)
  widgets.panel(ui, { rect = box })
  local x, y, w = box.x + t.space.md, box.y + t.space.md, box.w - t.space.md * 2
  text.draw(ui.backend, Pin.TITLE, x, y, { font = t.font.body, color = t.color.ink })
  y = y + title_h + t.space.sm
  text.draw(ui.backend, opts.message or "", x, y, { font = t.font.body, color = t.color.bad })
  y = y + title_h + t.space.sm

  if opts.first then ui:focus_on("kiosk:pin") end
  local value, _, submitted = field.widget(ui, { id = "kiosk:pin", rect = rect.new(x, y, w, row),
    value = opts.value or "", password = true, keyboard = "numeric", max_length = 16, zone_label = "PIN" })
  if submitted then action = "submit" end
  y = y + row + t.space.md

  local button_w = math.floor((w - t.space.md) / 2)
  if widgets.button(ui, { id = "kiosk:pin:cancel", rect = rect.new(x, y, button_w, row), label = "Cancel" }) then
    action = "cancel"
  end
  if widgets.button(ui, { id = "kiosk:pin:ok", rect = rect.new(x + w - button_w, y, button_w, row), label = "OK",
    kind = "primary" }) then
    action = "submit"
  end
  ui:end_layer()
  osk.widget(ui, { when = "focus", layout = "numeric" })
  return action, value
end

return Pin
