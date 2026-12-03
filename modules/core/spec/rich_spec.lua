-- Rich text. The interesting cases are the ones a per-span wrapper gets wrong: a word that
-- wraps across a style change, a word that cannot fit at all, and a link that wraps.

local backend = require("modules.core.backend")
local helpers = require("modules.core.spec.helpers")
local rect = require("modules.core.rect")
local rich = require("modules.core.rich")
local utf8x = require("modules.core.utf8x")

local RED = { 1, 0, 0, 1 }
local BLUE = { 0, 0, 1, 1 }

--- StubFont is 8px per byte and 16px tall, so line height is 22 and every number below is
-- arithmetic a reader can check: 10 characters is 80px.
local function font()
  return backend.stub({ char_width = 8, line_height = 16 }).font
end

local function joined(line)
  local bits = {}
  for _, segment in ipairs(line.segments) do bits[#bits + 1] = segment.text end
  return table.concat(bits)
end

local function segment_with(line, needle)
  for _, segment in ipairs(line.segments) do
    if segment.text:find(needle, 1, true) then return segment end
  end
  return nil
end

return function(t)
  t.test("two spans share a line and keep their own style", function()
    local layout = rich.layout({
      { text = "hello ", color = RED },
      { text = "world", color = BLUE, underline = true, link = "docs" },
    }, 200, { font = font() })
    t.eq(#layout.lines, 1)
    t.eq(joined(layout.lines[1]), "hello world")
    local hello = segment_with(layout.lines[1], "hello")
    local world = segment_with(layout.lines[1], "world")
    t.eq(hello.color, RED)
    t.eq(hello.x, 0)
    t.eq(hello.w, 40)
    t.eq(world.color, BLUE)
    t.eq(world.x, 48)
    t.eq(world.w, 40)
    t.eq(world.underline, true)
    t.eq(world.link, "docs")
    t.eq(layout.height, 22)
  end)

  t.test("greedy wrap breaks inside one span between words", function()
    local layout = rich.layout({ { text = "aaaa bbbb cccc" } }, 80, { font = font() })
    t.eq(#layout.lines, 2)
    t.eq(joined(layout.lines[1]), "aaaa bbbb")
    t.eq(joined(layout.lines[2]), "cccc")
    t.eq(layout.lines[1].y, 0)
    t.eq(layout.lines[2].y, 22)
    t.eq(layout.height, 44)
  end)

  t.test("wrapping across spans breaks between them and keeps both styles", function()
    local layout = rich.layout({
      { text = "alpha ", color = RED },
      { text = "beta", color = BLUE },
    }, 72, { font = font() })
    t.eq(#layout.lines, 2)
    -- The trailing space is dropped at the line end, so the line reads "alpha" and not "alpha ".
    t.eq(joined(layout.lines[1]), "alpha")
    t.eq(joined(layout.lines[2]), "beta")
    t.eq(segment_with(layout.lines[1], "alpha").color, RED)
    t.eq(segment_with(layout.lines[2], "beta").color, BLUE)
    t.eq(segment_with(layout.lines[1], "alpha").x, 0)
    t.eq(segment_with(layout.lines[2], "beta").x, 0)
  end)

  t.test("an explicit newline starts a new line, blank lines included", function()
    local layout = rich.layout({ { text = "one\ntwo" } }, 200, { font = font() })
    t.eq(#layout.lines, 2)
    t.eq(joined(layout.lines[1]), "one")
    t.eq(joined(layout.lines[2]), "two")

    local spaced = rich.layout({ { text = "one\n\ntwo" } }, 200, { font = font() })
    t.eq(#spaced.lines, 3)
    t.eq(#spaced.lines[2].segments, 0)
    t.eq(spaced.height, 66)
  end)

  t.test("a word too long for the line breaks by codepoint, never mid-sequence", function()
    -- 世 is three bytes, so the stub measures it as 24px. Six of them cannot fit in 60px.
    local glyph = utf8x.char(0x4E16)
    local word = glyph:rep(6)
    local layout = rich.layout({ { text = word } }, 60, { font = font() })
    t.eq(#layout.lines, 3)
    local rebuilt = {}
    for index, line in ipairs(layout.lines) do
      t.eq(#line.segments, 1)
      local piece = line.segments[1].text
      t.eq(utf8x.len(piece), 2, "each line holds two codepoints")
      t.eq(#piece, 6, "two three-byte sequences, not two and a half")
      t.eq(line.segments[1].w, 48)
      t.eq(line.segments[1].x, 0)
      rebuilt[index] = piece
    end
    t.eq(table.concat(rebuilt), word, "the pieces rejoin into the original word")
  end)

  t.test("measure is lines times line_height", function()
    local spans = { { text = "alpha " }, { text = "beta" } }
    local height, lines = rich.measure(spans, 72, { font = font() })
    t.eq(#lines, 2)
    t.eq(height, #lines * 22)
    t.eq(height, 44)
  end)

  t.test("empty and nil span lists are one empty line", function()
    for _, spans in ipairs({ {}, nil }) do
      local layout = rich.layout(spans, 100, { font = font() })
      t.eq(#layout.lines, 1)
      t.eq(#layout.lines[1].segments, 0)
      t.eq(layout.height, 22)
      local height = rich.measure(spans, 100, { font = font() })
      t.eq(height, 22)
    end
  end)

  t.test("the tallest face on a line sets that line's height", function()
    local stub = backend.stub({ char_width = 8, line_height = 16 })
    local big = stub.new_font(20) -- line_height 22, so leading is 30
    local layout = rich.layout({
      { text = "small " },
      { text = "big", font = big },
    }, 400, { font = stub.font })
    t.eq(#layout.lines, 1)
    t.eq(layout.lines[1].height, 30)
    t.eq(layout.height, 30)
    t.eq(segment_with(layout.lines[1], "big").font, big)
    t.eq(segment_with(layout.lines[1], "small").x, 0)
    t.eq(segment_with(layout.lines[1], "big").x, 48)
  end)

  t.test("draw puts each segment at its own x/y, font and underline", function()
    local stub, log = backend.stub({ char_width = 8, line_height = 16 })
    local layout = rich.layout({
      { text = "hi", color = RED, underline = true },
      { text = " there", color = BLUE },
    }, 200, { font = stub.font })
    rich.draw({ backend = stub }, layout, 10, 20)

    local prints, rules = 0, 0
    for _, op in ipairs(log) do
      if op.op == "print" then
        prints = prints + 1
        t.eq(op.font, stub.font)
        t.eq(op.y, 20)
      elseif op.op == "line" then
        rules = rules + 1
        t.eq(op.y1, op.y2, "the underline is horizontal")
        t.eq(op.y1, 20 + stub.font:getHeight() - 1)
        t.eq(op.x1, 10)
        t.eq(op.x2, 26)
      end
    end
    -- "hi", the leading space of the second span, and "there".
    t.eq(prints, 3)
    t.eq(rules, 1, "only the underlined segment gets a rule")
  end)

  t.test("the widget registers a text zone and a zone per link, and returns the click", function()
    local program = { clicked = nil, fired = {}, height = nil }
    local s = helpers.screen(function(ui, a)
      local clicked, height = rich.widget(ui, {
        id = "note",
        rect = rect.new(20, 30, 200, 100),
        spans = { { text = "see " }, { text = "docs", color = BLUE, link = "docs" } },
        on_link = function(link) a.fired[#a.fired + 1] = link end,
      })
      a.clicked = clicked
      a.height = height
    end, { program = program })

    s:frame()
    t.eq(program.height, 22)
    local zone = s:zone("note")
    t.eq(zone.role, "text")
    t.eq(zone.label, "see docs")

    local link = s:zone("note:link:1")
    t.ok(link, "expected a link zone")
    t.eq(link.role, "link")
    t.eq(link.label, "docs")
    t.eq(link.cursor, "hand")
    t.eq(link.rect.x, 52)
    t.eq(link.rect.y, 30)
    t.eq(link.rect.w, 32)

    s:click("note:link:1")
    t.eq(program.clicked, "docs")
    t.eq(#program.fired, 1)
    t.eq(program.fired[1], "docs")
  end)

  t.test("clicking the paragraph, not a link, reports nothing", function()
    local program = { clicked = "stale", fired = 0 }
    local s = helpers.screen(function(ui, a)
      local clicked = rich.widget(ui, {
        id = "note",
        rect = rect.new(20, 30, 200, 100),
        spans = { { text = "see ", link = nil }, { text = "docs", link = "docs" } },
        on_link = function() a.fired = a.fired + 1 end,
      })
      a.clicked = clicked
    end, { program = program })
    s:frame()
    t.eq(s:zone("note").role, "text")
    -- The note rect centre is below the single line of text, so this is a body click.
    s:click("note")
    t.eq(program.clicked, nil)
    t.eq(program.fired, 0)
  end)

  t.test("a link that wraps gets one zone per line, both the same link", function()
    local program = { clicked = nil }
    local s = helpers.screen(function(ui, a)
      local clicked = rich.widget(ui, {
        id = "note",
        rect = rect.new(10, 10, 80, 100),
        spans = { { text = "aaaaaaaaaa bbbbbbbbbb", link = "long" } },
      })
      a.clicked = clicked
    end, { program = program })
    s:frame()
    t.ok(s:zone("note:link:1"), "first line zone")
    t.ok(s:zone("note:link:1:2"), "second line zone keeps the logical link's index")
    t.eq(s:zone("note:link:1").rect.y, 10)
    t.eq(s:zone("note:link:1:2").rect.y, 32)
    s:click("note:link:1:2")
    t.eq(program.clicked, "long")
  end)

  t.test("the widget clips to its rect", function()
    local s = helpers.screen(function(ui)
      rich.widget(ui, {
        id = "note",
        rect = rect.new(10, 12, 50, 20),
        spans = { { text = "a b c d e f g h" } },
      })
    end)
    s:frame()
    s.backend.clear_log()
    s:frame()
    local saw_clip, saw_unclip, prints = false, false, 0
    for _, op in ipairs(s.backend.log) do
      if op.op == "clip" then
        saw_clip = true
        t.eq(op.x, 10)
        t.eq(op.y, 12)
        t.eq(op.w, 50)
        t.eq(op.h, 20)
      elseif op.op == "unclip" then
        saw_unclip = true
      elseif op.op == "print" then
        prints = prints + 1
      end
    end
    t.ok(saw_clip, "expected a clip")
    t.ok(saw_unclip, "expected the clip to be released")
    t.ok(prints > 0, "expected the text to be drawn")
  end)

  t.test("a link is one target per line, at least the theme's minimum, and targets do not overlap", function()
    local program = {}
    local s = helpers.screen(function(ui, a)
      a.clicked = rich.widget(ui, {
        id = "note", rect = rect.new(10, 10, 400, 100),
        spans = { { text = "see " }, { text = "this is a link", link = "one" }, { text = " and " },
          { text = "b", link = "two" } },
      })
    end, { program = program })
    s:frame()
    local minimum = s.ui.theme.min_target
    local one = s:zone("note:link:1")
    t.eq(one.label, "this is a link", "the words and the spaces between them are one target")
    t.ok(not s:zone("note:link:1:2"), "one line, one zone")
    t.eq(one.rect.w, 14 * 8)
    t.ok(one.rect.h >= minimum, "tall enough: " .. one.rect.h)
    local two = s:zone("note:link:2")
    t.ok(two.rect.w >= minimum and two.rect.h >= minimum, "a one-letter link grows: " .. two.rect.w .. "x" .. two.rect.h)
    t.ok(not rect.overlaps(one.rect, two.rect), "the grown targets do not overlap")
    s:click("note:link:2")
    t.eq(program.clicked, "two")
  end)
end
