-- ui:cached: a region drawn from a picture while its key holds. Hits and misses, every
-- invalidation trigger, zones registered again on a cached frame (automation, a11y, hit tests),
-- no stale hover, resize and DPI, retirement, and the stub's transparency.
local helpers = require("modules.core.spec.helpers")
local automation = require("modules.core.automation")
local widgets = require("modules.core.widgets")
local theme = require("modules.core.theme")
local rect = require("modules.core.rect")
local cache = require("modules.core.cache")
local transition = require("modules.core.transition")
local field = require("modules.core.field")
local actions = require("modules.core.actions")

local PANEL = rect.new(10, 10, 200, 300)

-- A panel of five buttons; counts the times it really ran and the clicks it saw.
local function panel(ui, program)
  program.runs = (program.runs or 0) + 1
  ui.backend.set_color(ui.theme.color.panel)
  ui.backend.rect("fill", PANEL.x, PANEL.y, PANEL.w, PANEL.h)
  for i = 1, 5 do
    if widgets.button(ui, { id = "b" .. i, rect = rect.new(20, 20 + (i - 1) * 40, 120, 30), label = "B" .. i }) then
      program.clicked = "b" .. i
      program.clicks = (program.clicks or 0) + 1
    end
  end
  if program.inside then program.inside(ui) end
end

local function build(ui, program)
  ui:cached("side", { rect = PANEL, key = program.key, max_age = program.max_age }, panel, ui, program)
  widgets.button(ui, { id = "outside", rect = rect.new(400, 20, 100, 30), label = "Out" })
end

