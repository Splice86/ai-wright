-- Lists and tables: rows in a scroll view, one selection, the keys a person expects.
--
-- Only the visible rows are drawn and only they register zones, so a 100k-row table costs
-- what a screen of rows costs. Selection is the program's (passed in, returned), scroll position
-- is the widget's, and both survive a frame.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local scroll = require("modules.core.scroll")

local list = {}

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

--- A scrollable list.
---   id, rect, items, row_height, selected, render(item, row, index, on)
---   trailing_width  number, or function(item, index) -> number: a strip reserved at the
---                   row's right end; `render` and the default label get the rest
---   trailing(item, rect, index, on)  draws into that strip (a badge, a count)
---   multi = true    selected is a set { [index] = true }, and ctrl/shift clicks work
---   empty = { text, hint }
--- Returns selected (a number, or the set), activated.
function list.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local items = o.items or {}
  local count = #items
  local row_h = o.row_height or t.row
  local state = ui:state(id)
  state.scroll = state.scroll or scroll.new()
  local multi = o.multi == true
  local selected = o.selected
  local activated = nil
  local enabled = o.enabled ~= false

  if multi and type(selected) ~= "table" then
    selected = {}
    if type(o.selected) == "number" then selected[o.selected] = true end
  end

  local function is_on(index)
    if multi then return selected[index] == true end
    return index == selected
  end

  local function only(index)
    if multi then
      for key in pairs(selected) do selected[key] = nil end
      selected[index] = true
      state.anchor = index
    else
      selected = index
    end
  end

  local function extend_to(index)
    local anchor = state.anchor or state.cursor or index
    for at = math.min(anchor, index), math.max(anchor, index) do selected[at] = true end
  end

  local function toggle(index)
    selected[index] = not selected[index] or nil
    state.anchor = index
  end

  -- Keyboard first: the list owns arrows while focused, and the scroll follows the cursor.
  if enabled and ui:has_keyboard(id) and count > 0 then
    local cursor = state.cursor or (multi and next(selected)) or selected or 1
    if type(cursor) ~= "number" then cursor = 1 end
    local moved = false
    local page = math.max(1, math.floor(o.rect.h / row_h) - 1)
    local mods = ui:mods()
    local extend = mods.shift == true

    local function move_to(to)
      cursor = clamp(to, 1, count)
      if multi then
        if extend then
          for key in pairs(selected) do selected[key] = nil end
          extend_to(cursor)
        else
          only(cursor)
        end
      else
        selected = cursor
      end
      state.cursor = cursor
      moved = true
    end

    if ui:take_key("up") then move_to(cursor - 1) end
    if ui:take_key("down") then move_to(cursor + 1) end
    if ui:take_key("home") then move_to(1) end
    if ui:take_key("end") then move_to(count) end
    if ui:take_key("pageup") then move_to(cursor - page) end
    if ui:take_key("pagedown") then move_to(cursor + page) end
    if multi and (mods[ui.mod_key] or mods.cmd) and ui:take_key("a") then
      for at = 1, count do selected[at] = true end
      moved = true
    end
    if ui:take_key("enter") then activated = cursor end

    -- Typeahead: a printable key jumps to the next row that starts with it.
    if not moved then
      for index, event in ipairs(ui.pending_keys) do
        local event_mods = event.mods or {}
        if #event.key == 1 and not (event_mods[ui.mod_key] or event_mods.cmd) then
          local char = event.key:lower()
          for offset = 1, count do
            local at = (cursor + offset - 1) % count + 1
            local label = o.label_of and o.label_of(items[at], at)
              or (type(items[at]) == "table" and items[at].label)
              or tostring(items[at])
            if label:lower():sub(1, 1) == char then
              cursor = at
              if multi then only(at) else selected = at end
              state.cursor = at
              moved = true
              break
            end
          end
          table.remove(ui.pending_keys, index)
          break
        end
      end
    end
  end

  if count == 0 then
    if o.empty then
      text.paragraph(ui.backend, o.empty.text or "Nothing here", o.rect.x,
        o.rect.y + o.rect.h / 2 - 12, o.rect.w,
        { font = t.font.body, color = t.color.mute, align = "center" })
    end
    ui:zone({ id = id, rect = o.rect, focusable = enabled, role = "list", label = o.label })
    return selected, nil
  end

  local view = o.rect.h
  local detail_h = (o.detail and o.detail_height) and o.detail_height or 0
  local function expanded(index)
    return detail_h > 0 and selected == index
  end
  -- Rows before the selected one are row_h; the selected row carries its detail; rows after
  -- are shifted by that detail. One expression, so scrolling and hit-testing agree.
  local function top_of(index)
    return (index - 1) * row_h + ((detail_h > 0 and selected and index > selected) and detail_h or 0)
  end
  local total_height = count * row_h + ((detail_h > 0 and selected) and detail_h or 0)

  -- Keep the focused row in view only when the focus *changes* -- a click or a keyboard step.
  -- Scrolling it into view on every frame would undo, a frame later, a wheel that moved the
  -- selected row out of view: the row would snap back and could never be scrolled off screen.
  local focus_row = state.cursor or (multi and next(selected)) or selected
  if focus_row ~= state.last_focus then
    state.last_focus = focus_row
    if type(focus_row) == "number" then
      state.scroll:into_view(top_of(focus_row), row_h + (expanded(focus_row) and detail_h or 0), view)
    end
  end

  local content, scroller = scroll.area(ui, {
    id = id, rect = o.rect, content_height = total_height,
    focusable = false, step = row_h * 2, role = "list", zone = false,
  })

  ui:zone({ id = id, rect = o.rect, focusable = enabled, role = "list",
    label = o.label or "list", scrollable = true,
    value = multi and next(selected) or selected })

  -- Binary search for the first row whose bottom is past the top of the viewport.
  local first, high = 1, count
  while first < high do
    local mid = math.floor((first + high) / 2)
    local bottom = top_of(mid) + row_h + (expanded(mid) and detail_h or 0)
    if bottom <= scroller.offset then first = mid + 1 else high = mid end
  end
  local last = first
  while last < count and top_of(last + 1) < scroller.offset + view do last = last + 1 end

  local moved_from, moved_to = nil, nil
  for index = first, last do
    local row = rect.new(content.x, content.y + top_of(index), content.w, row_h)
    local on = is_on(index)
    local zone_id = tostring(id) .. ":" .. index
    local hot = ui:is_hovered(zone_id)

    if on then
      ui.backend.set_color(o.selected_fill or t.alpha(t.color.accent, 0.16))
      ui.backend.rect("fill", row.x, row.y, row.w, row.h, t.radius_sm)
      ui.backend.set_color(t.alpha(t.color.accent, 0.9))
      ui.backend.rect("fill", row.x, row.y + 2, 2, row.h - 4, 1)
    elseif hot then
      ui.backend.set_color(t.color.hover)
      ui.backend.rect("fill", row.x, row.y, row.w, row.h, t.radius_sm)
    end

    -- A trailing accessory (a badge, a count, a button) gets its width first, and the label
    -- gets what is left: `render` never sees the reserved strip, so the two cannot overlap.
    local label_row, trail = row, nil
    local trail_w = o.trailing_width
    if type(trail_w) == "function" then trail_w = trail_w(items[index], index) end
    if trail_w and trail_w > 0 then
      local gap = t.space.sm
      trail_w = math.min(trail_w, math.max(0, row.w - gap * 2))
      trail = rect.new(row.x + row.w - gap - trail_w, row.y, trail_w, row.h)
      label_row = rect.new(row.x, row.y, math.max(0, trail.x - gap - row.x), row.h)
    end

    local truncated = nil
    if o.render then
      o.render(items[index], label_row, index, on)
    else
      local label = type(items[index]) == "table" and items[index].label or tostring(items[index])
      local shown = text.ellipsize(label, t.font.body, label_row.w - t.space.sm * 2)
      truncated = shown ~= label or nil
      text.draw(ui.backend, shown,
        row.x + t.space.sm, text.middle(row.y, row.h, t.font.body),
        { font = t.font.body, color = on and t.color.ink or t.color.ink_dim })
    end
    if trail and o.trailing then o.trailing(items[index], trail, index, on) end

    if expanded(index) then
      local detail = rect.new(content.x, row.y + row_h, content.w, detail_h)
      ui.backend.set_color(t.alpha(t.color.sunk, 0.55))
      ui.backend.rect("fill", detail.x, detail.y, detail.w, detail.h)
      ui.backend.set_color(t.color.line)
      ui.backend.rect("fill", detail.x, detail.y, detail.w, t.hairline)
      o.detail(items[index], detail, index)
      local seen = rect.intersect(detail, o.rect)
      if seen then
        ui:zone({ id = tostring(id) .. ":detail", rect = seen, role = "rowdetail",
          label = "Details for row " .. tostring(index) })
      end
    end

    local reorderable = o.on_move ~= nil and not ui:is_touch()
    local row_label = o.label_of and o.label_of(items[index], index)
      or (type(items[index]) == "table" and items[index].label)
      or tostring(items[index])

    -- A row half scrolled out is pressed only where it is seen: its zone is cut to the viewport,
    -- or it would take clicks meant for whatever is drawn above or below the list. A sliver
    -- thinner than a target is not offered as one; a press on it reaches the list, which hands
    -- it to the row below the pointer.
    local visible = rect.intersect(row, o.rect)
    local seen = visible
    if seen and seen.h < math.min(row_h, t.min_target or 0) then seen = nil end
    local row_clicked = false
    if seen then
      row_clicked = ui:clicked(zone_id)
    elseif visible and ui:clicked(id) then
      row_clicked = rect.contains(visible, ui:pointer_at())
    end
    if seen then
      ui:zone({ id = zone_id, rect = seen, role = "row", label = tostring(row_label),
        value = is_on(index), focus_target = id, cursor = "hand", truncated = truncated,
        draggable = reorderable or nil,
        -- A finger on a row pans the list; only a mouse carries a row.
        touch_pan = reorderable or nil,
        accepts = reorderable and function(payload)
          return payload and payload.kind == "row" and payload.list == id
            and payload.from ~= index
        end or nil })
    end

    if reorderable then
      if ui:is_dragging(zone_id) and not ui:is_dragging_payload() then
        local dx, dy = ui:drag_delta()
        if math.abs(dx) + math.abs(dy) >= 4 then
          ui:begin_drag({ kind = "row", list = id, from = index }, { label = row_label })
        end
      end
      local payload = ui:dropped_on(zone_id)
      -- Noted here and reported after the rows are drawn: the program answers by reordering
      -- the list this loop is walking.
      if payload then moved_from, moved_to = payload.from, index end
      if ui:is_drop_hover(zone_id) then
        local _, pointer_y = ui:pointer_at()
        local y = pointer_y < row.y + row.h / 2 and row.y or row.y + row.h
        ui.backend.set_color(t.color.accent)
        ui.backend.rect("fill", row.x, y - 1, row.w, 2, 1)
        ui.backend.circle("fill", row.x + 3, y, 2.5)
      end
    end

    if row_clicked then
      local mods = ui:mods()
      if multi then
        if mods.shift then
          extend_to(index)
          state.cursor = index
        elseif mods[ui.mod_key] or mods.cmd then
          toggle(index)
          state.cursor = index
        else
          only(index)
          state.cursor = index
        end
      else
        selected = index
        state.cursor = index
      end
      -- Double click is per row, not per screen position. A global count would let a click on
      -- row 2 followed by a click on row 3 activate row 3, or repeat after navigation.
      local previous = state.activation_click
      state.activation_click = { index = index, at = ui.time }
      if previous and previous.index == index and ui.time - previous.at <= 0.45 then
        activated = index
      end
    end
  end

  scroll.end_area(ui)

  if moved_from and o.on_move then o.on_move(moved_from, moved_to) end

  return selected, activated
