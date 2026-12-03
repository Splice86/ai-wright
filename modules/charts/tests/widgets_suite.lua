-- The chart widgets drawn on the headless backend: zones, labels, value summaries, that every
-- drawing call lands inside the chart's rect, hover readouts, and that a 10 000-sample series
-- draws at the cost of its pixel width with its spike intact. Runs on a worker thread.
local Testkit = require("modules.core.dev.testkit")
local rect = require("modules.core.rect")
local Charts = require("modules.charts")

local R = rect.new(40, 30, 400, 200)

local function find(screen, id)
  for _, node in ipairs(screen.bot:nodes()) do
    if node.id == id then return node end
  end
  return nil
end

-- Draw one fresh frame and return the operations it recorded.
local function frame(screen)
  screen.frame(1)
  screen.backend.clear_log()
  screen.frame(1)
  return screen.backend.log
end

-- Every coordinate a drawing call used, checked against r (a pixel of slack for hairlines).
local function outside(log, r)
  local slack = 1
  local function bad(x, y)
    return x < r.x - slack or x > r.x + r.w + slack or y < r.y - slack or y > r.y + r.h + slack
  end
  for _, op in ipairs(log) do
    if op.op == "rect" or op.op == "clip" then
      if bad(op.x, op.y) or bad(op.x + op.w, op.y + op.h) then return op end
    elseif op.op == "line" then
      if bad(op.x1, op.y1) or bad(op.x2, op.y2) then return op end
    elseif op.op == "circle" or op.op == "print" then
      if bad(op.x, op.y) then return op end
    elseif op.op == "polygon" then
      for i = 1, #op.points, 2 do if bad(op.points[i], op.points[i + 1]) then return op end end
    end
  end
  return nil
end

local function count(log, kind)
  local n = 0
  for _, op in ipairs(log) do if op.op == kind then n = n + 1 end end
  return n
end

local function printed(log, needle)
  for _, op in ipairs(log) do
    if op.op == "print" and tostring(op.text):find(needle, 1, true) then return op end
  end
  return nil
end

local function temperatures()
  local room1 = Charts.Series.new({ name = "room1", unit = "°C", capacity = 600 })
  local hall = Charts.Series.new({ name = "hall", unit = "°C", capacity = 600 })
  for i = 0, 300 do
    room1:push(1000 + i, 21 + math.sin(i / 20) * 2)
    hall:push(1000 + i, 19 + math.cos(i / 30))
  end
  return room1, hall
end

local function line_screen(o)
  return Testkit.screen(function(ui, program)
    local spec = { id = "temps", rect = R, label = "temperatures" }
    for k, v in pairs(program) do spec[k] = v end
    spec.last = nil
    program.last = Charts.line(ui, spec)
  end, { program = o })
end

