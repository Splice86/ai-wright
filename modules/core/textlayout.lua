-- Visual lines for an editable field.
--
-- A caret is a codepoint index; a wrapped paragraph is several visual lines. This module is
-- the only place that maps one to the other, so a click, Home/End and Up/Down all agree about
-- where a line begins. Logical lines are still honoured: an explicit newline always starts a
-- visual line, even when the text before it was short.
--
-- Each entry is `{ from = <caret at the line's first codepoint>, text = <the slice> }`.

local utf8x = require("modules.core.utf8x")
local text = require("modules.core.text")

local textlayout = {}

local function last_space(piece)
  local at = nil
  local index = 1
  while true do
    local found = piece:find(" ", index, true)
    if not found then break end
    at = found
    index = found + 1
  end
  return at
end

--- Wrap `content` to `width`. A word wider than the line is broken at a codepoint boundary
--- (never a byte), and the line's `from` is a caret, so `from + utf8x.len(text)` is the
--- caret just past it.
function textlayout.lines(content, font, width)
  content = content or ""
  local out = {}
  local total = utf8x.len(content)
  local start = 0
  width = math.max(1, width or 1)

  while true do
    local byte = utf8x.byte_index(content, start)
    local newline = content:find("\n", byte, true)
    local paragraph_end = newline and utf8x.caret_at_byte(content, newline) or total
    local at = start
    local emitted = false

    while at < paragraph_end do
      local chunk = utf8x.sub(content, at + 1, paragraph_end)
      local fit = text.caret_at_ltr(font, chunk, width)
      if fit < 1 then fit = 1 end
      if at + fit < paragraph_end then
        local piece = utf8x.sub(content, at + 1, at + fit)
        local space = last_space(piece)
        -- Break *after* the space so the next line does not begin with a leading gap, and
        -- never break at the very first character.
        if space and space > 1 then fit = utf8x.len(piece:sub(1, space)) end
      end
      out[#out + 1] = { from = at, text = utf8x.sub(content, at + 1, at + fit) }
      at = at + fit
      emitted = true
    end

    if not emitted then out[#out + 1] = { from = start, text = "" } end
    if not newline then break end
    start = paragraph_end + 1
    if start > total then
      out[#out + 1] = { from = total, text = "" }
      break
    end
  end

  return out
end

--- The index of the visual line that contains `caret`.
function textlayout.index_of(lines, caret)
  for index = #lines, 1, -1 do
    if caret >= lines[index].from then return index end
  end
  return 1
end

--- Move up or down a *visual* line, remembering the column a person aimed for. Without the
--- goal column, walking past a short wrapped line would ratchet the caret left forever.
function textlayout.move(lines, caret, direction, goal)
  local index = textlayout.index_of(lines, caret)
  local line = lines[index]
  local column = caret - line.from
  goal = goal or column
  local target = math.max(1, math.min(#lines, index + direction))
  local target_line = lines[target]
  local width = utf8x.len(target_line.text)
  return target_line.from + math.min(goal, width), goal
end

--- The bounds of the visual line containing `caret`: start and end carets.
function textlayout.bounds(lines, caret)
  local index = textlayout.index_of(lines, caret)
  local line = lines[index]
  return line.from, line.from + utf8x.len(line.text)
end

return textlayout
