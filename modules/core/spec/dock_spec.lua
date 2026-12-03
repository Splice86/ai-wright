local helpers = require("modules.core.spec.helpers")
local dock = require("modules.core.dock")
local rect = require("modules.core.rect")

-- The layout under test: a sidebar, an editor, a console. Used by most of the geometry tests.
local function desktop(ratio)
  return dock.split({
    axis = "x", ratio = ratio or 0.25,
    a = dock.pane("side"),
    b = dock.split({ axis = "y", ratio = 0.6, a = dock.pane("editor"), b = dock.pane("console") }),
  })
end

-- One split, no nesting: the simplest thing that has a gutter.
local function pair(ratio)
  return dock.split({ axis = "x", ratio = ratio or 0.3, a = dock.pane("side"), b = dock.pane("main") })
end

return function(t)
  t.test("pane and split normalise their fields", function()
    local p = dock.pane("side")
    t.eq(p.type, "pane")
    t.eq(p.id, "side")

    local s = dock.split({ a = dock.pane("a"), b = dock.pane("b") })
    t.eq(s.type, "split")
    t.eq(s.axis, "x", "a split without an axis is horizontal")
    t.eq(s.ratio, 0.5, "a split without a ratio is even")
    t.eq(s.a.id, "a")
    t.eq(s.b.id, "b")

    local wide = dock.split({ axis = "y", ratio = 0.25, a = dock.pane("a"), b = dock.pane("b") })
    t.eq(wide.axis, "y")
    t.eq(wide.ratio, 0.25)

    -- A degenerate ratio is pulled inside (0, 1): a side measuring nothing has no divider to
    -- grab, so the split could never be dragged back.
    t.eq(dock.split({ ratio = 0, a = dock.pane("a"), b = dock.pane("b") }).ratio, 0.05)
    t.eq(dock.split({ ratio = 1, a = dock.pane("a"), b = dock.pane("b") }).ratio, 0.95)
  end)

  t.test("a malformed tree is refused at the door", function()
    t.ok(not pcall(dock.split, { a = dock.pane("a") }), "a split needs both children")
    t.ok(not pcall(dock.split, { axis = "z", a = dock.pane("a"), b = dock.pane("b") }), "axis is x or y")
    t.ok(not pcall(dock.pane), "a pane needs an id")
    t.ok(not pcall(dock.pane, ""), "an empty id is not an id")
  end)

  t.test("panes come back as a map keyed by pane id", function()
    local program = { layout = desktop(0.25) }
    local s = helpers.screen(function(ui, a)
      a.panes, a.returned = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()

    t.eq(type(program.panes), "table")
    t.eq(program.returned, program.layout, "the layout comes back as the second result")
    local count = 0
    for id, r in pairs(program.panes) do
      count = count + 1
      t.eq(type(r.x), "number", id .. " has an x")
      t.eq(type(r.w), "number", id .. " has a w")
    end
    t.eq(count, 3)
    t.ok(program.panes.side and program.panes.editor and program.panes.console, "every pane is present")
  end)

  t.test("a lone pane fills the rect and registers no gutter", function()
    local program = { layout = dock.pane("only") }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, { id = "solo", rect = rect.new(10, 20, 300, 200), layout = a.layout })
    end, { program = program })
    s:frame()
    t.eq(program.panes.only.x, 10)
    t.eq(program.panes.only.w, 300)
    t.eq(program.panes.only.h, 200)
    t.eq(s:zone("dock:solo:split:a"), nil, "no split, no gutter")
  end)

  t.test("a split's two rects sum to the root minus the gap", function()
    local program = { layout = pair(0.25) }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()

    local side, main = program.panes.side, program.panes.main
    t.eq(side.w + main.w, 592, "the gap is inside the split, not tacked on")
    t.eq(side.x, 0)
    t.eq(side.w, 148, "600 - 8, quartered")
    t.eq(side.h, 400)
    t.eq(main.x, 156, "the gap sits between them")
    t.eq(main.x + main.w, 600, "nothing leaves the root")
    t.eq(main.y, 0)
    t.eq(main.h, 400)

    local gutter = s:zone("dock:main:split:a")
    t.ok(gutter, "the root gutter is registered")
    t.eq(gutter.rect.x, 148)
    t.eq(gutter.rect.w, 8)
    t.eq(gutter.rect.h, 400)
  end)

  t.test("nested splits stay inside their parent", function()
    local program = { layout = desktop(0.25) }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()

    local side, editor, console = program.panes.side, program.panes.editor, program.panes.console
    t.eq(side.w, 148)
    t.eq(editor.x, 156, "the editor starts after the root gutter")
    t.eq(editor.w, 444)
    t.eq(editor.x + editor.w, 600)
    t.eq(editor.y, 0)
    t.eq(editor.h, 235)
    t.eq(console.y, 243, "the inner gap is inside the inner split")
    t.eq(console.y + console.h, 400)
    t.eq(editor.h + console.h, 392, "400 - 8 for the inner gap")
    -- Nothing escapes the root, and nothing overlaps its sibling.
    for id, r in pairs(program.panes) do
      t.ok(r.x >= 0 and r.y >= 0 and r.x + r.w <= 600 and r.y + r.h <= 400, id .. " stays in the root")
    end
    t.ok(editor.y + editor.h <= console.y, "the two stack without overlapping")
  end)

  t.test("dragging the root gutter moves the ratio and the panes", function()
    local program = { layout = pair(0.3) }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()
    t.eq(program.layout.ratio, 0.3, "a frame with no input leaves the ratio alone")
    t.eq(program.panes.side.w, 178)

    -- 592 usable pixels: (600 - 8) * 0.3 = 177.6, snapped to 178, so the gutter is 178..186.
    s:move(180, 200):down(180, 200)
    s:frame()
    t.eq(program.layout.ratio, 0.3, "press alone moves nothing")

    s:move(300, 200)
    s:frame()
    t.near(program.layout.ratio, 0.3 + 120 / 592, 0.001, "120px right over 592 usable pixels")

    s:up(300, 200)
    s:frame()
    t.near(program.layout.ratio, 0.3 + 120 / 592, 0.001, "releasing keeps the ratio")
    t.near(program.panes.side.w, program.layout.ratio * 592, 1, "the pane followed the ratio")
    t.eq(program.panes.side.w + program.panes.main.w, 592)

    -- Another drag must start from where the last one finished, not from the original ratio.
    local gutter = s:zone("dock:main:split:a")
    local before = program.layout.ratio
    s:move(gutter.rect.x + 4, 200):down(gutter.rect.x + 4, 200)
    s:frame()
    s:up(gutter.rect.x + 4, 200)
    s:frame()
    t.near(program.layout.ratio, before, 0.001, "a press with no movement is a no-op")
  end)

  t.test("a drag cannot shrink a side below min, either way", function()
    local program = { layout = pair(0.3) }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()

    -- Hard left: the side stops at 90px, not at 0.
    s:move(180, 200):down(180, 200)
    s:frame()
    s:move(0, 200)
    s:frame()
    t.near(program.layout.ratio, 90 / 592, 0.001, "the ratio stops at the minimum")
    s:up(0, 200)
    s:frame()
    t.eq(program.panes.side.w, 90, "exactly the minimum, pixels not fractions")
    t.eq(program.panes.main.w, 502)
    t.eq(program.panes.side.w + program.panes.main.w, 592)

    -- Hard right: the pane on the *other* side keeps its 90px.
    local gutter = s:zone("dock:main:split:a")
    t.eq(gutter.rect.x, 90, "the gutter moved with the pane")
    s:move(94, 200):down(94, 200)
    s:frame()
    s:move(600, 200)
    s:frame()
    t.near(program.layout.ratio, 502 / 592, 0.001)
    s:up(600, 200)
    s:frame()
    t.eq(program.panes.main.w, 90)
    t.eq(program.panes.side.w, 502)
  end)

  t.test("a cramped container falls back to the 5%..95% clamp", function()
    local program = { layout = pair(0.5) }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "small", rect = rect.new(0, 0, 100, 60), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()
    t.eq(program.panes.side.w, 46, "92 usable pixels, halved")

    s:move(50, 30):down(50, 30)
    s:frame()
    s:move(300, 30)
    s:frame()
    t.eq(program.layout.ratio, 0.95, "no room for two 90px sides, so 95% is the stop")
    s:up(300, 30)
    s:frame()
    t.eq(program.panes.side.w + program.panes.main.w, 92)
    t.eq(program.panes.main.x + program.panes.main.w, 100)
  end)

  t.test("gutter ids are path-derived and stable at any depth", function()
    local program = {
      layout = dock.split({
        axis = "x", ratio = 0.5,
        a = dock.pane("left"),
        b = dock.split({
          axis = "y", ratio = 0.5,
          a = dock.pane("top"),
          b = dock.split({ axis = "x", ratio = 0.5, a = dock.pane("mid"), b = dock.pane("right") }),
        }),
      }),
    }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, min = 90, gap = 8,
      })
    end, { program = program })
    s:frame()

    local root = s:zone("dock:main:split:a")
    local vertical = s:zone("dock:main:split:b.a")
    local inner = s:zone("dock:main:split:b.b.a")
    t.ok(root, "the root gutter is dock:main:split:a")
    t.ok(vertical, "the split in the root's b side hangs off b.a")
    t.ok(inner, "two levels down is b.b.a")
    t.eq(root.rect.w, 8, "a vertical divider is 8 wide")
    t.eq(vertical.rect.h, 8, "a horizontal divider is 8 tall")
    t.eq(inner.rect.w, 8, "still an x split down there, so still a vertical divider")
    t.eq(vertical.rect.w, 296, "it spans only its own split")

    -- The ids do not depend on the ratios, so a drag leaves them where they were.
    program.layout.ratio = 0.7
    s:frame()
    t.ok(s:zone("dock:main:split:a"), "still the same id after a ratio change")
    t.ok(s:zone("dock:main:split:b.a"))
    t.ok(s:zone("dock:main:split:b.b.a"))
    t.eq(s:zone("dock:main:split:"), nil, "no empty path")
  end)

  t.test("a zero gap draws no divider and drags nothing", function()
    local program = { layout = pair(0.5) }
    local s = helpers.screen(function(ui, a)
      a.panes = dock.widget(ui, {
        id = "main", rect = rect.new(0, 0, 600, 400), layout = a.layout, gap = 0,
      })
    end, { program = program })
    s:frame()
    t.eq(program.panes.side.w, 300)
    t.eq(program.panes.main.x, 300, "no gutter means the halves touch")
    t.eq(s:zone("dock:main:split:a"), nil)
  end)

  t.test("two panes with one id is a bug, and says so", function()
    local layout = dock.split({ a = dock.pane("same"), b = dock.pane("same") })
    local s = helpers.screen(function(ui)
      dock.widget(ui, { id = "main", rect = rect.new(0, 0, 100, 100), layout = layout })
    end)
    local ok, err = pcall(function() s:frame() end)
    t.ok(not ok, "a duplicate id must not silently win")
    t.contains(tostring(err), "duplicate pane id")
  end)
end
