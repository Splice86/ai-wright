-- The UI benchmark: what a frame of widgets costs on this machine, as numbers.
--
--   love tools/uibench                       every scenario
--   love tools/uibench grid1000 list         some of them
--   love tools/uibench --frames 600 grid1000 more frames per scenario (default 300)
--   love tools/uibench --profile grid1000    LuaJIT's sampling profiler over that scenario
--   love tools/uibench --batch               the same with draw batching on (backend.batching)
--   love tools/uibench --shots DIR dashboard dash_cached
--                                            also write one PNG per scenario (frame 90 of a fresh Ui)
--
-- Each scenario draws through the real LÖVE backend in a real window (1280x720, vsync off).
-- It is a tool, not a suite: `love . --spec` and `love . --test` never load it.
--
-- Per scenario it reports the CPU time from `begin_frame` to `end_frame` (which includes
-- submitting the draws: LÖVE flushes a batch when the texture or state changes), its avg,
-- p50, p95 and max; the KB allocated per frame (measured over separate frames with the
-- collector stopped, so a collection cannot hide it); the draw calls LÖVE made for the frame
-- (`love.graphics.getStats`); and how many full GC cycles ran per 100 frames. With `--batch`
-- it adds the planner's own cost: one frame's recorded draws replayed through a fresh planner
-- (ms per frame), and how many draws and batches that frame had.

local source = love.filesystem.getSource()
local root = source:gsub("[/\\]tools[/\\]uibench[/\\]?$", "")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Ui = require("modules.core")
local backend = require("modules.core.backend.love")
local widgets = require("modules.core.widgets")
local list = require("modules.core.list")
local scroll = require("modules.core.scroll")
local Batch = require("modules.core.batch")

local FRAMES, ALLOC_FRAMES, WARMUP, SHOT_FRAMES = 300, 60, 60, 90
local shots_dir = nil   -- --shots DIR: one PNG per scenario

-- -- scenarios --------------------------------------------------------------

-- A grid of `n` widgets, half buttons and half labels, the pointer resting on one button.
local function grid(n)
  return {
    name = "grid" .. n,
    setup = function(ui)
      ui:queue_event({ type = "pointer_move", x = 4 + 51 * 3 + 10, y = 4 + 18 * 2 + 6 })
    end,
    frame = function(ui)
      local cols = 25
      for i = 1, n do
        local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
        local rect = { x = 4 + c * 51, y = 4 + (r % 40) * 18, w = 48, h = 16 }
        if i % 2 == 0 then
          widgets.button(ui, { id = "b" .. i, rect = rect, label = "B" .. i })
        else
          widgets.label(ui, { rect = rect, text = "L" .. i })
        end
      end
    end,
  }
end

-- A 10,000-row list.widget scrolled to the middle.
local function long_list()
  local items = {}
  for i = 1, 10000 do items[i] = "Row " .. i .. " of the long list" end
  return {
    name = "list10k",
    setup = function(ui)
      local s = scroll.of(ui, "rows")
      s.offset, s.target = 5000 * ui.theme.row, 5000 * ui.theme.row
      ui:queue_event({ type = "pointer_move", x = 300, y = 200 })
    end,
    frame = function(ui)
      list.widget(ui, { id = "rows", rect = { x = 20, y = 20, w = 600, h = 680 }, items = items, selected = 5005 })
    end,
  }
end

