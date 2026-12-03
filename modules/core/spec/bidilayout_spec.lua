local bidilayout = require("modules.core.bidilayout")
local utf8x = require("modules.core.utf8x")

--- Eight pixels per codepoint, so every expected x is arithmetic rather than a font guess.
local FONT = {
  getWidth = function(_, s) return utf8x.len(s) * 8 end,
  getHeight = function() return 16 end,
}

local function chars(...)
  local out = {}
  for _, cp in ipairs({ ... }) do out[#out + 1] = utf8x.char(cp) end
  return table.concat(out)
end

local ALEF, BET, GIMEL = 0x05D0, 0x05D1, 0x05D2
local hebrew = chars(ALEF, BET, GIMEL)

return function(t)
  t.test("brackets mirror in an RTL run", function()
    local line = bidilayout.line("(" .. hebrew .. ")", FONT)
    t.eq(line.base, "rtl")
    t.eq(line.segments[1].display, "(" .. utf8x.char(0x5D2) .. utf8x.char(0x5D1)
      .. utf8x.char(0x5D0) .. ")")
  end)

  t.test("a pure RTL line is one segment, displayed right to left", function()
    local layout = bidilayout.line(hebrew, FONT)
    t.eq(layout.base, "rtl")
    t.eq(#layout.segments, 1)
    t.eq(layout.width, 24)
    local out = {}
    for cp in utf8x.codes(layout.segments[1].display) do out[#out + 1] = cp end
    t.eq(out[1], GIMEL)
    t.eq(out[3], ALEF)
  end)

  t.test("a logical caret maps to the RTL line's right edge", function()
    local layout = bidilayout.line(hebrew, FONT)
    t.eq(bidilayout.caret_x(layout, FONT, 0), 24)
    t.eq(bidilayout.caret_x(layout, FONT, 3), 0)
    t.eq(bidilayout.caret_at(layout, FONT, 24), 0)
    t.eq(bidilayout.caret_at(layout, FONT, 0), 3)
  end)

  t.test("Latin and RTL runs keep their base order in an LTR paragraph", function()
    local content = "abc " .. hebrew
    local layout = bidilayout.line(content, FONT)
    t.eq(layout.base, "ltr")
    t.eq(#layout.segments, 2)
    t.eq(layout.segments[1].rtl, false)
    t.eq(layout.segments[2].rtl, true)
    t.eq(layout.width, 7 * 8)
    t.eq(layout.segments[2].x, 4 * 8)
  end)

  t.test("caret round-trips across a mixed line", function()
    local layout = bidilayout.line("abc " .. hebrew, FONT)
    for caret = 0, 7 do
      local x = bidilayout.caret_x(layout, FONT, caret)
      t.eq(bidilayout.caret_at(layout, FONT, x), caret,
        "caret " .. caret .. " at x " .. x)
    end
  end)

  t.test("an RTL paragraph reverses run order but not Latin inside a run", function()
    local layout = bidilayout.line(hebrew .. " abc", FONT)
    t.eq(layout.base, "rtl")
    t.eq(#layout.segments, 2)
    t.eq(layout.segments[1].rtl, false, "the Latin run is drawn first (leftmost)")
    t.eq(layout.segments[2].rtl, true)
  end)

  t.test("Arabic is shaped before it is reversed", function()
    -- lam + alef ligature, displayed as one glyph
    local arabic = chars(0x0644, 0x0627)
    local layout = bidilayout.line(arabic, FONT)
    t.eq(#layout.segments, 1)
    t.eq(utf8x.len(layout.segments[1].display), 1)
    t.eq(layout.segments[1].display, utf8x.char(0xFEFB))
  end)
end
