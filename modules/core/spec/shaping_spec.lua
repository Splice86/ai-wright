local shaping = require("modules.core.shaping")
local utf8x = require("modules.core.utf8x")

local function cps(text)
  local out = {}
  for cp in utf8x.codes(text) do out[#out + 1] = cp end
  return out
end

local function chars(...)
  local out = {}
  for _, cp in ipairs({ ... }) do out[#out + 1] = utf8x.char(cp) end
  return table.concat(out)
end

return function(t)
  t.test("Arabic letters take initial, medial and final forms", function()
    -- seen + lam + alef + meem: seen initial, lam-alef final ligature, meem isolated
    local shaped = shaping.shape(chars(0x0633, 0x0644, 0x0627, 0x0645))
    local out = cps(shaped)
    t.eq(out[1], 0xFEB3)
    t.eq(out[2], 0xFEFC)
    t.eq(out[3], 0xFEE1)
  end)

  t.test("lam-alef at the start is the isolated ligature", function()
    local out = cps(shaping.shape(chars(0x0644, 0x0627)))
    t.eq(#out, 1)
    t.eq(out[1], 0xFEFB)
  end)

  t.test("a right-joining letter has no initial form", function()
    -- alef + lam + alef: alef isolated, lam initial, final alef
    local out = cps(shaping.shape(chars(0x0627, 0x0644, 0x0627)))
    t.eq(out[1], 0xFE8D)
    t.eq(out[2], 0xFEFB)
  end)

  t.test("Persian letters are shaped too", function()
    local out = cps(shaping.shape(chars(0x067E, 0x067E)))
    t.eq(out[1], 0xFB58)
    t.eq(out[2], 0xFB57)
  end)

  t.test("the map points every glyph at its input codepoint", function()
    local shaped, map = shaping.shape(chars(0x0628, 0x0628, 0x0628))
    t.eq(utf8x.len(shaped), 3)
    t.eq(map[1], 0)
    t.eq(map[2], 1)
    t.eq(map[3], 2)
    local _, ligature_map = shaping.shape(chars(0x0644, 0x0627))
    t.eq(#ligature_map, 1)
    t.eq(ligature_map[1], 0)
  end)

  t.test("Latin text is untouched", function()
    t.eq(shaping.shape("hello"), "hello")
    t.ok(not shaping.present("hello"))
    t.ok(shaping.present(chars(0x0645)))
  end)
end
