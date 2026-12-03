-- The built-in on-screen keyboard: when it shows, what each key types, and that it types
-- through the same path as a hardware keyboard.

local helpers = require("modules.core.spec.helpers")
local Testkit = require("modules.core.dev.testkit")
local field = require("modules.core.field")
local widgets = require("modules.core.widgets")
local osk = require("modules.core.osk")
local rect = require("modules.core.rect")

local function form(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    local value, _, submitted = field.widget(ui, { id = "name", rect = rect.new(10, 10, 300, 30),
      value = a.name, multiline = opts.multiline, keyboard = opts.keyboard, max_length = opts.max_length })
    a.name = value
    if submitted then a.submitted = (a.submitted or 0) + 1 end
    a.other = field.widget(ui, { id = "other", rect = rect.new(10, 60, 300, 30), value = a.other })
    widgets.button(ui, { id = "go", rect = rect.new(10, 110, 100, 30), label = "Go" })
    a.rect = osk.widget(ui, { when = opts.when })
  end, { program = program, screen_keyboard = opts.screen_keyboard, height = 600 })
end

-- Tap a key by id, with a finger.
local function key(s, id, times)
  for _ = 1, times or 1 do
    local x, y = s:center(id)
    s:tap(x, y)
  end
  return s:frame()
end

local function tap_field(s, id)
  s:tap(s:center(id or "name"))
  return s:frame()
end

