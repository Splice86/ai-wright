local helpers = require("modules.core.spec.helpers")
local field = require("modules.core.field")
local rect = require("modules.core.rect")
local utf8x = require("modules.core.utf8x")
local syntax = require("modules.core.syntax")

local function editor(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    a.value, a.changed, a.submitted = field.widget(ui, {
      id = "f", rect = rect.new(0, 0, 300, 32), value = a.value,
      multiline = opts.multiline, password = opts.password, readonly = opts.readonly,
      submit = opts.submit, placeholder = "type",
    })
  end, { program = program })
end

local function code_editor(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    a.value = field.widget(ui, {
      id = "code", rect = rect.new(0, 0, 320, 140), value = a.value,
      multiline = true, wrap = opts.wrap == true, gutter = opts.gutter, highlight = opts.highlight,
    })
  end, { program = program })
end

return function(t)
  t.test("a field with no value keeps what was typed", function()
    -- `value` is the model. With none, the widget must not "correct" the text: resetting it every
    -- frame looks exactly like a dead keyboard.
    local program = { value = nil }
    local s = helpers.screen(function(ui, a)
      a.value = field.widget(ui, { id = "f", rect = rect.new(0, 0, 300, 32), value = a.value })
    end, { program = program })
    s:frame()                  -- the zone exists after one draw
    s:click("f")               -- a click is what enters edit mode; `focus` does not
    s:type("hello")            -- types and draws one frame
    t.eq(s.program.value, "hello")
    s:frame()                  -- the frame that must not wipe it
    t.eq(s.program.value, "hello")
  end)

  t.test("click focuses, typing appends", function()
    local program = { value = "" }
    local s = editor(program)
    s:frame()
    s:click("f")
    t.eq(s.ui.focus, "f")
    s:type("hello")
    t.eq(program.value, "hello")
    t.eq(program.changed, true)
  end)

  t.test("backspace and arrows edit at the caret", function()
    local program = { value = "hello" }
    local s = editor(program)
    s:frame()
    s:click("f")
    s:key("backspace")
    t.eq(program.value, "hell")
    s:key("left")
    s:type("X")
    t.eq(program.value, "helXl")
    s:key("home")
    s:type(">")
    t.eq(program.value, ">helXl")
    s:key("end")
    s:type("<")
    t.eq(program.value, ">helXl<")
  end)

  t.test("a click places the caret where the pointer is", function()
    local program = { value = "hello" }
    local s = editor(program)
    s:frame()
    s:click("f", { offset = -145 })
    s:type("A")
    t.eq(program.value, "Ahello")
    s:click("f", { offset = 145 })
    s:type("Z")
    t.eq(program.value, "AhelloZ")
  end)

  t.test("shift+click extends the selection", function()
    local program = { value = "hello" }
    local s = editor(program)
    s:frame()
    s:click("f", { offset = -145 })
    s.ui.modifier_state = { shift = true }
    s:click("f", { offset = -130 })
    local state = s.ui:state("f")
    local edit = state.edit
    t.eq(edit:selected(), "h")
    s:type("H")
    t.eq(program.value, "Hello")
  end)

  t.test("select all, copy, paste", function()
    local program = { value = "abc" }
    local s = editor(program)
    s:frame()
    s:click("f")
    s:key("a", { ctrl = true })
    local state = s.ui:state("f")
    local edit = state.edit
    t.eq(edit:selected(), "abc")
    s:key("c", { ctrl = true })
    t.eq(s.ui:clipboard_get(), "abc")
    s:key("end")
    s:key("v", { ctrl = true })
    t.eq(program.value, "abcabc")
  end)

  t.test("undo walks back through edits", function()
    local program = { value = "" }
    local s = editor(program)
    s:frame()
    s:click("f")
    s:type("one")
    s:type(" two")
    t.eq(program.value, "one two")
    s:key("z", { ctrl = true })
    t.eq(program.value, "")
    s:key("y", { ctrl = true })
    t.eq(program.value, "one two")
  end)

  t.test("a codepoint is deleted whole", function()
    local dog = utf8x.char(0x1F436)
    local program = { value = "a" .. dog }
    local s = editor(program)
    s:frame()
    s:click("f")
    s:key("end")
    s:key("backspace")
    t.eq(program.value, "a")
  end)

  t.test("a password field pastes and select-all replaces like any field", function()
    local program = { value = "" }
    local s = editor(program, { password = true })
    s:frame()
    s:click("f")
    s.backend.clipboard_set("secret")
    s:key("v", { ctrl = true })
    t.eq(program.value, "secret")
    s:key("a", { ctrl = true })
    s:type("new")
    t.eq(program.value, "new")
  end)

  t.test("a password field never prints the value", function()
    local program = { value = "secret" }
    local s = editor(program, { password = true })
    s:frame()
    s:click("f")
    for _ = 1, 3 do s:frame() end
    local leaked = false
    local masked = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text:find("secret", 1, true) then leaked = true end
      if op.op == "print" and op.text:find("******", 1, true) then masked = true end
    end
    t.ok(not leaked, "the plain value must not reach the drawing log")
    t.ok(masked, "the mask must")
  end)

  t.test("readonly refuses text but still focuses", function()
    local program = { value = "fixed" }
    local s = editor(program, { readonly = true })
    s:frame()
    s:click("f")
    t.eq(s.ui.focus, "f")
    s:type("nope")
    t.eq(program.value, "fixed")
  end)

  t.test("enter submits a single line", function()
    local program = { value = "abc" }
    local s = editor(program)
    s:frame()
    s:click("f")
    s:key("enter")
    t.eq(program.submitted, true)
    t.eq(program.value, "abc")
  end)

  t.test("enter inserts a newline in a multiline field", function()
    local program = { value = "one" }
    local s = editor(program, { multiline = true })
    s:frame()
    s:click("f")
    s:key("enter")
    t.eq(program.value, "one\n")
    t.eq(program.submitted, false)
    s:type("two")
    t.eq(program.value, "one\ntwo")
  end)

  t.test("shift+enter in a multiline field is a newline, not a dead key", function()
    local program = { value = "one" }
    local s = editor(program, { multiline = true })
    s:frame()
    s:click("f")
    s:key("enter", { shift = true })
    t.eq(program.value, "one\n")
    t.eq(program.submitted, false)
  end)

  t.test("submit = enter: Enter sends, Shift+Enter breaks the line", function()
    local program = { value = "one" }
    local s = editor(program, { multiline = true, submit = "enter" })
    s:frame()
    s:click("f")
    s:key("enter", { shift = true })
    t.eq(program.value, "one\n")
    t.eq(program.submitted, false)
    s:type("two")
    s:key("enter")
    t.eq(program.submitted, true)
    t.eq(program.value, "one\ntwo", "a submitting Enter inserts nothing")
    s:frame()
    t.eq(program.submitted, false, "submitted is one frame's answer")
  end)

  t.test("up and down move by line in a multiline field", function()
    local program = { value = "abc\ndef" }
    local s = editor(program, { multiline = true })
    s:frame()
    s:click("f")
    s:key("end")
    s:key("down")
    s:type("!")
    t.eq(program.value, "abc\ndef!")
  end)

  t.test("a wrapped field moves by visual line", function()
    local program = { value = string.rep("ab ", 60) }
    local s = helpers.screen(function(ui, a)
      a.value = field.widget(ui, {
        id = "f", rect = rect.new(0, 0, 200, 200), value = a.value,
        multiline = true, wrap = true,
      })
    end, { program = program })
    s:frame()
    local zone = s:zone("f")
    s:click_at(zone.rect.x + 10, zone.rect.y + 10)
    s:key("down")
    s:type("X")
    local at = program.value:find("X", 1, true)
    t.ok(at ~= nil and at > 5 and at < 60, "X lands on the second visual line: " .. tostring(at))
    s:key("home")
    s:type("H")
    local home_at = program.value:find("H", 1, true)
    local x_at = program.value:find("X", 1, true)
    t.ok(home_at ~= nil and home_at + 1 == x_at,
      "Home puts H immediately before X on the same visual line")
    s:key("end")
    s:type("E")
    local end_at = program.value:find("E", 1, true)
    t.ok(end_at ~= nil and end_at > x_at, "End goes past X on the visual line")
  end)

  t.test("an RTL field right-aligns and maps clicks to logical carets", function()
    local hebrew = utf8x.char(0x5D0) .. utf8x.char(0x5D1) .. utf8x.char(0x5D2)
    local program = { value = hebrew }
    local s = editor(program)
    s:frame()
    s:click("f", { offset = 140 })
    s:type("X")
    t.eq(program.value, "X" .. hebrew, "the right edge is the logical start")

    local second = { value = hebrew }
    local s2 = editor(second)
    s2:frame()
    s2:click("f", { offset = -140 })
    s2:type("Y")
    t.eq(second.value, hebrew .. "Y", "the left edge is the logical end")
  end)

  t.test("arrows follow visual direction in an RTL field", function()
    local hebrew = utf8x.char(0x5D0) .. utf8x.char(0x5D1) .. utf8x.char(0x5D2)
    local program = { value = hebrew }
    local s = editor(program)
    s:frame()
    s:click("f", { offset = 140 })
    s:key("left")
    s:type("X")
    t.eq(program.value, utf8x.char(0x5D0) .. "X" .. utf8x.char(0x5D1) .. utf8x.char(0x5D2))
  end)

  t.test("a gutter numbers source lines, not wrapped visual lines", function()
    local program = { value = "one\ntwo\nthree" }
    local s = code_editor(program, { gutter = true })
    s:frame()
    local printed = {}
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" then printed[op.text] = true end
    end
    t.ok(printed["1"], "line 1")
    t.ok(printed["2"], "line 2")
    t.ok(printed["3"], "line 3")
  end)

  t.test("a wrapped source line gets one number, on its first visual line", function()
    -- Four wrapped visual lines, all inside the viewport, from one source line.
    local program = { value = string.rep("word ", 25) }
    local s = code_editor(program, { gutter = true, wrap = true })
    s:frame()
    local ones = 0
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "1" then ones = ones + 1 end
    end
    t.eq(ones, 1, "wrapping does not multiply the line number")
  end)

  t.test("the gutter shifts the click mapping with the text", function()
    local program = { value = "0123456789" }
    local s = code_editor(program, { gutter = true })
    s:frame()
    -- pad 8 + one digit of gutter (8) + md (12) = text starts at 28; centre is 160.
    s:click("code", { offset = -132 })
    s:type("X")
    t.eq(program.value, "X0123456789")
  end)

  t.test("highlighting splits a line into coloured runs without changing it", function()
    local program = { value = "local x = 42 -- hi" }
    local s = code_editor(program, { highlight = syntax.for_path("sample.lua") })
    s:frame()
    local pieces, joined = {}, ""
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" then
        pieces[#pieces + 1] = op.text
        joined = joined .. op.text
      end
    end
    t.ok(#pieces > 1, "the line is drawn in runs")
    t.eq(joined, "local x = 42 -- hi", "the runs are exactly the line")
    t.ok(pieces[1] == "local", "the keyword is its own run")
  end)

  t.test("an external value replaces the model but not mid-typing", function()
    local program = { value = "one" }
    local s = editor(program)
    s:frame()
    s:click("f")
    s:type("!")
    t.eq(program.value, "one!")
    s.program.value = "replaced"
    s:frame()
    s:type("?")
    t.eq(program.value, "replaced?")
  end)

  -- A focused field must not eat keys while a layer owns the pointer. The field stays
  -- focused behind an open menu -- that is where focus comes back to -- but takes nothing.
  t.test("a field behind an open menu takes no keys and no text", function()
    local menu = require("modules.core.menu")
    local program = { value = "abc", ran = 0 }
    local s = helpers.screen(function(ui, a)
      a.value = field.widget(ui, { id = "f", rect = rect.new(0, 0, 300, 32), value = a.value })
      menu.context(ui, "canvas")
    end, { program = program })
    s:frame()
    s:click("f")
    t.eq(s.ui.focus, "f")
    menu.open_context(s.ui, "canvas", 100, 100, {
      { label = "Do it", action = function() program.ran = program.ran + 1 end },
    })
    s:frame()
    t.ok(menu.context_open(s.ui, "canvas"))
    s:type("x")
    t.eq(program.value, "abc", "text typed into the menu must not land in the field behind it")
    s:key("backspace")
    t.eq(program.value, "abc", "a key pressed in the menu must not edit the field behind it")
    s:key("home")
    t.eq(s.ui.focus, "f", "the field is still the one focus returns to")
    s:key("esc")
    t.ok(not menu.context_open(s.ui, "canvas"))
    s:type("!")
    t.eq(program.value, "abc!", "Home went to the menu, so the caret is still at the end")
  end)

  t.test("a field inside the layer that owns the keyboard still types", function()
    local program = { outer = "out", inner = "in" }
    local s = helpers.screen(function(ui, a)
      a.outer = field.widget(ui, { id = "outer", rect = rect.new(0, 0, 300, 32), value = a.outer })
      ui:begin_layer({ id = "panel", rect = rect.new(100, 100, 320, 80), capture = true })
      a.inner = field.widget(ui, { id = "inner", rect = rect.new(110, 110, 300, 32), value = a.inner })
      ui:end_layer()
    end, { program = program })
    s:frame()
    s:click("inner")
    s:type("!")
    t.eq(program.inner, "in!")
    -- Forced focus onto the field behind: still not the keyboard's to give it.
    s.ui:focus_on("outer")
    s:type("?")
    t.eq(program.outer, "out")
    s:key("backspace")
    t.eq(program.outer, "out")
  end)

  t.test("a non-capturing layer leaves the keyboard where it was", function()
    local program = { value = "abc" }
    local s = helpers.screen(function(ui, a)
      a.value = field.widget(ui, { id = "f", rect = rect.new(0, 0, 300, 32), value = a.value })
      ui:begin_layer({ id = "tip", rect = rect.new(0, 40, 100, 20), capture = false, modal = false })
      ui:end_layer()
    end, { program = program })
    s:frame()
    s:click("f")
    s:type("d")
    t.eq(program.value, "abcd")
  end)

  t.test("max_length counts the selection a typed character replaces", function()
    local s = helpers.screen(function(ui, a)
      a.value = field.widget(ui, { id = "f", rect = rect.new(0, 0, 300, 32), value = a.value, max_length = 5 })
    end, { program = { value = "abcde" } })
    s:frame()
    s:click("f")
    s:type("x")
    t.eq(s.program.value, "abcde", "full, with no selection: refused")
    s:key("a", { ctrl = true })
    s:type("xy")
    t.eq(s.program.value, "xy", "typing over the selection replaces it")
    s:key("a", { ctrl = true })
    s:type("123456")
    t.eq(s.program.value, "xy", "but the result must still fit")
  end)

  t.test("ctrl+c and ctrl+x on a password field never put the text on the clipboard", function()
    local s = helpers.screen(function(ui, program)
      program.pw = field.widget(ui, { id = "pw", rect = rect.new(10, 10, 200, 30), value = program.pw, password = true })
    end, { program = { pw = "hunter2" } })
    s:frame()
    s:click("pw")
    s.backend.clipboard = "before"
    for _, key in ipairs({ "a", "c", "x" }) do
      s.ui:queue_event({ type = "key", key = key, mods = { ctrl = true } }); s:frame()
    end
    t.eq(s.backend.clipboard, "before", "copy and cut copied nothing")
    t.eq(s.program.pw, "hunter2", "and cut deleted nothing")
  end)
end
