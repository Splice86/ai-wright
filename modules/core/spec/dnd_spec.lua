local helpers = require("modules.core.spec.helpers")
local list = require("modules.core.list")
local rect = require("modules.core.rect")

local ITEMS = {}
for index = 1, 6 do ITEMS[index] = { label = "row-" .. index } end

local function make(program)
  return helpers.screen(function(ui, a)
    a.selected = list.widget(ui, {
      id = "rows", rect = rect.new(0, 0, 300, 240), items = ITEMS,
      selected = a.selected, row_height = 24, label_of = function(item) return item.label end,
      on_move = function(from, to) a.moved = { from, to } end,
    })
  end, { program = program })
end

local function point(s, id)
  local x, y = s:center(id)
  return x, y
end

return function(t)
  t.test("dragging a row onto another reports the move", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    local fx, fy = point(s, "rows:1")
    local tx, ty = point(s, "rows:4")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(tx, ty)
    s:frame()
    s:up(tx, ty)
    s:frame()
    t.ok(program.moved ~= nil, "a move was reported")
    t.eq(program.moved[1], 1)
    t.eq(program.moved[2], 4)
  end)

  t.test("a drop outside the list does nothing", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    local fx, fy = s:center("rows:1")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(700, 500)
    s:frame()
    s:up(700, 500)
    s:frame()
    t.eq(program.moved, nil)
  end)

  t.test("escape cancels a drag and the release is not a click", function()
    local program = { selected = 1, clicks = 0 }
    local s = helpers.screen(function(ui, a)
      a.selected = list.widget(ui, {
        id = "rows", rect = rect.new(0, 0, 300, 240), items = ITEMS,
        selected = a.selected, row_height = 24,
        on_move = function(from, to) a.moved = { from, to } end,
      })
      if ui:clicked("rows:1") then a.clicks = a.clicks + 1 end
    end, { program = program })
    s:frame()
    local fx, fy = s:center("rows:1")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(fx, fy + 80)
    s:frame()
    s:key("esc")
    s:up(fx, fy + 80)
    s:frame()
    t.eq(program.moved, nil)
    t.eq(program.clicks, 0)
  end)

  t.test("a few pixels of movement is still a click, not a drag", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    local fx, fy = s:center("rows:2")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(fx + 2, fy + 1)
    s:frame()
    t.ok(not s.ui:is_dragging_payload(), "under the threshold nothing is carried")
    s:up(fx + 2, fy + 1)
    s:frame()
    t.eq(program.moved, nil)
  end)

  t.test("the ghost carries the row's label", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    local fx, fy = s:center("rows:2")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(fx, fy + 80)
    s:frame()
    local painted = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "row-2" then painted = true end
    end
    t.ok(painted, "the drag preview says what is being carried")
  end)
end
