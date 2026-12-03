local bidi = require("modules.core.bidi")
local utf8x = require("modules.core.utf8x")

--- `codes` + `char` round-trip: a run that starts or ends mid-character would fail this,
--- because a stray lead byte re-encodes as two bytes.
local function valid_utf8(s)
  local rebuilt = {}
  for cp in utf8x.codes(s) do rebuilt[#rebuilt + 1] = utf8x.char(cp) end
  return table.concat(rebuilt) == s
end

local function texts(runs)
  local out = {}
  for index, run in ipairs(runs) do out[index] = run.text end
  return out
end

local function shape(runs)
  local out = {}
  for index, run in ipairs(runs) do out[index] = (run.rtl and "rtl:" or "ltr:") .. run.text end
  return table.concat(out, "|")
end

return function(t)
  t.test("a paired LTR bracket group stays LTR inside an RTL sentence", function()
    local text = "(" .. utf8x.char(0x5E9) .. utf8x.char(0x5DC) .. utf8x.char(0x5D5)
      .. utf8x.char(0x5DD) .. ") [abc] {123}"
    local found = false
    for _, run in ipairs(bidi.runs(text)) do
      if run.text == "[abc] {123}" then
        found = true
        t.eq(run.rtl, false)
      end
    end
    t.ok(found, "the Latin bracket group is its own LTR run")
  end)

  local alef = utf8x.char(0x05D0)
  local bet = utf8x.char(0x05D1)
  local gimel = utf8x.char(0x05D2)
  local dalet = utf8x.char(0x05D3)

  local arabic_lam = utf8x.char(0x0644)
  local arabic_meem = utf8x.char(0x0645)
  local arabic_one = utf8x.char(0x0661)
  local arabic_two = utf8x.char(0x0662)
  local arabic_presentation = utf8x.char(0xFB8A) -- presentation form of a letter

  local e_acute = utf8x.char(0xE9)
  local cjk = utf8x.char(0x65E5)
  local cyrillic = utf8x.char(0x0416)

  local shalom = alef .. bet .. gimel .. dalet     -- "abgd", four letters, eight bytes
  local salaam = arabic_lam .. arabic_meem

  t.test("pure English is a single LTR run", function()
    local runs = bidi.runs("hello world")
    t.eq(#runs, 1)
    t.eq(runs[1].text, "hello world")
    t.eq(runs[1].rtl, false)
  end)

  t.test("pure Hebrew is a single RTL run", function()
    local runs = bidi.runs(shalom)
    t.eq(#runs, 1)
    t.eq(runs[1].text, shalom)
    t.eq(runs[1].rtl, true)
    t.eq(utf8x.len(runs[1].text), 4, "the run holds four codepoints, not eight bytes")
  end)

  t.test("mixed text keeps the trailing space on the Latin run", function()
    local runs = bidi.runs("abc " .. shalom)
    t.eq(#runs, 2)
    t.eq(shape(runs), "ltr:abc |rtl:" .. shalom)
  end)

  t.test("the first strong character sets the base direction", function()
    t.eq(bidi.base_direction("123 " .. shalom), "rtl", "digits are not strong")
    t.eq(bidi.base_direction(shalom .. " 123"), "rtl")
    t.eq(bidi.base_direction("123 456"), "ltr", "no strong character at all falls back to LTR")
    t.eq(bidi.base_direction(""), "ltr")
    t.eq(bidi.base_direction("abc " .. shalom), "ltr")
  end)

  t.test("is_rtl reports any strong RTL character", function()
    t.eq(bidi.is_rtl(shalom), true)
    t.eq(bidi.is_rtl(salaam), true)
    t.eq(bidi.is_rtl(arabic_presentation), true, "presentation forms are RTL too")
    t.eq(bidi.is_rtl("abc 123"), false)
    t.eq(bidi.is_rtl(""), false)
    t.eq(bidi.is_rtl(cjk .. cyrillic), false)
  end)

  t.test("digits inside Hebrew stay LTR", function()
    local runs = bidi.runs(shalom .. " 12 " .. gimel .. dalet)
    t.eq(#runs, 3)
    t.eq(shape(runs), "rtl:" .. shalom .. " |ltr:12 |rtl:" .. gimel .. dalet)
  end)

  t.test("Arabic-Indic digits are weak LTR as well", function()
    local runs = bidi.runs(salaam .. " " .. arabic_one .. arabic_two)
    t.eq(#runs, 2)
    t.eq(runs[2].rtl, false)
    t.eq(runs[2].text, arabic_one .. arabic_two)
  end)

  t.test("digits glued to Latin do not open a new run", function()
    local runs = bidi.runs("abc 123 def")
    t.eq(#runs, 1)
    t.eq(runs[1].text, "abc 123 def")
  end)

  t.test("punctuation follows the run it sits in", function()
    local runs = bidi.runs("abc, " .. shalom)
    t.eq(#runs, 2)
    t.eq(runs[1].text, "abc, ")
    t.eq(runs[2].rtl, true)
  end)

  t.test("an RTL paragraph reverses the order of its runs", function()
    local content = shalom .. " abc " .. dalet .. bet
    local logical = bidi.runs(content)
    local visual = bidi.visual_runs(content)

    t.eq(#logical, 3)
    t.eq(shape(logical), "rtl:" .. shalom .. " |ltr:abc |rtl:" .. dalet .. bet)

    t.eq(#visual, 3)
    t.eq(shape(visual), "rtl:" .. dalet .. bet .. "|ltr:abc |rtl:" .. shalom .. " ",
      "the last logical run is drawn first")
    t.eq(visual[3].text, logical[1].text, "and it is the first logical run, space and all")
  end)

  t.test("an LTR paragraph keeps its run order", function()
    local content = "abc " .. shalom .. " def " .. salaam
    t.eq(shape(bidi.visual_runs(content)), shape(bidi.runs(content)),
      "left to right paragraphs already read in logical order")
  end)

  t.test("runs concatenate back to the exact text", function()
    for _, content in ipairs({
      "",
      "hello",
      shalom,
      "abc " .. shalom,
      shalom .. " 12 " .. gimel,
      "a" .. e_acute .. " " .. salaam .. " 42 " .. cjk,
      "123",
      "   ",
    }) do
      local joined = {}
      for _, run in ipairs(bidi.runs(content)) do joined[#joined + 1] = run.text end
      t.eq(table.concat(joined), content)
    end
  end)

  t.test("multibyte characters are never split", function()
    local content = "caf" .. e_acute .. " " .. shalom .. " " .. cjk .. cyrillic .. " 42"
    local runs = bidi.runs(content)
    t.ok(#runs > 1)
    for _, run in ipairs(runs) do
      t.ok(valid_utf8(run.text), "run is a clean UTF-8 slice: " .. utf8x.len(run.text) .. " codepoints")
    end
    t.eq(runs[1].text, "caf" .. e_acute .. " ", "the accent stays with its letter")
  end)

  t.test("empty and whitespace-only text produce what a renderer can draw", function()
    t.eq(#bidi.runs(""), 0)
    t.eq(#bidi.visual_runs(""), 0)
    t.eq(#bidi.runs("   "), 1)
    t.eq(bidi.runs("   ")[1].rtl, false, "nothing to go on, so the default direction wins")
  end)

  t.test("visual runs are fresh tables in visual order", function()
    local content = "abc " .. shalom
    local visual = bidi.visual_runs(content)
    local logical = bidi.runs(content)
    t.ok(visual[1] ~= logical[1], "run tables are not shared between the two views")
    t.eq(shape(visual), shape(logical), "an LTR paragraph is a plain copy")
    t.eq(#texts(visual), 2)
  end)
  t.test("text with no byte from 0xD6 up is left to right without a scan", function()
    -- The fast path: ASCII, Latin-1 and malformed lead bytes below 0xD6 cannot be RTL.
    for _, content in ipairs({ "", "Save", "caf\195\169", "\200 lone lead", "\213\128 last LTR lead" }) do
      t.eq(bidi.is_rtl(content), false, content)
      t.eq(bidi.base_direction(content), "ltr", content)
    end
    -- Anything at or above 0xD6 still takes the full scan, both ways.
    t.eq(bidi.is_rtl(shalom), true)
    t.eq(bidi.base_direction(shalom .. " abc"), "rtl")
    t.eq(bidi.is_rtl("\228\184\173\230\150\135"), false, "CJK has high bytes and is LTR")
    t.eq(bidi.base_direction("12 " .. shalom), "rtl", "a weak start does not decide it")
  end)
end
