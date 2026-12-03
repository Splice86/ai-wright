local helpers = require("modules.core.spec.helpers")
local text = require("modules.core.text")
local rect = require("modules.core.rect")
local utf8x = require("modules.core.utf8x")

local ALEF, BET, GIMEL = 0x05D0, 0x05D1, 0x05D2
local hebrew = utf8x.char(ALEF) .. utf8x.char(BET) .. utf8x.char(GIMEL)

local FONT = {
  getWidth = function(_, s) return utf8x.len(s) * 8 end,
  getHeight = function() return 16 end,
}

local function reversed_cps(s)
  local out = {}
  for cp in utf8x.codes(s) do table.insert(out, 1, cp) end
  return out
end

return function(t)
  t.test("caret positions are visual for an RTL line", function()
    t.eq(text.caret_x(FONT, hebrew, 0), 24)
    t.eq(text.caret_x(FONT, hebrew, 3), 0)
    t.eq(text.caret_at(FONT, hebrew, 24), 0)
    t.eq(text.caret_at(FONT, hebrew, 0), 3)
  end)

  t.test("a drawn RTL line is emitted right to left", function()
    local s = helpers.screen(function(ui)
      text.draw(ui.backend, hebrew, 0, 0, { font = FONT })
    end)
    s:frame()
    local printed = nil
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" then printed = op.text end
    end
    local out = {}
    for cp in utf8x.codes(printed) do out[#out + 1] = cp end
    t.eq(out[1], GIMEL)
    t.eq(out[3], ALEF)
  end)

  t.test("width is the shaped width, not the logical byte count", function()
    local arabic = utf8x.char(0x0644) .. utf8x.char(0x0627) -- lam + alef ligature
    t.eq(text.width(FONT, arabic), 8)
  end)

  t.test("ellipsize trims a RTL string to the width", function()
    local cut = text.ellipsize(hebrew, FONT, 20)
    t.ok(utf8x.len(cut) <= 3)
    t.contains(cut, "...")
  end)
end
