-- A text field: one line, or many, with a caret that behaves.
--
-- The value is the program's; the *editing session* (caret, selection, undo, scroll) is the
-- widget's and lives in `ui:state(id)`. The field returns its value, so a form reads:
--
--   self.name, changed = field.widget(ui, { id = "name", rect = r, value = self.name })
--
-- Keys are consumed while the field is focused, which is what stops a global "q" shortcut
-- from firing in the middle of a word. Unhandled keys (accelerators) stay in the queue.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local bidi = require("modules.core.bidi")
local utf8x = require("modules.core.utf8x")
local Edit = require("modules.core.textedit")
local textlayout = require("modules.core.textlayout")
local menu = require("modules.core.menu")

local field = {}

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

--- Logical lines, with the codepoint index each one starts at (`from` = carets before it).
local function lines_of(content)
  local out = {}
  local from, at = 0, 1
  while true do
    local nl = content:find("\n", at, true)
    local piece = nl and content:sub(at, nl - 1) or content:sub(at)
    out[#out + 1] = { from = from, text = piece }
    if not nl then break end
    from = from + utf8x.len(piece) + 1
    at = nl + 1
  end
  return out
end

-- Source lines, plus the caret index each one starts at. Cached in the field state while the
-- text is unchanged: a gutter and a highlighter both need to know which source line a visual
-- (wrapped) line belongs to, and neither should rescan the document every frame.
local function source_lines_of(content)
  local out, starts = {}, { 0 }
  local at = 1
  while true do
    local nl = content:find("\n", at, true)
    local piece = nl and content:sub(at, nl - 1) or content:sub(at)
    out[#out + 1] = piece
    if not nl then break end
    at = nl + 1
    starts[#starts + 1] = starts[#starts] + utf8x.len(piece) + 1
  end
  return out, starts
end

local function line_index_of(lines, caret)
  for index = #lines, 1, -1 do
    if caret >= lines[index].from then return index end
  end
  return 1
end

local function state_of(ui, id)
  local state = ui:state(id)
  if not state.edit then state.edit = Edit.new("") end
  state.scroll_x = state.scroll_x or 0
  state.scroll_y = state.scroll_y or 0
  return state
end

local function is_command(ui, event)
  return event.mods and (event.mods[ui.mod_key] or event.mods.cmd) or false
end

--- Returns true when the field used the key. Accelerators are left alone on purpose.
local function handle_key(ui, state, o, event, lines)
  local edit = state.edit
  local key = event.key
  local mods = event.mods or {}
  local command = is_command(ui, event)
  local shift = mods.shift
  local word = command or mods.alt
  -- In an RTL line, Left moves toward the visual left, which is the *next* logical character.
  -- Editing is logical; the arrows are visual.
  local current_line = lines[textlayout.index_of(lines, edit.caret)]
  local rtl_line = bidi.base_direction(current_line.text) == "rtl"

  if command then
    if key == "a" then edit:select_all() return true end
    -- A password field never puts its text on the clipboard: copy and cut are consumed and
    -- do nothing (cut does not delete either), as the context menu disables them.
    if key == "c" then
      if not o.password then ui:clipboard_set(edit:selected()) end
      return true
    end
    if key == "x" then
      if not o.readonly and not o.password then
        ui:clipboard_set(edit:cut(ui.time))
        ui:mark_edited(o.id)
        state.changed = true
      end
      return true
    end
    if key == "v" then
      if not o.readonly then
        edit:paste(ui:clipboard_get(), ui.time)
        ui:mark_edited(o.id)
        state.changed = true
      end
      return true
    end
    if key == "z" then
      if not o.readonly then
        if shift then edit:redo() else edit:undo() end
        ui:mark_edited(o.id)
        state.changed = true
      end
      return true
    end
    if key == "y" then
      if not o.readonly then
        edit:redo()
        ui:mark_edited(o.id)
        state.changed = true
      end
      return true
    end
    if key == "home" then edit:set_caret(0, shift) return true end
    if key == "end" then edit:set_caret(edit:len(), shift) return true end
  end

  if key == "left" then
    local direction = rtl_line and 1 or -1
    if word then edit:move_word(direction, shift) else edit:move(direction, shift) end
    state.goal_col = nil
    return true
  end
  if key == "right" then
    local direction = rtl_line and -1 or 1
    if word then edit:move_word(direction, shift) else edit:move(direction, shift) end
    state.goal_col = nil
    return true
  end
  if key == "up" or key == "down" then
    if o.multiline then
      if o.wrap then
        local direction = key == "up" and -1 or 1
        local to, goal = textlayout.move(lines, edit.caret, direction, state.goal_col)
        state.goal_col = goal
        edit:set_caret(to, shift)
      else
        edit:move_line(key == "up" and -1 or 1, shift)
      end
    end
    return true
  end
  if key == "pageup" or key == "pagedown" then
    if o.multiline then
      local direction = key == "pageup" and -1 or 1
      local page = math.floor(o.rect.h / math.max(1, text.line_height(o.font or ui.theme.font.body))) - 1
      if o.wrap then
        for _ = 1, math.max(1, page) do
          local to, goal = textlayout.move(lines, edit.caret, direction, state.goal_col)
          state.goal_col = goal
          edit:set_caret(to, true)
        end
        if not shift then edit.anchor = nil end
      else
        edit:page(page, direction, shift)
      end
    end
    return true
  end
  if key == "home" then
    if o.wrap and o.multiline then
      local from = textlayout.bounds(lines, edit.caret)
      edit:set_caret(from, shift)
    else
      edit:home(shift)
    end
    state.goal_col = nil
    return true
  end
  if key == "end" then
    if o.wrap and o.multiline then
      local _, to = textlayout.bounds(lines, edit.caret)
      edit:set_caret(to, shift)
    else
      edit:finish(shift)
    end
    state.goal_col = nil
    return true
  end

  if key == "backspace" then
    if not o.readonly then
      edit:backspace(ui.time, word)
      ui:mark_edited(o.id)
      state.changed = true
    end
    return true
  end
  if key == "delete" then
    if not o.readonly then
      edit:delete(ui.time, word)
      ui:mark_edited(o.id)
      state.changed = true
    end
    return true
  end

  if key == "enter" then
    -- Multiline: Enter breaks the line, and so does Shift+Enter. `submit = "enter"` is the
    -- chat split: plain Enter submits and Shift+Enter is the newline. A single-line field
    -- always submits.
    if o.multiline and not o.readonly then
      local submits = o.submit == "enter" and not shift
      if not submits then
        edit:insert("\n", ui.time, "type")
        ui:mark_edited(o.id)
        state.changed = true
        return true
      end
    end
    state.submitted = true
    return true
  end

  -- A printable key with no command modifier belongs to the field even though the character
  -- will arrive as a text event: consuming it keeps single-letter shortcuts out of prose.
  if not command and not mods.alt and #key == 1 then return true end
  return false
end

--- Where does a click land? Measured on the real font, through the same wrap-free layout
--- the field draws with, so the caret is always under the pointer.
local function caret_from_point(o, state, font, px, py, pad, lines, gutter_w)
  local inner = rect.inset(o.rect, pad)
  inner.x = inner.x + (gutter_w or 0)
  inner.w = math.max(0, inner.w - (gutter_w or 0))
  local edit = state.edit
  if not o.multiline then
    local shown = o.password and string.rep("*", edit:len()) or edit.text
    local line_x = inner.x
    if bidi.base_direction(shown) == "rtl" then
      line_x = inner.x + inner.w - text.width(font, shown)
    end
    return text.caret_at(font, shown, px - line_x + state.scroll_x)
  end
  local lh = text.line_height(font)
  local index = clamp(math.floor((py - inner.y + state.scroll_y) / lh) + 1, 1, #lines)
  local line = lines[index]
  local shown = o.password and string.rep("*", utf8x.len(line.text)) or line.text
  local line_x = inner.x
  if bidi.base_direction(shown) == "rtl" then
    line_x = inner.x + inner.w - text.width(font, shown)
  end
  return line.from + text.caret_at(font, shown, px - line_x + state.scroll_x)
end

--- Draw a visual line as coloured runs. `spans` are source-line codepoint ranges
--- (`{ from, to, kind }`), `offset` is how many codepoints into that source line this visual
--- line starts. Anything not covered by a span is drawn in `plain`.
local function draw_spans(ui, font, x, y, shown, spans, offset, colors, plain)
  local length = utf8x.len(shown)
  local cursor = 1
  local at = x

  local function piece(from, to, color)
    if to < from then return end
    local part = utf8x.sub(shown, from, to)
    if part == "" then return end
    text.draw(ui.backend, part, at, y, { font = font, color = color or plain })
    at = at + text.width(font, part)
  end

  for _, span in ipairs(spans) do
    local from = math.max(span.from or 1, offset + 1)
    local to = math.min(span.to or length, offset + length)
    if to >= from then
      local local_from = from - offset
      local local_to = to - offset
      if local_from > cursor then piece(cursor, local_from - 1, plain) end
      piece(local_from, local_to, span.color or colors[span.kind] or plain)
      if local_to >= cursor then cursor = local_to + 1 end
    end
  end
  if cursor <= length then piece(cursor, length, plain) end
end

--- Draw and edit a field.
---   id, rect, value, font, multiline, password, placeholder, readonly, enabled,
---   max_length, pad, label
---   zone_label             the accessible name, when the caller draws its own label (a form
---                          that lays out labels itself must not pass `label`, which draws one)
---   submit = "enter"       multiline only: Enter submits and Shift+Enter inserts the newline
---                          (the chat split). Without it both insert a newline.
---   gutter / line_numbers  draw source line numbers in a left gutter
---   highlight              (line_text, line_number) -> { { from, to, kind, color? } }
---   highlight_colors       kind -> colour; defaults to the theme's role colours
---   keyboard               the on-screen keyboard layout to offer ("qwerty", "numeric"; see osk.lua)
--- Returns value, changed, submitted.
function field.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local font = o.font or t.font.body
  local pad = o.pad or t.space.sm
  local enabled = o.enabled ~= false
  local state = state_of(ui, id)
  local edit = state.edit
  -- `value` is the model. When it is nil there is no model, so the widget must not "correct" the text: the old
  -- default (nil means "") reset what the user typed on every frame, which is indistinguishable from a dead
  -- keyboard and cost a whole afternoon to find. Passing a value still wins, as it should.
  local value = o.value == nil and edit.text or tostring(o.value)
  local forced = false

  -- `set_value` from an accessibility action arrives between frames, when the program's value is
  -- the old one. Adopt it here, before the normal sync, or the program would overwrite it.
  if state.pending_value ~= nil then
    value = tostring(state.pending_value)
    state.pending_value = nil
    edit:reset(value)
    state.emitted = value
    state.scroll_x, state.scroll_y = 0, 0
    forced = true
  end

  -- Adopt a value written by the program; never fight the model mid-edit. `emitted` is what this
  -- widget returned last frame, so a program that ignores the return value still works.
  if value ~= edit.text and value ~= state.emitted then
    edit:reset(value)
    state.scroll_x, state.scroll_y = 0, 0
  end
  -- An edit made from the touch menu (it runs after the field has drawn) is reported now.
  state.changed = forced or state.menu_changed == true
  state.menu_changed = nil
  state.submitted = false

  local focus = ui:is_focused(id)
  -- The caret blinks on the animation clock; the loop needs a real deadline or it would freeze
  -- between frames. Two wakes a second, and only while a field has focus.
  if focus then ui:request_frame(0.53) end
  local lh = text.line_height(font)
  -- Where the glyphs sit inside a line box: centred in a single-line field, top in a
  -- multiline one (whose lines are spaced `lh` apart from the top).
  local glyph_dy = o.multiline and 0 or math.floor((lh - font:getHeight()) / 2)
  local gutter_on = (o.gutter or o.line_numbers) and o.multiline and not o.password
  local wants_source = gutter_on or o.highlight ~= nil

  local function build_layout()
    local source_lines, source_starts
    if wants_source then
      if state.source_text ~= edit.text then
        state.source_text = edit.text
        state.source_lines, state.source_starts = source_lines_of(edit.text)
      end
      source_lines, source_starts = state.source_lines, state.source_starts
    end
    local gutter_w = 0
    if gutter_on then
      local digits = math.max(1, #tostring(#source_lines))
      gutter_w = text.width(t.font.small, string.rep("9", digits)) + t.space.md
    end
    local inner = rect.inset(o.rect, pad)
    if not o.multiline then
      -- One line box, centred. Insetting by `pad` vertically too left 14px of a 30px control
      -- for a 17px face, and the clip took the descenders off every g, y and p.
      inner.y = o.rect.y + math.floor((o.rect.h - lh) / 2)
      inner.h = lh
    end
    inner.x = inner.x + gutter_w
    inner.w = math.max(0, inner.w - gutter_w)
    local lines = o.wrap and o.multiline
      and textlayout.lines(edit.text, font, inner.w)
      or lines_of(edit.text)
    return source_lines, source_starts, gutter_w, inner, lines
  end

  local source_lines, source_starts, gutter_w, inner, lines = build_layout()

  -- Pointer: place the caret, start a drag-select, or extend by a click.
  if enabled then
    if ui:is_pressed(id) then
      local px, py = ui:press_point()
      local caret = caret_from_point(o, state, font, px, py, pad, lines, gutter_w)
      local clicks = ui:clicks()
      if clicks >= 3 then
        edit:select_all()
      elseif clicks == 2 then
        local from = utf8x.word_left(edit.text, caret)
        local to = utf8x.word_right(edit.text, caret)
        edit:set_caret(from)
        edit.anchor = to
      else
        local extend = ui:mods().shift
        edit:set_caret(caret, extend)
        -- A plain click starts a fresh selection here; a shift-click keeps the old anchor,
        -- which is the whole point of shift-clicking.
        if not extend then edit.anchor = edit.caret end
      end
    end
    if ui:is_dragging(id) then
      local px, py = ui:pointer_at()
      local caret = caret_from_point(o, state, font, px, py, pad, lines, gutter_w)
      edit:set_caret(caret, true)
    end
    -- Touch: a long press selects the word under the finger (or keeps the selection it is
    -- in) and offers what a keyboard would: cut, copy, paste, select all.
    if ui:right_clicked(id) and ui:is_touch() and ui.right_click_point then
      field.touch_menu(ui, o, state, caret_from_point(o, state, font,
        ui.right_click_point.x, ui.right_click_point.y, pad, lines, gutter_w))
    end
  end

  -- Keys, in arrival order -- and only the ones that reach this field: behind a layer that
  -- owns the keyboard (an open menu, a dialog) the field stays focused but takes nothing.
  if focus and enabled and not o.readonly_keyboard and ui:keyboard_here() then
    local index = 1
    while index <= #ui.pending_keys do
      if handle_key(ui, state, o, ui.pending_keys[index], lines) then
        table.remove(ui.pending_keys, index)
      else
        index = index + 1
      end
    end
  end

  -- Text, in arrival order. Only a focused, editable field the keyboard reaches takes it.
  if focus and enabled and not o.readonly and ui:keyboard_here() then
    while true do
      local chunk = ui:take_text()
      if not chunk then break end
      chunk = chunk:gsub("[\r\n]", o.multiline and "\n" or "")
      if chunk ~= "" then
        -- The length after the edit: typing over a selection replaces it.
        local from, to = edit:range()
        local replaced = from and (to - from + 1) or 0
        if not o.max_length or edit:len() - replaced + utf8x.len(chunk) <= o.max_length then
          edit:insert(chunk, ui.time, "type")
          ui:mark_edited(id)
          state.changed = true
        end
      end
    end
  end

  if not focus and state.was_focused then edit.anchor = nil end
  state.was_focused = focus

  -- Editing changed the text: the visual lines used for drawing and scrolling are the new
  -- ones, never the previous frame's.
  source_lines, source_starts, gutter_w, inner, lines = build_layout()

  -- Which source line each visual (wrapped) line belongs to. A gutter numbers the first visual
  -- line only; a highlighter needs the source line's text and the visual line's offset into it.
  if source_starts then
    local source = 1
    for _, current in ipairs(lines) do
      while source < #source_starts and source_starts[source + 1] <= current.from do
        source = source + 1
      end
      current.source = source
    end
  end

  -- Keep the caret in view.
  local line_index = textlayout.index_of(lines, edit.caret)
  local line = lines[line_index]
  local column = edit.caret - line.from
  local shown_line = o.password and string.rep("*", utf8x.len(line.text)) or line.text
  local caret_x = text.caret_x(font, shown_line, column)
  if o.multiline then
    local view_h = math.max(lh, inner.h)
    local top = (line_index - 1) * lh
    -- The wheel moves the view without moving the caret, so "am I following the caret" has to be a remembered
    -- decision rather than one recomputed each frame: following it below would pull the view back on the very
    -- next frame and the wheel would look like it did nothing at all.
    --
    -- `wheel_delta` answers only for the zone the pointer is over, which is what is wanted -- a wheel over a
    -- transcript beside this field must not scroll the field too.
    local dy = 0
    if o.id and ui.wheel_delta then
      local _, wheel_y = ui:wheel_delta(o.id)
      dy = wheel_y or 0
    end
    -- A finger panning the field moves its view by pixels, the wheel's way round.
    local pan_y = 0
    if ui:touch_zone() == id then pan_y = select(2, ui:touch_pan()) or 0 end
    -- The caret is in view *before* this frame's wheel is applied, which is what decides whether the reader has
    -- since come back to it. Asking after the scroll cannot tell the two apart: a caret in the middle of the text
    -- stays in view through several notches of the wheel, so the flag would be set straight back to "follow" and
    -- the view would snap home on the same frame -- a wheel that visibly does nothing, on a field that can scroll.
    local caret_top = (line_index - 1) * lh
    local caret_was_in_view = caret_top >= state.scroll_y and caret_top + lh <= state.scroll_y + view_h

    if dy ~= 0 or pan_y ~= 0 then
      state.follow_caret = false
      -- The sign is the toolkit's own convention (`Scroll:wheel` does `target - dy`): a positive delta
      -- is a wheel pushed away from the reader, which moves the view down the document.
      state.scroll_y = clamp(state.scroll_y + dy * lh * 3 - pan_y, 0, math.max(0, #lines * lh - view_h))
    elseif state.follow_caret ~= false then
      if top - state.scroll_y < 0 then state.scroll_y = top end
      if top + lh - state.scroll_y > view_h then state.scroll_y = top + lh - view_h end
      state.scroll_y = clamp(state.scroll_y, 0, math.max(0, #lines * lh - view_h))
    end

    -- Coming back to the caret hands control to it again -- but only if it was *away*, which is the case the
    -- reader is asking for by scrolling back. Scroll far enough that the caret leaves the view and returns, and
    -- typing follows again; scroll one notch with the caret still on screen, and the view stays where it was put.
    if not caret_was_in_view and state.follow_caret == false then
      local now_top = (line_index - 1) * lh
      if now_top >= state.scroll_y and now_top + lh <= state.scroll_y + view_h then
        state.follow_caret = true
      end
    end
    state.scroll_x = 0
  elseif not bidi.is_rtl(line.text) then
    local view_w = math.max(1, inner.w)
    if caret_x - state.scroll_x > view_w - 2 then
      state.scroll_x = caret_x - view_w + 2
    elseif caret_x - state.scroll_x < 0 then
      state.scroll_x = caret_x
    end
  end

  -- Draw.
  local border = focus and t.color.accent or (ui:is_hovered(id) and t.color.line_strong or t.color.line)
  ui.backend.set_color(o.background or t.color.sunk)
  ui.backend.rect("fill", o.rect.x, o.rect.y, o.rect.w, o.rect.h, t.radius_sm)
  ui.backend.set_color(border)
  ui.backend.rect("line", o.rect.x + 0.5, o.rect.y + 0.5, o.rect.w - 1, o.rect.h - 1, t.radius_sm)
  if focus then
    ui.backend.set_color(t.alpha(t.color.accent, 0.25))
    ui.backend.rect("line", o.rect.x - 1.5, o.rect.y - 1.5, o.rect.w + 3, o.rect.h + 3, t.radius_sm + 2)
  end

  local clip = rect.intersect(o.rect,
    rect.new(inner.x - gutter_w, inner.y, inner.w + gutter_w, inner.h))
  if clip then
    ui.backend.push_clip(clip.x, clip.y, clip.w, clip.h)
    local from, to = edit:range()
    local text_color = enabled and (o.color or t.color.ink) or t.color.faint
    local y = inner.y - state.scroll_y
    local syntax_colors = o.highlight_colors or {
      keyword = t.color.accent, type = t.color.info, string = t.color.violet,
      number = t.color.warn, comment = t.color.faint, literal = t.color.warn,
      heading = t.color.accent, link = t.color.info, preproc = t.color.violet,
      variable = t.color.info, quote = t.color.mute,
    }
    local span_cache = {}
    local last_source = nil

    if gutter_on then
      ui.backend.set_color(t.color.line)
      ui.backend.rect("fill", inner.x - t.space.xs, inner.y,
        math.max(1, t.hairline), inner.h)
    end

    if edit.text == "" and o.placeholder then
      text.draw(ui.backend, o.placeholder, inner.x, inner.y + glyph_dy, { font = font, color = t.color.faint })
    end

    for index, current in ipairs(lines) do
      local line_y = y + (index - 1) * lh
      local current_source = source_lines and current.source or nil
      local draw_number = gutter_on and current_source ~= nil and current_source ~= last_source
      if current_source ~= nil then last_source = current_source end
      if draw_number and line_y + lh >= inner.y and line_y <= inner.y + inner.h then
        local gutter_font = t.font.small
        local gutter_y = text.middle(line_y, lh, gutter_font)
        text.draw(ui.backend, tostring(current_source), o.rect.x + pad, gutter_y, {
          font = gutter_font, color = o.gutter_color or t.color.faint,
          align = "right", width = math.max(0, gutter_w - t.space.sm),
        })
      end

      if line_y + lh >= inner.y and line_y <= inner.y + inner.h then
        local shown = o.password and string.rep("*", utf8x.len(current.text)) or current.text
        local x = inner.x - state.scroll_x
        if bidi.base_direction(shown) == "rtl" then
          x = inner.x + inner.w - text.width(font, shown) - state.scroll_x
        end
        if from then
          local line_from = current.from
          local line_to = current.from + utf8x.len(current.text)
          local a = math.max(from - 1, line_from)
          local b = math.min(to, line_to)
          if b > a then
            local x1 = x + text.caret_x(font, shown, a - line_from)
            local x2 = x + text.caret_x(font, shown, b - line_from)
            if x1 > x2 then x1, x2 = x2, x1 end
            ui.backend.set_color(t.color.sel)
            ui.backend.rect("fill", x1, line_y, math.max(1, x2 - x1), lh)
          end
        end

        local spans
        if o.highlight and current_source and not o.password then
          spans = span_cache[current_source]
          if spans == nil then
            spans = o.highlight(source_lines[current_source] or "", current_source) or false
            span_cache[current_source] = spans
          end
        end
        if spans and #spans > 0 and not bidi.is_rtl(shown) then
          local offset = current.from - source_starts[current_source]
          draw_spans(ui, font, x, line_y + glyph_dy, shown, spans, offset, syntax_colors, text_color)
        else
          text.draw(ui.backend, shown, x, line_y + glyph_dy, { font = font, color = text_color })
        end
      end
    end

    if focus then
      local caret_line = lines[line_index]
      local caret_y = y + (line_index - 1) * lh
      local caret_shown = o.password and string.rep("*", utf8x.len(caret_line.text)) or caret_line.text
      local caret_base = inner.x - state.scroll_x
      if bidi.base_direction(caret_shown) == "rtl" then
        caret_base = inner.x + inner.w - text.width(font, caret_shown) - state.scroll_x
      end
      local cx = caret_base + text.caret_x(font, caret_shown, edit.caret - caret_line.from)
      -- The IME pre-edit sits at the caret, underlined, and is not part of the value until
      -- the host commits it. The caret follows it so a candidate window points at the text.
      local ime = ui:ime_preedit()
      local preedit_width = 0
      if ime and ime.text ~= "" then
        local preedit = ime.text
        text.draw(ui.backend, preedit, cx, caret_y + glyph_dy, { font = font, color = t.color.accent })
        preedit_width = font:getWidth(preedit)
        ui.backend.set_color(t.color.accent)
        ui.backend.rect("fill", cx, caret_y + lh - 1, preedit_width, math.max(1, t.hairline))
      end
      ui:ime_rect(cx + preedit_width, caret_y + 1, 1, lh - 2)
      if ui:caret_visible(id) then
        ui.backend.set_color(t.color.accent)
        ui.backend.rect("fill", cx + preedit_width, caret_y + 1, math.max(1, t.hairline), lh - 2)
      end
    end
    ui.backend.pop_clip()

    -- The bar, drawn outside the text clip so it is never cut in half. A multiline field that can scroll and
    -- shows nothing to say so is a field whose extra text is invisible: the wheel works, the caret moves, and the
    -- reader cannot tell there is anything above the first line. Same geometry as `scroll.area` -- a 2px track 8px
    -- from the right edge and a 6px thumb -- so the two surfaces read the same.
    if o.multiline and o.scrollbar ~= false and #lines * lh > inner.h then
      local bar = rect.new(o.rect.x + o.rect.w - t.space.sm - 2, inner.y, 6, inner.h)
      local span = #lines * lh
      -- The thumb's length is the fraction of the document on screen; its travel is what is left of the track.
      -- The floor keeps it grabbable in a very long log, where the honest fraction would be a hairline.
      local length = math.max(18, bar.h * (inner.h / span))
      local travel = math.max(0, bar.h - length)
      local ratio = state.scroll_y / math.max(1, span - inner.h)
      local thumb = rect.new(bar.x, bar.y + ratio * travel, bar.w, length)

      ui.backend.set_color(t.alpha(t.color.line, 0.55))
      ui.backend.rect("fill", bar.x + 2, bar.y, 2, bar.h, 1)
      ui.backend.set_color(t.color.line_strong)
      ui.backend.rect("fill", thumb.x, thumb.y, thumb.w, thumb.h, 3)
    end
  end

  if o.label then
    text.draw(ui.backend, o.label, o.rect.x, o.rect.y - lh - 2,
      { font = t.font.small, color = t.color.mute })
  end

  state.emitted = edit.text
  local exported = edit.text
  if o.password then exported = nil end
  ui:zone({
    id = id, rect = o.rect, focusable = enabled, draggable = enabled,
    -- A multiline field is scrollable, and says so, or the wheel never reaches it: `router` only routes a wheel
    -- event to a zone carrying this flag, so without it `wheel_delta` answers 0 forever and the field looks
    -- inert under the wheel while being perfectly able to scroll.
    scrollable = o.multiline or nil,
    role = "textbox", label = o.zone_label or o.label or o.placeholder or "text",
    value = exported, disabled = not enabled,
    readonly = o.readonly or nil,
    keyboard = o.keyboard,        -- an on-screen keyboard layout name ("numeric"), for `osk`
    -- A finger dragging over a field pans the view it is in; touch selects with a long press.
    touch_pan = true,
    secret = o.password or nil,
    -- What a reader of the zone needs to know about editing it (the agent's `program_text`).
    multiline = o.multiline or nil, readonly = o.readonly or nil, max_length = o.max_length,
    cursor = enabled and "ibeam" or nil,
    on_set = function(new_value)
      state.pending_value = tostring(new_value or "")
    end,
  })
  local menu_id = "field:" .. tostring(id)
  if menu.context_open(ui, menu_id) then ui:defer(function() menu.context(ui, menu_id) end) end
  return edit.text, state.changed, state.submitted
end

--- The touch edit menu at a long press on caret position `caret`. The menu's taps blur the
--- field for a frame, so each action restores the selection it was opened on first.
function field.touch_menu(ui, o, state, caret)
  local edit = state.edit
  local from, to = edit:range()
  if not (from and caret >= from - 1 and caret <= to) then
    edit:set_caret(utf8x.word_left(edit.text, caret))
    edit.anchor = utf8x.word_right(edit.text, caret)
    if edit.anchor == edit.caret then edit.anchor = nil end
  end
  local saved = { caret = edit.caret, anchor = edit.anchor }
  local function restore()
    edit.caret, edit.anchor = saved.caret, saved.anchor
  end
  local function changed()
    ui:mark_edited(o.id)
    state.menu_changed = true
    ui:focus_on(o.id)
  end
  local selected = edit.anchor ~= nil and edit.anchor ~= edit.caret
  local writable = not o.readonly and o.enabled ~= false
  local point = ui.right_click_point
  menu.open_context(ui, "field:" .. tostring(o.id), point.x, point.y, {
    { label = "Cut", enabled = selected and writable and not o.password, action = function()
      restore()
      ui:clipboard_set(edit:cut(ui.time))
      changed()
    end },
    { label = "Copy", enabled = selected and not o.password, action = function()
      restore()
      ui:clipboard_set(edit:selected())
      ui:focus_on(o.id)
    end },
    { label = "Paste", enabled = writable, action = function()
      restore()
      edit:paste(ui:clipboard_get() or "", ui.time)
      changed()
    end },
    { label = "Select all", action = function()
      edit:select_all()
      ui:focus_on(o.id)
    end },
  })
end

--- Set a field's value from code (a reset button, a loaded record).
function field.set(ui, id, value)
  local state = state_of(ui, id)
  state.edit:reset(value or "")
  state.emitted = state.edit.text
  state.scroll_x, state.scroll_y = 0, 0
  state.follow_caret = true
  ui:invalidate()
end

--- The field's current text from its editing session (what the user has typed so far).
function field.value(ui, id)
  return state_of(ui, id).edit.text
end

field.lines_of = lines_of

return field
