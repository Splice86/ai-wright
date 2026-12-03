-- Draw batching: the planner's ordering rule, the recorder's bounds and submission, the LÖVE
-- backend's barriers, and the flush contract (Ui frames, layers, ui:raw, render).
local Batch = require("modules.core.batch")
local Ui = require("modules.core")
local backends = require("modules.core.backend")

-- -- a love.graphics that writes down what it is asked ---------------------------

local Font = {}
Font.__index = Font
function Font:getWidth(s) return #s * 8 end
function Font:getHeight() return 16 end
function Font:getLineHeight() return 1 end

local function fake_graphics()
  local g = { log = {}, color = { 1, 1, 1, 1 }, width = 1, font = setmetatable({ name = "default" }, Font),
    m = { 1, 0, 0, 1, 0, 0 }, stack = {} }
  local function note(name, ...) g.log[#g.log + 1] = { name, ... } end
  function g.transformPoint(x, y)
    local m = g.m
    return m[1] * x + m[3] * y + m[5], m[2] * x + m[4] * y + m[6]
  end
  function g.push() g.stack[#g.stack + 1] = { unpack(g.m) }; note("push") end
  function g.pop() g.m = table.remove(g.stack); note("pop") end
  function g.translate(x, y) local m = g.m; m[5], m[6] = m[1] * x + m[3] * y + m[5], m[2] * x + m[4] * y + m[6] end
  function g.scale(sx, sy) sy = sy or sx; local m = g.m; m[1], m[2], m[3], m[4] = m[1] * sx, m[2] * sx, m[3] * sy, m[4] * sy end
  function g.rotate() end
  function g.getColor() return g.color[1], g.color[2], g.color[3], g.color[4] end
  function g.setColor(r, gg, b, a) g.color = { r, gg, b, a or 1 }; note("color", r, gg, b, a) end
  function g.getFont() return g.font end
  function g.setFont(f) g.font = f; note("font", f) end
  function g.getLineWidth() return g.width end
  function g.setLineWidth(w) g.width = w; note("width", w) end
  function g.getDimensions() return 800, 600 end
  function g.setScissor(x, y, w, h) note("scissor", x, y, w, h) end
  function g.rectangle(mode, x, y, w, h) note("rect", mode, x, y, w, h) end
  function g.line(x1, y1, x2, y2) note("line", x1, y1, x2, y2) end
  function g.circle(mode, x, y, r) note("circle", mode, x, y, r) end
  function g.polygon(mode, points) note("polygon", mode, #points, points[1]) end
  function g.print(text, x, y) note("print", text, x, y) end
  function g.draw(handle, a, b, c) note("draw", handle, a, b, c) end
  function g.newQuad(x, y, w, h) return { quad = true, setViewport = function() end } end
  function g.setBlendMode(mode) note("blend", mode) end
  function g.setShader(s) note("shader", s) end
  function g.clear() note("clear") end
  function g.captureScreenshot() note("capture") end
  return g
end

-- Only the draws, as "rect x" / "print text" strings, in submission order.
local function draws(g)
  local out = {}
  for _, entry in ipairs(g.log) do
    local name = entry[1]
    if name == "rect" then out[#out + 1] = "rect " .. entry[3]
    elseif name == "print" then out[#out + 1] = "print " .. entry[2]
    elseif name == "line" or name == "circle" or name == "polygon" or name == "draw" then out[#out + 1] = name end
  end
  return table.concat(out, ",")
end

local function names(g)
  local out = {}
  for _, entry in ipairs(g.log) do out[#out + 1] = entry[1] end
  return table.concat(out, ",")
end

local function join(list) return table.concat(list, ",") end

-- Every overlapping pair keeps its recorded order.
local function overlaps(a, b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

return function(t)
  -- -- the planner -----------------------------------------------------------

  t.test("planner: nothing in, nothing out; one draw is one batch", function()
    local order, batches = Batch.plan({})
    t.eq(#order, 0); t.eq(batches, 0)
    order, batches = Batch.plan({ { key = "s", x = 0, y = 0, w = 5, h = 5 } })
    t.eq(join(order), "1"); t.eq(batches, 1)
  end)

  t.test("planner: draws that do not overlap group by key", function()
    local order, batches = Batch.plan({
      { key = "shape", x = 0, y = 0, w = 10, h = 10 }, { key = "font", x = 20, y = 0, w = 10, h = 10 },
      { key = "shape", x = 40, y = 0, w = 10, h = 10 }, { key = "font", x = 60, y = 0, w = 10, h = 10 },
    })
    t.eq(join(order), "1,3,2,4"); t.eq(batches, 2)
  end)

  t.test("planner: a box and its label, side by side, cost two batches not 2n", function()
    local list = {}
    for i = 0, 49 do
      list[#list + 1] = { key = "shape", x = i * 30, y = 0, w = 28, h = 20 }
      list[#list + 1] = { key = "font", x = i * 30 + 4, y = 2, w = 20, h = 16 }
    end
    local order, batches = Batch.plan(list)
    t.eq(batches, 2)
    for index = 1, 50 do t.eq(order[index] % 2, 1, "every box before every label") end
  end)

  t.test("planner: overlapping draws keep their order whatever their keys", function()
    local order, batches = Batch.plan({
      { key = "shape", x = 0, y = 0, w = 10, h = 10 },
      { key = "font", x = 5, y = 5, w = 10, h = 10 },     -- over 1
      { key = "shape", x = 12, y = 12, w = 10, h = 10 },  -- over 2: cannot join 1's batch
    })
    t.eq(join(order), "1,2,3"); t.eq(batches, 3)
  end)

  t.test("planner: a draw joins a batch at or after the last one it overlaps", function()
    local order, batches = Batch.plan({
      { key = "a", x = 0, y = 0, w = 10, h = 10 },
      { key = "b", x = 0, y = 0, w = 10, h = 10 },      -- over 1
      { key = "a", x = 100, y = 0, w = 10, h = 10 },    -- free: joins 1
      { key = "b", x = 100, y = 0, w = 10, h = 10 },    -- over 3 (batch 1): joins 2
      { key = "a", x = 0, y = 0, w = 10, h = 10 },      -- over 2: a new batch after it
    })
    t.eq(join(order), "1,3,2,4,5"); t.eq(batches, 3)
  end)

  t.test("planner: touching edges are not an overlap", function()
    local order = Batch.plan({
      { key = "a", x = 0, y = 0, w = 10, h = 10 }, { key = "b", x = 10, y = 0, w = 10, h = 10 },
      { key = "a", x = 20, y = 0, w = 10, h = 10 },
    })
    t.eq(join(order), "1,3,2")
  end)

  t.test("planner: the same key under another scissor is another batch", function()
    local order, batches = Batch.plan({
      { key = "font", clip = 1, x = 0, y = 0, w = 10, h = 10 },
      { key = "font", clip = 2, x = 20, y = 0, w = 10, h = 10 },
      { key = "font", clip = 1, x = 40, y = 0, w = 10, h = 10 },
    })
    t.eq(join(order), "1,3,2"); t.eq(batches, 2)
  end)

  t.test("planner: an unbounded draw keeps its place against everything", function()
    local planner = Batch.planner({ width = 200, height = 200 })
    planner:add("a", 0, 0, 0, 10, 10)
    planner:add("b", 0, -math.huge, -math.huge, math.huge, math.huge)
    planner:add("a", 0, 150, 150, 160, 160)
    local order, count, batches = planner:plan()
    t.eq(count, 3); t.eq(batches, 3); t.eq(join(order), "1,2,3")
  end)

  t.test("planner: draws off the area (negative, beyond) are still ordered", function()
    local order = Batch.plan({
      { key = "a", x = -50, y = -50, w = 30, h = 30 }, { key = "b", x = -40, y = -40, w = 5, h = 5 },
      { key = "a", x = 5000, y = 5000, w = 10, h = 10 }, { key = "b", x = 5002, y = 5002, w = 2, h = 2 },
    }, { width = 100, height = 100 })
    t.eq(join(order), "1,3,2,4")
  end)

  t.test("planner: random scenes keep every overlapping pair in order, deterministically", function()
    local seed = 12345
    local function rand(n) seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n end
    for _ = 1, 40 do
      local list = {}
      for i = 1, 120 do
        local big = rand(10) == 0                    -- a panel-sized draw now and then
        list[i] = { key = ({ "s", "f", "g", "i" })[rand(4) + 1], clip = rand(3), x = rand(700) - 50, y = rand(500) - 50,
          w = big and rand(600) + 200 or rand(120) + 1, h = big and rand(400) + 100 or rand(60) + 1 }
      end
      local order = Batch.plan(list, { width = 640, height = 480, cell = 32 })
      t.eq(#order, #list)
      local at = {}
      for position, index in ipairs(order) do t.ok(not at[index], "each draw once"); at[index] = position end
      for i = 1, #list do
        for j = i + 1, #list do
          if overlaps(list[i], list[j]) then t.ok(at[i] < at[j], "overlapping " .. i .. " and " .. j .. " swapped") end
        end
      end
      t.eq(join(Batch.plan(list, { width = 640, height = 480, cell = 32 })), join(order), "same input, same order")
    end
  end)

  t.test("planner: a big draw (a panel) still orders the small draws over and under it", function()
    local order, batches = Batch.plan({
      { key = "s", x = 0, y = 0, w = 600, h = 400 },     -- the panel: in the big list
      { key = "f", x = 10, y = 10, w = 50, h = 16 },     -- on it
      { key = "s", x = 100, y = 10, w = 50, h = 16 },    -- on it, beside the text: joins the panel's batch
      { key = "s", x = 900, y = 10, w = 50, h = 16 },    -- off the panel: joins it too
      { key = "f", x = 0, y = 0, w = 800, h = 500 },     -- big, over everything: joins the text, after it
      { key = "s", x = 20, y = 12, w = 4, h = 4 },       -- over the big text: last
    }, { width = 1000, height = 600, cell = 32 })
    t.eq(join(order), "1,3,4,2,5,6"); t.eq(batches, 3)
  end)

  t.test("planner: reused across frames, it starts clean", function()
    local planner = Batch.planner({ width = 100, height = 100 })
    planner:add("a", 0, 0, 0, 10, 10)
    planner:add("b", 0, 0, 0, 10, 10)
    planner:plan()
    planner:begin(100, 100)
    planner:add("b", 0, 0, 0, 10, 10)
    planner:add("a", 0, 50, 50, 60, 60)
    local order, count, batches = planner:plan()
    t.eq(count, 2); t.eq(batches, 2); t.eq(join(order), "1,2")
  end)

  -- -- the recorder ----------------------------------------------------------

  t.test("recorder: groups shapes and text, keeps each draw's colour and font, restores state", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    local small, big = setmetatable({ name = "small" }, Font), setmetatable({ name = "big" }, Font)
    for i = 0, 2 do
      rec:set_color(1, 0, 0, 1)
      rec:rect("fill", i * 100, 0, 90, 30)
      rec:set_color(0, 1, 0, 1)
      rec:set_font(i == 1 and big or small)
      rec:print("L" .. i, i * 100 + 10, 5)
    end
    t.eq(rec:pending(), 6)
    t.eq(#g.log, 0, "nothing reaches the graphics before the flush")
    t.eq(rec:flush(), 6)
    t.eq(draws(g), "rect 0,rect 100,rect 200,print L0,print L2,print L1")
    -- the print of L1 is preceded by its own font
    local font_before
    for _, entry in ipairs(g.log) do
      if entry[1] == "font" then font_before = entry[2] end
      if entry[1] == "print" and entry[2] == "L1" then t.eq(font_before, big) end
      if entry[1] == "print" and entry[2] == "L2" then t.eq(font_before, small) end
    end
    t.eq(g.color[2], 1, "the colour in force afterwards is the last one set")
    t.eq(g.font, small)
    t.eq(rec:pending(), 0)
  end)

  t.test("recorder: a colour is per draw: one batch, several colours", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    rec:set_color(1, 0, 0, 1); rec:rect("fill", 0, 0, 10, 10)
    rec:set_color(0, 0, 1, 1); rec:rect("fill", 20, 0, 10, 10)
    rec:flush()
    t.eq(names(g), "scissor,color,rect,color,rect,scissor,color,font")
    t.eq(g.log[2][4], 0); t.eq(g.log[4][4], 1)
  end)

  t.test("recorder: a draw inside its clip needs no scissor, across it keeps one, outside it is dropped", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    rec:set_clip(7, 0, 0, 100, 40)
    rec:rect("fill", 10, 10, 20, 20)        -- inside
    rec:rect("fill", 90, 10, 20, 20)        -- across the right edge
    rec:rect("fill", 200, 10, 20, 20)       -- outside: the scissor would discard all of it
    t.eq(rec:pending(), 2)
    t.eq(rec.stats.dropped, 1)
    rec:set_clip(0)
    rec:flush()
    local scissors = {}
    for _, entry in ipairs(g.log) do
      if entry[1] == "scissor" then scissors[#scissors + 1] = entry[2] and (entry[2] .. ":" .. entry[4]) or "none" end
    end
    t.eq(join(scissors), "none,0:100,none", "none for the inside draw, the clip for the crossing one, none after")
  end)

  t.test("recorder: text reaches past its advance box by a margin, so a label flush with its clip keeps it", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    rec:set_font(g.font)
    rec:set_clip(3, 0, 0, 200, 30)
    rec:print("flush", 0, 7)       -- starts on the clip's edge: a glyph may overhang it
    rec:print("inset", 40, 7)      -- well inside
    rec:flush()
    local seen = {}
    for _, entry in ipairs(g.log) do
      if entry[1] == "scissor" then seen[#seen + 1] = entry[2] and "clip" or "none" end
      if entry[1] == "print" then seen[#seen + 1] = entry[2] end
    end
    t.eq(join(seen), "clip,flush,none,inset,clip")
  end)

  t.test("recorder: an outline's width and a hairpin miter widen its bounds", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    rec:rect("line", 0, 0, 10, 10, 0, 8)              -- reaches about 7 px out
    rec:print("x", 14, 0)                             -- inside that reach: keeps its order
    rec:rect("fill", 100, 0, 10, 10)
    rec:flush()
    t.eq(draws(g), "rect 0,rect 100,print x")
    t.eq(g.log[#g.log][1] == "width" and g.log[#g.log][2] or g.width, 1, "the line width is put back")

    g = fake_graphics()
    rec = Batch.recorder(g)
    rec:polygon("line", { 0, 0, 100, 1, 0, 2 }, 2)    -- a hairpin: the miter is unbounded
    rec:print("far", 500, 500)
    rec:rect("fill", 700, 500, 10, 10)
    rec:flush()
    t.eq(draws(g), "polygon,rect 700,print far", "nothing moves before the hairpin")
  end)

  t.test("recorder: bounds are carried through the transform", function()
    local g = fake_graphics()
    g.scale(2)                                         -- everything lands twice as far
    local rec = Batch.recorder(g)
    rec:rect("fill", 0, 0, 10, 10)                     -- screen 0..20
    rec:print("a", 15, 0)                              -- screen 30..: no overlap at scale 2 either way
    rec:rect("fill", 6, 0, 2, 2)                       -- screen 12..16: overlaps nothing drawn yet but rect 1
    rec:flush()
    t.eq(draws(g), "rect 0,rect 6,print a")
    -- The clip is in screen pixels: under a zoom, what is inside it is decided after the transform.
    g = fake_graphics()
    g.scale(2)
    rec = Batch.recorder(g)
    rec:set_clip(1, 0, 0, 40, 40)
    rec:rect("fill", 5, 5, 10, 10)                     -- screen 10..30: inside, no scissor
    rec:rect("fill", 15, 5, 10, 10)                    -- screen 30..50: across the edge
    rec:flush()
    local seq = {}
    for _, entry in ipairs(g.log) do
      if entry[1] == "scissor" then seq[#seq + 1] = entry[2] and "clip" or "none" end
      if entry[1] == "rect" then seq[#seq + 1] = "rect" .. entry[3] end
    end
    t.eq(join(seq), "none,rect5,clip,rect15,clip")
  end)

  t.test("recorder: polygon points, image tint and source are copied when recorded", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    local points = { 0, 0, 10, 0, 5, 5 }
    rec:polygon("fill", points)
    points[1] = 999
    local image = { getDimensions = function() return 64, 64 end }
    local source = { x = 0, y = 0, w = 16, h = 16 }
    rec:image(image, 100, 100, 32, 32, 0.5, 0.5, 0.5, 1, source)
    source.w = 1
    rec:flush()
    for _, entry in ipairs(g.log) do
      if entry[1] == "polygon" then t.eq(entry[4], 0, "the recorded point, not the caller's later edit") end
    end
    t.eq(draws(g), "polygon,draw")
  end)

  t.test("recorder: multi-line text is as tall as its lines; a coloured-text table keeps its place", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    rec:print("one\ntwo\nthree", 0, 0)                -- 48 px tall
    rec:rect("fill", 0, 40, 10, 4)                    -- on the third line
    rec:rect("fill", 300, 0, 10, 4)
    rec:flush()
    t.eq(draws(g), "print one\ntwo\nthree,rect 0,rect 300")
    g = fake_graphics()
    rec = Batch.recorder(g)
    rec:rect("fill", 0, 0, 10, 10)
    rec:print({ { 1, 0, 0, 1 }, "red" }, 500, 500)
    rec:rect("fill", 700, 0, 10, 10)
    rec:flush()
    t.eq(names(g):gsub("color,", ""):gsub("scissor,", ""):gsub(",font$", ""), "rect,font,print,rect")
  end)

  t.test("recorder: discard drops what is pending", function()
    local g = fake_graphics()
    local rec = Batch.recorder(g)
    rec:rect("fill", 0, 0, 10, 10)
    rec:discard()
    t.eq(rec:pending(), 0)
    t.eq(rec:flush(), 0)
    t.eq(draws(g), "")
  end)

  -- -- the LÖVE backend: switch, frames, barriers --------------------------------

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

  t.test("love backend: off by default, every draw goes straight through", function()
    with_love_backend(function(backend, g)
      t.eq(backend.batching_on(), false)
      backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)
      t.eq(draws(g), "rect 0")
      backend.batch_end()
    end)
  end)

  t.test("love backend: on, a frame's draws are held until it ends, then reordered", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.rect("fill", 0, 0, 10, 10)            -- outside a frame: straight through
      t.eq(draws(g), "rect 0")
      g.log = {}
      backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)
      backend.set_font(g.font)
      backend.print("a", 2, 2)
      backend.rect("fill", 100, 0, 10, 10)
      t.eq(draws(g), "", "held")
      backend.batch_end()
      t.eq(draws(g), "rect 0,rect 100,print a")
      t.eq(backend.batch_stats().draws, 3)
    end)
  end)

  t.test("love backend: nested frames flush at each end and record until the last", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.batch_begin(); backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)
      backend.batch_end()
      t.eq(draws(g), "rect 0")
      backend.rect("fill", 20, 0, 10, 10)
      t.eq(draws(g), "rect 0", "the outer frame still records")
      backend.batch_end()
      t.eq(draws(g), "rect 0,rect 20")
      backend.rect("fill", 40, 0, 10, 10)
      t.eq(draws(g), "rect 0,rect 20,rect 40", "no frame open: straight through")
    end)
  end)

  -- Each barrier: a pending draw is submitted before the state change it must not cross.
  local BARRIERS = {
    { "set_blend", function(b) b.set_blend("add") end, "blend" },
    { "set_shader", function(b) b.set_shader({}) end, "shader" },
    { "push_transform", function(b) b.push_transform(10, 10, 2) end, "push" },
    { "pop_transform", function(b) b.push_transform(0, 0); b.pop_transform() end, "pop" },
    { "clear", function(b) b.clear({ 0, 0, 0, 1 }) end, "clear" },
    { "capture", function(b) b.capture("/nonexistent.png") end, "capture" },
    { "flush", function(b) b.flush() end, nil },
  }
  for _, case in ipairs(BARRIERS) do
    t.test("love backend: " .. case[1] .. " is a barrier", function()
      with_love_backend(function(backend, g)
        backend.batching(true)
        backend.batch_begin()
        backend.rect("fill", 0, 0, 10, 10)
        case[2](backend)
        local rect_at, state_at = nil, nil
        for index, entry in ipairs(g.log) do
          if entry[1] == "rect" and not rect_at then rect_at = index end
          if case[3] and entry[1] == case[3] and not state_at then state_at = index end
        end
        t.ok(rect_at, "the pending draw was submitted")
        if case[3] then t.ok(state_at and rect_at < state_at, "before the " .. case[3]) end
        backend.batch_end()
      end)
    end)
  end

  t.test("love backend: a draw after a barrier is not moved before it", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)
      backend.set_blend("add")
      backend.rect("fill", 100, 0, 10, 10)         -- would join the first batch without the barrier
      backend.set_blend("alpha")
      backend.batch_end()
      local seq = {}
      for _, entry in ipairs(g.log) do
        if entry[1] == "rect" then seq[#seq + 1] = "rect" .. entry[3] elseif entry[1] == "blend" then seq[#seq + 1] = entry[2] end
      end
      t.eq(join(seq), "rect0,add,rect100,alpha")
    end)
  end)

  t.test("love backend: a clip is not a barrier; each draw carries its scissor", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.batch_begin()
      backend.push_clip(0, 0, 50, 50)
      backend.rect("fill", 40, 40, 20, 20)         -- across the clip
      backend.pop_clip()
      t.eq(names(g), "", "push and pop set no scissor while recording")
      backend.rect("fill", 200, 0, 10, 10)
      backend.batch_end()
      local seq = {}
      for _, entry in ipairs(g.log) do
        if entry[1] == "scissor" then seq[#seq + 1] = entry[2] and ("clip" .. entry[4]) or "none" end
        if entry[1] == "rect" then seq[#seq + 1] = "rect" .. entry[3] end
      end
      t.eq(join(seq), "clip50,rect40,none,rect200,none")
    end)
  end)

  t.test("love backend: clips pushed and popped with nothing drawn still leave the right scissor", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.batch_begin()
      backend.push_clip(0, 0, 50, 50)
      backend.batch_end()                            -- nothing pending: the scissor is set anyway
      t.eq(g.log[#g.log][1], "scissor"); t.eq(g.log[#g.log][4], 50)
      backend.pop_clip()
    end)
  end)

  t.test("love backend: inside raw nothing is held, so backend and direct draws keep their order", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      local ui = Ui.new({ backend = backend, theme = require("modules.core.theme").build({ backend = backends.stub(), font = false }),
        width = 800, height = 600 })
      ui:begin_frame(0)
      backend.rect("fill", 0, 0, 10, 10)               -- held
      ui:raw(function()
        backend.set_color({ 1, 0, 0, 1 })
        backend.rect("fill", 100, 0, 10, 10)           -- straight through, in order
        g.rectangle("fill", 200, 0, 10, 10)            -- a direct LÖVE draw
      end)
      t.eq(g.color[1], 1, "set_color inside raw reached LÖVE at once")
      backend.rect("fill", 300, 0, 10, 10)             -- held again
      t.eq(draws(g), "rect 0,rect 100,rect 200")
      ui:end_frame()
      t.eq(draws(g), "rect 0,rect 100,rect 200,rect 300")
    end)
  end)

  t.test("love backend: batch_reset throws away a broken frame's draws", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)
      backend.batch_reset()
      backend.flush()
      t.eq(draws(g), "")
      backend.rect("fill", 5, 0, 10, 10)
      t.eq(draws(g), "rect 5", "no frame open after a reset")
    end)
  end)

  t.test("render: a drawlist is drawn after the UI drawn before it (it flushes first)", function()
    with_love_backend(function(backend, g)
      backend.batching(true)
      backend.batch_begin()
      backend.rect("fill", 0, 0, 10, 10)
      local Render = require("modules.core.render")
      local DrawList = require("modules.core.drawlist")
      local list = DrawList.new({ layers = { "ground" } })
      list:rect({ x = 0, y = 0, w = 5, h = 5, layer = "ground" })
      Render.new({ graphics = g }):draw(list)
      t.eq(draws(g), "rect 0,rect 0", "the UI rect, then the world's")
      backend.batch_end()
      local flushed = 0
      Render.new({ graphics = fake_graphics(), flush = function() flushed = flushed + 1 end }):draw(list)
      t.eq(flushed, 1, "opts.flush replaces the default")
    end)
  end)

  -- -- the Ui side of the contract ----------------------------------------------

  local function counting_stub()
    local stub = backends.stub()
    stub.calls = {}
    function stub.flush() stub.calls[#stub.calls + 1] = "flush" end
    function stub.batch_begin() stub.calls[#stub.calls + 1] = "begin" end
    function stub.batch_end() stub.calls[#stub.calls + 1] = "end" end
    return stub
  end

  t.test("ui: a frame begins and ends one batch; layers and raw flush", function()
    local stub = counting_stub()
    local ui = Ui.new({ backend = stub })
    ui:begin_frame(0)
    ui:begin_layer({ id = "menu", rect = { x = 0, y = 0, w = 10, h = 10 } })
    ui:end_layer()
    local got = ui:raw(function(a, b) stub.calls[#stub.calls + 1] = "raw"; return a + b end, 2, 3)
    ui:end_frame()
    t.eq(got, 5, "raw returns what the function returns")
    t.eq(join(stub.calls), "begin,flush,flush,flush,raw,end")
    ui:begin_frame(0); ui:begin_frame(0); ui:end_frame()
    t.eq(join(stub.calls), "begin,flush,flush,flush,raw,end,begin,end", "one begin per open frame")
  end)

  t.test("ui: a backend without batching still works, and raw just draws", function()
    local stub = backends.stub()
    local ui = Ui.new({ backend = stub })
    ui:begin_frame(0)
    local ran = false
    ui:raw(function() ran = true end)
    ui:end_frame()
    t.ok(ran)
  end)
end
