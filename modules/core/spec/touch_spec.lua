local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local list = require("modules.core.list")
local rect = require("modules.core.rect")
local scroll = require("modules.core.scroll")

local ITEMS = {}
for index = 1, 40 do ITEMS[index] = { label = "row-" .. index } end

local function button_screen(program)
  return helpers.screen(function(ui, a)
    if widgets.button(ui, { id = "b", rect = rect.new(0, 0, 120, 40), label = "B" }) then
      a.clicks = a.clicks + 1
    end
    ui:zone({ id = "canvas", rect = rect.new(0, 50, 400, 300), role = "canvas" })
    if ui:right_clicked("canvas") then a.right = a.right + 1 end
  end, { program = program })
end

return function(t)
  t.test("a tap is a click", function()
    local program = { clicks = 0, right = 0 }
    local s = button_screen(program)
    s:frame()
    s:tap(60, 20)
    t.eq(program.clicks, 1)
  end)

  t.test("a finger that moves over a scroll view is a pan, not a click", function()
    local program = { clicks = 0 }
    local s = helpers.screen(function(ui, a)
      local content = scroll.area(ui, { id = "pane", rect = rect.new(0, 0, 300, 200), content_height = 900 })
      if widgets.button(ui, { id = "b", rect = rect.new(10, content.y + 40, 200, 40), label = "B" }) then
        a.clicks = a.clicks + 1
      end
      scroll.end_area(ui)
    end, { program = program })
    s:frame()
    s:touch("touch_down", 1, 60, 60)
    s:frame()
    s:touch("touch_move", 1, 60, 75)
    s:frame()
    s:touch("touch_up", 1, 60, 75)
    s:frame()
    t.eq(program.clicks, 0)
  end)

  t.test("outside a scroll view a finger that slides on a button and lifts on it clicks", function()
    local program = { clicks = 0, right = 0 }
    local s = button_screen(program)
    s:frame()
    s:touch("touch_down", 1, 60, 20)
    s:frame()
    s:touch("touch_move", 1, 100, 20)
    s:frame()
    s:touch("touch_up", 1, 100, 20)
    s:frame()
    t.eq(program.clicks, 1)
    s:touch("touch_down", 1, 60, 20)
    s:frame()
    s:touch("touch_move", 1, 300, 20)
    s:frame()
    s:touch("touch_up", 1, 300, 20)
    s:frame()
    t.eq(program.clicks, 1, "lifted off the button: no click, like a mouse")
  end)

  t.test("a long press is a context click", function()
    local program = { clicks = 0, right = 0 }
    local s = button_screen(program)
    s:frame()
    s:touch("touch_down", 1, 100, 100)
    s:frame()
    for _ = 1, 40 do s:frame() end
    t.eq(program.right, 1)
    s:touch("touch_up", 1, 100, 100)
    s:frame()
    t.eq(program.clicks, 0)
  end)

  t.test("one finger pans a scroll view", function()
    local program = { selected = 1, moved = nil }
    local s = helpers.screen(function(ui, a)
      a.selected = list.widget(ui, {
        id = "rows", rect = rect.new(0, 0, 300, 200), items = ITEMS,
        selected = a.selected, row_height = 24,
        on_move = function(from, to) a.moved = { from, to } end,
      })
    end, { program = program })
    s:frame()
    s:touch("touch_down", 1, 100, 100)
    s:frame()
    s:touch("touch_move", 1, 100, 60)
    s:frame()
    s:touch("touch_move", 1, 100, 20)
    s:frame()
    t.ok(s.ui:state("rows").scroll.target > 0, "the list moved")
    t.eq(program.moved, nil, "a pan must not reorder a row")
    t.eq(program.selected, 1, "a pan must not change the selection")
    s:touch("touch_up", 1, 100, 20)
    s:frame()
  end)

  t.test("a cancelled touch leaves no press behind", function()
    local program = { clicks = 0, right = 0 }
    local s = button_screen(program)
    s:frame()
    s:touch("touch_down", 1, 60, 20)
    s:frame()
    s:touch("touch_cancel", 1, 60, 20)
    s:frame()
    s:touch("touch_up", 1, 60, 20)
    s:frame()
    t.eq(program.clicks, 0)
  end)
end
