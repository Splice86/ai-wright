local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local dock = require("modules.core.dock")
local rect = require("modules.core.rect")

local function build(ui)
  widgets.button(ui, { id = "b", rect = rect.new(0, 0, 100, 30), label = "B" })
  field.widget(ui, { id = "f", rect = rect.new(0, 40, 200, 30), value = "x" })
  dock.widget(ui, { id = "d", rect = rect.new(0, 90, 300, 120),
    layout = dock.split({ axis = "x", ratio = 0.5, a = dock.pane("a"), b = dock.pane("b") }),
    min = 40, gap = 8 })
end

return function(t)
  t.test("the hovered zone supplies the pointer shape", function()
    local s = helpers.screen(build)
    s:frame()
    s:move(50, 15)
    s:frame()
    t.eq(s.backend.used_cursor, "hand")

    s:move(100, 55)
    s:frame()
    t.eq(s.backend.used_cursor, "ibeam")

    local gutter_x, gutter_y = s:center("dock:d:split:a")
    s:move(gutter_x, gutter_y)
    s:frame()
    t.eq(s.backend.used_cursor, "resize-h")

    s:move(10, 85)
    s:frame()
    t.eq(s.backend.used_cursor, "arrow")
  end)
end
