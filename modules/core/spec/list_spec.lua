local helpers = require("modules.core.spec.helpers")
local list = require("modules.core.list")
local rect = require("modules.core.rect")

local ITEMS = {}
for index = 1, 40 do ITEMS[index] = { label = "row-" .. index, name = "row-" .. index .. ".txt" } end

local function make(program)
  return helpers.screen(function(ui, a)
    local selected, activated = list.widget(ui, {
      id = "rows", rect = rect.new(10, 10, 300, 200), items = ITEMS,
      selected = a.selected, row_height = 20,
      label_of = function(item) return item.label end,
    })
    a.selected = selected
    a.activated = activated or a.activated
  end, { program = program })
end

return function(t)
  t.test("click selects a row", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:click("rows:3")
    t.eq(program.selected, 3)
  end)

  t.test("clicking a row focuses the list, not the row", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:click("rows:3")
    t.eq(s.ui.focus, "rows")
  end)

  t.test("arrows and home/end move the selection", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:click("rows:1")
    s:key("down")
    t.eq(program.selected, 2)
    s:key("end")
    t.eq(program.selected, 40)
    s:key("home")
    t.eq(program.selected, 1)
  end)

  t.test("a double click activates", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:click("rows:2")
    s:click("rows:2")
    t.eq(program.activated, 2)
  end)

  t.test("rebuilding the item table every frame keeps the double click", function()
    local program = { selected = 1, activated = nil }
    local s = helpers.screen(function(ui, a)
      local items = {}
      for index = 1, 5 do items[index] = { label = "fresh-" .. index } end
      local selected, activated = list.widget(ui, {
        id = "fresh", rect = rect.new(0, 0, 200, 120), items = items,
        selected = a.selected, row_height = 20,
        label_of = function(item) return item.label end,
      })
      a.selected = selected
      if activated then a.activated = activated end
    end, { program = program })
    s:frame()
    s:click("fresh:2")
    s:click("fresh:2")
    t.eq(program.activated, 2, "activation is per row, not per table identity")
  end)

  t.test("two fast clicks on different rows do not activate the second", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:click("rows:2")
    s:click("rows:3")
    t.eq(program.selected, 3, "the second click still selects")
    t.eq(program.activated, nil, "but it is not a double click on row 3")
  end)

  t.test("selecting far down scrolls it into view", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:click("rows:1")
    s:key("end")
    local state = s.ui:state("rows").scroll
    t.ok(state.target > 0, "the target should be past the first page")
    t.ok(state.target <= state.max + 0.01, "and never past the end")
  end)

  t.test("the wheel scrolls the list even over a row", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:move(100, 100)
    s:wheel(-2)
    local state = s.ui:state("rows").scroll
    t.ok(state.target > 0, "wheel up in LÖVE terms scrolls the content down")
    s:wheel(2)
    t.near(state.target, 0, 0.001)
  end)

  t.test("the wheel can scroll the selected row out of view", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    s:move(100, 100)
    s:wheel(-10)
    s:frame(60)
    local state = s.ui:state("rows").scroll
    t.ok(state.target > 0, "the selected row is not pinned back into view")
  end)

  t.test("only visible rows register zones", function()
    local program = { selected = 1 }
    local s = make(program)
    s:frame()
    local count = 0
    for _, zone in ipairs(s.ui.zones) do
      if type(zone.id) == "string" and zone.id:match("^rows:%d+$") then count = count + 1 end
    end
    t.ok(count <= 12, "a 40-row list should not draw 40 rows: " .. count)
    t.ok(count >= 10, "but it should draw the whole page: " .. count)
  end)

  t.test("multi-select toggles with ctrl and ranges with shift", function()
    local program = { selected = {} }
    local s = helpers.screen(function(ui, a)
      a.selected = list.widget(ui, {
        id = "rows", rect = rect.new(0, 0, 300, 240), items = ITEMS,
        selected = a.selected, multi = true, row_height = 20,
        label_of = function(item) return item.label end,
      })
    end, { program = program })
    s:frame()
    s:click("rows:2")
    t.ok(program.selected[2])
    s:click("rows:4", { mods = { ctrl = true } })
    t.ok(program.selected[2] and program.selected[4], "ctrl adds a row")
    s:click("rows:4", { mods = { ctrl = true } })
    t.ok(not program.selected[4], "ctrl again removes it")
    s:click("rows:2")
    s:click("rows:5", { mods = { shift = true } })
    t.ok(program.selected[2] and program.selected[3] and program.selected[4] and program.selected[5],
      "shift selects the range from the anchor")
  end)

  t.test("a table reports its selected row", function()
    local program = { selected = 1 }
    local s = helpers.screen(function(ui, a)
      a.selected = list.table(ui, {
        id = "table", rect = rect.new(0, 0, 600, 300), items = ITEMS, selected = a.selected,
        columns = {
          { label = "Name", key = "name", width = 0.6 },
          { label = "Kind", key = "label", width = 0.4, align = "right" },
        },
      })
    end, { program = program })
    s:frame()
    s:click("table:4")
    t.eq(program.selected, 4)
  end)

  t.test("a header click requests a sort, again reverses it", function()
    local program = { selected = 1, sort = nil }
    local s = helpers.screen(function(ui, a)
      local selected, activated, requested = list.table(ui, {
        id = "table", rect = rect.new(0, 0, 600, 300), items = ITEMS,
        selected = a.selected, sort = a.sort, row_height = 22,
        columns = {
          { label = "Name", key = "name", width = 0.6 },
          { label = "Kind", key = "label", width = 0.4 },
        },
      })
      a.selected, a.activated = selected, activated
      if requested then a.sort = requested end
    end, { program = program })
    s:frame()
    s:click("table:header:1")
    t.eq(program.sort.key, "name")
    t.eq(program.sort.dir, 1)
    s:click("table:header:1")
    t.eq(program.sort.dir, -1)
  end)

  t.test("dragging a gutter resizes a column and remembers it", function()
    local program = { selected = 1 }
    local s = helpers.screen(function(ui, a)
      a.selected = list.table(ui, {
        id = "table", rect = rect.new(0, 0, 600, 300), items = ITEMS,
        selected = a.selected, row_height = 22,
        columns = {
          { label = "Name", key = "name", width = 0.5, min = 60 },
          { label = "Kind", key = "label", width = 0.5 },
        },
      })
    end, { program = program })
    s:frame()
    local before = s.ui:state("table").widths[1]
    local gutter = s:zone("table:gutter:1")
    local x, y = gutter.rect.x + gutter.rect.w / 2, gutter.rect.y + gutter.rect.h / 2
    s:move(x, y):down(x, y)
    s:frame()
    s:move(x + 60, y)
    s:frame()
    s:up(x + 60, y)
    s:frame()
    t.ok(s.ui:state("table").widths[1] > before + 30,
      "the column should be wider: " .. s.ui:state("table").widths[1])
    local remembered = s.ui:state("table").widths[1]
    s:frame()
    t.eq(s.ui:state("table").widths[1], remembered, "the width survives the frame")
  end)

  t.test("frozen columns stay put while the rest scroll", function()
    local program = { selected = 1 }
    local s = helpers.screen(function(ui, a)
      a.selected = list.table(ui, {
        -- Wide enough that the last header shows more than a sliver (a sliver is no target).
        id = "grid", rect = rect.new(0, 0, 330, 220), items = ITEMS,
        selected = a.selected, frozen = 1,
        columns = {
          { label = "Name", key = "name", width = 140 },
          { label = "File", key = "label", width = 140 },
          { label = "Path", key = "name", width = 140 },
        },
      })
    end, { program = program })
    s:frame()
    local frozen_x = s:zone("grid:header:1").rect.x
    local before = s:zone("grid:header:3").rect.x
    t.ok(s:zone("grid:hscroll"), "the table should expose a horizontal scrollbar")
    s:drag("grid:hscroll", 200)
    t.ok(s.ui:state("grid").scroll_x > 0, "dragging the bar should scroll")
    t.eq(s:zone("grid:header:1").rect.x, frozen_x, "the frozen header must not move")
    t.ok(s:zone("grid:header:3").rect.x < before, "the scrolled header moves left")
  end)

  t.test("the selected row carries an expandable detail", function()
    local program = { selected = 1, seen = nil }
    local s = helpers.screen(function(ui, a)
      a.selected = list.widget(ui, {
        id = "rows", rect = rect.new(10, 10, 300, 220), items = ITEMS,
        selected = a.selected, row_height = 20, detail_height = 40,
        detail = function(item, r, index) a.seen = { item = item, rect = r, index = index } end,
      })
    end, { program = program })
    s:frame()
    t.eq(program.seen.index, 1)
    t.eq(program.seen.rect.y, 10 + 20)
    s:click("rows:3")
    t.eq(program.selected, 3)
    s:frame()
    local detail = s:zone("rows:detail")
    t.ok(detail, "the selected row should register a detail zone")
    t.eq(detail.rect.y, 10 + 3 * 20)
    t.eq(program.seen.index, 3)
  end)

  t.test("an empty list draws its empty state and still registers", function()
    local s = helpers.screen(function(ui)
      list.widget(ui, { id = "none", rect = rect.new(0, 0, 200, 100), items = {},
        empty = { text = "Nothing yet" } })
    end)
    s:frame()
    t.ok(s:zone("none") ~= nil)
  end)

  -- A row label and a right-aligned chip must not overlap, without the caller reserving the
  -- chip's width by hand.
  t.test("a trailing strip is reserved before the row is rendered", function()
    local rows, trails = {}, {}
    local s = helpers.screen(function(ui)
      list.widget(ui, {
        id = "chips", rect = rect.new(10, 10, 300, 100), items = { "a", "b" }, row_height = 20,
        trailing_width = function(_, index) return index == 1 and 40 or 0 end,
        render = function(_, row, index) rows[index] = row end,
        trailing = function(_, r, index) trails[index] = r end,
      })
    end)
    s:frame()
    t.ok(trails[1] ~= nil, "row 1 reserved a strip")
    t.eq(trails[1].w, 40)
    t.ok(rows[1].x + rows[1].w <= trails[1].x, "the label's rect ends before the strip starts")
    t.ok(trails[1].x + trails[1].w <= 10 + 300, "the strip stays inside the list")
    t.eq(trails[2], nil, "a zero width reserves nothing")
    t.ok(rows[2].w > rows[1].w, "a row without a strip keeps its full width")
  end)

  t.test("the default label is cut to the space the strip leaves", function()
    local long = string.rep("x", 60)
    local s = helpers.screen(function(ui)
      list.widget(ui, {
        id = "chips", rect = rect.new(0, 0, 300, 40), items = { long }, row_height = 20,
        trailing_width = 80,
      })
    end)
    s:frame()
    local found = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text:find("x", 1, true) then
        found = true
        t.ok(op.x + #op.text * 8 <= 300 - 80, "label printed into the strip: " .. op.text)
      end
    end
    t.ok(found, "the label was drawn")
  end)

  t.test("column headers are at least the theme's minimum target tall", function()
    for _, scale in ipairs({ 1, 2 }) do
      local s = helpers.screen(function(ui)
        list.table(ui, { id = "grid", rect = rect.new(0, 0, 600, 300), items = ITEMS, selected = 1,
          columns = { { label = "Name", key = "name", width = 0.5 }, { label = "File", key = "label", width = 0.5 } } })
      end, { scale = scale, width = 900 * scale, height = 600 * scale })
      s:frame()
      t.ok(s:zone("grid:header:1").rect.h >= s.ui.theme.min_target,
        "scale " .. scale .. ": header " .. s:zone("grid:header:1").rect.h .. " tall")
    end
  end)

  t.test("a row half scrolled out is a target only where it is seen", function()
    local program = {}
    local view = rect.new(10, 10, 300, 128)
    local s = helpers.screen(function(ui, a)
      a.selected = list.widget(ui, { id = "rows", rect = view, items = ITEMS, row_height = 26,
        selected = a.selected })
    end, { program = program })
    -- This frame's zones only (`s:zone` falls back to the previous frame's).
    local function zone_now(id)
      for _, zone in ipairs(s.ui.zones) do if zone.id == id then return zone end end
    end
    s:frame()
    -- 128 px of 26 px rows: the fifth row shows 24 px and is cut to them.
    local fifth = zone_now("rows:5")
    t.ok(fifth, "the partly shown row is a target")
    t.eq(fifth.rect.y + fifth.rect.h, 138, "cut at the bottom of the viewport")
    t.eq(fifth.rect.h, 24)
    t.ok(not zone_now("rows:6"), "a row out of view has no zone")
    -- Scrolled by 10 px: the first row shows a 16 px sliver, drawn but not offered as a target;
    -- a press on it still reaches the row, through the list.
    s.ui:state("rows").scroll.offset = 10
    s.ui:state("rows").scroll.target = 10
    s:frame()
    for _, zone in ipairs(s.ui.zones) do
      if type(zone.id) == "string" and zone.id:match("^rows:%d+$") then
        local r = zone.rect
        t.ok(r.y >= view.y and r.y + r.h <= view.y + view.h, zone.id .. " stays inside the viewport")
      end
    end
    t.ok(not zone_now("rows:1"), "a sliver is not offered as a target")
    s:click_at(100, 15)
    t.eq(program.selected, 1, "a press on the sliver chose its row")
  end)
end
