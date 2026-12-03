-- Reloadable presentation. Keep this module free of long-lived state and love.* calls.
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local list = require("modules.core.list")

local rules = require("modules.program.rules")

local UI = { version = 1 }

function UI.draw(ui, content, program)
  local t = ui.theme
  local body = widgets.panel(ui, {
    rect = content,
    title = "Reloadable UI  /  build " .. tostring(UI.version),
    right = "` pauses and opens the dev panel",
  })
  local y = body.y
  widgets.heading(ui, { rect = rect.new(body.x, y, body.w, 30), text = "AI dev console demo" })
  y = y + 34
  text.paragraph(ui.backend,
    "This panel lives in modules/program/ui.lua. Edit it and it reloads; RELOAD in the ` panel forces it. "
      .. "The program keeps running; the module is rebuilt in place.",
    body.x, y, body.w, { font = t.font.body, color = t.color.ink_dim })
  y = y + text.line_height(t.font.body) * 3 + 12

  local gap = t.space.sm
  local button_w = math.floor((body.w - gap * 3) / 4)
  if widgets.button(ui, {
    id = "dev:minus", rect = rect.new(body.x, y, button_w, t.control), label = "-1", kind = "ghost",
  }) then program.value = rules.next_value(program.value, -1, 0, 10) end
  if widgets.button(ui, {
    id = "dev:plus", rect = rect.new(body.x + button_w + gap, y, button_w, t.control), label = "+1", kind = "primary",
  }) then program.value = rules.next_value(program.value, 1, 0, 10) end
  if widgets.button(ui, {
    id = "dev:toggle", rect = rect.new(body.x + (button_w + gap) * 2, y, button_w, t.control),
    label = program.flag and "FLAG ON" or "FLAG OFF", kind = "ghost",
  }) then program.flag = not program.flag end
  if widgets.button(ui, {
    id = "dev:theme", rect = rect.new(body.x + (button_w + gap) * 3, y, button_w, t.control),
    label = "THEME", kind = "ghost",
  }) then program.theme_toggle = true end
  y = y + t.control + t.space.lg

  local left = math.floor(body.w * 0.55)
  text.draw(ui.backend, "Value: " .. tostring(program.value) .. "  (" .. rules.label(program.value, program.bands) .. ")",
    body.x, y, { font = t.font.body, color = t.color.ink })
  y = y + 28
  local value = field.widget(ui, {
    id = "dev:name",
    rect = rect.new(body.x, y, left, t.control),
    value = program.name,
    placeholder = "type a name",
  })
  program.name = value or program.name

  local rows = {
    { label = "UI module", detail = "reloadable" },
    { label = "Rules module", detail = "pure Lua" },
    { label = "Tests", detail = "worker thread" },
    { label = "Overlay", detail = "tilde / `" },
  }
  program.row = list.widget(ui, {
    id = "dev:rows",
    rect = rect.new(body.x + left + t.space.lg, y - 28, body.w - left - t.space.lg, 160),
    items = rows,
    selected = program.row,
    row_height = 32,
    render = function(item, row, _, on)
      text.draw(ui.backend, item.label, row.x + 8, row.y + 4,
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
      text.draw(ui.backend, item.detail, row.x, row.y + 4,
        { font = t.font.small, color = t.color.faint, align = "right", width = row.w - 8 })
    end,
  })
end

return UI