return function(t)
  t.test("hidden until a finger taps a field; a mouse click does not open it", function()
    local program = { name = "" }
    local s = form(program):frame()
    t.eq(program.rect, nil)
    s:click("name")
    s:frame()
    t.eq(program.rect, nil, "a mouse click is not a request for a keyboard")
    tap_field(s)
    t.ok(program.rect ~= nil, "a tap is")
    t.eq(program.rect.y + program.rect.h, 600, "docked at the bottom")
    t.ok(s:zone("osk:key:q") and s:zone("osk:backspace") and s:zone("osk:hide"), "every key is a zone")
    t.eq(s.ui:keyboard_cover().y, program.rect.y)
  end)

  t.test("'focus' shows it for any focused field; 'never' never", function()
    local program = { name = "" }
    local s = form(program, { when = "focus" }):frame()
    s:click("name")
    s:frame()
    t.ok(program.rect ~= nil)
    s:click("go")
    s:frame()
    t.eq(program.rect, nil, "a button is not a field")
    local quiet = form({ name = "" }, { when = "never" }):frame()
    tap_field(quiet)
    t.eq(quiet.program.rect, nil)
  end)

  t.test("the platform's own keyboard wins", function()
    local program = { name = "" }
    local s = form(program, { screen_keyboard = true }):frame()
    tap_field(s)
    t.eq(program.rect, nil)
    t.ok(s.ui:system_keyboard())
  end)

  t.test("keys type into the focused field, and pressing them keeps its focus", function()
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    key(s, "osk:key:h"); key(s, "osk:key:i")
    t.eq(program.name, "hi")
    t.eq(s.ui.focus, "name")
    key(s, "osk:space"); key(s, "osk:shift"); key(s, "osk:key:t"); key(s, "osk:key:o")
    t.eq(program.name, "hi To", "shift is for one letter")
    key(s, "osk:backspace")
    t.eq(program.name, "hi T")
  end)

  t.test("double shift is caps lock, and a third tap lets it go", function()
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    key(s, "osk:shift", 2)
    t.eq(s:zone("osk:shift").label, "Caps")
    key(s, "osk:key:a"); key(s, "osk:key:b")
    key(s, "osk:shift")
    key(s, "osk:key:c")
    t.eq(program.name, "ABc")
  end)

  t.test("arrows move the caret, shift+arrow selects, and undo is the field's own", function()
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    key(s, "osk:key:a"); key(s, "osk:key:c")
    key(s, "osk:left")
    key(s, "osk:key:b")
    t.eq(program.name, "abc")
    key(s, "osk:shift"); key(s, "osk:left"); key(s, "osk:left")
    t.eq(s.ui:state("name").edit:selected(), "ab", "shift stays down across arrows")
    key(s, "osk:key:z")
    t.eq(program.name, "Zc", "typing replaces the selection (shift was still down)")
    s:key("z", { ctrl = true })
    t.ok(program.name ~= "Zc", "a hardware undo undoes what the on-screen keyboard typed")
    s:key("z", { ctrl = true, shift = true })
    t.eq(program.name, "Zc", "and redo brings it back: one edit history")
  end)

  t.test("enter submits a single-line field and breaks a multiline one; tab moves focus", function()
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    key(s, "osk:enter")
    t.eq(program.submitted, 1)
    key(s, "osk:tab")
    t.eq(s.ui.focus, "other", "tab is the same focus traversal as a hardware tab")

    local multi = form({ name = "" }, { multiline = true }):frame()
    tap_field(multi)
    key(multi, "osk:key:a"); key(multi, "osk:enter"); key(multi, "osk:key:b")
    t.eq(multi.program.name, "a\nb")
    key(multi, "osk:up"); key(multi, "osk:key:c")
    t.eq(multi.program.name, "ac\nb", "up moves between lines")
  end)

  t.test("backspace repeats while held", function()
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    s:type("abcdefghijkl")
    local x, y = s:center("osk:backspace")
    s:touch("touch_down", 1, x, y):frame(60)
    s:touch("touch_up", 1, x, y):frame(2)
    t.ok(#program.name <= 2, "a second of holding deletes many, left " .. program.name)
    t.ok(program.name ~= "abcdefghijk", "more than one")
  end)

  t.test("pages reach every printable ASCII character", function()
    local seen = osk.characters("qwerty")
    for code = 32, 126 do
      t.ok(seen[string.char(code)], "the qwerty layout cannot type " .. string.format("%q", string.char(code)))
    end
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    key(s, "osk:page:symbols"); key(s, "osk:key:1"); key(s, "osk:key:@")
    key(s, "osk:page:more"); key(s, "osk:key:{")
    key(s, "osk:page:letters"); key(s, "osk:key:x")
    t.eq(program.name, "1@{x")
  end)

  t.test("a field asks for the numeric pad", function()
    local program = { name = "" }
    local s = form(program, { keyboard = "numeric" }):frame()
    tap_field(s)
    t.ok(s:zone("osk:key:7") ~= nil, "the number pad is up")
    t.eq(s:zone("osk:key:q"), nil)
    key(s, "osk:key:4"); key(s, "osk:key:."); key(s, "osk:key:2")
    t.eq(program.name, "4.2")
    tap_field(s, "other")
    t.ok(s:zone("osk:key:q") ~= nil, "another field gets letters again")
  end)

  t.test("hide puts it away and the field keeps focus; a new tap brings it back", function()
    local program = { name = "" }
    local s = form(program):frame()
    tap_field(s)
    key(s, "osk:hide")
    t.eq(program.rect, nil)
    t.eq(s.ui.focus, "name")
    tap_field(s)
    t.ok(program.rect ~= nil)
    s:tap(s:center("go"))
    s:frame()
    t.eq(program.rect, nil, "focus elsewhere closes it")
  end)

  t.test("it works over a dialog, and Escape still reaches the dialog", function()
    local program = { name = "", open = true }
    local s = helpers.screen(function(ui, a)
      if a.open then
        ui:begin_layer({ id = "dlg", rect = rect.new(50, 50, 400, 200), capture = true,
          dismiss = function() a.open = false end })
        a.name = field.widget(ui, { id = "name", rect = rect.new(60, 60, 300, 30), value = a.name })
        ui:end_layer()
      end
      osk.widget(ui)
    end, { program = program, height = 600 }):frame()
    tap_field(s)
    key(s, "osk:key:o"); key(s, "osk:key:k")
    t.eq(program.name, "ok")
    t.ok(program.open, "tapping keys does not dismiss the dialog")
    s:key("esc")
    t.eq(program.open, false)
  end)

  t.test("every key survives being pressed by a finger", function()
    local program = { name = "" }
    local screen = Testkit.screen(function(ui, a)
      a.name = field.widget(ui, { id = "name", rect = rect.new(10, 10, 300, 30), value = a.name })
      osk.widget(ui, { when = "always" })
    end, { program = program })
    local result = Testkit.exercise(screen, { touch = true, rounds = 2 })
    t.ok(result.ok, result.message)
    t.ok(result.controls > 40)
  end)
end
