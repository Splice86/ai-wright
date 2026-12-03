-- The kiosk's one screen: one big button and how often it was pressed. Reads state; calls no love.*.
-- The admin corner (top left, `UI.CORNER` px) is kept free of controls: the first taps of the exit gesture
-- reach whatever is there.
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

local UI = {}

UI.CORNER = 96          -- the admin gesture's square; matches modules/kiosk's default `size`

--- Draw into `area`. `program.presses` counts the button.
function UI.draw(ui, area, program)
  local t = ui.theme
  local w = math.max(t.target, math.floor(area.w * 0.5))
  local h = math.max(t.target, math.floor(area.h * 0.3))
  local button = rect.round(rect.align(area, w, h))
  if widgets.button(ui, { id = "kiosk:button", rect = button, label = "Press", kind = "primary",
    font = t.font.big }) then
    program.presses = program.presses + 1
  end
  widgets.label(ui, { id = "kiosk:count", zone = true, align = "center", font = t.font.title,
    color = t.color.ink_dim, text = "Pressed " .. program.presses .. (program.presses == 1 and " time" or " times"),
    rect = rect.new(area.x, button.y + button.h + t.space.lg, area.w, t.control) })
end

return UI
