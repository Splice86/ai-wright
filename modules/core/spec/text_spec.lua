-- text -- the two numbers a widget needs to place one line: how tall a line of prose is, and where a *single*
-- line's ink goes inside a box.
--
-- They are different sums and that is the whole point. `line_height` is the face times 1.38 -- leading, so a
-- wrapped paragraph breathes. `middle` centres the glyph box the backend actually paints, which is
-- `font:getHeight()` tall. Using `line_height` to centre a button label lifts it by
-- `(line_height - getHeight) / 2`, a few pixels in a button, which reads as "the text is not centred".
--
-- Proven against the stub backend, whose font is exact (`char_width` per byte, `line_height` tall), so the
-- expected offsets are arithmetic rather than a tolerance.

local backend = require("modules.core.backend")
local text = require("modules.core.text")

return function(t)
  local font = backend.stub({ char_width = 8, line_height = 16 }).font

  t.test("line height is the face, times leading", function()
    -- 16 * 1.38 = 22.08 -> 22
    t.eq(text.line_height(font), 22)
    t.eq(text.line_height(font, 1), 16, "an explicit factor is honoured")
  end)

  t.test("a single line is centred on its ink, not on its leading", function()
    -- A 26px button: (26 - 16) / 2 = 5, so the glyph box is 5..21.
    local y = text.middle(0, 26, font)
    t.eq(y, 5)
    t.eq(y + font:getHeight(), 21)
  end)

  t.test("centring on the leading is what put the label high", function()
    -- The difference: the `line_height` sum lifts the text by half the leading the backend never paints.
    local correct = text.middle(0, 26, font)
    local wrong = (26 - text.line_height(font)) / 2
    t.ok(wrong < correct, "the old sum sat above the correct one")
    t.eq(correct - wrong, 3, "3px high in a 26px button, which is what the screenshot showed")
  end)

  t.test("middle is an offset from the box, not an absolute", function()
    t.eq(text.middle(100, 26, font), 105, "a box that does not start at zero")
  end)

  t.test("a box exactly the face height has no offset", function()
    t.eq(text.middle(0, font:getHeight(), font), 0)
  end)

  t.test("a box shorter than the face still answers an offset", function()
    -- Clipping is the caller's business; a negative offset is the honest answer and no division by zero.
    t.eq(text.middle(0, 10, font), -3)
  end)

  -- -- shadow and outline: readable over a busy scene --------------------------------------

  local function prints(log)
    local out = {}
    for _, op in ipairs(log) do
      if op.op == "print" then out[#out + 1] = op end
    end
    return out
  end

  t.test("without shadow or outline a line is one print, as it always was", function()
    local stub, log = backend.stub()
    text.draw(stub, "Hold", 10.6, 20.2, { font = stub.font, color = { 1, 1, 1, 1 } })
    local out = prints(log)
    t.eq(#out, 1)
    t.eq(out[1].x, 10)
    t.eq(out[1].decoration, nil)
  end)

  t.test("a shadow is one offset copy under the text, marked as decoration", function()
    local stub, log = backend.stub()
    local advance = text.draw(stub, "Hold", 10, 20, {
      font = stub.font, color = { 0.2, 0.9, 1, 1 }, shadow = { dx = 2, dy = 1, color = { 0, 0, 0, 0.5 } },
    })
    t.eq(advance, 32)
    local out = prints(log)
    t.eq(#out, 2)
    t.eq(out[1].x, 12)
    t.eq(out[1].y, 21)
    t.eq(out[1].decoration, true)
    t.eq(out[1].color[4], 0.5)
    t.eq(out[2].x, 10, "the text itself is last, on top")
    t.eq(out[2].color[1], 0.2)
    t.eq(out[2].decoration, nil)
  end)

  t.test("an outline is eight copies around the text, and fades with it", function()
    local stub, log = backend.stub()
    text.draw(stub, "LZ", 10, 20, { font = stub.font, color = { 1, 1, 1, 0.5 }, outline = { width = 2 } })
    local out = prints(log)
    t.eq(#out, 9)
    local seen = {}
    for index = 1, 8 do
      t.eq(out[index].decoration, true)
      seen[(out[index].x - 10) .. "," .. (out[index].y - 20)] = true
      t.near(out[index].color[4], 0.45, 1e-9, "0.9 outline at half the text's alpha")
    end
    t.ok(seen["-2,-2"] and seen["2,2"] and seen["0,-2"] and seen["2,0"], "the ring is at the width")
    t.eq(out[9].x, 10)
  end)

  t.test("shadow = true uses the defaults, and alignment applies to every copy", function()
    local stub, log = backend.stub()
    text.draw(stub, "ab", 0, 0, { font = stub.font, shadow = true, align = "right", width = 100 })
    local out = prints(log)
    t.eq(out[1].x, 85)
    t.eq(out[1].y, 1)
    t.eq(out[2].x, 84)
  end)

  t.test("a paragraph passes the decoration to each line", function()
    local stub, log = backend.stub()
    text.paragraph(stub, "one two three", 0, 0, 40, { font = stub.font, shadow = true })
    local out = prints(log)
    t.eq(#out, 6, "three lines, each a shadow and the text")
  end)

  t.test("the label widget takes shadow and outline", function()
    local helpers = require("modules.core.spec.helpers")
    local widgets = require("modules.core.widgets")
    local rect = require("modules.core.rect")
    local s = helpers.screen(function(ui)
      widgets.label(ui, { rect = rect.new(10, 10, 200, 20), text = "Alpha", shadow = true })
      widgets.label(ui, { rect = rect.new(10, 40, 200, 20), text = "Bravo", outline = true, clip = false })
      widgets.label(ui, { rect = rect.new(10, 70, 200, 60), text = "Charlie", wrap = true, shadow = true })
      widgets.label(ui, { rect = rect.new(10, 140, 200, 20), text = "Delta" })
    end)
    s:frame()
    local counts = {}
    for _, op in ipairs(prints(s.backend.log)) do counts[op.text] = (counts[op.text] or 0) + 1 end
    t.eq(counts.Alpha, 2)
    t.eq(counts.Bravo, 9)
    t.eq(counts.Charlie, 2)
    t.eq(counts.Delta, 1, "a plain label is unchanged")
  end)
  -- A host font is userdata; a proxy with a metatable stands in for one and counts its measurements.
  local function host_font(char_width)
    local calls = { width = 0, height = 0 }
    local face = newproxy(true)
    local methods = {
      getWidth = function(_, s) calls.width = calls.width + 1; return #s * char_width end,
      getHeight = function() calls.height = calls.height + 1; return 16 end,
    }
    getmetatable(face).__index = methods
    return face, calls
  end

  t.test("a host font's widths, ellipses and height are measured once", function()
    local face, calls = host_font(8)
    t.eq(text.width(face, "Hello"), 40)
    t.eq(text.width(face, "Hello"), 40)
    t.eq(calls.width, 1, "the second width is remembered")
    local cut = text.ellipsize("A long label", face, 50)
    local measured = calls.width
    t.eq(text.ellipsize("A long label", face, 50), cut)
    t.eq(calls.width, measured, "the same cut is not searched again")
    t.ok(text.ellipsize("A long label", face, 200) == "A long label", "another width is its own entry")
    t.eq(text.line_height(face), 22)
    t.eq(text.middle(0, 26, face), 5)
    t.eq(calls.height, 1, "the height is asked once")
  end)

  t.test("the caches stay correct past their limit", function()
    local face, calls = host_font(8)
    for index = 1, 20000 do text.width(face, "w" .. index) end
    t.eq(text.width(face, "w19999"), 48, "recent entries are kept")
    t.eq(text.width(face, "w1"), 16, "an evicted entry is measured again, with the same answer")
    t.ok(calls.width > 20000)
    for index = 1, 20000 do t.eq(text.ellipsize("w" .. index, face, 100), "w" .. index) end
  end)

  t.test("a table font is asked every time, as before", function()
    local stub = backend.stub({ char_width = 8, line_height = 16 }).font
    local counted, asked = setmetatable({}, { __index = stub }), 0
    function counted:getWidth(s) asked = asked + 1; return stub:getWidth(s) end
    text.width(counted, "abc")
    text.width(counted, "abc")
    t.eq(asked, 2)
  end)

  t.test("wrapped lines are the same table on every call", function()
    local stub = backend.stub({ char_width = 8, line_height = 16 }).font
    local lines = text.wrap("one two three four", stub, 64)
    t.ok(text.wrap("one two three four", stub, 64) == lines)
    t.ok(text.wrap("one two three four", stub, 128) ~= lines, "per width")
  end)
end
