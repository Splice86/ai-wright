-- Opt-in panning: a `pannable` zone moved by a finger (and a mouse if it asks), with
-- momentum, pinch for `zoomable`, taps still taps, draggable children still dragging, and
-- long menus and dropdowns scrolled by a finger.

local helpers = require("modules.core.spec.helpers")
local automation = require("modules.core.automation")
local widgets = require("modules.core.widgets")
local menu = require("modules.core.menu")
local selectw = require("modules.core.select")
local rect = require("modules.core.rect")
local Camera = require("modules.core.camera")

-- A world view: a pannable, zoomable zone with a draggable "node" and a button on it.
local function view(program, opts)
  opts = opts or {}
  program.x, program.y, program.zoom, program.taps, program.node_x = 0, 0, 1, 0, 300
  local s = helpers.screen(function(ui, a)
    ui:zone({ id = "view", rect = rect.new(0, 0, 900, 600), role = "canvas",
      pannable = true, zoomable = opts.zoomable })
    if ui:clicked("view") then a.taps = a.taps + 1 end
    local dx, dy = ui:pan("view", { mouse = opts.mouse })
    a.x, a.y = a.x + dx, a.y + dy
    local scale, fx = ui:zoom("view")
    if fx then a.zoom = a.zoom * scale; a.focal = fx end
    ui:zone({ id = "node", rect = rect.new(a.node_x, 300, 80, 40), role = "button", draggable = true })
    if ui:is_pressed("node") then a.grab = a.node_x end
    if ui:is_dragging("node") then a.node_x = a.grab + select(1, ui:drag_delta()) end
    if widgets.button(ui, { id = "btn", rect = rect.new(600, 100, 100, 40), label = "Go" }) then
      a.button = (a.button or 0) + 1
    end
  end, { program = program })
  local bot = automation.new({ ui = s.ui, build = function(ui) s.build(ui, s.program) end })
  bot:step(1)
  return s, bot
end

