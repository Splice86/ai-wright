local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

return function(t)
  t.test("a click needs press and release on the same zone", function()
    local program = { clicks = 0 }
    local s = helpers.screen(function(ui, a)
      local r = rect.new(10, 10, 120, 32)
      if widgets.button(ui, { id = "go", rect = r, label = "Go" }) then a.clicks = a.clicks + 1 end
    end, { program = program })
    s:frame()
    local x, y = s:center("go")
    s:move(x, y):down(x, y)
    s:move(x + 300, y):up(x + 300, y)
    s:frame()
    t.eq(program.clicks, 0, "a release outside the zone is not a click")
    s:click("go")
    t.eq(program.clicks, 1)
    s:frame()
    t.eq(program.clicks, 1, "a click is reported exactly once")
  end)

  t.test("tab walks focus in draw order and wraps", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "one", rect = rect.new(10, 10, 80, 30), label = "1" })
      widgets.button(ui, { id = "two", rect = rect.new(10, 50, 80, 30), label = "2" })
      widgets.button(ui, { id = "three", rect = rect.new(10, 90, 80, 30), label = "3" })
    end)
    s:frame()
    s:key("tab")
    t.eq(s.ui.focus, "one")
    s:key("tab")
    t.eq(s.ui.focus, "two")
    s:key("tab")
    t.eq(s.ui.focus, "three")
    s:key("tab")
    t.eq(s.ui.focus, "one")
    s:key("tab", { shift = true })
    t.eq(s.ui.focus, "three")
  end)

  t.test("enter activates a focused button", function()
    local program = { clicks = 0 }
    local s = helpers.screen(function(ui, a)
      if widgets.button(ui, { id = "go", rect = rect.new(10, 10, 100, 30), label = "Go" }) then
        a.clicks = a.clicks + 1
      end
    end, { program = program })
    s:frame()
    s:click("go")
    t.eq(program.clicks, 1)
    s:key("enter")
    t.eq(program.clicks, 2, "enter on the focused button fires it")
    s:key("space")
    t.eq(program.clicks, 3)
  end)

  t.test("a disabled button ignores pointer and keyboard", function()
    local program = { clicks = 0 }
    local s = helpers.screen(function(ui, a)
      if widgets.button(ui, { id = "off", rect = rect.new(10, 10, 100, 30), label = "Off",
        enabled = false }) then
        a.clicks = a.clicks + 1
      end
    end, { program = program })
    s:frame()
    s:click("off")
    t.eq(program.clicks, 0)
    s:key("enter")
    t.eq(program.clicks, 0)
  end)

  t.test("hover resolves against the frame that was drawn", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "a", rect = rect.new(0, 0, 100, 40), label = "A" })
      widgets.button(ui, { id = "b", rect = rect.new(0, 40, 100, 40), label = "B" })
    end)
    s:frame()
    s:move(50, 60)
    s:frame()
    t.eq(s.ui.hover_id, "b")
    t.ok(s.ui:is_hovered("b"))
    t.ok(not s.ui:is_hovered("a"))
  end)

  t.test("a capturing layer blocks the pointer and closes on outside clicks", function()
    local program = { base = 0, dismissed = 0, open = true }
    local s = helpers.screen(function(ui, a)
      if widgets.button(ui, { id = "base", rect = rect.new(10, 10, 100, 40), label = "Base" }) then
        a.base = a.base + 1
      end
      if a.open then
        ui:begin_layer({
          id = "pop", rect = rect.new(300, 100, 200, 120), capture = true,
          dismiss = function(reason) a.dismissed = a.dismissed + 1 a.open = false end,
        })
        ui.backend.set_color({ 0.2, 0.2, 0.2, 1 })
        ui.backend.rect("fill", 300, 100, 200, 120)
        ui:zone({ id = "pop:body", rect = rect.new(300, 100, 200, 120), role = "dialog" })
        ui:end_layer()
      end
    end, { program = program })
    s:frame()
    s:click("base")
    t.eq(program.base, 0, "the base button cannot be clicked through a layer")
    t.eq(program.dismissed, 1)
    s:frame()
    t.eq(program.open, false)
    s:click("base")
    t.eq(program.base, 1)
  end)

  t.test("a click inside a layer's rect but off its zones does not dismiss", function()
    local program = { dismissed = 0, open = true }
    local s = helpers.screen(function(ui, a)
      if a.open then
        ui:begin_layer({
          id = "pop", rect = rect.new(300, 100, 200, 120), capture = true,
          dismiss = function() a.dismissed = a.dismissed + 1 a.open = false end,
        })
        ui.backend.set_color({ 0.2, 0.2, 0.2, 1 })
        ui.backend.rect("fill", 300, 100, 200, 120)
        -- A zone in the top-left corner only; the rest of the rect is empty padding.
        ui:zone({ id = "pop:body", rect = rect.new(300, 100, 80, 30), role = "dialog" })
        ui:end_layer()
      end
    end, { program = program })
    s:frame()
    s:click_at(480, 200)
    t.eq(program.dismissed, 0, "a click on the panel's empty space is not 'outside'")
    t.eq(program.open, true)
    s:click_at(60, 30)
    t.eq(program.dismissed, 1, "a click outside the rect still dismisses")
  end)

  t.test("focus is restored when a layer closes", function()
    local program = { open = false }
    local s = helpers.screen(function(ui, a)
      widgets.button(ui, { id = "under", rect = rect.new(0, 0, 100, 30), label = "U" })
      if a.open then
        ui:begin_layer({ id = "dlg", rect = rect.new(200, 100, 200, 100), capture = true,
          dismiss = function() a.open = false end })
        ui:zone({ id = "dlg:ok", rect = rect.new(200, 100, 80, 30), role = "button" })
        ui:end_layer()
      end
    end, { program = program })
    s:frame()
    s:click("under")
    t.eq(s.ui.focus, "under")
    s.program.open = true
    s:frame()
    t.eq(s.ui.focus, "under")
    s:key("esc")
    s:frame()
    t.eq(program.open, false)
    t.eq(s.ui.focus, "under", "the widget that had focus before the layer gets it back")
  end)

  t.test("a draggable zone reports a delta and ends on release", function()
    local program = { delta = 0, active = false }
    local s = helpers.screen(function(ui, a)
      ui:zone({ id = "handle", rect = rect.new(0, 0, 20, 100), draggable = true, role = "separator" })
      a.active = ui:is_dragging("handle")
      if a.active then local dx = ui:drag_delta() a.delta = dx end
    end, { program = program })
    s:frame()
    s:move(10, 50):down(10, 50)
    s:frame()
    s:move(60, 50)
    s:frame()
    t.eq(program.delta, 50)
    t.ok(program.active)
    s:up(60, 50)
    s:frame()
    t.eq(program.active, false)
  end)

  t.test("unclaimed keys reach accelerators; a focused field keeps them", function()
    local field = require("modules.core.field")
    local program = { value = "", fired = 0 }
    local s = helpers.screen(function(ui, a)
      a.value = field.widget(ui, { id = "f", rect = rect.new(0, 0, 200, 30), value = a.value })
    end, { program = program })
    s.ui:shortcut("a", function() program.fired = program.fired + 1 end)
    s:frame()
    s:click("f")
    s:type("a")
    t.eq(program.value, "a")
    t.eq(program.fired, 0, "typing must not trigger a single-letter shortcut")
    s:key("a")
    t.eq(program.fired, 0, "the printable key is still the field's")
    s:click_at(800, 500)
    s:key("a")
    t.eq(program.fired, 1, "with nothing focused, the accelerator fires")
  end)

  t.test("deferred draws land after the whole frame", function()
    local s = helpers.screen(function(ui)
      ui.backend.set_color({ 1, 0, 0, 1 })
      ui.backend.rect("fill", 0, 0, 10, 10)
      ui:defer(function()
        ui.backend.set_color({ 0, 1, 0, 1 })
        ui.backend.rect("fill", 0, 0, 10, 10)
      end)
    end)
    s:frame()
    local last
    for _, op in ipairs(s.backend.log) do
      if op.op == "rect" then last = op end
    end
    t.eq(last.mode, "fill")
    t.eq(s.backend.color[2], 1, "the deferred colour is still current at the end")
  end)

  t.test("a frame is a function of its state", function()
    local function build(ui)
      widgets.button(ui, { id = "a", rect = rect.new(10, 10, 100, 30), label = "A" })
      ui:zone({ id = "z", rect = rect.new(0, 0, 10, 10) })
    end
    local one = helpers.screen(build)
    local two = helpers.screen(build)
    one:frame(3)
    two:frame(3)
    local a, b = one:snapshot(), two:snapshot()
    t.eq(#a.zones, #b.zones)
    for index = 1, #a.zones do
      t.eq(a.zones[index].id, b.zones[index].id)
      t.eq(a.zones[index].rect.x, b.zones[index].rect.x)
      t.eq(a.zones[index].rect.h, b.zones[index].rect.h)
    end
  end)

  t.test("a draw deferred from inside a deferred draw is drawn the same frame", function()
    local order = {}
    local s = helpers.screen(function(ui)
      ui:defer(function()
        order[#order + 1] = "popup"
        ui:defer(function() order[#order + 1] = "menu" end)
      end)
    end)
    s:frame()
    t.eq(table.concat(order, ","), "popup,menu")
    t.eq(#s.ui.deferred, 0)
  end)

  t.test("a deferred draw that defers itself forever is an error, not a hang", function()
    local s = helpers.screen(function(ui)
      local function again() ui:defer(again) end
      ui:defer(again)
    end)
    local ok, err = pcall(function() s:frame() end)
    t.ok(not ok)
    t.contains(tostring(err), "kept deferring")
  end)

  t.test("the context menu of a field in a colour picker's popup opens", function()
    local colorpicker = require("modules.core.colorpicker")
    local menu = require("modules.core.menu")
    local s = helpers.screen(function(ui, a)
      a.color = colorpicker.widget(ui, { id = "accent", rect = rect.new(10, 10, 200, 32), value = a.color })
    end, { program = { color = { 0.2, 0.4, 0.6, 1 } } })
    s:frame(); s:click("accent")
    local x, y = s:center("accent:hex")
    s.ui:queue_event({ type = "touch_down", id = 1, x = x, y = y, touch = true })
    s:frame(61)                                   -- past the long-press hold
    s.ui:queue_event({ type = "touch_up", id = 1, x = x, y = y, touch = true })
    s:frame(2)
    t.ok(menu.context_open(s.ui, "field:accent:hex"))
    t.ok(s.ui:layer_open("context:field:accent:hex"), "and is drawn")
  end)

  t.test("animations of widgets no longer drawn are retired like their state", function()
    local program = { page = 0 }
    local s = helpers.screen(function(ui, a)
      for i = 1, 20 do
        widgets.button(ui, { id = "row" .. (a.page * 20 + i), rect = rect.new(0, i * 20, 100, 18), label = "x" })
      end
    end, { program = program })
    for page = 0, 9 do program.page = page; s:frame() end
    local function count() local n = 0 for _ in pairs(s.ui.anims) do n = n + 1 end return n end
    local drawn = count()
    t.ok(drawn > 20 * 9, "every page's buttons animated")
    s:frame(700)
    t.ok(count() <= drawn / 10, "only the page still drawn keeps its animations")
  end)
end
