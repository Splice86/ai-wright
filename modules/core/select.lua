-- A combo box: one value, a list of choices, and a popup that belongs over everything.
--
--   local value, changed = select.widget(ui, {
--     id = "layout", rect = r, value = program.layout,
--     options = { { value = "grid", label = "Grid" }, { value = "list", label = "List" } },
--   })
--
-- The popup is a capturing layer drawn through `ui:defer`, so it paints over the panes that
-- are drawn after the form. Selecting closes it; escape closes it; a click outside closes it.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local keyboard = require("modules.core.keyboard")
local scroll = require("modules.core.scroll")

local select = {}

local function label_of(option)
  if type(option) == "table" then return option.label or tostring(option.value) end
  return tostring(option)
end

local function value_of(option)
  if type(option) == "table" then return option.value end
  return option
end

local function index_of(options, value)
  for index, option in ipairs(options) do
    if value_of(option) == value then return index end
  end
  return nil
end

local function popup_height(ui, options)
  return #options * ui.theme.row + ui.theme.space.sm
end

--- Draw the control. Returns value, changed.
function select.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local enabled = o.enabled ~= false
  local options = o.options or {}
  local value = o.value
  local changed = false
  local state = ui:state(id)
  local current = index_of(options, value)
  local focus = ui:is_focused(id)

  if enabled and not state.open and keyboard.open(ui, id) then
    state.open = true
    state.hot = current
  end

  if enabled then
    if state.open then
      for index, option in ipairs(options) do
        if ui:clicked(tostring(id) .. ":option:" .. index) then
          local chosen = value_of(option)
          state.open = false
          state.hot = index
          if chosen ~= value then
            value = chosen
            changed = true
          end
          break
        end
      end
    end
    if ui:clicked(id) then
      state.open = not state.open
      state.hot = current
      -- A long popup opens scrolled to the current choice.
      state.offset = nil
      state.keyed = current ~= nil
    end
    if state.open then
      -- The popup owns the keyboard while it is open.
      if ui:take_key("down") then
        state.hot = math.min(#options, (state.hot or 0) + 1)
        state.keyed = true
      elseif ui:take_key("up") then
        state.hot = math.max(1, (state.hot or #options + 1) - 1)
        state.keyed = true
      elseif ui:take_key("enter") then
        if state.hot and options[state.hot] then
          value = value_of(options[state.hot])
          changed = value ~= o.value
          state.open = false
        end
      end
    end
  end

  local hot = enabled and ui:is_hovered(id)
  local hover = ui:animate("hover:" .. tostring(id), hot and 1 or 0, 18)
  local bg = t.color.sunk
  if hover > 0 then bg = t.mix(bg, t.color.hover, hover * 0.7) end
  ui.backend.set_color(bg)
  ui.backend.rect("fill", o.rect.x, o.rect.y, o.rect.w, o.rect.h, t.radius_sm)
  ui.backend.set_color(focus and t.color.accent or t.color.line_strong)
  ui.backend.rect("line", o.rect.x + 0.5, o.rect.y + 0.5, o.rect.w - 1, o.rect.h - 1, t.radius_sm)

  local shown = current and label_of(options[current]) or (o.placeholder or "Choose…")
  local color = current and t.color.ink or t.color.faint
  if not enabled then color = t.color.faint end
  text.draw(ui.backend, text.ellipsize(shown, t.font.body, o.rect.w - t.space.xl),
    o.rect.x + t.space.sm, text.middle(o.rect.y, o.rect.h, t.font.body),
    { font = t.font.body, color = color })

  -- Chevron.
  local cx = o.rect.x + o.rect.w - t.space.md
  local cy = o.rect.y + o.rect.h / 2
  local dir = state.open and -1 or 1
  ui.backend.set_color(enabled and t.color.mute or t.color.faint)
  ui.backend.line(cx - 4, cy - dir * 2, cx, cy + dir * 2)
  ui.backend.line(cx, cy + dir * 2, cx + 4, cy - dir * 2)

  ui:zone({ id = id, rect = o.rect, focusable = enabled, role = "combobox",
    label = o.label or shown, value = value, cursor = enabled and "hand" or nil })

  if state.open then
    local width = o.rect.w
    for _, option in ipairs(options) do
      width = math.max(width, t.font.body:getWidth(label_of(option)) + t.space.xl * 2)
    end
    width = math.min(width, ui.width - t.space.lg * 2)
    local height = popup_height(ui, options)
    local below = o.rect.y + o.rect.h + 2
    local y = below
    if below + height > ui.height - t.space.sm then
      y = math.max(t.space.sm, o.rect.y - height - 2)
    end
    local full = height
    if height > ui.height - t.space.sm * 2 then
      -- Longer than the window: the popup fills it and scrolls (finger, wheel, arrows).
      y, height = t.space.sm, math.max(t.row, ui.height - t.space.sm * 2)
    end
    local panel = rect.clamp_inside(rect.new(o.rect.x, y, width, height), ui:root())
    local hot_index = state.hot

    ui:defer(function()
      ui:begin_layer({
        id = "select:" .. tostring(id),
        rect = panel,
        capture = true,
        modal = true,
        dismiss = function() state.open = false end,
      })
      ui.backend.set_color(t.alpha(t.color.shadow, 0.7))
      ui.backend.rect("fill", panel.x + 2, panel.y + 3, panel.w, panel.h, t.radius_sm)
      ui.backend.set_color(t.color.panel2)
      ui.backend.rect("fill", panel.x, panel.y, panel.w, panel.h, t.radius_sm)
      ui.backend.set_color(t.color.line_strong)
      ui.backend.rect("line", panel.x + 0.5, panel.y + 0.5, panel.w - 1, panel.h - 1, t.radius_sm)

      local offset, view = 0, nil
      if full > panel.h then
        offset = scroll.pan_zone(ui, { id = "select:" .. tostring(id) .. ":panel", rect = panel,
          content = full, offset = state.offset, step = t.row * 2 })
        -- Keep the keyboard's row in view after an arrow key moved it.
        if state.keyed and hot_index then
          local top = t.space.xs + (hot_index - 1) * t.row
          if top < offset then offset = top end
          if top + t.row > offset + panel.h - t.space.xs then offset = top + t.row - panel.h + t.space.xs end
          offset = math.max(0, math.min(offset, full - panel.h))
        end
        state.offset = offset
        view = rect.inset(panel, 0, 1)
        ui.backend.push_clip(panel.x, panel.y, panel.w, panel.h)
      else
        state.offset = nil
      end

      local row_y = panel.y + t.space.xs - offset
      for index, option in ipairs(options) do
        local row = rect.new(panel.x + t.space.xs, row_y, panel.w - t.space.xs * 2, t.row)
        -- Rows scrolled out of the popup are neither drawn nor hit.
        local visible = not view or (row.y + row.h > view.y and row.y < view.y + view.h)
        if not visible then row_y = row_y + t.row end
        if visible then
        local option_id = tostring(id) .. ":option:" .. index
        local on = index == current
        local over = ui:is_hovered(option_id) or index == hot_index
        if over or on then
          ui.backend.set_color(on and t.alpha(t.color.accent, 0.20) or t.color.hover)
          ui.backend.rect("fill", row.x, row.y, row.w, row.h, t.radius_sm)
        end
        if on then
          ui.backend.set_color(t.color.accent)
          ui.backend.line(row.x + 3, row.y + row.h / 2, row.x + 6, row.y + row.h / 2 + 3)
          ui.backend.line(row.x + 6, row.y + row.h / 2 + 3, row.x + 11, row.y + row.h / 2 - 3)
        end
        text.draw(ui.backend, label_of(option), row.x + t.space.lg + t.space.xs,
          text.middle(row.y, row.h, t.font.body),
          { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
        ui:zone({ id = option_id, rect = view and rect.intersect(row, view) or row, role = "option",
          label = label_of(option), cursor = "hand", value = value_of(option) })
        if ui:is_hovered(option_id) then state.keyed = false end
        if over then state.hot = index end
        row_y = row_y + t.row
        end
      end
      if view then ui.backend.pop_clip() end
      ui:end_layer()
    end)
  end

  return value, changed
end

return select
