-- Text fields, for the agent: read the field the human is in, and edit it the way typing does.
--
-- The human asks "fix the typo on this line" or "type my address in here"; the agent needs to
-- see the field (its text, caret, selection, the line the caret is on, where it is on screen)
-- and change it. `describe` reads a field's editing session (`ui:state(id).edit`, a
-- `modules.core.textedit`) and the zone the field drew. `edit` changes it through the field's
-- own path: it may place the caret or the selection, and the change itself is an agent-tagged
-- `text` event (or a Backspace, or the platform's Ctrl+Z) queued on the Ui. The next frame's
-- `field.widget` takes it exactly as it takes typing, so read-only, max length, the program's
-- `changed` return and undo all apply, and the human can Ctrl+Z what the agent typed.
--
--   local ticket = Text.edit(ui, { op = "replace_line", line = 2, text = "hello" }, { audit = audit })
--   -- ... the program draws a frame ...
--   local field, err = Text.settle(ui, ticket)   -- nil, nil while the frame has not happened yet
--
-- Positions are characters (UTF-8 codepoints), never bytes. An `offset` is the number of
-- characters before a position, 0 to length; a range is `{ from, to }` offsets, `from < to`
-- for a selection. Lines are 1-based logical lines (split at "\n", not at the wrap); `col` is
-- the number of characters before the caret on its line, 0 at the start of the line.
--
-- A secret (password) field never gives its text: only its length. It refuses edits unless
-- the caller passes `allow_secret = true`, and even then nothing it types is recorded.
local utf8x = require("modules.core.utf8x")

local Text = {}

--: Ops that change the text, and ops that only move the caret or the selection.
local CHANGES = {
  insert = true, replace_selection = true, replace_line = true, delete_line = true,
  replace_range = true, set_text = true, undo = true,
}
local MOVES = { set_caret = true, select = true }

--- Every op `edit` accepts, in a stable order.
Text.OPS = { "insert", "replace_selection", "replace_line", "delete_line", "replace_range",
  "set_text", "set_caret", "select", "undo" }

-- Logical lines with their offsets: { from, to, text }, `to` excluding the newline.
local function lines_of(content)
  local out = {}
  local from, at = 0, 1
  while true do
    local nl = content:find("\n", at, true)
    local piece = nl and content:sub(at, nl - 1) or content:sub(at)
    local length = utf8x.len(piece)
    out[#out + 1] = { from = from, to = from + length, text = piece }
    if not nl then break end
    from = from + length + 1
    at = nl + 1
  end
  return out
end

local function line_at(lines, offset)
  for index = #lines, 1, -1 do
    if offset >= lines[index].from then return index end
  end
  return 1
end

-- The ids of the text fields drawn in the last frame, so an error can say what is there.
local function textbox_ids(ui)
  local ids, seen = {}, {}
  for _, list in ipairs({ ui.zones or {}, ui.prev_zones or {} }) do
    for _, zone in ipairs(list) do
      if zone.role == "textbox" and not seen[zone.id] then
        seen[zone.id] = true
        ids[#ids + 1] = tostring(zone.id)
      end
    end
  end
  return ids
end

-- The zone and the editing session of a field, by id or the focused one.
local function resolve(ui, id)
  if not ui then return nil, nil, "the dev platform has no Ui: pass `ui` to host.dev" end
  local ids = textbox_ids(ui)
  local where = #ids > 0 and (" Text fields on screen: " .. table.concat(ids, ", ") .. ".")
    or " No text field is on screen."
  if id == nil then
    id = ui.focus
    if id == nil then return nil, nil, "no text field has focus: ask the human to click into it, or pass an id." .. where end
  end
  local zone = ui:find_zone(id)
  if not zone then return nil, nil, "no control " .. tostring(id) .. " was drawn in the last frame." .. where end
  if zone.role ~= "textbox" then
    return nil, nil, tostring(id) .. " is a " .. tostring(zone.role or "control") .. ", not a text field." .. where
  end
  local slot = ui.states and ui.states[zone.id]
  if not (slot and slot.edit) then return nil, nil, tostring(id) .. " has no editing session yet" end
  return zone, slot.edit
end

--- Describe a text field: the focused one, or `id`. Returns a plain table, or nil and why.
---   id, label, role, focused, multiline, read_only, disabled, secret, max_length,
---   text (omitted for a secret field), length,
---   caret = { offset, line, col, rect? }   rect: where the caret was drawn, when focused
---   selection = { from, to, text? } or nil,
---   current_line (the caret's line; omitted for a secret field), line_count,
---   rect = { x, y, w, h }                  the field on screen, in the screenshot's pixels
function Text.describe(ui, id)
  local zone, edit, err = resolve(ui, id)
  if not zone then return nil, err end
  local secret = zone.secret == true
  local lines = lines_of(edit.text)
  local index = line_at(lines, edit.caret)
  local focused = ui.focus == zone.id
  local caret = { offset = edit.caret, line = index, col = edit.caret - lines[index].from }
  if focused and ui.ime_caret then
    local r = ui.ime_caret
    caret.rect = { x = r.x, y = r.y, w = r.w, h = r.h }
  end
  local selection
  local from, to = edit:range()
  if from then
    selection = { from = from - 1, to = to, text = not secret and edit:selected() or nil }
  end
  return {
    id = zone.id, label = zone.label, role = zone.role, focused = focused,
    multiline = zone.multiline == true, read_only = zone.readonly == true,
    disabled = zone.disabled == true, secret = secret, max_length = zone.max_length,
    text = not secret and edit.text or nil, length = edit:len(),
    caret = caret, selection = selection,
    current_line = not secret and lines[index].text or nil, line_count = #lines,
    rect = { x = zone.rect.x, y = zone.rect.y, w = zone.rect.w, h = zone.rect.h },
  }
end

local function integer(value, name)
  if type(value) ~= "number" or value ~= math.floor(value) then
    return nil, name .. " must be a whole number"
  end
  return value
end

local function offset_arg(value, name, length)
  local n, err = integer(value, name)
  if not n then return nil, err end
  if n < 0 or n > length then
    return nil, name .. " " .. n .. " is out of range: the text has " .. length .. " characters (offsets 0 to " .. length .. ")"
  end
  return n
end

local function line_arg(value, lines, default)
  if value == nil then return default end
  local n, err = integer(value, "line")
  if not n then return nil, err end
  if n < 1 or n > #lines then
    return nil, "line " .. n .. " is out of range: the field has " .. #lines .. " line" .. (#lines == 1 and "" or "s")
  end
  return n
end

local function text_arg(value, required)
  if value == nil and not required then return "" end
  if type(value) ~= "string" then return nil, "text must be a string" end
  return (value:gsub("\r\n", "\n"):gsub("\r", "\n"))
end

-- The range `{ a, b }` an op replaces and what with, or nil and why.
local function plan(op, args, edit, lines, caret_line)
  local length = edit:len()
  if op == "insert" then
    local text, err = text_arg(args.text, true)
    if not text then return nil, nil, nil, err end
    return edit.caret, edit.caret, text
  elseif op == "replace_selection" then
    local from, to = edit:range()
    if not from then return nil, nil, nil, "nothing is selected: use select first, or insert" end
    local text, err = text_arg(args.text)
    if not text then return nil, nil, nil, err end
    return from - 1, to, text
  elseif op == "replace_line" then
    local line, err = line_arg(args.line, lines, caret_line)
    if not line then return nil, nil, nil, err end
    local text
    text, err = text_arg(args.text)
    if not text then return nil, nil, nil, err end
    return lines[line].from, lines[line].to, text
  elseif op == "delete_line" then
    local line, err = line_arg(args.line, lines, caret_line)
    if not line then return nil, nil, nil, err end
    if #lines == 1 then return 0, length, "" end
    if line < #lines then return lines[line].from, lines[line + 1].from, "" end
    return lines[line - 1].to, lines[line].to, ""      -- the last line takes the newline before it
  elseif op == "replace_range" then
    local from, err = offset_arg(args.from, "from", length)
    if not from then return nil, nil, nil, err end
    local to
    to, err = offset_arg(args.to, "to", length)
    if not to then return nil, nil, nil, err end
    if to < from then return nil, nil, nil, "to must not be before from" end
    local text
    text, err = text_arg(args.text)
    if not text then return nil, nil, nil, err end
    return from, to, text
  elseif op == "set_text" then
    local text, err = text_arg(args.text, true)
    if not text then return nil, nil, nil, err end
    return 0, length, text
  end
end

local function queue(ui, event, secret)
  event.source = "agent"
  if secret then event.secret = true end
  ui:queue_event(event)
end

--- Start an edit on a field. `args.op` is one of `Text.OPS`; `args.id` names the field
--- (default: the focused one). The ops and their arguments:
---   insert { text }                 at the caret (a selection is dropped, not replaced)
---   replace_selection { text }      "" deletes it
---   replace_line { line?, text }    the caret's line by default; the newline stays
---   delete_line { line? }           the line and its newline
---   replace_range { from, to, text }
---   set_text { text }
---   set_caret { offset } or { line, col }
---   select { from, to } or { line }
---   undo                            the field's own undo: the last edit, the agent's or the human's
--- The field is focused. A change is queued as agent input for the next frame; `set_caret`
--- and `select` apply now. Returns a ticket for `Text.settle`, or nil and why.
--- opts.allow_secret   let a secret field be edited (its text is still never returned or recorded)
--- opts.audit          a `modules.core.audit` to note the semantic step in
function Text.edit(ui, args, opts)
  opts = opts or {}
  args = args or {}
  local op = args.op
  if not (CHANGES[op] or MOVES[op]) then
    return nil, "unknown op " .. tostring(op) .. ": use one of " .. table.concat(Text.OPS, ", ")
  end
  if ui and ui.in_frame then return nil, "a text edit cannot start while a frame is being drawn" end
  local zone, edit, err = resolve(ui, args.id)
  if not zone then return nil, err end
  local id = zone.id
  local secret = zone.secret == true
  if secret and not opts.allow_secret then
    return nil, tostring(id) .. " is a secret (password) field: the program does not let the agent edit it"
  end
  if zone.disabled then return nil, tostring(id) .. " is disabled" end
  if CHANGES[op] and zone.readonly then return nil, tostring(id) .. " is read-only" end

  local lines = lines_of(edit.text)
  local caret_line = line_at(lines, edit.caret)
  local ticket = { id = id, op = op, frame = ui.frame, before = edit.text, secret = secret }

  if op == "set_caret" then
    local at
    if args.offset ~= nil then
      at, err = offset_arg(args.offset, "offset", edit:len())
    else
      local line
      line, err = line_arg(args.line, lines, caret_line)
      if line then
        local col = args.col == nil and 0 or args.col
        col, err = integer(col, "col")
        if col then at = lines[line].from + math.max(0, math.min(col, lines[line].to - lines[line].from)) end
      end
    end
    if not at then return nil, err end
    ui:focus_on(id)
    edit:set_caret(at)
    ticket.done = true
  elseif op == "select" then
    local from, to
    if args.line ~= nil then
      local line
      line, err = line_arg(args.line, lines, caret_line)
      if not line then return nil, err end
      from, to = lines[line].from, lines[line].to
    else
      from, err = offset_arg(args.from, "from", edit:len())
      if not from then return nil, err end
      to, err = offset_arg(args.to, "to", edit:len())
      if not to then return nil, err end
      if to < from then return nil, "to must not be before from" end
    end
    ui:focus_on(id)
    edit:set_caret(to)
    edit.anchor = from
    ticket.done = true
  elseif op == "undo" then
    ui:focus_on(id)
    queue(ui, { type = "key", key = "z", mods = { [ui.mod_key or "ctrl"] = true } }, secret)
  else
    local from, to, replacement
    from, to, replacement, err = plan(op, args, edit, lines, caret_line)
    if not from then return nil, err end
    if not zone.multiline then replacement = replacement:gsub("\n", "") end
    local length = edit:len()
    ticket.expected = utf8x.sub(edit.text, 1, from) .. replacement .. utf8x.sub(edit.text, to + 1, length)
    ticket.chars = utf8x.len(replacement)
    ticket.from, ticket.to = from, to
    if from == to and replacement == "" then
      ticket.done = true                                  -- nothing to delete, nothing to type
    else
      ui:focus_on(id)
      edit:set_caret(to)
      edit.anchor = from ~= to and from or nil
      -- The agent's edit is its own undo step: a burst of the human's typing just before it
      -- must not be merged with it, so one Ctrl+Z takes back exactly what the agent did.
      edit.last = nil
      if replacement == "" then
        queue(ui, { type = "key", key = "backspace", mods = {} }, secret)
      else
        queue(ui, { type = "text", text = replacement }, secret)
      end
    end
  end

  if opts.audit and opts.audit.mark then
    pcall(opts.audit.mark, opts.audit, "agent", "text_edit", {
      target = id, op = op, line = args.line, from = ticket.from, to = ticket.to, chars = ticket.chars,
    })
  end
  return ticket
end

--- Finish an edit: nil, nil while its frame has not been drawn yet; then the field's
--- description with `op` and `applied` (did the text change), or nil and why the field
--- refused it (read-only, max length, a dialog holding the keyboard, the field not drawn).
function Text.settle(ui, ticket)
  if not ticket.done and (ui.in_frame or ui.frame <= ticket.frame) then return nil, nil end
  local zone, edit, err = resolve(ui, ticket.id)
  if not zone then return nil, err end
  -- Whatever the human types next starts a new undo step, not a continuation of the agent's.
  if not ticket.done then edit.last = nil end
  ticket.done = true
  local changed = edit.text ~= ticket.before
  if ticket.expected and ticket.expected ~= ticket.before and not changed then
    return nil, tostring(ticket.id) .. " did not take the edit: it may be at its max length ("
      .. tostring(zone.max_length or "none") .. "), read-only, or behind a dialog that has the keyboard"
  end
  if ticket.op == "undo" and not changed then
    return nil, tostring(ticket.id) .. " has nothing to undo"
  end
  local description = Text.describe(ui, ticket.id)
  description.op = ticket.op
  description.applied = changed
  return description
end

return Text
