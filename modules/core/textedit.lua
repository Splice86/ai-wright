-- The editing model: a string, a caret, an anchor, and an undo stack.
--
-- Pure Lua, no drawing, no input events: `textedit` answers "what does this key do to this
-- text", and a widget decides when to ask. Both carets and anchors are *codepoint* indices
-- (see utf8x), so the model is safe for any language without the widget knowing.
--
-- Undo coalesces: a burst of typing is one undo step, one paste is its own. The rule is the
-- one every editor uses -- same kind of edit, close enough in time, adjacent in the text.

local utf8x = require("modules.core.utf8x")

local Edit = {}
Edit.__index = Edit

local COALESCE = 0.65

function Edit.new(text, caret)
  local self = setmetatable({
    text = text or "",
    caret = 0,
    anchor = nil,
    undo_stack = {},
    redo_stack = {},
    last = nil,
    max_undo = 200,
  }, Edit)
  self:set_text(self.text, caret)
  return self
end

function Edit:len()
  return utf8x.len(self.text)
end

function Edit:set_text(text, caret)
  self.text = text or ""
  local total = utf8x.len(self.text)
  self.caret = math.max(0, math.min(caret or total, total))
  self.anchor = nil
  self.undo_stack = {}
  self.redo_stack = {}
  self.last = nil
  return self
end

--- Replace the value without touching the undo history. For a reload from disk.
function Edit:reset(text, caret)
  return self:set_text(text, caret)
end

function Edit:is_empty()
  return self.text == ""
end

--- The selected range as 1-based, inclusive codepoint indices, or nil.
function Edit:range()
  local anchor = self.anchor
  if anchor == nil or anchor == self.caret then return nil end
  local low, high = math.min(anchor, self.caret), math.max(anchor, self.caret)
  return low + 1, high
end

function Edit:selected()
  local from, to = self:range()
  if not from then return "" end
  return utf8x.sub(self.text, from, to)
end

function Edit:has_selection()
  return self:range() ~= nil
end

function Edit:select_all()
  self.anchor = 0
  self.caret = self:len()
  return self
end

function Edit:set_caret(caret, extend)
  -- Extending with no selection yet starts one where the caret was (Shift+arrow after a plain move).
  if extend and self.anchor == nil then self.anchor = self.caret end
  self.caret = math.max(0, math.min(caret, self:len()))
  if not extend then self.anchor = nil end
  self.goal = nil
  return self
end

function Edit:clear_selection()
  self.anchor = nil
  return self
end

-- -- history -------------------------------------------------------------

local function snapshot(self)
  return { text = self.text, caret = self.caret, anchor = self.anchor }
end

local function restore(self, state)
  self.text = state.text
  self.caret = state.caret
  self.anchor = state.anchor
  self.last = nil
end

