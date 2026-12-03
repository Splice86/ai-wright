local textlayout = require("modules.core.textlayout")
local utf8x = require("modules.core.utf8x")

--- Eight pixels per character, sixteen per line: the stub font's metrics.
local FONT = {
  getWidth = function(_, s) return utf8x.len(s) * 8 end,
  getHeight = function() return 16 end,
}

return function(t)
  t.test("wraps at spaces and keeps the space on the first line", function()
    local lines = textlayout.lines("hello world", FONT, 48)
    t.eq(#lines, 2)
    t.eq(lines[1].from, 0)
    t.eq(lines[2].from, 6)
    t.eq(lines[1].text .. lines[2].text, "hello world")
  end)

  t.test("an explicit newline always starts a line", function()
    local lines = textlayout.lines("ab\ncd", FONT, 400)
    t.eq(#lines, 2)
    t.eq(lines[1].text, "ab")
    t.eq(lines[2].from, 3)
    t.eq(lines[2].text, "cd")
  end)

  t.test("a trailing newline leaves an empty last line", function()
    local lines = textlayout.lines("ab\n", FONT, 400)
    t.eq(#lines, 2)
    t.eq(lines[2].text, "")
    t.eq(lines[2].from, 3)
  end)

  t.test("a word wider than the line breaks at codepoint boundaries", function()
    local lines = textlayout.lines("abcdefghij", FONT, 24)
    t.eq(#lines, 4)
    t.eq(lines[1].text, "abc")
    t.eq(lines[4].text, "j")
  end)

  t.test("offsets are codepoints, not bytes", function()
    local e = utf8x.char(0xE9)
    local content = e .. e .. e .. e
    local lines = textlayout.lines(content, FONT, 16)
    t.eq(#lines, 2)
    t.eq(lines[2].from, 2)
    for _, line in ipairs(lines) do
      t.eq(utf8x.len(line.text), 2)
    end
  end)

  t.test("move keeps a goal column across short lines", function()
    local lines = textlayout.lines("long line\nx\nlong line", FONT, 400)
    local at, goal = textlayout.move(lines, 4, 1)
    t.eq(at, 11, "the short line clamps the column")
    local back = textlayout.move(lines, at, 1, goal)
    t.eq(back, 16, "the goal column is restored on the next line")
  end)

  t.test("bounds find the visual line around a caret", function()
    local lines = textlayout.lines("hello world", FONT, 48)
    local from, to = textlayout.bounds(lines, 7)
    t.eq(from, 6)
    t.eq(to, 11)
  end)
end
