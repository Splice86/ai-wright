-- Trees: a flattened node list, drawn as an outline.
--
-- The caller owns the data and the selection; the library owns which nodes are expanded,
-- because that is interaction state and it must survive a frame without the program copying it.
-- `items` is already flattened in document order, each row carrying a `depth`:
--
--   { { key = "src", label = "src", depth = 1, has_children = true },
--     { key = "src/ui", label = "ui", depth = 2, has_children = true },
--     { key = "src/ui/init.lua", label = "init.lua", depth = 3 }, ... }
--
-- A collapsed node hides every row after it whose depth is greater, which is the inverse of
-- the flattening the caller already did. That keeps one order in one place.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local scroll = require("modules.core.scroll")

local tree = {}

local INDENT = 14
local TWISTY = 14

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

--- Which rows are visible right now, given the expansion state.
--- Returns a list of `{ item, index }` in draw order.
local function visible_rows(items, expanded)
  local out = {}
  local hidden_below = nil
  for index, item in ipairs(items) do
    local depth = math.max(1, item.depth or 1)
    if hidden_below and depth > hidden_below then
      -- Inside a collapsed ancestor: skip it and everything deeper than it.
    else
      hidden_below = nil
      out[#out + 1] = { item = item, index = index }
      if item.has_children and not expanded[item.key] then hidden_below = depth end
    end
  end
  return out
end

local function draw_twisty(ui, x, y, size, open, color)
  local cy = y + size / 2
  ui.backend.set_color(color)
  -- A small chevron, drawn from lines: no glyph the font might not have.
  local half = size * 0.18
  if open then
    ui.backend.line(x, cy - half / 2, x + half, cy + half / 2)
    ui.backend.line(x + half, cy + half / 2, x + half * 2, cy - half / 2)
  else
    ui.backend.line(x, cy - half, x + half, cy)
    ui.backend.line(x + half, cy, x, cy + half)
  end
end

--- Draw a tree.
---   id, rect, items, selected (key), row_height,
---   on_activate(key, item), on_toggle(key, open)
--- Returns selected_key, activated_key.
function tree.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local items = o.items or {}
  local row_h = o.row_height or t.row
  local state = ui:state(id)
  state.expanded = state.expanded or {}
  state.scroll = state.scroll or scroll.new()

  local expanded = state.expanded
  for _, item in ipairs(items) do
    if item.has_children and expanded[item.key] == nil then
      expanded[item.key] = item.expanded == true
    end
  end

  local rows = visible_rows(items, expanded)
  local selected = o.selected
  local activated = nil
  local enabled = o.enabled ~= false

  local function selected_index()
    for position, row in ipairs(rows) do
      if row.item.key == selected then return position end
    end
    return nil
  end

  -- Keyboard: arrows walk the outline; left/right collapse and expand; enter activates.
  if enabled and ui:has_keyboard(id) and #rows > 0 then
    local position = selected_index() or 1
    local moved = false
    if ui:take_key("up") then position = clamp(position - 1, 1, #rows) moved = true end
    if ui:take_key("down") then position = clamp(position + 1, 1, #rows) moved = true end
    if ui:take_key("home") then position = 1 moved = true end
    if ui:take_key("end") then position = #rows moved = true end
    if moved then
      selected = rows[position].item.key
    else
      local row = rows[position]
      local item = row.item
      if ui:take_key("right") then
        if item.has_children and not expanded[item.key] then
          expanded[item.key] = true
          if o.on_toggle then o.on_toggle(item.key, true) end
        elseif item.has_children then
          -- Step into the first child, if there is one.
          local next_row = rows[position + 1]
          if next_row and (next_row.item.depth or 1) > (item.depth or 1) then
            selected = next_row.item.key
          end
        end
      elseif ui:take_key("left") then
        if item.has_children and expanded[item.key] then
          expanded[item.key] = false
          if o.on_toggle then o.on_toggle(item.key, false) end
        else
          for index = position - 1, 1, -1 do
            if (rows[index].item.depth or 1) < (item.depth or 1) then
              selected = rows[index].item.key
              break
            end
          end
        end
      elseif ui:take_key("enter") then
        activated = item.key
      end
    end
  end

  local selected_position = nil
  if selected then
    for position, row in ipairs(rows) do
      if row.item.key == selected then selected_position = position break end
    end
  end
  if selected_position then
    state.scroll:into_view((selected_position - 1) * row_h, row_h, o.rect.h)
  end

  local content, scroller = scroll.area(ui, {
    id = id, rect = o.rect, content_height = #rows * row_h,
    focusable = false, step = row_h * 3, role = "tree", zone = false,
  })

  ui:zone({ id = id, rect = o.rect, focusable = enabled, role = "tree",
    label = o.label or "tree", scrollable = true })

  local first = clamp(math.floor(scroller.offset / row_h) + 1, 1, math.max(1, #rows))
  local last = clamp(math.ceil((scroller.offset + o.rect.h) / row_h), first, #rows)

  for position = first, last do
    local row = rows[position]
    local item = row.item
    local depth = math.max(1, item.depth or 1)
    local box = rect.new(content.x, content.y + (position - 1) * row_h, content.w, row_h)
    local on = item.key == selected
    local row_id = tostring(id) .. ":" .. position
    local twisty_id = row_id .. ":twisty"

    if on then
      ui.backend.set_color(o.selected_fill or t.alpha(t.color.accent, 0.16))
      ui.backend.rect("fill", box.x, box.y, box.w, box.h, t.radius_sm)
    elseif ui:is_hovered(row_id) then
      ui.backend.set_color(t.color.hover)
      ui.backend.rect("fill", box.x, box.y, box.w, box.h, t.radius_sm)
    end

    ui:zone({ id = row_id, rect = box, role = "treeitem", label = item.label or tostring(item.key),
      focus_target = id, cursor = "hand" })

    local x = box.x + t.space.xs + (depth - 1) * INDENT
    if item.has_children then
      draw_twisty(ui, x, box.y, TWISTY, expanded[item.key],
        on and t.color.ink or t.color.mute)
      -- The arrow is drawn small; the target around it is not, and stays inside its own row.
      ui:zone({ id = twisty_id, rect = rect.grow_to(rect.new(x, box.y, TWISTY, row_h), t.min_target or 0, box),
        role = "treeitem", label = "toggle " .. tostring(item.label), cursor = "hand",
        focus_target = id })
      if ui:clicked(twisty_id) then
        expanded[item.key] = not expanded[item.key]
        if o.on_toggle then o.on_toggle(item.key, expanded[item.key]) end
      end
    end
    x = x + TWISTY + t.space.xs

    local label = item.label or tostring(item.key)
    local color = on and t.color.ink or (item.muted and t.color.faint or t.color.ink_dim)
    text.draw(ui.backend, text.ellipsize(label, t.font.body, box.x + box.w - x - t.space.sm),
      x, text.middle(box.y, row_h, t.font.body),
      { font = t.font.body, color = color })
    if item.badge then
      text.draw(ui.backend, tostring(item.badge), box.x, box.y + 3,
        { font = t.font.tiny, color = t.color.faint, align = "right", width = box.w - t.space.sm })
    end

    if ui:clicked(row_id) then
      selected = item.key
      if ui:clicks() >= 2 then activated = item.key end
    end
  end

  scroll.end_area(ui)
  return selected, activated
end

return tree
