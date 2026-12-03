-- The gesture recogniser, pure: touches and times in, gestures out. Then the same through a
-- Ui (unclaimed touches) driving a camera, the way a map or a node graph would.

local Gesture = require("modules.core.gesture")
local Camera = require("modules.core.camera")
local helpers = require("modules.core.spec.helpers")
local automation = require("modules.core.automation")
local rect = require("modules.core.rect")

local DT = 1 / 60

-- A tiny driver: each call is one frame at time `now`.
local function driver()
  local g = Gesture.new()
  local d = { g = g, now = 0, all = {} }
  function d.frame(events)
    d.now = d.now + DT
    for _, e in ipairs(events or {}) do g:feed(e, d.now) end
    local out = g:update(d.now)
    for _, e in ipairs(out) do d.all[#d.all + 1] = e end
    return out
  end
  function d.kinds()
    local names = {}
    for _, e in ipairs(d.all) do names[#names + 1] = e.type end
    return table.concat(names, ",")
  end
  return d
end

local function down(id, x, y) return { type = "touch_down", id = id, x = x, y = y } end
local function move(id, x, y) return { type = "touch_move", id = id, x = x, y = y } end
local function up(id, x, y) return { type = "touch_up", id = id, x = x, y = y } end

return function(t)
  t.test("a tap, then a second one close by, is a double tap", function()
    local d = driver()
    d.frame({ down(1, 100, 100) }); d.frame({ up(1, 101, 100) })
    d.frame(); d.frame()
    d.frame({ down(1, 104, 102) }); d.frame({ up(1, 104, 102) })
    t.eq(d.kinds(), "tap,tap,double_tap")
    t.eq(d.all[2].count, 2)
    d.frame()
    for _ = 1, 30 do d.frame() end
    d.frame({ down(1, 104, 102) }); d.frame({ up(1, 104, 102) })
    t.eq(d.all[#d.all].count, 1, "too late is a new single tap")
  end)

  t.test("a finger held still is a long press, and not a tap", function()
    local d = driver()
    d.frame({ down(1, 50, 50) })
    for _ = 1, 40 do d.frame() end
    d.frame({ up(1, 50, 50) })
    t.eq(d.kinds(), "long_press")
  end)

  t.test("one finger pans; the deltas add up to the travel; a fast release is a swipe", function()
    local d = driver()
    d.frame({ down(1, 100, 300) })
    local x = 100
    for _ = 1, 5 do x = x + 40; d.frame({ move(1, x, 300) }) end
    d.frame({ up(1, x, 300) })
    local total = 0
    for _, e in ipairs(d.all) do if e.type == "pan" then total = total + e.dx end end
    t.eq(total, 200)
    t.contains(d.kinds(), "pan_start,pan")
    local last = d.all[#d.all]
    t.eq(last.type, "swipe")
    t.eq(last.direction, "right")
    t.near(last.vx, 2400, 1)
  end)

  t.test("a slow drag ends without a swipe, with its velocity", function()
    local d = driver()
    d.frame({ down(1, 100, 100) })
    for step = 1, 30 do d.frame({ move(1, 100, 100 + step * 2) }) end
    d.frame({ up(1, 100, 160) })
    local last = d.all[#d.all]
    t.eq(last.type, "pan_end")
    t.near(last.vy, 120, 1)
  end)

  t.test("two fingers pinch: the scales multiply to the spread's ratio, about their centre", function()
    local d = driver()
    d.frame({ down(1, 200, 200), down(2, 300, 200) })
    for step = 1, 10 do
      local half = 50 + step * 5
      d.frame({ move(1, 250 - half, 200), move(2, 250 + half, 200) })
    end
    d.frame({ up(2, 350, 200), up(1, 150, 200) })
    local scale, pinches = 1, 0
    for _, e in ipairs(d.all) do
      if e.type == "pinch" then scale = scale * e.scale; pinches = pinches + 1; t.eq(e.x, 250) end
    end
    t.near(scale, 2, 1e-9)
    t.eq(pinches, 10, "one pinch a frame")
    t.contains(d.kinds(), "pinch_start")
    t.contains(d.kinds(), "pinch_end")
    t.eq(d.kinds():find("tap"), nil, "a pinch is never a tap")
  end)

  t.test("two fingers moving together are a two-finger pan", function()
    local d = driver()
    d.frame({ down(1, 100, 100), down(2, 200, 100) })
    d.frame({ move(1, 100, 150), move(2, 200, 150) })
    local pinch = d.all[#d.all]
    t.eq(pinch.type, "pinch")
    t.eq(pinch.scale, 1)
    t.eq(pinch.dy, 50)
  end)

  t.test("a cancelled touch ends the gesture", function()
    local d = driver()
    d.frame({ down(1, 0, 0) }); d.frame({ move(1, 50, 0) })
    d.frame({ { type = "touch_cancel", id = 1, x = 50, y = 0 } })
    t.eq(d.all[#d.all].type, "cancel")
    t.eq(d.g:count(), 0)
  end)

  t.test("a pinch zooms a camera about the fingers: the world point under them stays put", function()
    local camera = Camera.new({ width = 800, height = 600, x = 0, y = 0 })
    local wx, wy = camera:to_world(600, 200)
    local d = driver()
    d.frame({ down(1, 550, 200), down(2, 650, 200) })
    local events = {}
    for step = 1, 8 do
      local half = 50 + step * 6.25
      for _, e in ipairs(d.frame({ move(1, 600 - half, 200), move(2, 600 + half, 200) })) do events[#events + 1] = e end
    end
    Gesture.drive_camera(camera, events)
    t.near(camera.zoom, 2, 1e-9)
    local sx, sy = camera:to_screen(wx, wy)
    t.near(sx, 600, 1e-6)
    t.near(sy, 200, 1e-6)
  end)

  t.test("through a Ui: fingers on the world zoom it, fingers on a panel do not", function()
    local camera = Camera.new({ width = 900, height = 600 })
    local g = Gesture.new()
    local screen = helpers.screen(function(ui)
      ui:zone({ id = "panel", rect = rect.new(0, 0, 200, 600), role = "group" })
      for _, e in ipairs(ui:unclaimed_touches()) do g:feed(e, ui.time) end
      Gesture.drive_camera(camera, g:update(ui.time))
    end)
    local bot = automation.new({ ui = screen.ui, build = function(ui) screen.build(ui, screen.program) end })
    bot:step(1)
    bot:pinch({ x = 500, y = 300 }, 100, 300)
    t.near(camera.zoom, 3, 1e-6)
    bot:pinch({ x = 100, y = 300 }, 100, 300)
    t.near(camera.zoom, 3, 1e-6, "the panel kept its fingers")
  end)

  t.test("the same touches give the same gestures", function()
    local function run()
      local d = driver()
      d.frame({ down(1, 10, 10) })
      for step = 1, 12 do d.frame({ move(1, 10 + step * 7, 10 + step * 3) }) end
      d.frame({ up(1, 94, 46) })
      local parts = {}
      for _, e in ipairs(d.all) do parts[#parts + 1] = e.type .. ":" .. tostring(e.dx or e.vx or "") end
      return table.concat(parts, ",")
    end
    t.eq(run(), run())
  end)

  t.test("two fingers turning report the angle, frame by frame", function()
    local d = driver()
    d.frame({ down(1, 100, 200), down(2, 300, 200) })
    local turned = 0
    for step = 1, 6 do
      local a = (math.pi / 2) * step / 6
      local cx, cy = math.cos(a) * 100, math.sin(a) * 100
      d.frame({ move(1, 200 - cx, 200 - cy), move(2, 200 + cx, 200 + cy) })
    end
    for _, e in ipairs(d.all) do if e.type == "pinch" then turned = turned + e.rotation end end
    t.near(turned, math.pi / 2, 1e-9, "a quarter turn clockwise")
  end)

  t.test("a third finger cancels, and nothing counts until every finger is up", function()
    local d = driver()
    d.frame({ down(1, 100, 100), down(2, 200, 100) })
    d.frame({ move(2, 250, 100) })
    d.frame({ down(3, 300, 300) })
    t.eq(d.all[#d.all].type, "cancel")
    local count = #d.all
    d.frame({ move(1, 50, 100), move(2, 400, 100) })
    d.frame({ up(3, 300, 300), up(2, 400, 100) })
    d.frame({ up(1, 50, 100) })
    t.eq(#d.all, count, "the rest of that touch is ignored")
    d.frame({ down(1, 10, 10) }); d.frame({ up(1, 10, 10) })
    t.eq(d.all[#d.all].type, "tap", "and the next one counts again")
  end)

  t.test("cancel() (a finger left the window, focus lost) stops a pan", function()
    local d = driver()
    d.frame({ down(1, 0, 0) }); d.frame({ move(1, 50, 0) })
    d.g:cancel()
    d.frame({ move(1, 90, 0) })
    d.frame({ up(1, 90, 0) })
    t.eq(d.kinds(), "pan_start,pan,cancel")
  end)

  t.test("thresholds are options", function()
    local g = Gesture.new({ slop = 40, long_press = 0.2, double_tap = 1, fling_speed = 50 })
    local now = 0
    local function frame(events)
      now = now + DT
      for _, e in ipairs(events or {}) do g:feed(e, now) end
      return g:update(now)
    end
    frame({ down(1, 0, 0) })
    local out = frame({ move(1, 30, 0) })
    t.eq(#out, 0, "30px is inside a 40px slop")
    for _ = 1, 12 do out = frame() if #out > 0 then break end end
    t.eq(out[1] and out[1].type, "long_press", "0.2 s hold")
    frame({ up(1, 30, 0) })
    local slow = Gesture.new({ fling_speed = 50 })
    slow:feed(down(1, 0, 0), 0); slow:update(0)
    for step = 1, 10 do slow:feed(move(1, step * 2, 0), step * DT); slow:update(step * DT) end
    slow:feed(up(1, 20, 0), 11 * DT)
    local last = slow:update(11 * DT)
    t.eq(last[#last].type, "swipe", "120 px/s is a swipe when the fling speed is 50")
  end)

  t.test("a widget's own rect: a gestures zone gets its fingers, the world does not", function()
    local g = Gesture.new()
    local program = { events = {}, world = 0, clicks = 0 }
    local screen = helpers.screen(function(ui, a)
      ui:zone({ id = "map", rect = rect.new(100, 100, 400, 300), role = "canvas", gestures = true })
      if ui:clicked("map") then a.clicks = a.clicks + 1 end
      for _, e in ipairs(ui:zone_touches("map")) do g:feed(e, ui.time) end
      for _, e in ipairs(g:update(ui.time)) do a.events[#a.events + 1] = e.type end
      a.world = a.world + #ui:unclaimed_touches()
    end, { program = program })
    local bot = automation.new({ ui = screen.ui, build = function(ui) screen.build(ui, screen.program) end })
    bot:step(1)
    bot:pinch({ x = 300, y = 250 }, 80, 160)
    local list = table.concat(program.events, ",")
    t.contains(list, "pinch_start,pinch")
    t.contains(list, "pinch_end")
    t.eq(program.world, 0, "nothing leaked to the world")
    t.eq(program.clicks, 0, "a pinch is not a click on the zone")
    program.events = {}
    bot:tap({ x = 300, y = 250 })
    t.eq(program.clicks, 1, "a tap still clicks the zone")
    t.contains(table.concat(program.events, ","), "tap")
    program.events = {}
    bot:swipe({ x = 300, y = 250 }, -150, 0)
    t.contains(table.concat(program.events, ","), "swipe")
    program.events = {}
    bot:rotate({ x = 300, y = 250 }, 0.5)
    t.contains(table.concat(program.events, ","), "pinch")
  end)

  t.test("the bot performs each gesture on the world: drag, swipe, long press, double tap, pinch, rotate", function()
    local g = Gesture.new()
    local seen = {}
    local screen = helpers.screen(function(ui)
      for _, e in ipairs(ui:unclaimed_touches()) do g:feed(e, ui.time) end
      for _, e in ipairs(g:update(ui.time)) do seen[#seen + 1] = e end
    end)
    local bot = automation.new({ ui = screen.ui, build = function(ui) screen.build(ui, screen.program) end })
    bot:step(1)
    local function has(kind, test)
      for _, e in ipairs(seen) do if e.type == kind and (not test or test(e)) then return e end end
      return nil
    end
    bot:touch_drag({ x = 100, y = 100 }, { x = 300, y = 100 }, { steps = 40 })
    t.ok(has("pan_end"), "a drag is a pan")
    t.eq(has("swipe"), nil, "a slow drag is not a swipe")
    seen = {}
    bot:swipe({ x = 400, y = 300 }, 0, -200)
    t.ok(has("swipe", function(e) return e.direction == "up" end), "a flick up")
    seen = {}
    bot:long_press({ x = 300, y = 300 })
    t.ok(has("long_press"))
    seen = {}
    bot:step(30)
    bot:tap({ x = 200, y = 200 })
    bot:tap({ x = 200, y = 200 })
    t.ok(has("double_tap"))
    seen = {}
    bot:pinch({ x = 400, y = 300 }, 200, 100)
    local scale = 1
    for _, e in ipairs(seen) do if e.type == "pinch" then scale = scale * e.scale end end
    t.near(scale, 0.5, 1e-9, "a pinch in halves the zoom")
    seen = {}
    bot:rotate({ x = 400, y = 300 }, -0.6)
    local turn = 0
    for _, e in ipairs(seen) do if e.type == "pinch" then turn = turn + e.rotation end end
    t.near(turn, -0.6, 1e-9)
  end)

  t.test("a window losing focus cancels the fingers on it", function()
    local g = Gesture.new()
    local seen = {}
    local screen = helpers.screen(function(ui)
      for _, e in ipairs(ui:unclaimed_touches()) do g:feed(e, ui.time) end
      for _, e in ipairs(g:update(ui.time)) do seen[#seen + 1] = e.type end
    end)
    screen:frame()
    screen:touch("touch_down", 1, 100, 100):frame()
    screen:touch("touch_move", 1, 160, 100):frame()
    screen.ui:queue_event({ type = "focus_lost" })
    screen:frame()
    t.eq(seen[#seen], "cancel")
    t.eq(g:count(), 0)
    t.ok(not screen.ui:is_touch())
  end)
end
