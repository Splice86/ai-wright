-- A stepper: a number with a minus and a plus you can hit.
--
--   local count, changed = spinner.widget(ui, {
--     id = "workers", rect = r, value = program.workers, min = 1, max = 16, step = 1,
--   })
--
-- Typing a number is a field; this is the control next to a field, and it is deliberately
-- not one: the value snaps to the step, and a click cannot produce text that parses as nil.

local text = require("modules.core.text")

local spinner = {}

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function round_to(value, step, min)
  if step <= 0 then return value end
  return min + math.floor((value - min) / step + 0.5) * step
end

--- Returns value, changed.
function spinner.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local enabled = o.enabled ~= false
  local min = o.min or 0
  local max = o.max or 100
  local step = o.step or 1
  local value = clamp(round_to(o.value or min, step, min), min, max)
  local changed = false
  local focus = ui:is_focused(id)

  local function set(new_value)
    new_value = clamp(round_to(new_value, step, min), min, max)
    if new_value ~= value then
      value = new_value
      changed = true
    end
  end

  if enabled then
    if ui:has_keyboard(id) then
      if ui:take_key("up") then set(value + step) end
      if ui:take_key("down") then set(value - step) end
      if ui:take_key("pageup") then set(value + step * 10) end
      if ui:take_key("pagedown") then set(value - step * 10) end
      if ui:take_key("home") then set(min) end
      if ui:take_key("end") then set(max) end
    end
  end

  local hot = enabled and ui:is_hovered(id)
  ui.backend.set_color(t.color.sunk)
  ui.backend.rect("fill", o.rect.x, o.rect.y, o.rect.w, o.rect.h, t.radius_sm)
  ui.backend.set_color(focus and t.color.accent or (hot and t.color.line_strong or t.color.line))
  ui.backend.rect("line", o.rect.x + 0.5, o.rect.y + 0.5, o.rect.w - 1, o.rect.h - 1, t.radius_sm)

  local button_w = math.min(o.rect.h, math.floor(o.rect.w / 3))
  local dec = { x = o.rect.x, y = o.rect.y, w = button_w, h = o.rect.h }
  local inc = { x = o.rect.x + o.rect.w - button_w, y = o.rect.y, w = button_w, h = o.rect.h }
  local minus_id = tostring(id) .. ":dec"
  local plus_id = tostring(id) .. ":inc"

  ui:zone({ id = id, rect = o.rect, focusable = enabled, role = "spinbutton",
    label = o.label or "number", value = value, min = min, max = max, step = step,
    cursor = enabled and "hand" or nil })

  for _, side in ipairs({ { zone = minus_id, box = dec, sign = -1 }, { zone = plus_id, box = inc, sign = 1 } }) do
    local over = enabled and ui:is_hovered(side.zone)
    local down = enabled and ui:is_active(side.zone)
    if over or down then
      ui.backend.set_color(down and t.color.press or t.color.hover)
      ui.backend.rect("fill", side.box.x + 1, side.box.y + 1, side.box.w - 2, side.box.h - 2,
        t.radius_sm - 1)
    end
    local cx = side.box.x + side.box.w / 2
    local cy = side.box.y + side.box.h / 2
    ui.backend.set_color(enabled and t.color.ink_dim or t.color.faint)
    ui.backend.line(cx - 4, cy, cx + 4, cy)
    if side.sign > 0 then ui.backend.line(cx, cy - 4, cx, cy + 4) end
    ui:zone({ id = side.zone, rect = side.box, role = "button", label = side.sign > 0 and "increase" or "decrease",
      focus_target = id, cursor = enabled and "hand" or nil })
    if enabled and ui:clicked(side.zone) then set(value + side.sign * step) end
  end

  local shown = o.format and o.format(value) or tostring(value)
  text.draw(ui.backend, shown, dec.x + dec.w, text.middle(o.rect.y, o.rect.h, t.font.body), {
    font = t.font.body, color = enabled and t.color.ink or t.color.faint,
    align = "center", width = inc.x - (dec.x + dec.w),
  })

  if focus then
    ui.backend.set_color(t.alpha(t.color.accent, 0.8))
    ui.backend.rect("line", o.rect.x - 1.5, o.rect.y - 1.5, o.rect.w + 3, o.rect.h + 3, t.radius_sm + 2)
  end

  return value, changed
end

return spinner
