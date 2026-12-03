local helpers = require("modules.core.spec.helpers")
local select = require("modules.core.select")
local rect = require("modules.core.rect")

local OPTIONS = {
  { value = "grid", label = "Grid" },
  { value = "list", label = "List" },
  { value = "board", label = "Board" },
}

local function make(program)
  return helpers.screen(function(ui, a)
    a.value, a.changed = select.widget(ui, {
      id = "sel", rect = rect.new(10, 10, 200, 30), value = a.value, options = OPTIONS,
    })
  end, { program = program })
end

return function(t)
  -- The same sum every other single-line label uses: centre the ink, not the leading. Centring `line_height`
  -- (the face times 1.38) would lift the value, which reads as a control whose text sits toward the top.
  t.test("the chosen value is centred on its ink", function()
    local program = { value = "grid" }
    local s = make(program)
    s:frame()
    local box = s:zone("sel").rect
    local print_op
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "Grid" then print_op = op end
    end
    t.ok(print_op, "the value was drawn")
    local above = print_op.y - box.y
    local below = (box.y + box.h) - (print_op.y + print_op.font:getHeight())
    t.eq(above, below, "the same amount of box above the word as below it")
  end)

  t.test("clicking the control opens a capturing popup", function()
    local program = { value = "grid" }
    local s = make(program)
    s:frame()
    t.ok(not s.ui:layer_open("select:sel"))
    s:click("sel")
    t.ok(s.ui:layer_open("select:sel"))
    t.ok(s:zone("sel:option:2") ~= nil)
  end)

  t.test("choosing an option returns the value and closes", function()
    local program = { value = "grid" }
    local s = make(program)
    s:frame()
    s:click("sel")
    s:click("sel:option:2")
    t.eq(program.value, "list")
    t.eq(program.changed, true)
    s:frame()
    t.ok(not s.ui:layer_open("select:sel"))
  end)

  t.test("escape closes the popup without changing the value", function()
    local program = { value = "grid" }
    local s = make(program)
    s:frame()
    s:click("sel")
    s:key("esc")
    t.eq(program.value, "grid")
    t.ok(not s.ui:layer_open("select:sel"))
  end)

  t.test("arrows and enter choose from the keyboard", function()
    local program = { value = "grid" }
    local s = make(program)
    s:frame()
    s:click("sel")
    s:key("down")
    s:key("enter")
    t.eq(program.value, "list")
  end)

  t.test("the popup is drawn above the content that follows it", function()
    local program = { value = "grid" }
    local s = helpers.screen(function(ui, a)
      a.value = select.widget(ui, {
        id = "sel", rect = rect.new(10, 10, 200, 30), value = a.value, options = OPTIONS,
      })
      ui.backend.set_color({ 0.2, 0.2, 0.2, 1 })
      ui.backend.rect("fill", 0, 60, 400, 400)
    end, { program = program })
    s:frame()
    s:click("sel")
    local last_panel, fill_after = nil, false
    for _, op in ipairs(s.backend.log) do
      if op.op == "image" then end
      if op.op == "rect" and op.mode == "fill" and op.y == 60 then last_panel = "body" end
      if op.op == "print" and op.text == "Board" then fill_after = last_panel == "body" end
    end
    t.ok(fill_after, "the option labels are painted after the body")
  end)
end
