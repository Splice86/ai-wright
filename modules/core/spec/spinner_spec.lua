local helpers = require("modules.core.spec.helpers")
local spinner = require("modules.core.spinner")
local rect = require("modules.core.rect")

local function make(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    a.value, a.changed = spinner.widget(ui, {
      id = "count", rect = rect.new(10, 10, 160, 30), value = a.value,
      min = opts.min or 1, max = opts.max or 10, step = opts.step or 1,
      format = opts.format,
    })
  end, { program = program })
end

return function(t)
  t.test("plus and minus step the value", function()
    local program = { value = 3 }
    local s = make(program)
    s:frame()
    s:click("count:inc")
    t.eq(program.value, 4)
    s:click("count:dec")
    s:click("count:dec")
    t.eq(program.value, 2)
  end)

  t.test("the value clamps at both ends", function()
    local program = { value = 1 }
    local s = make(program)
    s:frame()
    s:click("count:dec")
    t.eq(program.value, 1, "a click at the floor does nothing")
    s.program.value = 10
    s:frame()
    s:click("count:inc")
    t.eq(program.value, 10)
  end)

  t.test("the value snaps to the step", function()
    local program = { value = 2.7 }
    local s = make(program, { step = 2, min = 0, max = 10 })
    s:frame()
    t.eq(program.value, 2, "2.7 rounds to the nearest multiple of 2")
    s:click("count:inc")
    t.eq(program.value, 4)
  end)

  t.test("arrow keys step a focused spinner", function()
    local program = { value = 5 }
    local s = make(program)
    s:frame()
    s:click("count")
    s:key("up")
    t.eq(program.value, 6)
    s:key("down")
    s:key("down")
    t.eq(program.value, 4)
    s:key("end")
    t.eq(program.value, 10)
    s:key("home")
    t.eq(program.value, 1)
  end)

  t.test("a custom format is only visual", function()
    local program = { value = 5 }
    local s = make(program, { format = function(value) return value .. "%" end })
    s:frame()
    local shown = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "5%" then shown = true end
    end
    t.ok(shown)
    t.eq(program.value, 5)
  end)
end
