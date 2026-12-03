local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local select = require("modules.core.select")
local datepicker = require("modules.core.datepicker")
local colorpicker = require("modules.core.colorpicker")
local menu = require("modules.core.menu")
local tooltip = require("modules.core.tooltip")
local rect = require("modules.core.rect")

return function(t)
  t.test("Enter opens a combo box", function()
    local s = helpers.screen(function(ui)
      select.widget(ui, { id = "sel", rect = rect.new(0, 0, 200, 30), value = "a",
        options = { { value = "a", label = "A" }, { value = "b", label = "B" } } })
    end)
    s:frame()
    s.ui:focus_on("sel")
    s:frame()
    s:key("enter")
    t.ok(s.ui:layer_open("select:sel"))
  end)

  t.test("Enter opens a date picker on its value's month", function()
    local s = helpers.screen(function(ui)
      datepicker.widget(ui, { id = "dp", rect = rect.new(0, 0, 200, 30),
        value = "2026-10-19", today = "2026-10-19" })
    end)
    s:frame()
    s.ui:focus_on("dp")
    s:frame()
    s:key("enter")
    t.ok(s.ui:layer_open("datepicker:dp"))
    t.ok(s:zone("dp:day:2026-10-19") ~= nil)
  end)

  t.test("Enter opens a colour picker", function()
    local s = helpers.screen(function(ui)
      colorpicker.widget(ui, { id = "cp", rect = rect.new(0, 0, 200, 30),
        value = { 0.4, 0.9, 0.7, 1 } })
    end)
    s:frame()
    s.ui:focus_on("cp")
    s:frame()
    s:key("enter")
    t.ok(s.ui:layer_open("colorpicker:cp"))
  end)

  t.test("arrows move a radio group", function()
    local program = { value = "a" }
    local s = helpers.screen(function(ui, a)
      a.value = widgets.radio(ui, { id = "r", rect = rect.new(0, 0, 200, 90),
        value = a.value, options = {
          { value = "a", label = "A" }, { value = "b", label = "B" },
          { value = "c", label = "C" },
        } })
    end, { program = program })
    s:frame()
    s:click("r:1")
    s:key("down")
    t.eq(program.value, "b")
    s:key("up")
    t.eq(program.value, "a")
  end)

  t.test("F10 opens the first menu", function()
    local program = { open = nil }
    local s = helpers.screen(function(ui, a)
      a.open = menu.bar(ui, { id = "m", rect = rect.new(0, 0, 400, 28),
        items = { { label = "File", items = { { label = "Open", action = function() end } } } } })
    end, { program = program })
    s:frame()
    s:key("f10")
    s:frame()
    t.eq(program.open, 1)
    t.ok(s:zone("menubar:m:1:0:1") ~= nil)
  end)

  t.test("a focused control shows its tooltip", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "b", rect = rect.new(0, 0, 100, 30), label = "B" })
      tooltip.widget(ui, { id = "b", text = "Tooltip", delay = 0.05 })
    end)
    s:frame()
    s.ui:focus_on("b")
    for _ = 1, 5 do s:frame() end
    t.ok(tooltip.is_shown(s.ui, "b"))
  end)
end
