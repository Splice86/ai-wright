local helpers = require("modules.core.spec.helpers")
local tabbar = require("modules.core.tabbar")
local rect = require("modules.core.rect")

local TABS = {
  { id = "a", label = "a.lua", closable = true },
  { id = "b", label = "b.lua" },
  { id = "c", label = "c.lua", closable = true },
}

local function make(program, opts)
  opts = opts or {}
  return helpers.screen(function(ui, a)
    local index, closed, moved = tabbar.widget(ui, {
      id = "docs",
      rect = opts.rect or rect.new(10, 10, 420, 30),
      tabs = a.tabs,
      index = a.index,
      on_close = function(tab_id) a.closed_cb = tab_id end,
      on_move = function(from, to) a.moved_cb = { from, to } end,
      on_new = opts.on_new,
    })
    a.index = index
    if closed then a.closed = closed end
    if moved then a.moved = moved end
  end, { program = program })
end

return function(t)
  t.test("click selects a tab and returns its index", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    s:click("docs:tab:2")
    t.eq(program.index, 2)
    s:click("docs:tab:1")
    t.eq(program.index, 1)
  end)

  t.test("clicking a tab focuses the strip, not the tab", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    s:click("docs:tab:3")
    t.eq(s.ui.focus, "docs")
  end)

  t.test("the close cross returns the tab's id", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    s:click("docs:tab:3:close")
    t.eq(program.closed, "c")
    t.eq(program.closed_cb, "c")
    t.eq(program.index, 1, "closing a tab is not selecting one")
  end)

  t.test("a tab that is not closable has no close zone", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    t.ok(s:zone("docs:tab:2") ~= nil, "the tab itself is there")
    t.eq(s:zone("docs:tab:2:close"), nil, "no X for a fixed tab")
  end)

  t.test("the arrows change the active tab while the strip has focus", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    s:key("tab")
    t.eq(s.ui.focus, "docs", "tab stops on the strip, not on every document")
    s:key("right")
    t.eq(program.index, 2)
    s:key("right")
    t.eq(program.index, 3)
    s:key("left")
    t.eq(program.index, 2)
    s:key("home")
    t.eq(program.index, 1)
    s:key("left")
    t.eq(program.index, 3, "left on the first tab wraps to the last")
  end)

  t.test("dragging a tab onto another reports from and to", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    local fx, fy = s:center("docs:tab:1")
    local tx, ty = s:center("docs:tab:3")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(tx, ty)
    s:frame()
    s:up(tx, ty)
    s:frame()
    t.ok(program.moved ~= nil, "a move was reported")
    t.eq(program.moved.from, 1)
    t.eq(program.moved.to, 3)
    t.eq(program.moved_cb[1], 1)
    t.eq(program.moved_cb[2], 3)
  end)

  t.test("a drop on the tab it came from is not a move", function()
    local program = { index = 1, tabs = TABS }
    local s = make(program)
    s:frame()
    local fx, fy = s:center("docs:tab:2")
    s:move(fx, fy):down(fx, fy)
    s:frame()
    s:move(fx + 24, fy)
    s:frame()
    s:up(fx + 24, fy)
    s:frame()
    t.eq(program.moved, nil, "a tab dropped on itself changes nothing")
  end)

  t.test("the + button opens a tab", function()
    local program = { index = 1, tabs = TABS, opened = 0 }
    local s = make(program, { on_new = function() program.opened = program.opened + 1 end })
    s:frame()
    t.ok(s:zone("docs:new") ~= nil, "the strip draws a + at its right edge")
    local plus = s:zone("docs:new")
    t.ok(plus.rect.x + plus.rect.w <= 430, "the + sits inside the rect")
    s:click("docs:new")
    t.eq(program.opened, 1)
  end)

  t.test("overflow clips the tail and stays inside the rect", function()
    local tabs = {}
    for index = 1, 8 do
      tabs[index] = { id = "d" .. index, label = "file-" .. index .. ".lua", closable = true }
    end
    local program = { index = 1, tabs = tabs }
    local box = rect.new(0, 0, 200, 30)
    local s = make(program, { rect = box })
    s:frame()
    local drawn = 0
    for _, zone in ipairs(s.ui.zones) do
      if type(zone.id) == "string" and zone.id:match("^docs:tab") then
        t.ok(zone.rect.x >= box.x, "no zone starts left of the strip")
        t.ok(zone.rect.x + zone.rect.w <= box.x + box.w + 0.001,
          "no zone ends right of the strip: " .. tostring(zone.id))
      end
      if type(zone.id) == "string" and zone.id:match("^docs:tab:%d+$") then
        drawn = drawn + 1
      end
    end
    t.ok(drawn > 0, "the strip still draws what fits")
    t.ok(drawn < 8, "the strip clipped: " .. drawn)
    t.eq(s:zone("docs:tab:8"), nil, "the tail is not reachable past the edge")
    local labelled = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and tostring(op.text):find("%.%.%.") then labelled = true end
    end
    t.ok(labelled, "a shrunken tab still shows an ellipsized label, not a bare X")
  end)

  t.test("an empty strip still registers and returns its index", function()
    local program = { index = 1, tabs = {} }
    local s = make(program)
    s:frame()
    t.ok(s:zone("docs") ~= nil)
    t.eq(program.index, 1)
  end)

  t.test("a program may remove the tab from its list inside on_close, down to the last one", function()
    local tabs = { { id = "a", label = "a.lua", closable = true }, { id = "b", label = "b.lua", closable = true },
      { id = "c", label = "c.lua", closable = true } }
    local program = { index = 3 }
    local s = helpers.screen(function(ui, a)
      a.index = tabbar.widget(ui, { id = "docs", rect = rect.new(10, 10, 420, 30), tabs = tabs, index = a.index,
        on_close = function(tab_id)
          for index, tab in ipairs(tabs) do
            if tab.id == tab_id then table.remove(tabs, index) break end
          end
        end })
    end, { program = program })
    s:frame()
    s:click("docs:tab:1:close")
    t.eq(#tabs, 2); t.eq(tabs[1].id, "b")
    t.eq(program.index, 2, "the selection is pulled back inside the shorter list")
    s:click("docs:tab:1:close"); s:click("docs:tab:1:close")
    t.eq(#tabs, 0, "closing the last tab leaves an empty strip, not a crash")
    s:frame(2)
  end)

  t.test("a program may reorder its list inside on_move", function()
    local tabs = { { id = "a", label = "a.lua" }, { id = "b", label = "b.lua" }, { id = "c", label = "c.lua" } }
    local s = helpers.screen(function(ui, a)
      a.index = tabbar.widget(ui, { id = "docs", rect = rect.new(10, 10, 420, 30), tabs = tabs, index = a.index or 1,
        on_move = function(from, to) table.insert(tabs, to, table.remove(tabs, from)) end })
    end, { program = {} })
    s:frame()
    s:drag("docs:tab:1", (s:center("docs:tab:3")))            -- drag takes the x to drop at
    s:frame(2)
    t.eq(#tabs, 3)
    t.eq(tabs[3].id, "a", "the dragged tab landed where it was dropped")
  end)

  t.test("the close cross and the + are targets of at least the theme's minimum", function()
    local program = { tabs = TABS, index = 1 }
    local s = make(program, { rect = rect.new(10, 10, 420, 38), on_new = function() end })
    s:frame()
    local minimum = s.ui.theme.min_target
    local close = s:zone("docs:tab:1:close").rect
    local tab = s:zone("docs:tab:1").rect
    t.ok(close.w >= minimum and close.h >= minimum, "close target " .. close.w .. "x" .. close.h)
    t.ok(close.x >= tab.x and close.x + close.w <= tab.x + tab.w and close.y >= tab.y
      and close.y + close.h <= tab.y + tab.h, "the close target stays inside its tab")
    local new = s:zone("docs:new").rect
    t.ok(new.w >= minimum and new.h >= minimum, "+ target " .. new.w .. "x" .. new.h)
    s:click("docs:tab:1:close")
    t.eq(program.closed, "a")
  end)
end
