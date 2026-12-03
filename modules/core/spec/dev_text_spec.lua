-- The agent's text tools: read the field the human is in, and edit it the way typing does.
local helpers = require("modules.core.spec.helpers")
local Testkit = require("modules.core.dev.testkit")
local Text = require("modules.core.dev.text")
local field = require("modules.core.field")
local rect = require("modules.core.rect")
local json = require("modules.core.json")

-- A form with a one-line field, a multiline one, a password and a button, as a program draws it.
local function form(program, opts)
  opts = opts or {}
  return Testkit.screen(function(ui, a)
    local changed
    a.name, changed = field.widget(ui, { id = "name", rect = rect.new(20, 40, 300, 32), value = a.name,
      label = "Name", max_length = opts.max_length, readonly = opts.readonly })
    if changed then a.name_changes = (a.name_changes or 0) + 1 end
    a.notes = field.widget(ui, { id = "notes", rect = rect.new(20, 100, 400, 160), value = a.notes,
      multiline = true, zone_label = "Notes" })
    a.pin = field.widget(ui, { id = "pin", rect = rect.new(20, 280, 200, 32), value = a.pin, password = true,
      zone_label = "PIN" })
    ui:zone({ id = "ok", rect = rect.new(20, 330, 80, 30), role = "button", label = "OK", focusable = true })
  end, { program = program })
end

-- The human's own input: host events carry no source.
local function human(screen, event)
  screen.ui:queue_event(event)
  screen.frame()
end

local function human_click(screen, id)
  local zone = assert(screen.ui:find_zone(id), "no zone " .. id)
  local x, y = zone.rect.x + 4, zone.rect.y + zone.rect.h / 2
  screen.ui:queue_event({ type = "pointer_move", x = x, y = y })
  screen.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1 })
  screen.frame()
  screen.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1 })
  screen.frame()
end

local function human_key(screen, key, mods)
  human(screen, { type = "key", key = key, mods = mods or {} })
end

-- Run an edit to the end, the way the dev layer does: queue it, draw the frame, settle.
local function run(screen, args, opts)
  local ticket, err = Text.edit(screen.ui, args, opts)
  if not ticket then return nil, err end
  local result
  result, err = Text.settle(screen.ui, ticket)
  if result or err then return result, err end
  screen.frame()
  return Text.settle(screen.ui, ticket)
end

-- A click that lands on a line and column of a multiline field (the stub's cells are 8 by 16).
-- A click starts a selection there, so Shift+arrows extend it.
local function human_click_at(screen, id, line, col)
  local zone = assert(screen.ui:find_zone(id), "no zone " .. id)
  local pad = screen.ui.theme.space.sm
  local x, y = zone.rect.x + pad + col * 8 + 1, zone.rect.y + pad + (line - 1) * 16 + 8
  screen.ui:queue_event({ type = "pointer_move", x = x, y = y })
  screen.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1 })
  screen.frame()
  screen.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1 })
  screen.frame()
end

local function notes_at(screen, line, col)
  -- Put the human's caret in the notes field at a line and column, with keys.
  human_click(screen, "notes")
  human_key(screen, "home", { ctrl = true })
  for _ = 2, line do human_key(screen, "down") end
  for _ = 1, col do human_key(screen, "right") end
end