-- A canvas a backend could make: records what it is asked, so the real path runs headlessly.
local function with_canvas(stub)
  stub.canvases = { made = 0, released = 0, live = {} }
  function stub.canvas_new(w, h)
    local dpi = stub.dpi()
    local canvas = { w = w, h = h, pw = w * dpi, ph = h * dpi }
    stub.canvases.made = stub.canvases.made + 1
    stub.canvases.live[canvas] = true
    return canvas, canvas.pw, canvas.ph
  end
  function stub.canvas_begin(canvas, x, y) stub.log[#stub.log + 1] = { op = "canvas_begin", canvas = canvas, x = x, y = y } end
  function stub.canvas_end() stub.log[#stub.log + 1] = { op = "canvas_end" } end
  function stub.canvas_draw(canvas, x, y) stub.log[#stub.log + 1] = { op = "canvas_draw", canvas = canvas, x = x, y = y } end
  function stub.canvas_release(canvas)
    stub.canvases.released = stub.canvases.released + 1
    stub.canvases.live[canvas] = nil
  end
  return stub
end

local function screen(opts)
  opts = opts or {}
  local program = opts.program or { key = 1 }
  local s = helpers.screen(opts.build or build, { program = program })
  if opts.canvas ~= false then with_canvas(s.backend) end
  if opts.simulate then s.ui.cache_simulate = true end
  return s, program
end

-- The ops of one frame, as text, for comparing frames.
local function frame_ops(s)
  s.backend.clear_log()
  s:frame()
  local out = {}
  for _, op in ipairs(s.backend.log) do
    out[#out + 1] = op.op .. ":" .. tostring(op.text or op.x or "") .. ":" .. tostring(op.y or "")
      .. ":" .. tostring(op.w or "") .. ":" .. tostring(op.color and table.concat(op.color, ",") or "")
  end
  return table.concat(out, " ")
end

local function count_ops(s, name)
  local n = 0
  for _, op in ipairs(s.backend.log) do if op.op == name then n = n + 1 end end
  return n
end

local function last(s) return s.ui:cache_stats().regions.side.last end

-- -- the LÖVE backend's canvas calls, on a love.graphics that writes down what it is asked --

local Font = {}
Font.__index = Font
function Font:getWidth(text) return #text * 8 end
function Font:getHeight() return 16 end
function Font:getLineHeight() return 1 end

local function fake_graphics()
  local g = { log = {}, color = { 1, 1, 1, 1 }, width = 1, font = setmetatable({}, Font),
    m = { 1, 0, 0, 1, 0, 0 }, stack = {}, blend = { "alpha", "alphamultiply" }, canvas = nil }
  local function note(name, ...) g.log[#g.log + 1] = { name, ... } end
  function g.transformPoint(x, y)
    local m = g.m
    return m[1] * x + m[3] * y + m[5], m[2] * x + m[4] * y + m[6]
  end
  function g.push(kind)
    g.stack[#g.stack + 1] = { m = { unpack(g.m) }, canvas = g.canvas, color = { unpack(g.color) } }
    note("push", kind)
  end
  function g.pop()
    local top = table.remove(g.stack)
    g.m, g.canvas, g.color = top.m, top.canvas, top.color
    note("pop")
  end
  function g.origin() g.m = { 1, 0, 0, 1, 0, 0 } end
  function g.translate(x, y) local m = g.m; m[5], m[6] = m[1] * x + m[3] * y + m[5], m[2] * x + m[4] * y + m[6] end
  function g.scale() end
  function g.rotate() end
  function g.getColor() return g.color[1], g.color[2], g.color[3], g.color[4] end
  function g.setColor(r, gg, b, a) g.color = { r, gg, b, a or 1 } end
  function g.getFont() return g.font end
  function g.setFont(f) g.font = f end
  function g.getLineWidth() return g.width end
  function g.setLineWidth(w) g.width = w end
  function g.getDimensions() return 800, 600 end
  function g.getDPIScale() return 2 end
  function g.setScissor(x, y, w, h) note("scissor", x, y, w, h) end
  function g.rectangle(mode, x, y, w, h)
    local tx, ty = g.transformPoint(x, y)
    note("rect", tx, ty, g.canvas and "canvas" or "screen")
  end
  function g.print(text, x, y) note("print", text) end
  function g.draw(handle, x, y) note("draw", handle.name, x, y, g.blend[2]) end
  function g.setBlendMode(mode, alpha) g.blend = { mode, alpha } end
  function g.getBlendMode() return g.blend[1], g.blend[2] end
  function g.setCanvas(c) g.canvas = c; note("canvas", c and c.name or "screen") end
  function g.clear() note("clear") end
  function g.newCanvas(w, h, settings)
    local dpi = settings and settings.dpiscale or 1
    return { name = "c" .. w .. "x" .. h, getPixelDimensions = function() return w * dpi, h * dpi end,
      release = function(self) self.released = true end }
  end
  return g
end

local function with_love_backend(fn)
  local saved = love.graphics
  local g = fake_graphics()
  love.graphics = g
  local backend = require("modules.core.backend.love")
  local ok, err = pcall(fn, backend, g)
  backend.batch_reset()
  backend.batching(false)
  love.graphics = saved
  if not ok then error(err, 0) end
end

local function seq(g, keep)
  local out = {}
  for _, e in ipairs(g.log) do
    if not keep or keep[e[1]] then
      local parts = {}
      for i = 1, #e do parts[i] = tostring(e[i]) end
      out[#out + 1] = table.concat(parts, " ")
    end
  end
  return out
end

return function(t)
  t.test("stub without a canvas: fn runs every frame, same draws and zones as uncached", function()
    local s, program = screen({ canvas = false })
    local plain = helpers.screen(function(ui, a) panel(ui, a)
      widgets.button(ui, { id = "outside", rect = rect.new(400, 20, 100, 30), label = "Out" }) end, { program = {} })
    s:frame(); plain:frame()
    local a, b = frame_ops(s), frame_ops(plain)
    t.eq(a, b, "identical operations")
    t.eq(program.runs, 2, "called every frame")
    t.ok(s:zone("b3"), "zones registered")
    t.eq(s.ui:cache_stats().entries, 0, "nothing cached")
  end)

  t.test("a canvas: the first frame renders, the next ones draw the picture and skip fn", function()
    local s, program = screen()
    s:frame()
    t.eq(program.runs, 1)
    t.eq(count_ops(s, "canvas_begin"), 1, "rendered into the canvas")
    t.eq(count_ops(s, "canvas_draw"), 1, "and drawn")
    s.backend.clear_log()
    s:frame(3)
    t.eq(program.runs, 1, "fn not called on cached frames")
    t.eq(count_ops(s, "canvas_draw"), 3)
    t.eq(count_ops(s, "print"), 3, "only the button outside draws its label")
    t.eq(last(s), "hit")
    local stats = s.ui:cache_stats()
    t.eq(stats.hits, 3)
    t.eq(stats.renders, 1)
    t.eq(stats.regions.side.w, 204, "the rect and 2 px around it")
    t.eq(stats.regions.side.bytes, 204 * 304 * 4)
    t.eq(stats.regions.side.zones, 5)
  end)

  t.test("a cached frame registers every zone again: hit test, find, a11y, focus order", function()
    local s = screen()
    s:frame(3)
    t.eq(last(s), "hit")
    local zone = s:zone("b2")
    t.ok(zone, "b2 is a zone on a cached frame")
    t.eq(zone.rect.y, 60)
    t.eq(zone.role, "button")
    t.eq(zone.label, "B2")
    t.eq(s.ui:hit(30, 65) and s.ui:hit(30, 65).id, "b2")
    local found = false
    for _, node in ipairs(s.backend.accessibility) do if node.id == "b4" then found = true end end
    t.ok(found, "published to accessibility")
    local order = s.ui:focus_order()
    t.ok(#order >= 6, "focus traversal sees the cached buttons")
  end)

  t.test("automation clicks a control inside a cached region on a cache-hit frame", function()
    local s, program = screen()
    local bot = automation.new({ ui = s.ui, build = function(ui) build(ui, program) end })
    bot:step(3)
    t.eq(last(s), "hit")
    bot:click("#b4")
    t.eq(program.clicked, "b4")
    t.eq(program.clicks, 1)
    t.eq(s.ui:action("b2", "press"), true, "an accessibility action finds it too")
  end)

  t.test("ui:action press on a cached frame lands", function()
    local s, program = screen()
    s:frame(3)
    t.eq(last(s), "hit")
    t.eq(s.ui:action("b5", "press"), true)
    s:frame(2)
    t.eq(program.clicked, "b5")
  end)

  t.test("simulated hits (stub): fn skipped, the replayed ops equal the drawn ones", function()
    local s, program = screen({ canvas = false, simulate = true })
    local drawn = frame_ops(s)
    t.eq(program.runs, 1)
    local cached = frame_ops(s)
    t.eq(program.runs, 1, "fn not called")
    t.eq(cached, drawn, "the same operations replayed")
    t.eq(last(s), "hit")
    t.ok(s:zone("b1"))
  end)

  t.test("key: a new value redraws; an equal value (by value) does not", function()
    local s, program = screen({ program = { key = "v1" } })
    s:frame(2)
    t.eq(program.runs, 1)
    program.key = "v" .. 1          -- a different string object, the same value
    s:frame()
    t.eq(program.runs, 1)
    program.key = "v2"
    s:frame()
    t.eq(program.runs, 2)
    t.eq(last(s), "key")
    s:frame()
    t.eq(last(s), "hit")
  end)

  t.test("pointer inside: fn draws straight through, and the picture is remade once it leaves", function()
    local s, program = screen()
    s:frame(2)
    s:move(30, 65)
    s.backend.clear_log()
    s:frame()
    t.eq(program.runs, 2, "ran: the pointer is inside")
    t.eq(last(s), "pointer")
    t.eq(count_ops(s, "canvas_begin"), 0, "drawn straight to the screen, not cached")
    t.eq(s.ui.hover_id, "b2")
    s:frame(3)
    t.eq(program.runs, 5, "every frame while inside")
    s:move(600, 400)
    s:frame()
    t.ok(program.runs >= 6, "the frame after it leaves redraws")
    for _ = 1, 60 do s:frame() end
    t.eq(last(s), "hit", "settled: back on the picture")
  end)

  t.test("no stale hover: the picture made after the pointer leaves has no hover in it", function()
    local program = { key = 1 }
    program.inside = function(ui) if ui:is_hovered("b2") then ui.backend.print("hot", 0, 0) end end
    local s = screen({ program = program, canvas = false, simulate = true })
    local rest = frame_ops(s)
    s:move(30, 65)
    s:frame(30)
    local hovered = frame_ops(s)
    t.ok(hovered ~= rest, "hovering draws differently")
    s:move(600, 400)
    for _ = 1, 60 do s:frame() end
    t.eq(last(s), "hit")
    local runs = program.runs
    t.eq(frame_ops(s), rest, "the cached frame is the resting one")
    t.eq(program.runs, runs)
  end)

  t.test("the hover fade-out is animation: drawn straight through until it settles", function()
    local s = screen()
    s:frame()
    s:move(30, 65)
    s:frame(30)
    s:move(600, 400)
    s:frame()
    t.ok(last(s):find("^busy") or last(s) == "pointer", "still fading: " .. tostring(last(s)))
    for _ = 1, 60 do s:frame() end
    t.eq(last(s), "hit")
  end)

  t.test("press and drag inside are live", function()
    local s, program = screen()
    s:frame(2)
    s:move(30, 25):down(30, 25)
    s:frame()
    t.eq(last(s), "pointer")
    s:move(600, 400)          -- dragged out while held
    s:frame()
    t.ok(last(s) == "press" or last(s) == "focus", "held on b1: still live outside the rect")
    s:up(600, 400)
    s:frame()
    t.eq(last(s), "focus", "the pressed button kept focus: its ring is live")
    s.ui:focus_on("outside")
    local runs = program.runs
    for _ = 1, 60 do s:frame() end
    t.eq(last(s), "hit")
    t.ok(program.runs > runs)
  end)

  t.test("focus inside is live; the frame after it leaves redraws", function()
    local s, program = screen()
    s:frame(2)
    s.ui:focus_on("b3")
    s:frame()
    t.eq(last(s), "focus")
    s:frame(2)
    t.eq(last(s), "focus")
    s.ui:focus_on("outside")
    local runs = program.runs
    s:frame()
    t.eq(program.runs, runs + 1, "redrawn without the focus ring")
    s:frame()
    t.eq(last(s), "hit")
  end)

  t.test("a key or text this frame is live", function()
    local s = screen()
    s:frame(2)
    s.ui:queue_event({ type = "key", key = "a", mods = {} })
    s:frame()
    t.eq(last(s), "keyboard")
    s.ui:queue_event({ type = "text", text = "x" })
    s:frame()
    t.eq(last(s), "keyboard")
  end)

  t.test("a finger inside is live", function()
    local s = screen()
    s:frame(2)
    s.ui:touch_down({ id = 7, x = 30, y = 65 })
    s:frame()
    t.eq(last(s), "pointer", "a finger moves the pointer too")
    s.ui.pointer = { x = -1, y = -1 }
    s:frame()
    t.eq(last(s), "touch")
  end)

  t.test("window size, scale, theme, palette and DPI each redraw", function()
    local s, program = screen()
    s:frame(2)
    local runs = program.runs
    s.ui.width = 1000
    s:frame()
    t.eq(last(s), "window")
    s:frame()
    t.eq(last(s), "hit")
    s.ui:set_scale(1.5)
    s:frame()
    t.eq(last(s), "scale")
    s:frame()
    s.ui.theme = theme.build({ backend = s.backend, font = false, palette = "light", scale = 1.5 })
    s:frame()
    t.eq(last(s), "theme")
    s:frame()
    s.ui.theme.color = theme.palettes.dark
    s:frame()
    t.eq(last(s), "theme", "a new palette table")
    s:frame()
    t.eq(last(s), "hit")
    s.backend.dpi = function() return 2 end
    local made = s.backend.canvases.made
    s:frame()
    t.eq(last(s), "dpi")
    t.eq(s.backend.canvases.made, made + 1, "a new canvas at the new DPI")
    t.eq(s.ui:cache_stats().regions.side.pixel_w, 408)
    t.eq(s.ui:cache_stats().regions.side.bytes, 408 * 608 * 4)
    t.eq(s.backend.canvases.released, made, "the old one released")
    t.ok(program.runs >= runs + 5)
  end)

  t.test("the rect moving or resizing redraws, and a new size makes a new canvas", function()
    local program = { key = 1, r = rect.new(10, 10, 200, 300) }
    local s = screen({ program = program, build = function(ui, a)
      ui:cached("side", { rect = a.r, key = a.key }, function() ui.backend.rect("fill", a.r.x, a.r.y, a.r.w, a.r.h) end)
    end })
    s:frame(2)
    program.r = rect.new(20, 10, 200, 300)
    s:frame()
    t.eq(last(s), "rect")
    t.eq(s.backend.canvases.made, 1, "same size: the canvas is reused")
    program.r = rect.new(20, 10, 250.5, 300)
    s:frame()
    t.eq(s.backend.canvases.made, 2)
    t.eq(s.ui:cache_stats().regions.side.w, 255, "whole pixels covering the rect and its pad")
    t.eq(s.backend.canvases.released, 1)
  end)

  t.test("a live reload (a module replaced in package.loaded) redraws", function()
    local name = "modules.core.spec.cache_fake_module"
    package.loaded[name] = { version = 1 }
    local s, program = screen()
    s:frame(2)
    local runs = program.runs
    package.loaded[name] = { version = 2 }
    s:frame()
    t.eq(last(s), "reload")
    t.eq(program.runs, runs + 1)
    package.loaded["modules.core.spec.cache_new_module"] = {}
    s:frame()
    t.eq(last(s), "hit", "a module loaded for the first time is not a reload")
    package.loaded[name] = nil
    package.loaded["modules.core.spec.cache_new_module"] = nil
  end)

  t.test("invalidate_cache(id), invalidate_cache() and max_age", function()
    local s, program = screen()
    s:frame(2)
    s.ui:invalidate_cache("side")
    s:frame()
    t.eq(last(s), "invalidated")
    s:frame()
    t.eq(last(s), "hit")
    s.ui:invalidate_cache()
    s:frame()
    t.eq(last(s), "invalidated")
    s.ui:invalidate_cache("nope")   -- an unknown id is not an error
    program.max_age = 0.5
    s:frame()
    t.eq(last(s), "hit")
    local aged = 0
    for frame = 1, 40 do
      s:frame()
      if last(s) == "age" then aged = frame break end
    end
    t.ok(aged >= 29 and aged <= 32, "half a second at 60 fps: " .. aged)
  end)

  t.test("an animation inside (request_frame, animate, continuous) draws straight through", function()
    local program = { key = 1, anim = true }
    program.inside = function(ui) if program.anim then ui:continuous("spin") end end
    local s = screen({ program = program })
    s:frame()
    t.eq(last(s), "new")
    s:frame()
    t.eq(last(s), "busy:frame")
    s:frame(3)
    t.eq(last(s), "busy:frame")
    t.eq(s.ui:needs_frame(), true, "the frame request still reaches the loop")
    program.anim = false
    s:frame()           -- runs, asks for nothing
    s:frame()           -- remade
    s:frame()
    t.eq(last(s), "hit")
  end)

  t.test("a deferred draw or a layer opened inside is never cached", function()
    local program = { key = 1 }
    local mode = "defer"
    program.inside = function(ui)
      if mode == "defer" then ui:defer(function() end)
      elseif mode == "layer" then ui:begin_layer({ id = "pop", rect = rect.new(0, 0, 50, 50), capture = false }); ui:end_layer() end
    end
    local s = screen({ program = program })
    s:frame(2)
    t.eq(last(s), "busy:defer")
    mode = "layer"
    s:frame(2)
    t.eq(last(s), "busy:layer")
    mode = nil
    s:frame(3)
    t.eq(last(s), "hit")
  end)

  t.test("a cached frame keeps the widget state fn touched alive", function()
    local program = { key = 1 }
    program.inside = function(ui) ui:state("side:scroll").offset = 42 end
    local s = screen({ program = program })
    s:frame(2)
    for _ = 1, 700 do s:frame() end
    t.eq(last(s), "hit")
    t.ok(s.ui.states["side:scroll"], "not retired by state.sweep")
    t.eq(s.ui.states["side:scroll"].offset, 42)
  end)

  t.test("retired after RETIRE_FRAMES frames unused; ui:forget releases it at once", function()
    local program = { key = 1, show = true }
    local s = screen({ program = program, build = function(ui, a) if a.show then build(ui, a) end end })
    s:frame(2)
    t.eq(s.ui:cache_stats().entries, 1)
    program.show = false
    for _ = 1, cache.RETIRE_FRAMES + 1 do s:frame() end
    t.eq(s.ui:cache_stats().entries, 0)
    t.eq(s.backend.canvases.released, 1)
    program.show = true
    s:frame(2)
    s.ui:forget("side")
    t.eq(s.ui:cache_stats().entries, 0)
    t.eq(s.backend.canvases.released, 2)
    t.eq(next(s.backend.canvases.live), nil, "no canvas left")
  end)

  t.test("nested caches are refused with a clear error", function()
    local s = screen({ build = function(ui)
      ui:cached("outer", { rect = PANEL, key = 1 }, function()
        ui:cached("inner", { rect = rect.new(20, 20, 10, 10), key = 1 }, function() end)
      end)
    end })
    local ok, err = pcall(function() s:frame() end)
    t.eq(ok, false)
    t.contains(tostring(err), "nested caches are not supported")
    -- the next frame is not poisoned by the one that raised
    s.build = function(ui) ui:cached("solo", { rect = PANEL, key = 1 }, function() end) end
    s:frame(2)
    t.eq(s.ui:cache_stats().regions.solo.last, "hit")
  end)

  t.test("nesting is refused without a canvas too, so a headless spec catches it", function()
    local s = screen({ canvas = false, build = function(ui)
      ui:cached("outer", { rect = PANEL, key = 1 }, function()
        ui:cached("inner", { rect = rect.new(20, 20, 10, 10), key = 1 }, function() end)
      end)
    end })
    local ok, err = pcall(function() s:frame() end)
    t.eq(ok, false)
    t.contains(tostring(err), "inside ui:cached('outer')")
  end)

  t.test("two regions side by side are not nested", function()
    local s = screen({ build = function(ui)
      ui:cached("a", { rect = rect.new(0, 0, 50, 50), key = 1 }, function() end)
      ui:cached("b", { rect = rect.new(60, 0, 50, 50), key = 1 }, function() end)
    end })
    s:frame(2)
    t.eq(s.ui:cache_stats().regions.b.last, "hit")
  end)

  t.test("an error inside fn closes the canvas and propagates", function()
    local s = screen({ build = function(ui)
      ui:cached("bad", { rect = PANEL, key = 1 }, function() error("boom") end)
    end })
    local ok, err = pcall(function() s:frame() end)
    t.eq(ok, false)
    t.contains(tostring(err), "boom")
    t.eq(s.backend.log[#s.backend.log].op, "canvas_end", "the canvas was closed")
  end)

  t.test("inside a layer: cached zones belong to it, and the layer captures over them", function()
    local program = { key = 1 }
    local s = screen({ program = program, build = function(ui, a)
      widgets.button(ui, { id = "under", rect = rect.new(20, 20, 120, 30), label = "Under" })
      ui:begin_layer({ id = "dlg", rect = PANEL })
      ui:cached("side", { rect = PANEL, key = a.key }, panel, ui, a)
      ui:end_layer()
    end })
    s:frame(3)
    t.eq(last(s), "hit")
    local zone, layer = s.ui:hit(30, 25)
    t.eq(zone and zone.id, "b1", "the cached zone in the layer wins")
    t.eq(layer and layer.id, "dlg")
    s:click("b1")
    t.eq(program.clicked, "b1")
  end)

  t.test("enabled = false, or an empty rect, just calls fn", function()
    local runs = 0
    local s = screen({ build = function(ui)
      ui:cached("off", { rect = PANEL, key = 1, enabled = false }, function() runs = runs + 1 end)
      ui:cached("empty", { rect = rect.new(0, 0, 0, 10), key = 1 }, function() runs = runs + 1 end)
    end })
    s:frame(3)
    t.eq(runs, 6)
    t.eq(s.ui:cache_stats().entries, 0)
  end)

  t.test("returns fn's results when it ran, nothing on a cached frame", function()
    local got = {}
    local s = screen({ build = function(ui)
      got[#got + 1] = { ui:cached("r", { rect = PANEL, key = 1 }, function() return "a", 2 end) }
    end })
    s:frame(2)
    t.eq(got[1][1], "a")
    t.eq(got[1][2], 2)
    t.eq(#got[2], 0)
  end)

  t.test("love backend: a canvas at the window's DPI; drawing into it starts with no clip", function()
    with_love_backend(function(backend, g)
      local canvas, pw, ph = backend.canvas_new(100, 50)
      t.eq(pw, 200); t.eq(ph, 100)
      backend.push_clip(0, 0, 40, 40)             -- a clip outside the region
      g.log = {}
      backend.canvas_begin(canvas, 10, 20)
      backend.rect("fill", 10, 20, 5, 5)          -- the region's corner is the canvas's (0, 0)
      backend.push_clip(10, 20, 80, 30)           -- not intersected with the one outside
      backend.pop_clip()
      backend.canvas_end()
      local log = seq(g, { rect = true, scissor = true, canvas = true })
      t.eq(log[1], "canvas c100x50")
      t.eq(log[2], "scissor")
      t.eq(log[3], "rect 0 0 canvas")
      t.eq(log[4], "scissor 0 0 80 30", "the inner clip in canvas pixels, unclipped by the outer")
      t.eq(log[5], "scissor")
      t.eq(g.canvas, nil, "back on the screen")
      g.log = {}
      backend.push_clip(0, 0, 20, 20)
      t.eq(seq(g, { scissor = true })[1], "scissor 0 0 20 20", "the outer clip is back in force")
      backend.pop_clip(); backend.pop_clip()
    end)
  end)

  t.test("love backend: canvas_draw is premultiplied and restores blend and colour", function()
    with_love_backend(function(backend, g)
      local canvas = backend.canvas_new(10, 10)
      g.setColor(0.5, 0.5, 0.5, 0.5)
      backend.canvas_draw(canvas, 3, 4)
      local log = seq(g, { draw = true })
      t.eq(log[1], "draw c10x10 3 4 premultiplied")
      t.eq(g.blend[2], "alphamultiply")
      t.eq(g.color[4], 0.5)
    end)
  end)

  t.test("love backend: canvas_draw fades a premultiplied picture by its alpha", function()
    with_love_backend(function(backend, g)
      local canvas = backend.canvas_new(10, 10)
      local draw, at = g.draw, nil
      g.draw = function(...) at = { g.color[1], g.color[2], g.color[3], g.color[4] } return draw(...) end
      backend.canvas_draw(canvas, 3, 4, 0.25)
      t.eq(table.concat(at, ","), "0.25,0.25,0.25,0.25", "every channel scaled, as premultiplied needs")
      backend.canvas_draw(canvas, 3, 4)
      t.eq(table.concat(at, ","), "1,1,1,1")
    end)
  end)

  t.test("love backend with batching: the canvas is a barrier on both sides", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      local canvas = backend.canvas_new(50, 50)
      backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)          -- pending
      backend.canvas_begin(canvas, 100, 100)
      backend.rect("fill", 100, 100, 10, 10)      -- recorded, into the canvas
      backend.canvas_end()
      backend.rect("fill", 200, 0, 10, 10)
      backend.canvas_draw(canvas, 100, 100)
      backend.rect("fill", 300, 0, 10, 10)
      backend.batch_end()
      local log = seq(g, { rect = true, draw = true, canvas = true })
      t.eq(table.concat(log, ","), "rect 0 0 screen,canvas c50x50,rect 0 0 canvas,"
        .. "rect 200 0 screen,draw c50x50 100 100 premultiplied,rect 300 0 screen")
    end)
  end)

  t.test("love backend: batch_reset closes a canvas a faulted frame left open", function()
    with_love_backend(function(backend, g)
      local canvas = backend.canvas_new(10, 10)
      backend.canvas_begin(canvas, 0, 0)
      t.ok(g.canvas ~= nil)
      backend.batch_reset()
      t.eq(g.canvas, nil, "the screen is the target again")
      t.eq(#g.stack, 0)
    end)
  end)

  t.test("a Ui on the LÖVE backend: cached frames draw one canvas and skip fn", function()
    with_love_backend(function(backend, g)
      local ui = require("modules.core").new({ backend = backend, width = 800, height = 600,
        theme = theme.build({ backend = require("modules.core.backend").stub(), font = false }) })
      local runs = 0
      local function frame()
        ui:begin_frame(1 / 60)
        ui:cached("p", { rect = rect.new(10, 10, 100, 100), key = 1 }, function()
          runs = runs + 1
          backend.rect("fill", 10, 10, 100, 100)
        end)
        ui:end_frame()
      end
      frame()
      g.log = {}
      frame(); frame()
      t.eq(runs, 1)
      local log = seq(g, { rect = true, draw = true })
      t.eq(table.concat(log, ","), "draw c104x104 8 8 premultiplied,draw c104x104 8 8 premultiplied")
      t.eq(ui:cache_stats().regions.p.bytes, 208 * 208 * 4, "pixels at DPI 2")
    end)
  end)

  -- A region drawn inside a fade; notes each draw's op, y and alpha.
  local function faded(simulate)
    local program = { p = 0.3 }
    local s = helpers.screen(function(ui, a)
      transition.paint(ui, a.p, { slide = 40 }, function()
        ui:cached("c", { rect = rect.new(10, 10, 100, 100), key = 1 }, function()
          ui.backend.set_color({ 1, 0, 0, 1 })
          ui.backend.rect("fill", 10, 10, 100, 100)
        end)
      end)
    end, { program = program })
    local stub = s.backend
    if simulate then s.ui.cache_simulate = true else with_canvas(stub) end
    local seen = {}
    local fill = stub.rect
    stub.rect = function(mode, x, y, ...)
      seen[#seen + 1] = { y = y, a = stub.color[4] }
      return fill(mode, x, y, ...)
    end
    local function frame(p)
      for index = #seen, 1, -1 do seen[index] = nil end
      stub.clear_log()
      program.p = p
      s:frame()
      return s.ui:cache_stats().regions.c.last
    end
    return s, frame, seen
  end

  for _, simulate in ipairs({ false, true }) do
    local mode = simulate and "simulated" or "canvas"
    t.test("a region inside a fading transition draws live, then caches the settled frame (" .. mode .. ")", function()
      local s, frame, seen = faded(simulate)
      t.eq(frame(0.3), "transition", "mid-fade it is not captured")
      t.eq(#seen, 1); t.near(seen[1].a, transition.ease(0.3), 1e-9, "drawn faded, live")
      t.ok(seen[1].y > 10, "and slid")
      t.ok(frame(1) ~= "hit", "the first settled frame makes the picture")
      t.eq(frame(1), "hit")
      if simulate then
        t.eq(#seen, 1); t.eq(seen[1].a, 1, "the picture is at full alpha"); t.eq(seen[1].y, 10, "and in place")
      else
        t.eq(count_ops(s, "canvas_draw"), 1)
        t.eq(#seen, 0)
      end
    end)
  end

  t.test("set_value on a field in a cached region reaches the field and redraws the region", function()
    local program = { text = "old" }
    local s = helpers.screen(function(ui, a)
      ui:cached("form", { rect = rect.new(10, 10, 300, 100), key = 1 }, function()
        local value, changed = field.widget(ui, { id = "name", rect = rect.new(20, 20, 200, 30), value = a.text })
        if changed then a.text = value end
        a.runs = (a.runs or 0) + 1
      end)
    end, { program = program })
    with_canvas(s.backend)
    s:frame(3)
    t.eq(s.ui:cache_stats().regions.form.last, "hit")
    t.eq(s.ui:find_zone("name").cache, "form", "the zone says which region it is in")
    s.ui.invalidated = false
    t.ok(actions.perform(s.ui, "name", "set_value", "new"))
    t.ok(s.ui.invalidated, "an idle window wakes for it")
    s:frame(2)
    t.eq(program.text, "new")
    t.eq(program.runs, 2, "drawn once more, then cached again")
    t.eq(s.ui:find_zone("name").value, "new")
  end)
end