return function(t)
  t.test("press everything: every chart on one screen survives every action", function()
    local room1, hall = temperatures()
    local screen = Testkit.screen(function(ui)
      Charts.line(ui, { id = "line", rect = rect.new(0, 0, 400, 200), series = { room1, hall }, area = true })
      Charts.sparkline(ui, { id = "spark", rect = rect.new(0, 210, 120, 30), series = room1 })
      Charts.bar(ui, { id = "bars", rect = rect.new(420, 0, 300, 200),
        bars = { { label = "room1", value = 21.5 }, { label = "hall", value = -3 } } })
      Charts.gauge(ui, { id = "gauge", rect = rect.new(420, 210, 160, 140), value = 21.5, min = 0, max = 40 })
      Charts.line(ui, { id = "empty", rect = rect.new(0, 260, 200, 100), series = Charts.Series.new() })
    end)
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.eq(result.unnamed, 0)
    for _, point in ipairs({ { 200, 100 }, { 60, 225 }, { 450, 100 }, { 500, 280 }, { 100, 300 } }) do
      screen.bot:move(point[1], point[2])
      screen.frame(2)
    end
  end)

  t.test("a line chart's zone carries its label and a summary of what is in view", function()
    local room1, hall = temperatures()
    local screen = line_screen({ series = { room1, hall } })
    local log = frame(screen)
    local node = find(screen, "temps")
    t.ok(node, "the chart has a zone")
    t.eq(node.role, "image")
    t.eq(node.label, "temperatures")
    t.contains(node.value, "room1 (°C): last ")
    t.contains(node.value, "; hall (°C): last ")
    local st = room1:stats()
    t.contains(node.value, string.format("min %.1f, max %.1f", st.min, st.max))
    t.eq(outside(log, R), nil, "every drawing call inside the rect")
    t.ok(count(log, "line") > 300, "the traces were drawn")
    t.ok(printed(log, "room1") and printed(log, "hall"), "a legend for two series")
  end)

  t.test("a window shows only the newest seconds, and the summary follows it", function()
    local s = Charts.Series.new({ name = "level" })
    for i = 1, 100 do s:push(i, i) end
    local screen = line_screen({ series = s, window = 10 })
    frame(screen)
    t.eq(find(screen, "temps").value, "level: last 100.0, min 90.0, max 100.0")
    screen.program.window = nil
    frame(screen)
    t.eq(find(screen, "temps").value, "level: last 100.0, min 1.0, max 100.0")
  end)

  t.test("axes are optional: without them no tick labels are drawn", function()
    local room1 = temperatures()
    local screen = line_screen({ series = room1, axes = false })
    local log = frame(screen)
    t.eq(count(log, "print"), 0, "no labels, no legend for one series")
    t.ok(count(log, "line") > 0)
  end)

  t.test("hovering the plot reads out the nearest sample of each series", function()
    local room1, hall = temperatures()
    local screen = line_screen({ series = { room1, hall } })
    frame(screen)
    t.eq(screen.program.last, nil, "no readout before the pointer arrives")
    screen.bot:move(R.x + R.w / 2, R.y + R.h / 2)
    local log = frame(screen)
    local readout = screen.program.last
    t.ok(readout, "a readout while hovered")
    t.eq(#readout.values, 2)
    local value = room1:nearest(readout.t)
    t.eq(readout.values[1].value, value)
    t.contains(find(screen, "temps").value, "; at ")
    t.ok(printed(log, readout.label), "the readout box shows the time")
    t.eq(outside(log, R), nil, "the readout stays inside the rect")
  end)

  t.test("10 000 samples draw at the cost of the pixel width, spike intact", function()
    local s = Charts.Series.new({ name = "noise", capacity = 10000 })
    for i = 1, 10000 do s:push(i, (i == 6123) and 500 or (20 + (i % 7) * 0.1)) end
    local screen = line_screen({ series = s, axes = false })
    local log = frame(screen)
    local calls = count(log, "line") + count(log, "rect") + count(log, "polygon")
    t.ok(calls <= R.w + 4, "about one draw call per pixel column, got " .. calls)
    local top = math.huge
    for _, op in ipairs(log) do
      if op.op == "rect" then top = math.min(top, op.y) end
    end
    t.near(top, R.y, 1, "the one-sample spike reaches the top of the plot")
    t.contains(find(screen, "temps").value, "max 500.0")
  end)

  t.test("an empty series draws a frame and says there is no data", function()
    local screen = line_screen({ series = Charts.Series.new({ name = "door" }) })
    frame(screen)
    t.eq(find(screen, "temps").value, "door: no data")
  end)

  t.test("area fills under the line with polygons", function()
    local room1 = temperatures()
    local screen = line_screen({ series = room1, area = true })
    local log = frame(screen)
    t.ok(count(log, "polygon") > 100)
    t.eq(outside(log, R), nil)
  end)

  t.test("a sparkline: no axes, a dot on the newest value, the same summary", function()
    local room1 = temperatures()
    local r = rect.new(10, 10, 120, 28)
    local screen = Testkit.screen(function(ui, program)
      program.last = Charts.sparkline(ui, { id = "spark", rect = r, series = room1 })
    end)
    local log = frame(screen)
    local node = find(screen, "spark")
    t.eq(node.role, "image"); t.eq(node.label, "room1")
    t.contains(node.value, "room1 (°C): last ")
    t.eq(count(log, "print"), 0)
    t.ok(count(log, "circle") >= 1, "the newest value is marked")
    t.eq(outside(log, r), nil)
    screen.bot:move(70, 20)
    frame(screen)
    t.ok(screen.program.last, "hover readout")
  end)

  t.test("a bar chart labels each bar and reports the hovered one", function()
    local r = rect.new(20, 20, 300, 180)
    local bars = { { label = "room1", value = 21.5 }, { label = "hall", value = 19 }, { label = "attic", value = -2 } }
    local screen = Testkit.screen(function(ui, program)
      program.hovered = Charts.bar(ui, { id = "rooms", rect = r, label = "rooms", unit = "°C", bars = bars })
    end)
    local log = frame(screen)
    local node = find(screen, "rooms")
    t.eq(node.role, "image")
    t.eq(node.value, "rooms (°C): room1 21.5, hall 19.0, attic -2.0")
    t.ok(printed(log, "room1") and printed(log, "21.5") and printed(log, "attic"))
    t.eq(outside(log, r), nil)
    screen.bot:move(r.x + r.w - 20, r.y + r.h / 2)
    frame(screen)
    t.eq(screen.program.hovered, 3)
    t.contains(find(screen, "rooms").value, "; hover attic -2.0")
  end)

  t.test("a gauge shows the value against its range", function()
    local r = rect.new(30, 30, 160, 140)
    local screen = Testkit.screen(function(ui, program)
      Charts.gauge(ui, { id = "temp", rect = r, label = "temperature", unit = "°C",
        value = program.value, min = 0, max = 40 })
    end, { program = { value = 21.5 } })
    local log = frame(screen)
    local node = find(screen, "temp")
    t.eq(node.role, "image"); t.eq(node.label, "temperature")
    t.eq(node.value, "temperature: 21.5 °C (range 0.0 to 40.0)")
    t.ok(printed(log, "21.5") and printed(log, "temperature"))
    t.ok(count(log, "polygon") > 48, "the track and the filled part")
    t.eq(outside(log, r), nil)
    screen.program.value = nil
    frame(screen)
    t.eq(find(screen, "temp").value, "temperature: no data (range 0.0 to 40.0)")
    screen.program.value = 99
    log = frame(screen)
    t.eq(outside(log, r), nil, "a value past the range stays on the arc")
  end)
end
