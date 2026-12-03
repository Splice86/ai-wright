local backend = require("modules.core.backend")

return function(t)
  t.test("the headless backend satisfies the contract", function()
    local stub = backend.stub()
    local ok, err = pcall(backend.check, stub)
    t.ok(ok, tostring(err))
  end)

  t.test("the LOVE backend satisfies the contract", function()
    local loaded, love_backend = pcall(require, "modules.core.backend.love")
    t.ok(loaded, tostring(love_backend))
    local ok, err = pcall(backend.check, love_backend)
    t.ok(ok, tostring(err))
  end)

  t.test("a missing function is named, not guessed", function()
    local stub = backend.stub()
    stub.push_clip = nil
    local ok, err = pcall(backend.check, stub)
    t.ok(not ok)
    t.contains(tostring(err), "push_clip")
  end)

  t.test("the stub font measures in characters", function()
    local stub = backend.stub({ char_width = 7, line_height = 15 })
    local font = stub.new_font(14)
    t.eq(font:getWidth("abcd"), 28)
    t.eq(font:getHeight(), 15)
  end)

  -- Thai and Devanagari need a candidate face that covers them (on stock Windows too), and a
  -- fallback file must not be re-read for every size.
  t.test("the theme builds fallbacks through load_font_file and covers Windows' Indic and Thai faces", function()
    local theme = require("modules.core.theme")
    local stub = backend.stub()
    local present = {
      ["C:/Windows/Fonts/segoeui.ttf"] = true,
      ["C:/Windows/Fonts/Nirmala.ttc"] = true,
      ["C:/Windows/Fonts/LeelawUI.ttf"] = true,
    }
    local function face(path, size)
      return { path = path, size = size,
        setFallbacks = function(self, ...) self.fallbacks = { ... } end }
    end
    stub.load_font = function() return nil end   -- nothing in the sandbox
    stub.load_font_file = function(path, size) return present[path] and face(path, size) or nil end
    stub.file_bytes = function() error("read through load_font_file, not once per size") end

    local built = theme.build({ backend = stub })
    local body = built.font.body
    t.eq(body.path, "C:/Windows/Fonts/segoeui.ttf")
    local names = {}
    for _, fallback in ipairs(body.fallbacks or {}) do
      names[#names + 1] = fallback.path
      t.eq(fallback.size, body.size, "a fallback is loaded at its face's size")
    end
    t.contains(table.concat(names, " "), "Nirmala.ttc", "Devanagari")
    t.contains(table.concat(names, " "), "LeelawUI.ttf", "Thai")
  end)

  -- -- the optional drawing: line width, image regions, blend, shader, transform ----------

  local function last(log, op)
    for index = #log, 1, -1 do
      if log[index].op == op then return log[index] end
    end
  end

  t.test("an outline width is an optional last argument, and absent means a hairline", function()
    local stub, log = backend.stub()
    stub.line(0, 0, 10, 0)
    t.eq(last(log, "line").width, nil, "no width: the call it always was")
    stub.line(0, 0, 10, 0, 3)
    stub.rect("line", 0, 0, 10, 10, 2, 2)
    stub.circle("line", 5, 5, 4, 1.5)
    stub.polygon("line", { 0, 0, 4, 0, 4, 4 }, 2.5)
    t.eq(log[2].width, 3)
    t.eq(log[3].width, 2)
    t.eq(log[4].width, 1.5)
    t.eq(log[5].width, 2.5)
  end)

  t.test("a backend written before the optional functions still installs", function()
    local stub = backend.stub()
    for _, name in ipairs({ "set_blend", "set_shader", "push_transform", "pop_transform" }) do stub[name] = nil end
    local ok, err = pcall(backend.check, stub)
    t.ok(ok, tostring(err))
  end)

  t.test("an image can be drawn from a source rect, with a tint", function()
    local stub, log = backend.stub()
    local sheet = stub.new_image("sheet.png")
    stub.draw_image(sheet, 10, 20, 32, 32, { 1, 0, 0, 1 }, { x = 16, y = 0, w = 16, h = 16 })
    local op = last(log, "image")
    t.eq(op.source.x, 16)
    t.eq(op.source.w, 16)
    t.eq(op.tint[1], 1)
    t.eq(op.w, 32)
  end)

  t.test("blend modes are named; an unknown one fails loudly", function()
    local stub, log = backend.stub()
    stub.set_blend("add")
    t.eq(stub.blend, "add")
    stub.set_blend("multiply")
    stub.set_blend(nil)
    t.eq(stub.blend, "alpha", "nil is the default")
    t.eq(last(log, "blend").mode, "alpha")
    local ok, err = pcall(stub.set_blend, "screen")
    t.ok(not ok)
    t.contains(tostring(err), "screen")
  end)

  t.test("a shader handle is set and cleared", function()
    local stub, log = backend.stub()
    local glow = { name = "glow" }
    stub.set_shader(glow)
    t.eq(stub.shader, glow)
    stub.set_shader(nil)
    t.eq(stub.shader, nil)
    t.eq(#log, 2)
  end)

  t.test("transforms nest: translate, then rotate, then scale", function()
    local stub = backend.stub()
    stub.push_transform(100, 50, 2)
    local x, y = stub.transform_point(10, 10)
    t.eq(x, 120)
    t.eq(y, 70)
    stub.push_transform(5, 0, 1, 1, math.pi / 2)
    x, y = stub.transform_point(10, 0)
    t.near(x, 110, 1e-9, "(5,0) then a quarter turn: (10,0) -> (5,10) -> x 100 + 2*5")
    t.near(y, 70, 1e-9)
    stub.pop_transform()
    stub.pop_transform()
    x, y = stub.transform_point(10, 10)
    t.eq(x, 10)
    t.eq(y, 10)
    t.ok(not pcall(stub.pop_transform), "a pop without a push is a bug, said at once")
  end)

  t.test("a clip inside a transform is the transformed rect, and nested clips intersect", function()
    local stub, log = backend.stub()
    stub.push_clip(0, 0, 300, 200)
    stub.push_transform(100, 50, 2)
    stub.push_clip(0, 0, 50, 50)
    local screen = last(log, "clip").screen
    t.eq(screen.x, 100)
    t.eq(screen.y, 50)
    t.eq(screen.w, 100)
    t.eq(screen.h, 100)
    stub.push_clip(40, 40, 100, 100)
    screen = stub.clip()
    t.eq(screen.x, 180, "the inner clip starts at its own transformed corner")
    t.eq(screen.w, 20, "and stops at the outer clip (200)")
    t.eq(screen.y, 130)
    t.eq(screen.h, 20)
    stub.pop_clip()
    stub.pop_clip()
    stub.pop_transform()
    t.eq(stub.clip().w, 300, "popping restores the outer clip")
    stub.pop_clip()
    t.eq(stub.clip(), nil)
  end)

  t.test("a rotated clip is the screen box around the turned rect", function()
    local stub = backend.stub()
    stub.push_transform(0, 0, 1, 1, math.pi / 4)
    stub.push_clip(0, 0, 10, 10)
    local screen = stub.clip()
    local half = 10 / math.sqrt(2)
    t.near(screen.x, -half, 1e-9)
    t.near(screen.w, 2 * half, 1e-9)
    t.near(screen.y, 0, 1e-9)
    t.near(screen.h, 2 * half, 1e-9)
  end)

  t.test("a dashed polyline keeps its pattern across corners", function()
    local stub, log = backend.stub()
    -- 10 along x, then 10 down: dash 4, gap 2 -> 0-4, 6-10 | 2-6 on the second leg (12-16), 8-10 (18-20).
    backend.dashed(stub, { 0, 0, 10, 0, 10, 10 }, { dash = 4, gap = 2, width = 2 })
    local lines = {}
    for _, op in ipairs(log) do
      if op.op == "line" then lines[#lines + 1] = op end
    end
    t.eq(#lines, 4)
    t.eq(lines[1].x2, 4)
    t.eq(lines[2].x1, 6)
    t.eq(lines[2].x2, 10)
    t.eq(lines[3].y1, 2)
    t.eq(lines[3].y2, 6)
    t.eq(lines[4].y1, 8)
    t.eq(lines[4].y2, 10)
    t.eq(lines[1].width, 2)
    stub.clear_log()
    backend.dashed(stub, { 0, 0, 10, 0, 10, 10, 0, 10 }, { dash = 5, gap = 5, closed = true })
    local count = 0
    for _, op in ipairs(log) do if op.op == "line" then count = count + 1 end end
    t.eq(count, 4, "a closed 40px square at a 10px period is four dashes")
    stub.clear_log()
    backend.dashed(stub, { 0, 0, 10, 0 }, { dash = 4, gap = 2, phase = 3 })
    t.eq(log[1].x2, 1, "the phase starts the path 3 into the pattern")
  end)

  -- The LÖVE backend's arithmetic, against a recording love.graphics: specs run without a GPU.
  t.test("the LOVE backend clips in screen space and restores the line width", function()
    local love_backend = require("modules.core.backend.love")
    local saved = love.graphics
    local calls, width, tx, ty, scale = {}, 1, 0, 0, 1
    love.graphics = {
      transformPoint = function(x, y) return x * scale + tx, y * scale + ty end,
      setScissor = function(...) calls[#calls + 1] = { "scissor", ... } end,
      getLineWidth = function() return width end,
      setLineWidth = function(w) width = w calls[#calls + 1] = { "width", w } end,
      line = function() calls[#calls + 1] = { "line", width } end,
      setBlendMode = function(mode, alpha) calls[#calls + 1] = { "blend", mode, alpha } end,
    }
    local ok, err = pcall(function()
      love_backend.push_clip(0, 0, 300, 200)
      tx, ty, scale = 100, 50, 2
      love_backend.push_clip(0, 0, 50, 50)
      local scissor = calls[#calls]
      t.eq(scissor[2], 100)
      t.eq(scissor[3], 50)
      t.eq(scissor[4], 100)
      t.eq(scissor[5], 100)
      love_backend.push_clip(40, 40, 100, 100)
      scissor = calls[#calls]
      t.eq(scissor[2], 180)
      t.eq(scissor[4], 20, "intersected with the outer clip in screen space")
      love_backend.pop_clip()
      t.eq(calls[#calls][4], 100)
      love_backend.pop_clip()
      love_backend.pop_clip()
      t.eq(#calls[#calls], 1, "no clip left: setScissor()")

      calls = {}
      love_backend.line(0, 0, 1, 1)
      t.eq(#calls, 1, "no width: no line-width calls")
      love_backend.line(0, 0, 1, 1, 3)
      t.eq(calls[3][1], "line")
      t.eq(calls[3][2], 3, "drawn at the width")
      t.eq(width, 1, "and put back")
      love_backend.set_blend("multiply")
      t.eq(calls[#calls][3], "premultiplied")
      t.ok(not pcall(love_backend.set_blend, "glow"))
    end)
    love.graphics = saved
    t.ok(ok, tostring(err))
  end)
end