return function(t)
  t.test("a finger drag pans a pannable zone by exactly the finger's travel", function()
    local program = {}
    local _, bot = view(program)
    bot:touch_drag({ x = 100, y = 100 }, { x = 160, y = 140 }, { steps = 30 })
    t.near(program.x, 60, 1e-9)
    t.near(program.y, 40, 1e-9)
  end)

  t.test("a flick coasts, slows and stops, the same every time; a new touch stops it", function()
    local function run()
      local program = {}
      local s, bot = view(program)
      bot:swipe({ x = 400, y = 200 }, 150, 0)
      local at_lift = program.x
      bot:step(5)
      local after5 = program.x
      bot:step(5)
      local after10 = program.x
      t.ok(after5 > at_lift, "it kept moving after the lift")
      t.ok(after10 - after5 < after5 - at_lift, "and slowed down")
      t.ok(s.ui:pan_coasting("view"))
      return s, bot, program, after10
    end
    local s, bot, program, first = run()
    local _, _, _, second = run()
    t.eq(first, second, "deterministic")
    s:touch("touch_down", 1, 400, 200)
    bot:step(1)
    local stopped = program.x
    bot:step(5)
    t.eq(program.x, stopped, "a new touch stops the coast")
    s:touch("touch_up", 1, 400, 200)
    bot:step(2)
    bot:step(400)
  end)

  t.test("a tap on the zone is a tap, not a pan", function()
    local program = {}
    local s, bot = view(program)
    s:touch("touch_down", 1, 100, 100); bot:step(1)
    s:touch("touch_move", 1, 104, 103); bot:step(1)
    s:touch("touch_up", 1, 104, 103); bot:step(2)
    t.eq(program.x, 0)
    t.eq(program.taps, 1)
    bot:tap("#btn")
    t.eq(program.button, 1, "a button on the view still clicks")
  end)

  t.test("a draggable child keeps its drag; a button pans after the threshold", function()
    local program = {}
    local _, bot = view(program)
    bot:touch_drag({ x = 330, y = 320 }, { x = 430, y = 320 })
    t.eq(program.node_x, 400, "the node moved")
    t.eq(program.x, 0, "the view did not")
    bot:touch_drag("#btn", { x = 750, y = 120 }, { steps = 60 })
    t.near(program.x, 100, 1e-9, "a drag that began on a button pans")
    t.eq(program.button, nil, "and does not click it")
  end)

  t.test("two fingers pan by their centre and pinch a zoomable zone about it", function()
    local program = {}
    local _, bot = view(program, { zoomable = true })
    bot:pinch({ x = 450, y = 200 }, 100, 300, { dx = 50 })
    t.near(program.zoom, 3, 1e-9)
    t.near(program.focal, 500, 1e-9)
    t.near(program.x, 50, 1e-9, "the centre moved 50")
    local plain = {}
    local _, bot2 = view(plain)
    bot2:pinch({ x = 450, y = 200 }, 100, 300)
    t.eq(plain.zoom, 1, "no zoom unless the zone asks")
  end)

  t.test("a mouse pans only when the zone asks, with the button it names", function()
    local program = {}
    local s = view(program)
    s:drag("view", 200)
    t.eq(program.x, 0, "left drag on a plain pannable zone does nothing")
    local mouse = {}
    local m = view(mouse, { mouse = 3 })
    m:move(100, 500):down(100, 500, 3):frame()
    m:move(130, 520):frame()
    m:up(130, 520, 3):frame()
    t.eq(mouse.x, 30)
    t.eq(mouse.y, 20)
  end)

  t.test("a camera follows ui:pan and ui:zoom", function()
    local camera = Camera.new({ width = 900, height = 600, x = 0, y = 0 })
    local s = helpers.screen(function(ui)
      ui:zone({ id = "world", rect = rect.new(0, 0, 900, 600), pannable = true, zoomable = true })
      local dx, dy = ui:pan("world")
      camera:move(-dx / camera.zoom, -dy / camera.zoom)
      local scale, fx, fy = ui:zoom("world")
      if fx then camera:set_zoom(camera.zoom * scale, fx, fy) end
    end)
    local bot = automation.new({ ui = s.ui, build = function(ui) s.build(ui, s.program) end })
    bot:step(1)
    bot:touch_drag({ x = 100, y = 100 }, { x = 200, y = 100 }, { steps = 60 })
    t.near(camera.x, -100, 1e-9, "the world follows the finger")
    local wx, wy = camera:to_world(450, 300)
    bot:pinch({ x = 450, y = 300 }, 100, 200)
    t.near(camera.zoom, 2, 1e-9)
    local sx, sy = camera:to_screen(wx, wy)
    t.near(sx, 450, 1e-6, "the pinched point stays under the fingers")
    t.near(sy, 300, 1e-6)
  end)

  t.test("a menu longer than the window scrolls by finger, and its rows still tap", function()
    local items = {}
    local program = {}
    for index = 1, 60 do
      items[index] = { label = "Item " .. index, action = function() program.ran = index end }
    end
    local s = helpers.screen(function(ui)
      menu.bar(ui, { id = "main", rect = rect.new(0, 0, 500, 30), items = { { label = "Long", items = items } } })
    end, { height = 400 })
    local bot = automation.new({ ui = s.ui, build = function(ui) s.build(ui, s.program) end })
    bot:step(1)
    bot:tap("#menubar:main:1")
    bot:step(1)
    t.eq(s.ui:find_zone("menubar:main:1:0:50"), nil, "row 50 is off screen at first")
    local top = s.ui:find_zone("menubar:main:1:0:10")
    bot:touch_drag({ x = top.rect.x + 40, y = 350 }, { x = top.rect.x + 40, y = 50 }, { steps = 10 })
    t.eq(program.ran, nil, "a drag over the rows is not a choice")
    t.ok(s.ui:layer_open("menubar:main:dropdown:0"), "and the menu stays open")
    local found
    for _ = 1, 30 do
      found = s.ui:find_zone("menubar:main:1:0:30")
      if found and found.rect.h >= 20 then break end
      bot:touch_drag({ x = top.rect.x + 40, y = 250 }, { x = top.rect.x + 40, y = 200 }, { steps = 30 })
    end
    t.ok(found, "row 30 came into view")
    bot:step(60)
    bot:tap("#menubar:main:1:0:30")
    t.eq(program.ran, 30, "a tap on a scrolled row runs it")
  end)

  t.test("a short menu does not pan: a finger that slides between rows still picks", function()
    local program = {}
    local s = helpers.screen(function(ui)
      menu.bar(ui, { id = "main", rect = rect.new(0, 0, 500, 30), items = { { label = "File", items = {
        { label = "A", action = function() program.ran = "a" end },
        { label = "B", action = function() program.ran = "b" end },
      } } } })
    end)
    local bot = automation.new({ ui = s.ui, build = function(ui) s.build(ui, s.program) end })
    bot:step(1)
    bot:tap("#menubar:main:1")
    local a = s.ui:find_zone("menubar:main:1:0:1").rect
    bot:touch_drag({ x = a.x + 20, y = a.y + 5 }, { x = a.x + 40, y = a.y + 15 })
    t.eq(program.ran, "a")
  end)

  t.test("a dropdown with more options than fit scrolls by finger and wheel", function()
    local options = {}
    for index = 1, 80 do options[index] = { label = "Option " .. index, value = index } end
    local program = { value = 1 }
    local s = helpers.screen(function(ui, a)
      a.value = selectw.widget(ui, { id = "pick", rect = rect.new(10, 10, 200, 30), options = options, value = a.value })
    end, { program = program, height = 400 })
    local bot = automation.new({ ui = s.ui, build = function(ui) s.build(ui, s.program) end })
    bot:step(1)
    bot:tap("#pick")
    bot:step(1)
    t.eq(s.ui:find_zone("pick:option:40"), nil)
    local panel = s.ui:find_zone("select:pick:panel").rect
    for _ = 1, 40 do
      local z = s.ui:find_zone("pick:option:40")
      if z and z.rect.h >= 20 then break end
      bot:touch_drag({ x = panel.x + 50, y = panel.y + 200 }, { x = panel.x + 50, y = panel.y + 150 }, { steps = 30 })
    end
    t.ok(s.ui:find_zone("pick:option:40"), "option 40 came into view")
    bot:step(60)
    bot:tap("#pick:option:40")
    t.eq(program.value, 40)
    bot:tap("#pick")
    bot:step(1)
    t.ok(s.ui:find_zone("pick:option:40"), "it reopens at the current choice")
    local again = s.ui:find_zone("select:pick:panel").rect
    s:move(again.x + 50, again.y + 100)
    s:wheel(5)
    bot:step(1)
    t.ok(s.ui:find_zone("pick:option:30"), "the wheel scrolls it too")
  end)
end
