-- Every kind of control, with a finger alone: drags, holds, slop, the world under the UI,
-- kinetic scrolling, menus, text fields and the platform keyboard request.

local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local list = require("modules.core.list")
local scroll = require("modules.core.scroll")
local field = require("modules.core.field")
local menu = require("modules.core.menu")
local windows = require("modules.core.windows")
local rect = require("modules.core.rect")
local theme = require("modules.core.theme")
local backend = require("modules.core.backend")
local Marquee = require("modules.core.marquee")

local ITEMS = {}
for index = 1, 60 do ITEMS[index] = { label = "row-" .. index } end

local function kinds(events)
  local out = {}
  for _, event in ipairs(events) do out[#out + 1] = event.type .. ":" .. tostring(event.button or event.id) end
  return table.concat(out, ",")
end

-- Slide finger 1 from (x1, y1) to (x2, y2) in `steps` frames, then lift.
local function slide(s, x1, y1, x2, y2, steps, lift)
  steps = steps or 4
  s:touch("touch_down", 1, x1, y1):frame()
  for index = 1, steps do
    s:touch("touch_move", 1, x1 + (x2 - x1) * index / steps, y1 + (y2 - y1) * index / steps):frame()
  end
  if lift ~= false then s:touch("touch_up", 1, x2, y2):frame() end
  return s
end

local function slider_screen(program, in_scroll)
  return helpers.screen(function(ui, a)
    local y = 40
    if in_scroll then
      local content = scroll.area(ui, { id = "pane", rect = rect.new(0, 0, 400, 300), content_height = 1200 })
      y = content.y + 40
    end
    a.value = widgets.slider(ui, { id = "s", rect = rect.new(20, y, 300, 24), value = a.value, min = 0, max = 1, step = 0.01 })
    if in_scroll then scroll.end_area(ui) end
  end, { program = program })
end

return function(t)
  t.test("a finger drags a slider", function()
    local program = { value = 0 }
    local s = slider_screen(program):frame()
    slide(s, 30, 52, 250, 52)
    t.ok(program.value > 0.7, "the slider followed the finger, got " .. tostring(program.value))
  end)

  t.test("a finger drags a slider inside a scroll view instead of panning it", function()
    local program = { value = 0 }
    local s = slider_screen(program, true):frame()
    slide(s, 30, 52, 250, 70)
    t.ok(program.value > 0.7, "the slider moved, got " .. tostring(program.value))
    t.eq(s.ui:state("pane").scroll.target, 0, "the view did not pan")
  end)

  t.test("a finger drags a scrollbar thumb", function()
    local s = helpers.screen(function(ui)
      scroll.area(ui, { id = "pane", rect = rect.new(0, 0, 300, 200), content_height = 2000 })
      scroll.end_area(ui)
    end):frame(2)
    local thumb = s:zone("pane:thumb").rect
    slide(s, thumb.x + 4, 5, thumb.x + 4, 150)
    t.ok(s.ui:state("pane").scroll.target > 900, "the thumb carried the view down")
  end)

  t.test("a finger drags a window by its title and a splitter by its gutter", function()
    local set = windows.new({ rect = rect.new(0, 0, 800, 600) })
    set:add({ id = "w", title = "W", rect = rect.new(20, 300, 300, 200) })
    local program = { ratio = 0.5 }
    local s = helpers.screen(function(ui, a)
      a.ratio = widgets.splitter(ui, { id = "split", rect = rect.new(0, 0, 800, 200), ratio = a.ratio })
      set:draw(ui)
    end, { program = program }):frame()
    local x, y = s:center("w:title")
    slide(s, x, y, x + 100, y + 40)
    t.eq(set:get("w").rect.x, 120, "the window followed the finger")
    local gx, gy = s:center("split")
    slide(s, gx, gy, gx + 160, gy)
    t.ok(program.ratio > 0.65, "the splitter followed the finger")
  end)

  t.test("a world press, drag and release arrive unclaimed, and a marquee can use them", function()
    local box = Marquee.new()
    local program = { seen = {}, done = nil }
    local s = helpers.screen(function(ui, a)
      ui:zone({ id = "hud", rect = rect.new(0, 0, 100, 40), role = "button" })
      for _, event in ipairs(ui:unclaimed_pointer()) do
        a.seen[#a.seen + 1] = event
        local result = box:feed(event)
        if result then a.done = result end
      end
      box:move(ui:pointer_at())
    end, { program = program }):frame()
    slide(s, 300, 300, 400, 380)
    t.eq(kinds(program.seen), "pointer_down:1,pointer_up:1")
    t.eq(program.done and program.done.kind, "box")
    t.eq(program.done.rect.w, 100)
  end)

  t.test("fingers on the world are listed for a gesture, and a second one cancels the press", function()
    local program = { pointer = {}, touches = {} }
    local s = helpers.screen(function(ui, a)
      for _, e in ipairs(ui:unclaimed_pointer()) do a.pointer[#a.pointer + 1] = e end
      for _, e in ipairs(ui:unclaimed_touches()) do a.touches[#a.touches + 1] = e end
    end, { program = program }):frame()
    s:touch("touch_down", 1, 300, 300):frame()
    s:touch("touch_down", 2, 400, 300):frame()
    s:touch("touch_move", 2, 450, 300):frame()
    s:touch("touch_up", 2, 450, 300):touch("touch_up", 1, 300, 300):frame()
    t.eq(kinds(program.pointer), "pointer_down:1,pointer_cancel:1", "a pinch is not a click")
    t.eq(kinds(program.touches), "touch_down:1,touch_down:2,touch_move:2,touch_up:2,touch_up:1")
  end)

  t.test("a long press on the world is its context press", function()
    local program = { pointer = {} }
    local s = helpers.screen(function(ui, a)
      for _, e in ipairs(ui:unclaimed_pointer()) do a.pointer[#a.pointer + 1] = e end
    end, { program = program }):frame()
    s:touch("touch_down", 1, 300, 300):frame(45)
    s:touch("touch_up", 1, 300, 300):frame()
    t.eq(kinds(program.pointer), "pointer_down:1,pointer_cancel:1,pointer_down:2,pointer_up:2")
  end)

  t.test("a hold on a control with no context action is a hold, not a click", function()
    local program = { clicks = 0, held = 0, holding = 0 }
    local s = helpers.screen(function(ui, a)
      if widgets.button(ui, { id = "b", rect = rect.new(0, 0, 120, 40), label = "B" }) then a.clicks = a.clicks + 1 end
      if ui:held("b") then a.held = a.held + 1 end
      if ui:holding("b") then a.holding = a.holding + 1 end
    end, { program = program }):frame()
    s:touch("touch_down", 1, 60, 20):frame(45)
    t.eq(program.held, 1, "held fires once")
    t.ok(program.holding > 5, "holding lasts while the finger is down")
    s:touch("touch_up", 1, 60, 20):frame()
    t.eq(program.clicks, 0, "asking what it is does not press it")
    local before = program.holding
    s:frame(3)
    t.eq(program.holding, before, "holding ends with the finger")
  end)

  t.test("a held slider keeps dragging", function()
    local program = { value = 0 }
    local s = slider_screen(program):frame()
    s:touch("touch_down", 1, 30, 52):frame(45)
    s:touch("touch_move", 1, 250, 52):frame()
    s:touch("touch_up", 1, 250, 52):frame()
    t.ok(program.value > 0.7)
  end)

  t.test("a lifted finger hovers nothing from the next frame", function()
    local program = { clicks = 0, right = 0 }
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "b", rect = rect.new(0, 0, 120, 40), label = "B" })
    end, { program = program }):frame()
    s:tap(60, 20)
    s:frame()
    t.eq(s.ui.hover_id, nil)
  end)

  t.test("a finger just off a small control still hits it; a mouse does not", function()
    local program = { clicks = 0 }
    local s = helpers.screen(function(ui, a)
      if widgets.button(ui, { id = "b", rect = rect.new(100, 100, 24, 24), label = "" }) then a.clicks = a.clicks + 1 end
    end, { program = program }):frame()
    s:tap(96, 110)
    t.eq(program.clicks, 1, "4px outside, by finger")
    s:frame(30)
    s:click_at(96, 110)
    t.eq(program.clicks, 1, "the mouse hit area is unchanged")
    s:tap(80, 110)
    t.eq(program.clicks, 1, "beyond the slop is a miss")
  end)

  t.test("touch density raises rows and controls to a finger's size", function()
    local stub = backend.stub()
    local normal = theme.build({ backend = stub, font = false })
    local touchy = theme.build({ backend = stub, font = false, density = "touch" })
    t.eq(normal.row, 26)
    t.eq(touchy.row, 44)
    t.eq(touchy.control, 44)
    t.eq(touchy.target, 44)
    t.ok(touchy.touch_slop > normal.touch_slop)
    local rescaled = theme.rescale(touchy, stub, 2)
    t.eq(rescaled.control, 88, "the density survives a rescale")
  end)

  t.test("a flick keeps a list moving, slowing down, deterministically; a touch stops it", function()
    local function run()
      local program = { selected = nil }
      local s = helpers.screen(function(ui, a)
        a.selected = list.widget(ui, { id = "rows", rect = rect.new(0, 0, 300, 300), items = ITEMS,
          selected = a.selected, row_height = 24 })
      end, { program = program }):frame()
      slide(s, 100, 250, 100, 130, 3)
      local state = s.ui:state("rows").scroll
      local at_lift = state.target
      s:frame(10)
      local later = state.target
      t.ok(later > at_lift + 20, "it coasted after the finger left")
      t.ok(state:coasting(), "still coasting")
      t.eq(program.selected, nil, "a flick is not a selection")
      return s, later
    end
    local s, first = run()
    local _, second = run()
    t.eq(first, second, "a replay lands on the same pixel")
    s:touch("touch_down", 1, 100, 100):frame()
    local state = s.ui:state("rows").scroll
    local stopped = state.target
    s:frame(3)
    t.eq(state.target, stopped, "a new finger stops the coast")
    t.ok(not state:coasting())
    s:touch("touch_up", 1, 100, 100):frame()
  end)

  t.test("Scroll:coast decays and stops at the ends", function()
    local state = scroll.new()
    state:clamp(10000, 100)
    state:fling(2000)
    local steps = 0
    while state:coast(1 / 60) do steps = steps + 1 end
    t.ok(steps > 30 and steps < 600)
    t.ok(state.target > 100)
    local edge = scroll.new()
    edge:clamp(300, 100)
    edge:fling(5000)
    while edge:coast(1 / 60) do end
    t.eq(edge.target, 200, "it stops at the end")
  end)

  t.test("menus open, open a submenu and run an item by tap alone", function()
    local program = {}
    local s = helpers.screen(function(ui, a)
      menu.bar(ui, { id = "main", rect = rect.new(0, 0, 500, 30), items = {
        { label = "File", items = {
          { label = "Theme", items = { { label = "Dark", action = function() a.theme = "dark" end } } },
        } },
        { label = "Edit", items = { { label = "Undo", action = function() a.undo = true end } } },
      } })
    end, { program = program }):frame()
    s:tap(s:center("menubar:main:1"))
    t.ok(s.ui:layer_open("menubar:main:dropdown:0"), "a tap opens the menu")
    s:frame(2)
    s:tap(s:center("menubar:main:1:0:1"))
    s:frame()
    t.ok(s.ui:layer_open("menubar:main:dropdown:1"), "a tap opens the submenu, and it stays open")
    s:tap(s:center("menubar:main:1:1:1"))
    t.eq(program.theme, "dark")
    s:frame()
    s:tap(s:center("menubar:main:2"))
    s:frame()
    s:tap(s:center("menubar:main:2:0:1"))
    t.eq(program.undo, true, "another menu by tap too")
  end)

  t.test("a tapped field asks the platform for its keyboard and blurring puts it away", function()
    local s = helpers.screen(function(ui)
      field.widget(ui, { id = "name", rect = rect.new(10, 10, 200, 30) })
      widgets.button(ui, { id = "other", rect = rect.new(10, 100, 100, 30), label = "Other" })
    end, { screen_keyboard = true }):frame()
    s:click("name")
    s:frame()
    t.eq(#s.backend.text_inputs, 0, "a mouse click does not ask")
    s:tap(s:center("name"))
    s:frame()
    t.eq(s.ui:wants_text_input(), "name")
    t.eq(s.backend.text_input_on, true)
    t.eq(s.backend.text_inputs[1].x, 10, "with the field's rect")
    t.ok(s.ui:system_keyboard())
    s:tap(s:center("other"))
    s:frame()
    t.eq(s.backend.text_input_on, false)
    t.eq(s.ui:wants_text_input(), nil)
  end)

  t.test("a pan that starts on a field in a scroll view does not ask for a keyboard", function()
    local s = helpers.screen(function(ui)
      local content = scroll.area(ui, { id = "pane", rect = rect.new(0, 0, 300, 300), content_height = 1500 })
      field.widget(ui, { id = "name", rect = rect.new(10, content.y + 100, 200, 30) })
      scroll.end_area(ui)
    end, { screen_keyboard = true }):frame()
    slide(s, 60, 115, 60, 40)
    t.eq(s.ui:wants_text_input(), nil)
    t.ok(s.ui:state("pane").scroll.target > 50, "it panned")
  end)

  t.test("a long press in a field selects the word and offers copy and paste", function()
    local program = { value = "hello brave world" }
    local s = helpers.screen(function(ui, a)
      local value, changed = field.widget(ui, { id = "f", rect = rect.new(10, 10, 300, 30), value = a.value })
      a.value = value
      if changed then a.changed = true end
    end, { program = program }):frame()
    -- "brave" starts at character 6; the stub measures 8px a character, the field pads 4px.
    local x = 10 + 4 + 8 * 8
    s:touch("touch_down", 1, x, 25):frame(45)
    s:touch("touch_up", 1, x, 25):frame()
    t.ok(menu.context_open(s.ui, "field:f"), "the edit menu is open")
    t.eq(s.ui:state("f").edit:selected(), "brave", "the word under the finger is selected")
    s:tap(s:center("context:field:f:2"))   -- Copy
    s:frame(2)
    t.eq(s.backend.clipboard, "brave")
    t.eq(s.ui.focus, "f", "the field has its focus back")
    s:touch("touch_down", 1, 10 + 4 + 8 * 17, 25):frame(45)
    s:touch("touch_up", 1, 10 + 4 + 8 * 17, 25):frame()
    s:tap(s:center("context:field:f:3"))   -- Paste
    s:frame(2)
    t.eq(program.value, "hello brave brave", "the paste replaced the word the long press selected")
    t.ok(program.changed, "the paste is reported as a change")
  end)

  t.test("a mouse right click on a field opens no menu", function()
    local s = helpers.screen(function(ui)
      field.widget(ui, { id = "f", rect = rect.new(10, 10, 300, 30), value = "abc" })
    end):frame()
    s:click("f", { button = 2 })
    s:frame()
    t.ok(not menu.context_open(s.ui, "field:f"))
  end)

  t.test("a finger pans a multiline field", function()
    local lines = {}
    for index = 1, 80 do lines[index] = "line " .. index end
    local s = helpers.screen(function(ui)
      field.widget(ui, { id = "f", rect = rect.new(10, 10, 300, 200), multiline = true,
        value = table.concat(lines, "\n") })
    end):frame()
    slide(s, 100, 180, 100, 40)
    t.ok(s.ui:state("f").scroll_y > 100, "the text scrolled under the finger")
  end)

  t.test("a scroll view lifts the focused field above an on-screen keyboard", function()
    local s = helpers.screen(function(ui)
      local content = scroll.area(ui, { id = "pane", rect = rect.new(0, 0, 400, 600), content_height = 1200 })
      field.widget(ui, { id = "low", rect = rect.new(10, content.y + 500, 200, 30) })
      scroll.end_area(ui)
      if ui:wants_text_input() then ui:set_keyboard_cover(rect.new(0, 400, 400, 200)) end
    end):frame()
    s:tap(s:center("low"))
    s:frame(30)
    local zone = s:zone("low")
    t.ok(zone.rect.y + zone.rect.h <= 400, "the field is above the keyboard, at " .. tostring(zone.rect.y))
  end)
end