-- A panel of wrapped paragraphs.
local function text_panel()
  local words = { "the", "toolkit", "draws", "every", "widget", "through", "one", "backend", "and",
    "a", "frame", "of", "text", "is", "wrapped", "once", "then", "cached", "per", "font", "width" }
  local paragraphs = {}
  for p = 1, 12 do
    local out = {}
    for w = 1, 70 do out[w] = words[(p * 7 + w * 3) % #words + 1] end
    paragraphs[p] = table.concat(out, " ") .. "."
  end
  return {
    name = "text",
    frame = function(ui)
      local inner = widgets.panel(ui, { rect = { x = 10, y = 10, w = 1260, h = 700 }, title = "Paragraphs", right = "12" })
      local col_w = math.floor((inner.w - 12) / 2)
      local y = { inner.y, inner.y }
      for p = 1, #paragraphs do
        local col = (p - 1) % 2 + 1
        local h = widgets.label(ui, {
          rect = { x = inner.x + (col - 1) * (col_w + 12), y = y[col], w = col_w, h = 100 },
          text = paragraphs[p], wrap = true,
        })
        y[col] = y[col] + h + 8
      end
    end,
  }
end

-- A dashboard: a static side panel of 300 widgets (buttons and labels) and a chart beside it
-- that moves every frame, the pointer resting on the chart. `cached` draws the panel through
-- `ui:cached` (docs/PERFORMANCE.md, "Canvases for static content"): the chart still draws
-- every frame, the panel comes from one canvas. `"miss"` changes the key every frame: the worst
-- case, a picture remade on every frame.
local function dashboard(cached)
  local side = { x = 4, y = 4, w = 420, h = 712 }
  local chart = { x = 440, y = 4, w = 836, h = 712 }
  local function panel(ui)
    local t = ui.theme
    ui.backend.set_color(t.color.panel)
    ui.backend.rect("fill", side.x, side.y, side.w, side.h, t.radius)
    for i = 1, 300 do
      local c, r = (i - 1) % 6, math.floor((i - 1) / 6)
      local cell = { x = side.x + 6 + c * 68, y = side.y + 6 + r * 14, w = 64, h = 13 }
      if i % 2 == 0 then
        widgets.button(ui, { id = "d" .. i, rect = cell, label = "Item " .. i })
      else
        widgets.label(ui, { rect = cell, text = "Value " .. i })
      end
    end
  end
  return {
    name = cached == "miss" and "dash_miss" or cached and "dash_cached" or "dashboard",
    setup = function(ui)
      ui:queue_event({ type = "pointer_move", x = chart.x + 400, y = chart.y + 300 })
    end,
    frame = function(ui)
      if cached then
        ui:cached("side", { rect = side, key = cached == "miss" and ui.frame or 1 }, panel, ui)
      else
        panel(ui)
      end
      -- The live part: 64 bars and a curve that move with the animation clock.
      local t, b = ui.theme, ui.backend
      ui:continuous("chart")
      b.set_color(t.color.panel)
      b.rect("fill", chart.x, chart.y, chart.w, chart.h, t.radius)
      local points, n = {}, 64
      local bw = (chart.w - 40) / n
      for i = 1, n do
        local v = 0.5 + 0.4 * math.sin(ui.time * 2 + i * 0.3)
        local h = v * (chart.h - 80)
        b.set_color(t.color.accent)
        b.rect("fill", chart.x + 20 + (i - 1) * bw, chart.y + chart.h - 40 - h, bw - 3, h)
        points[#points + 1] = chart.x + 20 + (i - 0.5) * bw
        points[#points + 1] = chart.y + chart.h - 40 - h - 10
      end
      b.set_color(t.color.ink)
      b.line(chart.x + 20, chart.y + chart.h - 40, chart.x + chart.w - 20, chart.y + chart.h - 40)
      for i = 1, #points - 3, 2 do b.line(points[i], points[i + 1], points[i + 2], points[i + 3]) end
      widgets.label(ui, { rect = { x = chart.x + 20, y = chart.y + 10, w = 300, h = 20 },
        text = string.format("t = %.2f s", ui.time) })
    end,
  }
end

local SCENARIOS = {
  grid100 = function() return grid(100) end,
  grid1000 = function() return grid(1000) end,
  grid5000 = function() return grid(5000) end,
  list10k = long_list,
  text = text_panel,
  dashboard = function() return dashboard(false) end,
  dash_cached = function() return dashboard(true) end,
  dash_miss = function() return dashboard("miss") end,
}
local ORDER = { "grid100", "grid1000", "grid5000", "list10k", "text", "dashboard", "dash_cached", "dash_miss", "idle" }

-- -- measurement -------------------------------------------------------------

-- A full GC cycle finalizes this sentinel, which makes another: a count of cycles.
local gc_cycles = 0
local function arm_sentinel()
  local proxy = newproxy(true)
  getmetatable(proxy).__gc = function() gc_cycles = gc_cycles + 1; arm_sentinel() end
end
arm_sentinel()

local function percentile(sorted, p)
  return sorted[math.max(1, math.min(#sorted, math.floor(#sorted * p + 0.5)))]
end

local function run_frame(ui, scenario)
  ui:begin_frame(1 / 60)
  scenario.frame(ui)
  ui:end_frame()
end

-- With batching on: what the planner alone costs for one frame. The frame's planner input is
-- captured, then replayed through a fresh planner (every flush of the frame, in order).
local function planner_cost(ui, scenario)
  local planner = backend.batch_recorder().planner
  local segments, current = {}, nil
  planner.begin = function(self, width, height)
    current = { width = width, height = height }
    segments[#segments + 1] = current
    return Batch.planner().begin(self, width, height)
  end
  planner.add = function(self, key, clip, x1, y1, x2, y2)
    current[#current + 1] = { key, clip, x1, y1, x2, y2 }
    return getmetatable(self).add(self, key, clip, x1, y1, x2, y2)
  end
  run_frame(ui, scenario)
  planner.begin, planner.add = nil, nil
  local probe, draws, batches = Batch.planner(), 0, 0
  local reps = 50
  local t0 = love.timer.getTime()
  for _ = 1, reps do
    draws, batches = 0, 0
    for _, segment in ipairs(segments) do
      probe:begin(segment.width, segment.height)
      for _, c in ipairs(segment) do probe:add(c[1], c[2], c[3], c[4], c[5], c[6]) end
      local _, count, made = probe:plan()
      draws, batches = draws + count, batches + made
    end
  end
  return (love.timer.getTime() - t0) * 1000 / reps, draws, batches
end

-- A coroutine per scenario, resumed once per love.draw so every frame is a real frame.
local function measure(name, frames)
  local now = love.timer.getTime
  if name == "idle" then
    -- The on-demand loop's question for a settled screen: does anything want a frame?
    local ui = Ui.new({ backend = backend })
    local scenario = grid(1000)
    scenario.setup(ui)
    for _ = 1, WARMUP do run_frame(ui, scenario); coroutine.yield() end
    local wanted, spent = 0, 0
    for _ = 1, frames do
      local t0 = now()
      if ui:needs_frame(t0) then wanted = wanted + 1; run_frame(ui, scenario) end
      spent = spent + now() - t0
      coroutine.yield()
    end
    return { name = name, idle = true, wanted = wanted, frames = frames, avg = spent * 1000 / frames }
  end

  local scenario = SCENARIOS[name]()
  local ui = Ui.new({ backend = backend })
  if scenario.setup then scenario.setup(ui) end
  for _ = 1, WARMUP do run_frame(ui, scenario); coroutine.yield() end

  local times, draws = {}, 0
  local cycles0 = gc_cycles
  for index = 1, frames do
    local t0 = now()
    run_frame(ui, scenario)
    times[index] = (now() - t0) * 1000
    draws = draws + love.graphics.getStats().drawcalls
    coroutine.yield()
  end
  local cycles = gc_cycles - cycles0

  collectgarbage("collect")
  collectgarbage("stop")
  local allocated = 0
  for _ = 1, ALLOC_FRAMES do
    local kb = collectgarbage("count")
    run_frame(ui, scenario)
    allocated = allocated + collectgarbage("count") - kb
    coroutine.yield()
  end
  collectgarbage("restart")
  collectgarbage("collect")

  local plan_ms, plan_draws, plan_batches
  if backend.batching_on() then plan_ms, plan_draws, plan_batches = planner_cost(ui, scenario) end

  local cached
  if ui.caches then
    local stats = ui:cache_stats()
    cached = { hits = stats.hits, renders = stats.renders, direct = stats.direct, bytes = stats.bytes, regions = {} }
    for id, region in pairs(stats.regions) do
      cached.regions[#cached.regions + 1] = string.format("%s %dx%d px %.0f KB", tostring(id),
        region.pixel_w or 0, region.pixel_h or 0, region.bytes / 1024)
    end
  end

  if shots_dir then
    -- One picture, at a fixed point in the animation clock, on a fresh Ui: the same frame for
    -- every scenario run, so a cached and an uncached run can be compared pixel for pixel.
    local fresh = Ui.new({ backend = backend })
    if scenario.setup then scenario.setup(fresh) end
    for _ = 1, SHOT_FRAMES - 1 do run_frame(fresh, scenario); coroutine.yield() end
    run_frame(fresh, scenario)
    local path = shots_dir .. "/" .. name .. (backend.batching_on() and "-batch" or "") .. ".png"
    backend.capture(path)
    coroutine.yield()
  end

  local sum = 0
  for _, value in ipairs(times) do sum = sum + value end
  table.sort(times)
  return {
    cached = cached,
    name = name, avg = sum / #times, p50 = percentile(times, 0.5), p95 = percentile(times, 0.95),
    max = times[#times], kb = allocated / ALLOC_FRAMES, draws = draws / frames,
    gc = cycles * 100 / frames, plan_ms = plan_ms, plan_draws = plan_draws, plan_batches = plan_batches,
  }
end

local function report(result)
  if result.idle then
    return string.format("%-11s  %d of %d wakes drew a frame; %.4f ms per wake", result.name,
      result.wanted, result.frames, result.avg)
  end
  local line = string.format("%-11s %7.2f %7.2f %7.2f %7.2f %9.1f %7.0f %6.1f", result.name, result.avg,
    result.p50, result.p95, result.max, result.kb, result.draws, result.gc)
  if result.plan_ms then
    line = line .. string.format(" %8.3f %6d %7d", result.plan_ms, result.plan_draws, result.plan_batches)
  end
  if result.cached then
    local c = result.cached
    line = line .. string.format("\n          cache: %d hits, %d renders, %d direct; GPU %.0f KB (%s)", c.hits, c.renders,
      c.direct, c.bytes / 1024, table.concat(c.regions, "; "))
  end
  return line
end

-- -- the run -----------------------------------------------------------------

local names, frames, profiling = {}, FRAMES, false
do
  local args, index = arg or {}, 1
  while index <= #args do
    local value = args[index]
    if value == "--frames" then
      frames = tonumber(args[index + 1]) or FRAMES; index = index + 1
    elseif value == "--profile" then
      profiling = true
    elseif value == "--batch" then
      backend.batching(true)
    elseif value == "--shots" then
      shots_dir = args[index + 1]; index = index + 1
    elseif SCENARIOS[value] or value == "idle" then
      names[#names + 1] = value
    end
    index = index + 1
  end
  if #names == 0 then names = ORDER end
end

local task = coroutine.create(function()
  local major, minor = love.getVersion()
  print(string.format("ai-wright uibench  LOVE %d.%d  %s  %s  %d frames", major, minor,
    jit and jit.version or "no jit", love.system.getOS(), frames))
  print(string.format("%-11s %7s %7s %7s %7s %9s %7s %6s%s", "scenario", "avg ms", "p50", "p95", "max",
    "KB/frame", "draws", "gc/100", backend.batching_on() and "  plan ms  input batches" or ""))
  local profiler = profiling and require("jit.p")
  for _, name in ipairs(names) do
    if profiler then profiler.start("Fl3", "/dev/stdout") end
    local result = measure(name, frames)
    if profiler then profiler.stop() end
    print(report(result))
    io.stdout:flush()
  end
end)

function love.draw()
  love.graphics.clear(0.1, 0.1, 0.12)
  local ok, err = coroutine.resume(task)
  if not ok then print("uibench failed: " .. tostring(err)); love.event.quit(1); return end
  if coroutine.status(task) == "dead" then love.event.quit(0) end
end
