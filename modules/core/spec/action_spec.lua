local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local rect = require("modules.core.rect")

local function build(ui, program)
  if widgets.button(ui, { id = "b", rect = rect.new(0, 0, 100, 30), label = "B" }) then
    program.clicks = program.clicks + 1
  end
  program.value = field.widget(ui, { id = "f", rect = rect.new(0, 40, 200, 30), value = program.value,
    label = "Name" })
  program.slide = widgets.slider(ui, { id = "s", rect = rect.new(0, 80, 200, 24),
    value = program.slide, min = 0, max = 1, step = 0.1 })
end

return function(t)
  t.test("press works for any control, through the pointer path", function()
    local program = { clicks = 0, value = "", slide = 0.5 }
    local s = helpers.screen(build, { program = program })
    s:frame()
    t.eq(s.ui:action("b", "press"), true)
    s:frame(2)
    t.eq(program.clicks, 1)
  end)

  t.test("set_value types into a text field", function()
    local program = { clicks = 0, value = "", slide = 0.5 }
    local s = helpers.screen(build, { program = program })
    s:frame()
    t.eq(s.ui:action("f", "set_value", "hello"), true)
    s:frame(2)
    t.eq(program.value, "hello")
  end)

  t.test("increment adjusts a slider", function()
    local program = { clicks = 0, value = "", slide = 0.5 }
    local s = helpers.screen(build, { program = program })
    s:frame()
    t.eq(s.ui:action("s", "increment"), true)
    s:frame(2)
    t.near(program.slide, 0.6, 0.001)
    t.eq(s.ui:action("s", "decrement"), true)
    s:frame(2)
    t.near(program.slide, 0.5, 0.001)
  end)

  t.test("the semantics tree advertises the actions", function()
    local program = { clicks = 0, value = "", slide = 0.5 }
    local s = helpers.screen(build, { program = program })
    s:frame()
    s:frame()
    local function actions_of(id)
      for _, node in ipairs(s.ui:semantics()) do
        if node.id == id then return node.actions end
      end
    end
    local button = actions_of("b")
    t.ok(button[1] == "focus")
    t.ok(#button >= 2)
    local field_actions = actions_of("f")
    local has_set = false
    for _, name in ipairs(field_actions) do if name == "set_value" then has_set = true end end
    t.ok(has_set)
  end)

  t.test("an unknown id or action is refused", function()
    local program = { clicks = 0, value = "", slide = 0.5 }
    local s = helpers.screen(build, { program = program })
    s:frame()
    t.eq(s.ui:action("nope", "press"), false)
    t.eq(s.ui:action("b", "explode"), false)
  end)
end