return function(t)
  t.test("reads the focused one-line field: text, caret, line and where it is on screen", function()
    local s = form({ name = "café ✓" })
    s.frame()
    human_click(s, "name")
    human_key(s, "end")
    local d = assert(Text.describe(s.ui))
    t.eq(d.id, "name"); t.eq(d.label, "Name"); t.eq(d.role, "textbox"); t.eq(d.focused, true)
    t.eq(d.multiline, false); t.eq(d.read_only, false); t.eq(d.secret, false)
    t.eq(d.text, "café ✓"); t.eq(d.length, 6, "characters, not bytes")
    t.eq(d.caret.offset, 6); t.eq(d.caret.line, 1); t.eq(d.caret.col, 6)
    t.eq(d.current_line, "café ✓"); t.eq(d.line_count, 1); t.eq(d.selection, nil)
    t.eq(d.rect.x, 20); t.eq(d.rect.y, 40); t.eq(d.rect.w, 300); t.eq(d.rect.h, 32)
    t.ok(d.caret.rect and d.caret.rect.x > d.rect.x, "the caret's own rect, inside the field")
    t.ok(json.encode(d), "it is plain data")
  end)

  t.test("reads a multiline field: the caret's line and column, the line, a UTF-8 selection", function()
    local s = form({ notes = "one\ntwo café\nthree" })
    s.frame()
    human_click_at(s, "notes", 2, 4)
    local d = assert(Text.describe(s.ui))
    t.eq(d.id, "notes"); t.eq(d.multiline, true); t.eq(d.label, "Notes")
    t.eq(d.caret.offset, 8); t.eq(d.caret.line, 2); t.eq(d.caret.col, 4)
    t.eq(d.current_line, "two café"); t.eq(d.line_count, 3)
    for _ = 1, 4 do human_key(s, "right", { shift = true }) end
    d = Text.describe(s.ui)
    t.eq(d.selection.from, 8); t.eq(d.selection.to, 12); t.eq(d.selection.text, "café")
  end)

  t.test("says what is on screen when nothing has focus, and reads a field by id", function()
    local s = form({ name = "Ada" })
    s.frame()
    local d, err = Text.describe(s.ui)
    t.eq(d, nil); t.contains(err, "no text field has focus"); t.contains(err, "name, notes, pin")
    d = assert(Text.describe(s.ui, "name"))
    t.eq(d.text, "Ada"); t.eq(d.focused, false)
    d, err = Text.describe(s.ui, "ok")
    t.eq(d, nil); t.contains(err, "is a button, not a text field")
    d, err = Text.describe(s.ui, "nope")
    t.eq(d, nil); t.contains(err, "no control nope")
  end)

  t.test("insert types at the caret on the next frame, and the program sees the change", function()
    local s = form({ name = "café" })
    s.frame()
    human_click(s, "name")
    human_key(s, "end")
    local ticket = assert(Text.edit(s.ui, { op = "insert", text = " ✓" }))
    local result, err = Text.settle(s.ui, ticket)
    t.eq(result, nil); t.eq(err, nil, "nothing happens until the frame")
    t.eq(s.program.name, "café")
    s.frame()
    result = assert(Text.settle(s.ui, ticket))
    t.eq(s.program.name, "café ✓"); t.eq(result.text, "café ✓"); t.eq(result.applied, true); t.eq(result.op, "insert")
    t.eq(result.caret.offset, 6)
    t.ok((s.program.name_changes or 0) >= 1, "the field returned changed = true")
  end)

  t.test("an edit on an unfocused field by id focuses it", function()
    local s = form({ name = "", notes = "x" })
    s.frame()
    t.eq(s.ui.focus, nil)
    local result = assert(run(s, { id = "name", op = "set_text", text = "Grace" }))
    t.eq(s.ui.focus, "name"); t.eq(s.program.name, "Grace"); t.eq(result.caret.offset, 5)
  end)

  t.test("replace_selection replaces what the human selected, and needs a selection", function()
    local s = form({ notes = "one\ntwo café\nthree" })
    s.frame()
    human_click_at(s, "notes", 2, 4)
    local result, err = run(s, { op = "replace_selection", text = "tea" })
    t.eq(result, nil); t.contains(err, "nothing is selected")
    for _ = 1, 4 do human_key(s, "right", { shift = true }) end
    result = assert(run(s, { op = "replace_selection", text = "tea" }))
    t.eq(s.program.notes, "one\ntwo tea\nthree"); t.eq(result.selection, nil); t.eq(result.caret.offset, 11)
  end)

  t.test("replace_line and delete_line work on the caret's line or a given one", function()
    local s = form({ notes = "one\ntwo café\nthree" })
    s.frame()
    notes_at(s, 2, 1)
    local result = assert(run(s, { op = "replace_line", text = "deux ✓" }))
    t.eq(s.program.notes, "one\ndeux ✓\nthree"); t.eq(result.current_line, "deux ✓"); t.eq(result.caret.line, 2)
    assert(run(s, { op = "replace_line", line = 3, text = "trois" }))
    t.eq(s.program.notes, "one\ndeux ✓\ntrois")
    assert(run(s, { op = "delete_line", line = 1 }))
    t.eq(s.program.notes, "deux ✓\ntrois")
    result = assert(run(s, { op = "delete_line" }))           -- the caret is on line 1 now
    t.eq(s.program.notes, "trois"); t.eq(result.line_count, 1)
    s.program.notes = "a\nb\nc"; s.frame()
    assert(run(s, { op = "delete_line", line = 3 }))
    t.eq(s.program.notes, "a\nb", "the last line takes the newline before it")
    local _, err = run(s, { op = "replace_line", line = 9, text = "x" })
    t.contains(err, "line 9 is out of range: the field has 2 lines")
  end)

  t.test("delete_line in a one-line field empties it; replace_line keeps it one line", function()
    local s = form({ name = "Ada" })
    s.frame()
    human_click(s, "name")
    assert(run(s, { op = "delete_line" }))
    t.eq(s.program.name, "")
    assert(run(s, { op = "replace_line", text = "Grace\nHopper" }))
    t.eq(s.program.name, "GraceHopper")
  end)

  t.test("replace_range, set_caret and select take character offsets and lines", function()
    local s = form({ notes = "héllo\nwörld" })
    s.frame()
    human_click(s, "notes")
    assert(run(s, { op = "replace_range", from = 1, to = 2, text = "e" }))
    t.eq(s.program.notes, "hello\nwörld")
    local d = assert(run(s, { op = "set_caret", line = 2, col = 2 }))
    t.eq(d.caret.offset, 8); t.eq(d.caret.line, 2); t.eq(d.caret.col, 2); t.eq(d.applied, false)
    d = assert(run(s, { op = "set_caret", line = 1, col = 99 }))
    t.eq(d.caret.offset, 5, "a column past the end is the end of the line")
    d = assert(run(s, { op = "set_caret", offset = 0 }))
    t.eq(d.caret.offset, 0)
    d = assert(run(s, { op = "select", line = 2 }))
    t.eq(d.selection.from, 6); t.eq(d.selection.to, 11); t.eq(d.selection.text, "wörld")
    d = assert(run(s, { op = "select", from = 1, to = 3 }))
    t.eq(d.selection.text, "el")
    local _, err = run(s, { op = "replace_range", from = 3, to = 40, text = "" })
    t.contains(err, "to 40 is out of range")
    _, err = run(s, { op = "set_caret", offset = 1.5 })
    t.contains(err, "whole number")
    _, err = run(s, { op = "shout" })
    t.contains(err, "unknown op shout")
  end)

  t.test("the human's Ctrl+Z takes back exactly what the agent typed; so does the undo op", function()
    local s = form({ name = "" })
    s.frame()
    human_click(s, "name")
    human(s, { type = "text", text = "Ada" })
    assert(run(s, { op = "insert", text = " Lovelace" }))  -- the very next frame: no coalescing with the human
    t.eq(s.program.name, "Ada Lovelace")
    human_key(s, "z", { ctrl = true })
    t.eq(s.program.name, "Ada", "one Ctrl+Z undid the agent's edit and nothing of the human's")
    assert(run(s, { op = "set_text", text = "Grace" }))
    local result = assert(run(s, { op = "undo" }))
    t.eq(s.program.name, "Ada"); t.eq(result.applied, true)
    human(s, { type = "text", text = "!" })
    human_key(s, "z", { ctrl = true })
    t.eq(s.program.name, "Ada", "the human's typing after the agent is its own step too")
  end)

  t.test("a secret field never gives its text and refuses edits unless the program allows them", function()
    local s = form({ pin = "1234" })
    s.frame()
    human_click(s, "pin")
    human_key(s, "end", { shift = true })
    local d = assert(Text.describe(s.ui))
    t.eq(d.secret, true); t.eq(d.text, nil); t.eq(d.current_line, nil); t.eq(d.length, 4)
    t.eq(d.selection.from, 0); t.eq(d.selection.to, 4); t.eq(d.selection.text, nil)
    t.eq(json.encode(d):find("1234", 1, true), nil)
    local result, err = run(s, { op = "set_text", text = "9999" })
    t.eq(result, nil); t.contains(err, "secret (password) field")
    t.eq(s.program.pin, "1234")
    local Audit = require("modules.core.audit")
    local audit = Audit.new({ ui = s.ui }):install()
    result = assert(run(s, { op = "set_text", text = "9999" }, { allow_secret = true, audit = audit }))
    t.eq(s.program.pin, "9999"); t.eq(result.text, nil)
    t.eq(json.encode(audit.steps):find("9999", 1, true), nil, "the audit never saw it")
  end)

  t.test("edits go through the field's own rules: max length and read-only", function()
    local s = form({ name = "abc" }, { max_length = 5 })
    s.frame()
    human_click(s, "name")
    human_key(s, "end")
    local result, err = run(s, { op = "insert", text = "defg" })
    t.eq(result, nil); t.contains(err, "did not take the edit"); t.contains(err, "max length (5)")
    t.eq(s.program.name, "abc")
    t.eq(Text.describe(s.ui).max_length, 5)
    assert(run(s, { op = "insert", text = "de" }))
    t.eq(s.program.name, "abcde")
    assert(run(s, { op = "replace_range", from = 1, to = 4, text = "XY" }), "replacing at the limit fits")
    t.eq(s.program.name, "aXYe")
    local ro = form({ name = "fixed" }, { readonly = true })
    ro.frame()
    t.eq(Text.describe(ro.ui, "name").read_only, true)
    result, err = run(ro, { id = "name", op = "insert", text = "x" })
    t.eq(result, nil); t.contains(err, "read-only")
    t.ok(run(ro, { id = "name", op = "set_caret", offset = 2 }), "moving the caret is not an edit")
  end)

  t.test("a locked window still takes the agent's edit and not the human's typing", function()
    local s = form({ name = "" })
    local control = require("modules.core.control").new({ ui = s.ui, mode = "locked" }):install()
    s.frame()
    assert(run(s, { id = "name", op = "insert", text = "agent" }))
    human(s, { type = "text", text = "human" })
    t.eq(s.program.name, "agent")
    t.ok(control.blocked >= 1)
  end)

  t.test("the audit records the agent's edit as agent steps, with the op as a note", function()
    local s = form({ name = "" })
    local audit = require("modules.core.audit").new({ ui = s.ui }):install()
    s.frame()
    human_click(s, "name")
    human(s, { type = "text", text = "me" })
    assert(run(s, { op = "insert", text = " too" }, { audit = audit }))
    local human_step, agent_step, note
    for _, step in ipairs(audit.steps) do
      if step.action == "type" and step.text == "me" then human_step = step end
      if step.action == "type" and step.text == " too" then agent_step = step end
      if step.action == "note" and step.name == "text_edit" then note = step end
    end
    t.eq(human_step.source, "human"); t.eq(agent_step.source, "agent"); t.eq(agent_step.target, "name")
    t.eq(note.kind, "agent"); t.eq(note.data.op, "insert"); t.eq(note.data.target, "name")
  end)

  t.test("the bridge's text and text_edit requests, end to end through the run directory", function()
    local Dev = require("modules.core.dev")
    local s = form({ notes = "one\ntwo" })
    local dir = helpers.tmp_path("dev-text")
    require("modules.core.fileio").ensure_dir(dir)
    os.remove(dir .. "/to_program.jsonl"); os.remove(dir .. "/to_bridge.jsonl")
    local dev = Dev.new({ backend = s.backend, ui = s.ui, dir = dir, title = "Spec", audit = true })
    s.frame()
    notes_at(s, 2, 0)
    local function request(id, name, args)
      local handle = assert(io.open(dir .. "/to_program.jsonl", "ab"))
      handle:write(json.encode({ type = "request", id = id, name = name, args = args }) .. "\n")
      handle:close()
    end
    local function response(id)
      local handle = io.open(dir .. "/to_bridge.jsonl", "rb")
      if not handle then return nil end
      local found
      for line in handle:lines() do
        local ok, record = pcall(json.decode, line)
        if ok and type(record) == "table" and record.type == "response" and record.id == id then found = record end
      end
      handle:close()
      return found
    end
    local function frame() dev:update(1 / 60); s.frame(); end

    request("r1", "text", {})
    frame()
    local r1 = assert(response("r1"), "text answered")
    t.eq(r1.ok, true); t.eq(r1.result.id, "notes"); t.eq(r1.result.caret.line, 2); t.eq(r1.result.current_line, "two")

    request("r2", "text_edit", { op = "replace_line", text = "deux" })
    t.eq(dev:wants_frame(), true)
    dev:update(1 / 60)
    t.eq(response("r2"), nil, "answered after the frame that takes it")
    t.eq(dev:wants_frame(), true, "a pending edit asks for that frame")
    s.frame()
    dev:update(1 / 60)
    local r2 = assert(response("r2"), "text_edit answered")
    t.eq(r2.ok, true); t.eq(r2.result.text, "one\ndeux"); t.eq(r2.result.applied, true)
    t.eq(s.program.notes, "one\ndeux")

    request("r3", "text_edit", { op = "replace_line", line = 7, text = "x" })
    frame()
    local r3 = assert(response("r3"))
    t.eq(r3.ok, false); t.contains(r3.error, "line 7 is out of range")

    request("r4", "text_edit", { id = "pin", op = "set_text", text = "0000" })
    frame()
    t.eq(assert(response("r4")).ok, false, "a password field is refused by default")

    local logged
    for _, record in ipairs(dev.ledger:recent(50)) do
      if record.event == "text_edit" and record.data.ok then logged = record end
    end
    t.eq(logged.kind, "agent"); t.eq(logged.data.source, "agent"); t.eq(logged.data.op, "replace_line")
    t.eq(logged.data.text, "one\ndeux")
    local typed
    for _, step in ipairs(dev.audit.steps) do if step.action == "type" then typed = step end end
    t.eq(typed.source, "agent"); t.eq(typed.text, "deux")
  end)
end
