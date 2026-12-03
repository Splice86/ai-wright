-- Editor tabs: a strip that closes tabs and reorders them.
--
-- This is `widgets.tabs` grown up. A segmented control has a fixed set of segments that
-- rarely change; an editor's strip does not -- documents open and close all session, the
-- person drags one sideways to move it, and a long afternoon overflows the width. So the part
-- that could be computed once (the segment widths) is recomputed every frame from the labels,
-- and the three things a strip cannot do to itself -- remove the tab, reorder the list, open
-- another -- are reported back to the program. The program keeps owning the list; this module owns
-- only geometry, the drop feedback, and the frame's input.
--
-- Values *and* callbacks, on purpose: `on_close`/`on_move`/`on_new` are what a program with a
-- document list wants to write, but the return values are what a caller written in the
-- toolkit's own idiom reads -- `local i, closed = tabbar.widget(...)` describes the frame.
-- The widget fires both, so a screen can be written either way without a second code path.
--
-- Nothing here grows the rect it was given. Overflow shrinks tabs to a floor, then clips: a
-- strip that resized itself would push the panes around it, and the rect is the program's.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local widgets = require("modules.core.widgets")

local tabbar = {}

--- How far the pointer must travel before a press on a tab becomes a carry. Shared with
--- list.lua's rows: a 2px jitter while clicking must stay a click.
local DRAG_THRESHOLD = 4

--- Widths for the strip, given the labels and the room it has.
--- Returns the widths and their sum. Two passes on purpose: measure what the labels *want*,
--- then only when that does not fit, scale every tab by the same factor down to `min_width`.
--- Uniform scaling keeps the tabs visually related; stealing from the longest one makes the
--- strip look like it is falling apart.
local function fit(widths, wanted, avail, min_width)
  local total = 0
  for index = 1, #wanted do total = total + wanted[index] end
  if total <= avail or total <= 0 then
    for index = 1, #wanted do widths[index] = wanted[index] end
    return total
  end
  local factor = avail / total
  local sum = 0
  for index = 1, #wanted do
    widths[index] = math.max(min_width, math.floor(wanted[index] * factor + 0.5))
    sum = sum + widths[index]
  end
  return sum
end