end

--- A table: a fixed header, resizable columns, horizontal scrolling with frozen columns,
--- a sort indicator, and rows whose cells the caller may draw itself.
---
---   columns = { { label = "Name", key = "name", width = 0.5, align = "left", min = 64 } }
---   frozen  = 1                     -- the first N columns never scroll
---   sort    = { key = "name", dir = 1 }
---   detail  = function(item, rect) end, detail_height = 80
---
--- Returns selected, activated, requested_sort. The library does not sort: it reports the
--- header that was clicked, and the program decides what order its data has.
function list.table(ui, o)
  local t = ui.theme
  -- A header is a sort button: never shorter than a target, however small its face.
  local header_h = o.header_height or math.max(t.font.small:getHeight() + t.space.sm, t.min_target or 0)
  local head, body = rect.split_y(o.rect, header_h, 0)
  local specs = o.columns or {}
  if #specs == 0 then return nil end
  local state = ui:state(o.id)
  local sort = o.sort or {}
  local requested = nil
  local frozen = math.max(0, math.min(o.frozen or 0, #specs))

  -- Widths are interaction state. They are not clamped to the viewport: a table wider than
  -- its rect scrolls, and the last column only absorbs leftover space when everything fits.
  if not state.widths or #state.widths ~= #specs then
    local fixed, flex = 0, 0
    for _, column in ipairs(specs) do
      local width = column.width or 1
      if width <= 1 then flex = flex + width else fixed = fixed + width end
    end
    local free = math.max(0, head.w - fixed)
    state.widths = {}
    for index, column in ipairs(specs) do
      local width = column.width or 1
      state.widths[index] = width <= 1 and math.floor(free * width) or width
    end
  end
  local widths = state.widths

  local prefix = { 0 }
  local total = 0
  for index = 1, #specs do
    local min_width = specs[index].min or 48
    widths[index] = math.max(min_width, widths[index])
    total = total + widths[index]
    prefix[index + 1] = total
  end
  if total < head.w then
    widths[#widths] = widths[#widths] + (head.w - total)
    total = head.w
  end
  local frozen_w = 0
  for index = 1, frozen do frozen_w = frozen_w + widths[index] end
  local max_scroll = math.max(0, total - head.w)
  state.scroll_x = math.max(0, math.min(state.scroll_x or 0, max_scroll))
  local scroll_x = state.scroll_x
  local scrolled_x0 = head.x + frozen_w

  local function cell_x(index)
    if index <= frozen then return head.x + prefix[index] end
    return scrolled_x0 - scroll_x + (prefix[index] - frozen_w)
  end

  local function cell_rects(row)
    local out = {}
    for index, column in ipairs(specs) do
      out[index] = rect.new(cell_x(index), row.y, widths[index], row.h)
    end
    return out
  end

  local function visible(index)
    if index <= frozen then return true end
    local x = cell_x(index)
    return x + widths[index] > scrolled_x0 and x < head.x + head.w
  end

  -- Header.
  local gutters = {}
  for index, column in ipairs(specs) do
    if visible(index) then
      local x = cell_x(index)
      local cell = rect.new(x, head.y, widths[index], head.h)
      local clipped = index <= frozen and cell or rect.intersect(cell, rect.new(
        scrolled_x0, head.y, head.w - frozen_w, head.h))
      if clipped then
        if index > frozen then
          ui.backend.push_clip(scrolled_x0, head.y, head.w - frozen_w, head.h)
        end
        local sorted = column.key ~= nil and sort.key == column.key
        local label = text.ellipsize(column.label or "", t.font.small,
          math.max(0, widths[index] - t.space.sm * 2))
        text.draw(ui.backend, label, x + t.space.sm, head.y + 2, {
          font = t.font.small, color = sorted and t.color.ink or (o.header_color or t.color.mute),
          align = column.align or "left", width = widths[index] - t.space.sm * 2,
        })
        if sorted then
          local arrow_x = (column.align == "right") and (x + t.space.sm + 2)
            or (x + widths[index] - t.space.sm - 2)
          local arrow_y = head.y + head.h / 2
          local dir = sort.dir or 1
          ui.backend.set_color(t.color.accent)
          ui.backend.polygon("fill", {
            arrow_x - 3, arrow_y - dir * 2,
            arrow_x + 3, arrow_y - dir * 2,
            arrow_x, arrow_y + dir * 3,
          })
        end
        if index > frozen then
          ui.backend.pop_clip()
        end
        local header_id = tostring(o.id) .. ":header:" .. index
        -- Like a row half scrolled out: a sliver of a header is drawn but is no target.
        local target = clipped.w >= math.min(widths[index], t.min_target or 0)
        if target then
          ui:zone({ id = header_id, rect = clipped, role = "columnheader", label = column.label,
            cursor = column.sortable == false and nil or "hand", focus_target = o.id })
        end
        if target and ui:clicked(header_id) and column.sortable ~= false and column.key then
          local direction = 1
          if sorted and (sort.dir or 1) > 0 then direction = -1 end
          requested = { key = column.key, dir = direction }
        end
      end
    end

    if index < #specs and column.resizable ~= false and visible(index) then
      local x = cell_x(index) + widths[index] - 3
      local onscreen = index <= frozen
        or (x + 7 > scrolled_x0 and x < head.x + head.w)
      if onscreen then
        gutters[#gutters + 1] = {
          index = index,
          id = tostring(o.id) .. ":gutter:" .. index,
          rect = rect.new(x, head.y, 7, head.h),
          min = specs[index].min or 48,
        }
      end
    end
  end

  for _, gutter in ipairs(gutters) do
    local hover = ui:is_hovered(gutter.id)
    if hover or ui:is_dragging(gutter.id) then
      ui.backend.set_color(t.alpha(t.color.accent, 0.55))
      ui.backend.rect("fill", gutter.rect.x + 2, gutter.rect.y + 2, 2, gutter.rect.h - 4)
    end
    ui:zone({ id = gutter.id, rect = gutter.rect, draggable = true,
      role = "separator", cursor = "resize-h" })
    if ui:is_pressed(gutter.id) then state.grab_width = widths[gutter.index] end
    if ui:is_dragging(gutter.id) and state.grab_width then
      local dx = ui:drag_delta()
      widths[gutter.index] = math.max(gutter.min, state.grab_width + dx)
    end
  end
  ui.backend.set_color(t.color.line)
  ui.backend.rect("fill", head.x, head.y + head.h - t.hairline, head.w, t.hairline)
  if frozen > 0 then
    ui.backend.set_color(t.color.line_strong)
    ui.backend.rect("fill", scrolled_x0 - t.hairline, head.y, t.hairline, head.h)
  end

  -- Horizontal scrollbar, only when the table is wider than its rect.
  local bar
  if max_scroll > 0 then
    body = rect.resize(body, body.w, body.h - 9)
    bar = rect.new(o.rect.x, o.rect.y + o.rect.h - 8, o.rect.w, 8)
  end

  local selected, activated = list.widget(ui, {
    id = o.id, rect = body, items = o.items, selected = o.selected,
    row_height = o.row_height, label = o.label, enabled = o.enabled,
    detail = o.detail, detail_height = o.detail_height,
    render = function(item, row, index, on)
      local rects = cell_rects(row)
      if o.render then
        o.render(item, rects, index, on)
      else
        for column_index, column in ipairs(specs) do
          if visible(column_index) then
            local cell = rects[column_index]
            if column_index > frozen then
              ui.backend.push_clip(scrolled_x0, row.y, head.w - frozen_w, row.h)
            end
            local value = item[column.key]
            if value ~= nil then
              text.draw(ui.backend,
                text.ellipsize(tostring(value), t.font.body, cell.w - t.space.sm * 2),
                cell.x + t.space.sm, text.middle(cell.y, row.h, t.font.body),
                { font = t.font.body, color = t.color.ink_dim,
                  align = column.align or "left", width = cell.w - t.space.sm * 2 })
            end
            if column_index > frozen then ui.backend.pop_clip() end
          end
        end
      end
    end,
  })

  if bar then
    ui.backend.set_color(t.color.sunk)
    ui.backend.rect("fill", bar.x, bar.y, bar.w, bar.h, 4)
    local thumb_w = math.max(28, math.floor(bar.w * (head.w / total)))
    local travel = bar.w - thumb_w
    local thumb_x = bar.x + (max_scroll > 0 and (scroll_x / max_scroll) * travel or 0)
    local bar_id = tostring(o.id) .. ":hscroll"
    ui.backend.set_color(ui:is_hovered(bar_id) and t.color.mute or t.color.line_strong)
    ui.backend.rect("fill", thumb_x, bar.y + 2, thumb_w, bar.h - 4, 2)
    ui:zone({ id = bar_id, rect = bar, draggable = true, role = "scrollbar",
      label = "Horizontal scroll" })
    if ui:is_pressed(bar_id) then
      state.hgrab = select(1, ui:pointer_at()) - thumb_x
    end
    if ui:is_dragging(bar_id) and state.hgrab then
      local px = select(1, ui:pointer_at())
      local ratio = math.max(0, math.min(1, (px - state.hgrab - bar.x) / math.max(1, travel)))
      state.scroll_x = ratio * max_scroll
    end
  end

  return selected, activated, requested
end

return list
