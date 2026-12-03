local helpers = require("modules.core.spec.helpers")
local tree = require("modules.core.tree")
local rect = require("modules.core.rect")

local ITEMS = {
  { key = "src", label = "src", depth = 1, has_children = true },
  { key = "src/ui", label = "ui", depth = 2, has_children = true },
  { key = "src/ui/init.lua", label = "init.lua", depth = 3 },
  { key = "src/program.lua", label = "program.lua", depth = 2 },
  { key = "tests", label = "tests", depth = 1, has_children = true },
  { key = "tests/a.lua", label = "a.lua", depth = 2 },
}

local function make(program)
  return helpers.screen(function(ui, a)
    a.selected, a.activated = tree.widget(ui, {
      id = "tree", rect = rect.new(0, 0, 320, 240), items = ITEMS,
      selected = a.selected, row_height = 22,
      on_toggle = function(key, open) a.toggled = key .. "=" .. tostring(open) end,
    })
  end, { program = program })
end

local function row_count(s)
  local count = 0
  for _, zone in ipairs(s.ui.zones) do
    if type(zone.id) == "string" and zone.id:match("^tree:%d+$") then count = count + 1 end
  end
  return count
end

return function(t)
  t.test("collapsed branches hide their descendants", function()
    local program = { selected = nil }
    local s = make(program)
    s:frame()
    t.eq(row_count(s), 2, "only the two roots are visible")
    s:click("tree:1:twisty")
    s:frame()
    t.eq(row_count(s), 4, "src expands to ui and program.lua")
    t.eq(program.toggled, "src=true")
    s:click("tree:1:twisty")
    s:frame()
    t.eq(row_count(s), 2)
    t.eq(program.toggled, "src=false")
  end)

  t.test("a click selects a row and focuses the tree", function()
    local program = { selected = nil }
    local s = make(program)
    s:frame()
    s:click("tree:2")
    t.eq(program.selected, "tests")
    t.eq(s.ui.focus, "tree")
  end)

  t.test("arrows walk, expand and collapse", function()
    local program = { selected = "src" }
    local s = make(program)
    s:frame()
    s:click("tree:1")
    t.eq(program.selected, "src")
    s:key("right")
    s:frame()
    t.eq(program.toggled, "src=true")
    s:key("down")
    t.eq(program.selected, "src/ui")
    s:key("right")
    s:frame()
    t.eq(program.toggled, "src/ui=true")
    s:key("down")
    t.eq(program.selected, "src/ui/init.lua")
    s:key("left")
    t.eq(program.selected, "src/ui", "left on a leaf goes to its parent")
    s:key("left")
    s:frame()
    t.eq(program.toggled, "src/ui=false")
  end)

  t.test("a double click activates", function()
    local program = { selected = "src" }
    local s = make(program)
    s:frame()
    s:click("tree:2")
    s:click("tree:2")
    t.eq(program.activated, "tests")
  end)

  t.test("long trees only draw the visible rows", function()
    local items = {}
    for index = 1, 200 do items[index] = { key = "n" .. index, label = "node", depth = 1 } end
    local s = helpers.screen(function(ui)
      tree.widget(ui, { id = "long", rect = rect.new(0, 0, 300, 220), items = items, row_height = 20 })
    end)
    s:frame()
    local count = 0
    for _, zone in ipairs(s.ui.zones) do
      if type(zone.id) == "string" and zone.id:match("^long:%d+$") then count = count + 1 end
    end
    t.ok(count <= 14, "a 200-row tree draws a page, not 200 rows: " .. count)
  end)

  t.test("a twisty is drawn small but pressed on a target of the theme's minimum, inside its row", function()
    local program = {}
    local s = helpers.screen(function(ui, a)
      a.selected = tree.widget(ui, { id = "tree", rect = rect.new(0, 0, 320, 240), items = ITEMS,
        selected = a.selected, row_height = 24,
        on_toggle = function(key, open) a.toggled = key .. "=" .. tostring(open) end })
    end, { program = program })
    s:frame()
    local twisty = s:zone("tree:1:twisty").rect
    local row = s:zone("tree:1").rect
    t.ok(twisty.w >= s.ui.theme.min_target and twisty.h >= s.ui.theme.min_target,
      "twisty target " .. twisty.w .. "x" .. twisty.h)
    t.ok(twisty.x >= row.x and twisty.y >= row.y and twisty.x + twisty.w <= row.x + row.w
      and twisty.y + twisty.h <= row.y + row.h, "the target stays inside its row")
    s:click("tree:1:twisty")
    t.eq(program.toggled, "src=true")
  end)
end