--- Remember the value before a mutation. `key` identifies the kind of edit ("type",
--- "backspace", ...); consecutive edits with the same key inside COALESCE seconds share one
--- snapshot, so ctrl+z walks back through words, not keystrokes.
function Edit:push(now, key)
  key = key or "edit"
  if self.last and now and self.last.key == key and now - self.last.at <= COALESCE then
    self.last.at = now
    self.redo_stack = {}
    return self
  end
  self.undo_stack[#self.undo_stack + 1] = snapshot(self)
  if #self.undo_stack > self.max_undo then table.remove(self.undo_stack, 1) end
  self.redo_stack = {}
  self.last = { key = key, at = now or 0 }
  return self
end

function Edit:undo()
  local state = table.remove(self.undo_stack)
  if not state then return false end
  self.redo_stack[#self.redo_stack + 1] = snapshot(self)
  restore(self, state)
  return true
end

function Edit:redo()
  local state = table.remove(self.redo_stack)
  if not state then return false end
  self.undo_stack[#self.undo_stack + 1] = snapshot(self)
  restore(self, state)
  return true
end

-- -- edits ---------------------------------------------------------------

--- Insert, replacing the selection. Returns self so calls chain.
function Edit:insert(chars, now, key)
  if chars == nil or chars == "" then return self end
  self:push(now, key or "type")
  local from, to = self:range()
  local left, right
  if from then
    left = utf8x.sub(self.text, 1, from - 1)
    right = utf8x.sub(self.text, to + 1, self:len())
    self.caret = from - 1
  else
    left = utf8x.sub(self.text, 1, self.caret)
    right = utf8x.sub(self.text, self.caret + 1, self:len())
  end
  self.text = left .. chars .. right
  self.caret = self.caret + utf8x.len(chars)
  self.anchor = nil
  self.goal = nil
  return self
end

local function remove_range(self, from, to, now, key)
  self:push(now, key)
  local left = utf8x.sub(self.text, 1, from - 1)
  local right = utf8x.sub(self.text, to + 1, self:len())
  self.text = left .. right
  self.caret = from - 1
  self.anchor = nil
  self.goal = nil
end

function Edit:backspace(now, by_word)
  local from, to = self:range()
  if from then
    remove_range(self, from, to, now, "delete")
    return self
  end
  if self.caret <= 0 then return self end
  local at = by_word and utf8x.word_left(self.text, self.caret) or utf8x.left(self.text, self.caret)
  remove_range(self, at + 1, self.caret, now, by_word and "delete-word" or "backspace")
  return self
end

function Edit:delete(now, by_word)
  local from, to = self:range()
  if from then
    remove_range(self, from, to, now, "delete")
    return self
  end
  local total = self:len()
  if self.caret >= total then return self end
  local at = by_word and utf8x.word_right(self.text, self.caret) or utf8x.right(self.text, self.caret)
  remove_range(self, self.caret + 1, at, now, by_word and "delete-word" or "delete")
  return self
end

--- Delete to the start of the current logical line (ctrl+backspace in some editors).
function Edit:delete_line(now)
  local from = self:line_start(self.caret)
  remove_range(self, from + 1, self.caret, now, "delete-line")
  return self
end

function Edit:copy()
  return self:selected()
end

function Edit:cut(now)
  local from, to = self:range()
  local text = self:selected()
  if not from then return "" end
  remove_range(self, from, to, now, "cut")
  return text
end

function Edit:paste(text, now)
  if not text or text == "" then return self end
  return self:insert(utf8x.strip_newline(text), now, "paste")
end

-- -- motion --------------------------------------------------------------

function Edit:move(delta, extend)
  local to = self.caret
  for _ = 1, math.abs(delta) do
    to = delta < 0 and utf8x.left(self.text, to) or utf8x.right(self.text, to)
  end
  return self:set_caret(to, extend)
end

function Edit:move_word(direction, extend)
  local to = direction < 0 and utf8x.word_left(self.text, self.caret)
    or utf8x.word_right(self.text, self.caret)
  return self:set_caret(to, extend)
end

function Edit:line_start(caret)
  caret = caret or self.caret
  local at = utf8x.byte_index(self.text, caret)
  local found = self.text:sub(1, at - 1):find("\n[^\n]*$")
  if found then return utf8x.caret_at_byte(self.text, found + 1) end
  return 0
end

function Edit:line_end(caret)
  caret = caret or self.caret
  local at = utf8x.byte_index(self.text, caret)
  local found = self.text:find("\n", at)
  if found then return utf8x.caret_at_byte(self.text, found) end
  return self:len()
end

function Edit:home(extend)
  return self:set_caret(self:line_start(), extend)
end

function Edit:finish(extend)
  return self:set_caret(self:line_end(), extend)
end

--- Move a whole logical line up or down, keeping the goal column when possible.
function Edit:move_line(direction, extend)
  local start = self:line_start()
  local stop = self:line_end()
  local column = self.caret - start
  self.goal = self.goal or column
  local target_start, target_stop
  if direction < 0 then
    if start <= 0 then return self end
    target_stop = start - 1
    target_start = self:line_start(target_stop)
  else
    if stop >= self:len() then return self end
    target_start = stop + 1
    target_stop = self:line_end(target_start)
  end
  local width = target_stop - target_start
  return self:set_caret(target_start + math.min(self.goal, width), extend)
end

function Edit:page(visible_lines, direction, extend)
  for _ = 1, math.max(1, visible_lines) do
    self:move_line(direction, true)
  end
  if not extend then self.anchor = nil end
  return self
end

--- 1-based line and column of a caret, and the bounds of that logical line.
function Edit:line_of(caret)
  caret = caret or self.caret
  local start, line = 0, 1
  local index, at = 0, 1
  while at <= #self.text and index < caret do
    if self.text:byte(at) == 10 then
      line = line + 1
      start = index + 1
    end
    local _, next_at = utf8x.decode_at(self.text, at)
    at = next_at
    index = index + 1
  end
  return line, caret - start
end

function Edit:line_count()
  local count = 1
  for index = 1, #self.text do
    if self.text:byte(index) == 10 then count = count + 1 end
  end
  return count
end

return Edit