--- An editor-style tab strip.
---
---   id, rect, index (1-based),
---   tabs = { { id = "a", label = "a.lua", closable = true }, ... },
---   on_close(tab_id), on_move(from, to), on_new()
---
--- Returns index (possibly changed by a click or an arrow), closed_id, moved.
--- `moved` is `{ from = n, to = n }` on the frame a tab was dropped on another, else nil.
function tabbar.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local strip = o.rect
  local tabs = o.tabs or {}
  local count = #tabs
  local font = o.font or t.font.small
  local line_h = text.line_height(font)
  local reorderable = o.on_move ~= nil

  local index = o.index or 1
  if count > 0 then index = math.max(1, math.min(count, index)) end

  local closed_id, moved = nil, nil

  -- The strip's own metrics, in one place, because every one of them is used twice: once to
  -- lay a tab out and once to decide how much of the label survives.
  local pad = t.space.md
  local gap = t.space.xs
  local close_w = math.floor(font:getHeight() + gap) -- a comfortable X target
  -- The floor has to hold the X *and* enough label to read, or a shrunken strip becomes a row
  -- of bare crosses. "MM..." is the shortest string that still tells two documents apart, so
  -- it is what the floor is measured against -- honest across fonts and DPI scales.
  local min_label = o.min_label_width or math.max(t.space.xl, font:getWidth("MM") + font:getWidth("..."))
  local min_w = o.min_width or (pad + close_w + gap * 2 + min_label)
  local new_w = o.on_new and math.max(math.floor(font:getHeight() + t.space.sm), t.min_target or 0) or 0
  local avail = math.max(0, strip.w - new_w)

  -- Keyboard first, exactly like `widgets.tabs`: the strip owns focus so tab does not stop on
  -- every document, and the arrows walk the documents instead. Wrapping is deliberate -- a
  -- strip is a ring, and the person pressing left at the first tab wants the last one.
  if count > 0 and ui:has_keyboard(id) then
    if ui:take_key("left") then index = ((index - 2) % count) + 1 end
    if ui:take_key("right") then index = (index % count) + 1 end
    if ui:take_key("home") then index = 1 end
    if ui:take_key("end") then index = count end
  end

  -- Registered before the tabs so that every tab, and every X inside a tab, wins the hit test.
  ui:zone({ id = id, rect = strip, focusable = true, role = "tablist",
    label = o.label or "tabs", value = index, cursor = "hand" })

  local wanted, widths = {}, {}
  for position = 1, count do
    local tab = tabs[position]
    -- A tab is [pad][label][gap][X][gap], or [pad][label][pad] when it cannot be closed.
    local wanted_width = font:getWidth(tab.label or "") + (tab.closable and pad + close_w + gap * 2 or pad * 2)
    wanted[position] = math.max(min_w, wanted_width)
    widths[position] = wanted[position]
  end
  local total = fit(widths, wanted, avail, min_w)

  -- Clip only when the strip actually overflows: an unconditional push_clip costs the real
  -- backend a stencil switch every frame for a case that is usually not happening.
  local clip_w = math.min(avail, total)
  local clipping = total > avail and clip_w > 0
  if clipping then ui.backend.push_clip(strip.x, strip.y, clip_w, strip.h) end

  local x = strip.x
  for position = 1, count do
    -- Lua 5.1 closures over a loop variable are a trap; copy it and the frame is honest.
    local at = position
    local tab = tabs[at]
    local room = avail - (x - strip.x)
    -- Stop rather than shave: half a tab at the edge is not a document you can read, and its
    -- X would be a 6px target. The clip is belt-and-braces, not the layout.
    if room < math.min(min_w, widths[at]) then break end
    -- Never wider than what is left: a zone that sticks out of the rect would swallow clicks
    -- that belong to whatever the program drew to the right of the strip.
    local w = math.min(widths[at], room)
    if w <= 0 then break end

    local tab_rect = rect.new(x, strip.y, w, strip.h)
    local tab_id = string.format("%s:tab:%d", tostring(id), at)
    local close_id = tab_id .. ":close"
    local on = at == index
    local hot = ui:is_hovered(tab_id)

    -- A tab is a surface, not a button: it keeps the strip's own weight and the accent
    -- underline is the only thing that says "you are here".
    if on then
      widgets.fill(ui, tab_rect, o.active_fill or t.color.panel2)
      widgets.fill(ui, rect.new(tab_rect.x, tab_rect.y + tab_rect.h - t.hairline,
        tab_rect.w, t.hairline), o.accent or t.color.accent)
    elseif hot then
      widgets.fill(ui, tab_rect, t.color.hover)
    end
    if not on then
      -- A hairline between neighbours: it is what makes a row of tabs read as a series of
      -- documents rather than one bar with text on it.
      widgets.fill(ui, rect.new(tab_rect.x + tab_rect.w - t.hairline, tab_rect.y + t.space.xs,
        t.hairline, tab_rect.h - t.space.xs * 2), t.color.line)
    end

    -- The label owns whatever the paddings leave. Ellipsized, never overflowed: a tab that
    -- spills its text into the next one is a tab you cannot read either.
    local label_right = tab.closable and (close_w + gap * 2) or pad
    local label_w = math.max(0, w - pad - label_right)
    local shown = text.ellipsize(tab.label or "", font, label_w)
    text.draw(ui.backend, shown,
      tab_rect.x + pad, tab_rect.y + (tab_rect.h - line_h) / 2, {
        font = font,
        color = on and t.color.ink or (hot and t.color.ink_dim or t.color.mute),
      })

    ui:zone({
      id = tab_id, rect = tab_rect, role = "tab", label = tab.label or "", value = on,
      focus_target = id, cursor = "hand", truncated = shown ~= (tab.label or "") or nil,
      draggable = reorderable and not ui:is_touch() or nil,
      -- A strip only accepts a tab from itself: two editors side by side must not trade
      -- documents by accident, and a tab dropped on itself is not a move.
      accepts = reorderable and function(payload)
        return payload ~= nil and payload.kind == "tab" and payload.list == id
          and payload.from ~= at
      end or nil,
    })

    if tab.closable and label_w > 0 then
      local close_rect = rect.new(tab_rect.x + w - close_w - gap,
        tab_rect.y + (tab_rect.h - close_w) / 2, close_w, close_w)
      local close_hot = ui:is_hovered(close_id)
      if close_hot then
        widgets.fill(ui, close_rect, t.alpha(t.color.bad, 0.22), t.radius_sm)
      end
      -- Two strokes, not a glyph: a cross the theme font may not carry is a font problem.
      local arm = close_w * 0.28
      local cx, cy = rect.center(close_rect)
      local mark = close_hot and t.color.ink or t.color.faint
      widgets.line(ui, cx - arm, cy - arm, cx + arm, cy + arm, mark)
      widgets.line(ui, cx + arm, cy - arm, cx - arm, cy + arm, mark)
      -- The cross keeps its size; the target around it is at least the theme's minimum and
      -- stays inside its own tab.
      ui:zone({ id = close_id, rect = rect.grow_to(close_rect, t.min_target or 0, tab_rect), role = "button",
        cursor = "hand", label = "Close " .. (tab.label or "") })
      -- Only note it here. `on_close` runs after the loop: the program's natural response is
      -- to remove the tab from the very list this loop is walking.
      if ui:clicked(close_id) then closed_id = tab.id end
    end

    if reorderable then
      -- The carry starts after the threshold, and only once: `begin_drag` refuses a second
      -- payload, so the `is_dragging_payload` guard keeps this a one-way door per press.
      if ui:is_dragging(tab_id) and not ui:is_dragging_payload() then
        local dx = select(1, ui:drag_delta())
        if math.abs(dx) >= DRAG_THRESHOLD then
          ui:begin_drag({ kind = "tab", from = at, list = id }, { label = tab.label })
        end
      end
      -- The X sits on top of the tab, so a drop that lands on it is still a drop on the tab.
      local payload = ui:dropped_on(tab_id) or ui:dropped_on(close_id)
      if payload then moved = { from = payload.from, to = at } end   -- `on_move` runs after the loop
      if ui:is_drop_hover(tab_id) or ui:is_drop_hover(close_id) then
        -- Where it would land: the half of the target the pointer is in. An insertion line
        -- says "between these two", which is what a move actually means.
        local px = select(1, ui:pointer_at())
        local edge = px < tab_rect.x + tab_rect.w / 2 and tab_rect.x or tab_rect.x + tab_rect.w
        -- Clamped to the strip: feedback that spills out of the rect is feedback in the pane
        -- next door.
        edge = math.max(strip.x, math.min(edge, strip.x + avail))
        ui.backend.set_color(t.color.accent)
        ui.backend.rect("fill", edge - 1, strip.y + 1, 2, strip.h - 2, 1)
        ui.backend.circle("fill", edge, strip.y + 1, 2.5)
        ui.backend.circle("fill", edge, strip.y + strip.h - 1, 2.5)
      end
    end

    if ui:clicked(tab_id) then index = at end

    x = x + w
  end

  if clipping then ui.backend.pop_clip() end

  -- The callbacks, now that nothing is iterating `tabs`. A program closes a tab by removing it
  -- from its list and reorders by moving it; doing either in the middle of the loop above
  -- left the loop reading entries that were no longer there.
  if closed_id ~= nil and o.on_close then o.on_close(closed_id) end
  if moved and o.on_move then o.on_move(moved.from, moved.to) end
  local remaining = #tabs
  if remaining > 0 and index > remaining then index = remaining end

  if o.on_new and new_w > 0 then
    local new_id = tostring(id) .. ":new"
    local new_rect = rect.new(strip.x + strip.w - new_w, strip.y, new_w, strip.h)
    local new_hot = ui:is_hovered(new_id)
    local new_focus = ui:is_focused(new_id)
    if new_hot or new_focus then
      widgets.fill(ui, rect.inset(new_rect, t.space.xs), t.color.hover, t.radius_sm)
    end
    -- A plus from two lines: same reason as the close cross.
    local arm = math.min(new_rect.w, new_rect.h) * 0.2
    local cx, cy = rect.center(new_rect)
    local mark = (new_hot or new_focus) and t.color.ink or t.color.mute
    widgets.line(ui, cx - arm, cy, cx + arm, cy, mark)
    widgets.line(ui, cx, cy - arm, cx, cy + arm, mark)
    ui:zone({ id = new_id, rect = new_rect, focusable = true, role = "button",
      label = "New tab", cursor = "hand" })
    if ui:clicked(new_id) or (new_focus and ui:take_key("enter")) then o.on_new() end
  end

  if ui:is_focused(id) then
    widgets.stroke(ui, rect.inset(strip, -2), t.alpha(t.color.accent, 0.5), t.radius_sm + 2)
  end

  return index, closed_id, moved
end

return tabbar
