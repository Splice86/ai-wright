local helpers = require("modules.core.spec.helpers")
local menu = require("modules.core.menu")
local rect = require("modules.core.rect")

local function make(program)
  return helpers.screen(function(ui, a)
    a.open = menu.bar(ui, {
      id = "main",
      rect = rect.new(0, 0, 500, 30),
      items = {
        { label = "File", items = {
          { label = "Save", key = "mod+s", action = function() a.saves = a.saves + 1 end },
          { label = "Disable me", enabled = false, action = function() a.disabled = a.disabled + 1 end },
        } },
        { label = "Edit", items = {
          { label = "Copy", key = "mod+c", action = function() a.copies = a.copies + 1 end },
        } },
      },
    })
  end, { program = program })
end

return function(t)
  -- The same sum as every other single-line label: centre the ink, not the leading. Centring `line_height` put a
  -- title 3px high, which reads as a bar with extra padding underneath rather than as one with its text off-centre.
  t.test("a menubar title is centred on its ink", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    local bar = s:zone("menubar:main:1")
    local print_op
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "File" then print_op = op end
    end
    t.ok(print_op, "the title was drawn")
    local above = print_op.y - bar.rect.y
    local below = (bar.rect.y + bar.rect.h) - (print_op.y + print_op.font:getHeight())
    t.eq(above, below, "the same amount of bar above the word as below it")
  end)

  t.test("a hover highlight is a pill inside the bar, never over its border", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    local x, y = s:center("menubar:main:1")
    s:move(x, y)
    s:frame()
    local full_height, pill = 0, 0
    for _, op in ipairs(s.backend.log) do
      if op.op == "rect" and op.mode == "fill" and op.w < 120 then
        if op.y == 0 and op.h == 30 then full_height = full_height + 1 end
        if op.h < 30 then pill = pill + 1 end
      end
    end
    t.eq(full_height, 0, "a hover fill must not run the full bar height")
    t.ok(pill >= 1, "the hover is an inset pill")
  end)

  t.test("a row highlight is inset from the dropdown border", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    local x, y = s:center("menubar:main:1:0:1")
    s:move(x, y)
    s:frame()
    local row = s:zone("menubar:main:1:0:1")
    local highlight
    for _, op in ipairs(s.backend.log) do
      if op.op == "rect" and op.mode == "fill" and op.y == row.rect.y and op.h == row.rect.h then
        highlight = op
      end
    end
    t.ok(highlight ~= nil, "the hovered row has a fill")
    t.ok(highlight.x > row.rect.x, "the left border is not covered")
    t.ok(highlight.x + highlight.w < row.rect.x + row.rect.w, "the right border is not covered")
  end)

  t.test("clicking a title opens its dropdown", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    t.eq(program.open, 1)
    t.ok(s:zone("menubar:main:1:0:1") ~= nil, "the dropdown items are zones now")
  end)

  t.test("clicking an item runs it and closes", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    s:click("menubar:main:1:0:1")
    t.eq(program.saves, 1)
    s:frame()
    t.eq(program.open, nil)
    t.ok(not s.ui:layer_open("menubar:main:dropdown"), "the dropdown layer is gone")
  end)

  t.test("a disabled item does nothing and keeps the menu open", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    s:click("menubar:main:1:0:2")
    t.eq(program.disabled, 0)
    t.eq(program.open, 1)
  end)

  t.test("escape closes the top layer", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    s:key("esc")
    t.eq(program.open, nil)
  end)

  t.test("clicking another title switches menus in one click", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    s:click("menubar:main:2")
    t.eq(program.open, 2)
    t.ok(s:zone("menubar:main:2:0:1") ~= nil, "the second menu is open")
  end)

  t.test("keyboard walks items and enter runs one", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:click("menubar:main:1")
    s:key("down")
    s:key("enter")
    t.eq(program.saves, 1)
  end)

  t.test("accelerators run actions with the menu closed", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:key("s", { ctrl = true })
    t.eq(program.saves, 1)
    s:key("c", { ctrl = true })
    t.eq(program.copies, 1)
  end)

  t.test("a context menu opens at a point and runs an item", function()
    local program = { ran = 0 }
    local s = helpers.screen(function(ui, a)
      if ui:right_clicked("canvas") then
        menu.open_context(ui, "canvas", 100, 100, {
          { label = "Do it", action = function() a.ran = a.ran + 1 end },
        })
      end
      ui:zone({ id = "canvas", rect = rect.new(0, 0, 600, 400), role = "canvas" })
      menu.context(ui, "canvas")
    end, { program = program })
    s:frame()
    s:click_at(50, 50, 2)
    s:frame()
    t.ok(menu.context_open(s.ui, "canvas"))
    s:click("context:canvas:1")
    t.eq(program.ran, 1)
    s:frame()
    t.ok(not menu.context_open(s.ui, "canvas"))
  end)

  t.test("hovering an item with children opens a submenu", function()
    local program = { theme = nil }
    local s = helpers.screen(function(ui, a)
      menu.bar(ui, {
        id = "main", rect = rect.new(0, 0, 500, 30),
        items = { { label = "File", items = {
          { label = "Theme", items = {
            { label = "Dark", action = function() a.theme = "dark" end },
            { label = "Light", action = function() a.theme = "light" end },
          } },
        } } },
      })
    end, { program = program })
    s:frame()
    s:click("menubar:main:1")
    local x, y = s:center("menubar:main:1:0:1")
    s:move(x, y)
    s:frame()
    t.ok(s.ui:layer_open("menubar:main:dropdown:1"))
    s:click("menubar:main:1:1:1")
    t.eq(program.theme, "dark")
  end)

  t.test("every submenu parent can be reopened without closing the menu", function()
    -- The case: hover the first parent, it opens; hover the second, it opens; go back to the first,
    -- and it must open again.
    --
    -- The hazard is two rows being "hot" at once. `hot_index` is the *keyboard's* row and stays set after a
    -- pointer hover; if `hovered` followed every hot row, a later row in the list would overwrite the one the
    -- pointer is actually on, and the path would pin to the stale row until the menu was rebuilt.
    --
    -- This walks the pointer over both parents and back, and asserts the *open submenu* follows each time.
    local program = { open_id = nil }
    local s = helpers.screen(function(ui, a)
      menu.bar(ui, {
        id = "main", rect = rect.new(0, 0, 500, 30),
        items = { { label = "File", items = {
          { label = "New", action = function() end },
          { label = "Theme", items = {
            { label = "Dark", action = function() a.open_id = "theme" end },
          } },
          { label = "Other", items = {
            { label = "More", action = function() a.open_id = "other" end },
          } },
        } } },
      })
    end, { program = program })

    -- Which submenu item is on screen: the row under `menubar:main:1:1:1`.
    local function submenu_label()
      local zone = s.ui:find_zone("menubar:main:1:1:1")
      return zone and zone.label or nil
    end

    s:frame()
    s:click("menubar:main:1")
    local tx, ty = s:center("menubar:main:1:0:2")   -- Theme
    local ox, oy = s:center("menubar:main:1:0:3")   -- Other
    local nx, ny = s:center("menubar:main:1:0:1")   -- New (no children)

    s:move(tx, ty); s:frame()
    t.eq(submenu_label(), "Dark", "the first parent opens its own submenu")

    s:move(ox, oy); s:frame()
    t.eq(submenu_label(), "More", "the second parent retargets it")

    s:move(tx, ty); s:frame()
    t.eq(submenu_label(), "Dark", "and going back to the first opens it again")

    s:move(ox, oy); s:frame()
    t.eq(submenu_label(), "More", "and forward again, without closing the menu")

    -- A row with no children clears the submenu, and the parents still work after that.
    s:move(nx, ny); s:frame(); s:frame()
    t.eq(submenu_label(), nil, "a plain row closes the submenu")
    s:move(tx, ty); s:frame()
    t.eq(submenu_label(), "Dark", "and a parent still opens after a plain row")
  end)

  t.test("a submenu stays pinned to its row as the pointer moves along it", function()
    -- The submenu's top is the top of the row that opened it. `draw_items` (from the row it is drawing) and the
    -- fallback that keeps the submenu open on frames where the pointer is over the submenu itself must agree, or
    -- the menu jitters while the mouse moves over the text that opened it. One `row_top` serves both.
    local s = helpers.screen(function(ui, a)
      menu.bar(ui, {
        id = "main", rect = rect.new(0, 0, 500, 30),
        items = { { label = "File", items = {
          { label = "Theme", items = { { label = "Dark", action = function() end } } },
          { label = "Other", items = { { label = "More", action = function() end } } },
        } } },
      })
    end, { program = {} })
    s:frame()
    s:click("menubar:main:1")
    local row = s:zone("menubar:main:1:0:1")
    local ys = {}
    for x = row.rect.x + 2, row.rect.x + row.rect.w - 2 do
      s:move(x, row.rect.y + row.rect.h / 2)
      s:frame()
      ys[#ys + 1] = s.ui:find_zone("menubar:main:1:1:1").rect.y
    end
    local count = {}
    for _, y in ipairs(ys) do count[y] = (count[y] or 0) + 1 end
    local distinct = 0
    for _ in pairs(count) do distinct = distinct + 1 end
    t.eq(distinct, 1, "the submenu y never changes while the pointer is on one row")
    t.ok(math.abs(ys[1] - row.rect.y) <= 8,
      string.format("the submenu sits on the row that opened it (sub=%d row=%d)", ys[1], row.rect.y))
  end)

  t.test("a stale hover does not survive the pointer leaving the window", function()
    -- Hover is recomputed every frame from the last pointer position, so a window that loses focus would keep
    -- hovering whatever was under the cursor when it went away: the menu would show a submenu for a row the cursor
    -- had already left, and the first real move would land on the wrong
    -- item. `pointer_leave` parks the pointer off-screen, so nothing is hovered until a move arrives.
    local program = { theme = nil }
    local s = helpers.screen(function(ui, a)
      menu.bar(ui, {
        id = "main", rect = rect.new(0, 0, 500, 30),
        items = { { label = "File", items = {
          { label = "Theme", items = {
            { label = "Dark", action = function() a.theme = "dark" end },
          } },
          { label = "Other", action = function() end },
        } } },
      })
    end, { program = program })
    s:frame()
    s:click("menubar:main:1")
    local x, y = s:center("menubar:main:1:0:1")
    s:move(x, y); s:frame()
    t.eq(s.ui.hover_id, "menubar:main:1:0:1", "the parent row is hovered")
    t.ok(s.ui:layer_open("menubar:main:dropdown:1"), "and its submenu is open")

    -- The cursor leaves the window; the host reports it. No move follows: the point is stale.
    s.ui:queue_event({ type = "pointer_leave" })
    s:frame()
    t.eq(s.ui.hover_id, nil, "nothing is hovered while the cursor is outside")
    s:frame()
    t.eq(s.ui.hover_id, nil, "and it stays that way without a move")

    -- Coming back with a real move hovers exactly that row, not the remembered one.
    local ox, oy = s:center("menubar:main:1:0:2")
    s:move(ox, oy); s:frame()
    t.eq(s.ui.hover_id, "menubar:main:1:0:2", "the real position decides the hover")
  end)

  t.test("right arrow opens a submenu, enter picks from it", function()
    local program = { theme = nil }
    local s = helpers.screen(function(ui, a)
      menu.bar(ui, {
        id = "main", rect = rect.new(0, 0, 500, 30),
        items = { { label = "File", items = {
          { label = "Theme", items = {
            { label = "Dark", action = function() a.theme = "dark" end },
          } },
        } } },
      })
    end, { program = program })
    s:frame()
    s:click("menubar:main:1")
    s:key("down")
    s:key("right")
    s:frame()
    t.ok(s.ui:layer_open("menubar:main:dropdown:1"))
    s:key("enter")
    t.eq(program.theme, "dark")
  end)

  t.test("Alt plus the first letter opens a menu", function()
    local program = { saves = 0, copies = 0, disabled = 0 }
    local s = make(program)
    s:frame()
    s:key("f", { alt = true })
    s:frame()
    t.eq(program.open, 1)
    t.ok(s:zone("menubar:main:1:0:1") ~= nil)
  end)

  t.test("pretty_key is readable", function()
    t.eq(menu.pretty_key("mod+shift+s", "ctrl"), "Ctrl+Shift+S")
    t.eq(menu.pretty_key("mod+s", "cmd"), "Cmd+S")
  end)

  -- A context menu whose item has a submenu: clicking that item must not crash (there is no
  -- `state.path`), and the submenu must draw.
  local function context_with_submenu(program, sub)
    local s = helpers.screen(function(ui, a)
      if ui:right_clicked("canvas") then
        menu.open_context(ui, "canvas", 100, 100, {
          { label = "Cut", action = function() a.ran = "cut" end },
          { label = "Theme", items = sub or {
            { label = "Dark", action = function() a.ran = "dark" end },
            { label = "Light", action = function() a.ran = "light" end },
          } },
        })
      end
      ui:zone({ id = "canvas", rect = rect.new(0, 0, 900, 600), role = "canvas" })
      a.chosen = menu.context(ui, "canvas") or a.chosen
    end, { program = program })
    s:frame()
    s:click_at(50, 50, 2)
    s:frame()
    return s
  end

  t.test("a context menu item with a submenu opens it on hover and on click", function()
    local program = {}
    local s = context_with_submenu(program)
    t.ok(s.ui:layer_open("context:canvas"))
    s:move(s:center("context:canvas:2"))
    s:frame()
    t.ok(s.ui:layer_open("context:canvas:1"), "hovering the parent opens its submenu")
    s:click("context:canvas:1:2")
    t.eq(program.ran, "light")
    t.eq(program.chosen and program.chosen.label, "Light", "menu.context returns the chosen entry")
    s:frame()
    t.ok(not menu.context_open(s.ui, "canvas"), "and the whole menu closes")

    s:click_at(50, 50, 2)
    s:frame()
    s:click("context:canvas:2")
    s:frame()
    t.ok(s.ui:layer_open("context:canvas:1"), "clicking the parent opens it too")
  end)

  t.test("a context submenu by keyboard and by finger", function()
    local program = {}
    local s = context_with_submenu(program)
    s:keys("down", "down", "right")
    s:frame()
    t.ok(s.ui:layer_open("context:canvas:1"), "right opens the submenu")
    s:key("escape")
    s:frame()
    t.ok(not s.ui:layer_open("context:canvas:1"), "escape closes the submenu")
    t.ok(s.ui:layer_open("context:canvas"), "but not the menu")
    s:keys("right")
    s:frame()
    s:keys("down", "enter")
    t.eq(program.ran, "light", "down then enter picks the second row")

    local items = {}
    for index = 1, 60 do items[index] = { label = "Item " .. index, action = function() program.ran = index end } end
    local f = context_with_submenu(program, items)
    f:tap(f:center("context:canvas:2"))
    f:frame()
    t.ok(f.ui:layer_open("context:canvas:1"), "a tap opens it, and it stays open")
    t.eq(f.ui:find_zone("context:canvas:1:50"), nil, "a long submenu is cut to the window")
    local top = f.ui:find_zone("context:canvas:1:10").rect
    local x = top.x + 40
    local found
    for _ = 1, 30 do
      found = f.ui:find_zone("context:canvas:1:50")
      if found and found.rect.h >= 20 then break end
      f:touch("touch_down", 1, x, 400)
      f:frame()
      for step = 1, 10 do
        f:touch("touch_move", 1, x, 400 - step * 30)
        f:frame()
      end
      f:touch("touch_up", 1, x, 100)
      f:frame(30)
    end
    t.ok(found, "a finger scrolls it")
    t.ok(f.ui:layer_open("context:canvas:1"), "and the submenu stays open")
    f:frame(60)
    f:tap(f:center("context:canvas:1:50"))
    t.eq(program.ran, 50, "a tap on a scrolled row runs it")
  end)
end
