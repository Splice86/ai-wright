local helpers = require("modules.core.spec.helpers")
local field = require("modules.core.field")
local rect = require("modules.core.rect")
local utf8x = require("modules.core.utf8x")

local function make(program)
  return helpers.screen(function(ui, a)
    a.value = field.widget(ui, {
      id = "f", rect = rect.new(0, 0, 300, 32), value = a.value, label = "Name",
    })
  end, { program = program })
end

return function(t)
  local preedit = utf8x.char(0x306B) .. utf8x.char(0x307B) .. utf8x.char(0x3093) -- nihon
  local commit = utf8x.char(0x65E5) .. utf8x.char(0x672C)                         -- nihon (kanji)

  t.test("a pre-edit is shown but not inserted", function()
    local program = { value = "" }
    local s = make(program)
    s:frame()
    s:click("f")
    s.ui:queue_event({ type = "ime_preedit", text = preedit, start = 0, length = 0 })
    s:frame()
    t.eq(program.value, "", "the value is untouched until the host commits")
    t.eq(s.ui:ime_preedit().text, preedit)
    local painted = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == preedit then painted = true end
    end
    t.ok(painted, "the composition is drawn at the caret")
  end)

  t.test("a commit inserts the composed text and clears the pre-edit", function()
    local program = { value = "" }
    local s = make(program)
    s:frame()
    s:click("f")
    s.ui:queue_event({ type = "ime_preedit", text = preedit })
    s:frame()
    s.ui:queue_event({ type = "ime_commit", text = commit })
    s:frame()
    t.eq(program.value, commit)
    t.eq(s.ui:ime_preedit().text, "")
  end)

  t.test("an empty pre-edit clears the composition", function()
    local program = { value = "" }
    local s = make(program)
    s:frame()
    s:click("f")
    s.ui:queue_event({ type = "ime_preedit", text = preedit })
    s:frame()
    s.ui:queue_event({ type = "ime_preedit", text = "" })
    s:frame()
    t.eq(s.ui:ime_preedit().text, "")
  end)

  t.test("the host is told where the candidate window belongs", function()
    local program = { value = "abc" }
    local s = make(program)
    s:frame()
    s:click("f")
    s:frame()
    local at = s.backend.ime_position
    t.ok(at ~= nil, "an IME position was published")
    t.ok(at.x >= 0 and at.y >= 0)
    t.eq(at.h > 0, true)
    t.ok(at.x <= 300)
  end)

  t.test("losing focus clears the composition", function()
    local program = { value = "" }
    local s = make(program)
    s:frame()
    s:click("f")
    s.ui:queue_event({ type = "ime_preedit", text = preedit })
    s:frame()
    s.ui:queue_event({ type = "focus_lost" })
    s:frame()
    t.eq(s.ui:ime_preedit().text, "")
  end)
end
