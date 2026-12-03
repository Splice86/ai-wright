-- Bidi run splitting, without the Unicode Bidirectional Algorithm.
--
-- Drawing mixed Hebrew/Arabic and Latin text needs one thing from the bidi spec and
-- almost never needs the rest: a list of runs, each wholly left-to-right or wholly
-- right-to-left, in the order the characters appear in the string (logical order). A
-- renderer can then draw the LTR runs with its usual left-to-right cursor, draw each RTL
-- run with a right-to-left cursor, and reverse the *order of the runs* when the paragraph
-- itself is RTL. Nothing here reorders a string behind anyone's back: every run carries
-- the exact bytes it came from, so the logical text is always recoverable.
--
-- What is deliberately simplified, and why that is fine for a widget toolkit:
--   * no explicit embedding/override controls (LRE, RLO, PDF, isolates) - nobody types
--     them, and a text field that honoured them would be undebuggable;
--   * digits are one weak LTR class, not EN/AN with per-level rules - a number inside a
--     Hebrew sentence is left-to-right, which is the only distinction a reader notices;
--   * neutrals (spaces, punctuation, symbols) take the direction of what *precedes* them
--     rather than resolving against the paragraph level, so "abc " + Hebrew keeps its
--     trailing space and the space between two Hebrew words never opens an LTR run;
--   * combining marks are classified by their block, so a Hebrew point stays with its
--     Hebrew letter without a separate NSM pass.
-- A note at the bottom of the file lists what a full UBA would add.

local utf8x = require("modules.core.utf8x")

local sub = string.sub

local bidi = {}

local RTL, LTR, DIGIT, NEUTRAL = "rtl", "ltr", "digit", "neutral"

bidi.RTL, bidi.LTR, bidi.DIGIT, bidi.NEUTRAL = RTL, LTR, DIGIT, NEUTRAL

--------------------------------------------------------------------------------
-- Character classes
--------------------------------------------------------------------------------

--- Scripts written right to left, plus the presentation forms that legacy Hebrew and
--- Arabic documents (and Windows-era exports) arrive in. Treating a whole block as RTL
--- also sweeps up its punctuation and points, which is what we want: a maqaf belongs to
--- the Hebrew around it, not to the Latin before it.
local function rtl_script(cp)
  return (cp >= 0x0590 and cp <= 0x05FF)   -- Hebrew
      or (cp >= 0x0600 and cp <= 0x06FF)   -- Arabic
      or (cp >= 0x0700 and cp <= 0x074F)   -- Syriac
      or (cp >= 0x0750 and cp <= 0x077F)   -- Arabic Supplement
      or (cp >= 0x0780 and cp <= 0x07BF)   -- Thaana
      or (cp >= 0x07C0 and cp <= 0x08FF)   -- NKo, Samaritan, Mandaic, Arabic Extended-A
      or (cp >= 0xFB1D and cp <= 0xFDFF)   -- Hebrew + Arabic presentation forms A
      or (cp >= 0xFE70 and cp <= 0xFEFF)   -- Arabic presentation forms B
      or (cp >= 0x10800 and cp <= 0x10FFF) -- Phoenician, Kharoshthi, Avestan, ...
      or (cp >= 0x1E800 and cp <= 0x1EFFF) -- Mende Kikakui, Adlam, ...
end

--- Scripts written left to right. Ranges are coarse on purpose: nothing in a GUI depends
--- on telling Latin from Cyrillic, only on "this came from an LTR word".
local function ltr_script(cp)
  if cp < 0x0041 then return false end
  if cp <= 0x005A then return true end                  -- A-Z
  if cp >= 0x0061 and cp <= 0x007A then return true end -- a-z
  if cp >= 0x00C0 and cp <= 0x02B8 then return true end -- Latin-1 letters, Latin Ext-A/B, IPA
  if cp >= 0x0370 and cp <= 0x058F then return true end -- Greek, Cyrillic, Armenian
  if cp >= 0x10A0 and cp <= 0x1FFF then return true end -- Georgian ... Greek Extended
  if cp >= 0x2C60 and cp <= 0x2C7F then return true end -- Latin Extended-C
  if cp >= 0x2D00 and cp <= 0x2D2F then return true end -- Georgian Supplement
  if cp >= 0x3040 and cp <= 0xA4CF then return true end -- Kana, Hangul Jamo, CJK, Yi
  if cp >= 0xA720 and cp <= 0xA7FF then return true end -- Latin Extended-D
  if cp >= 0xAC00 and cp <= 0xD7FF then return true end -- Hangul syllables
  if cp >= 0xF900 and cp <= 0xFAFF then return true end -- CJK compatibility ideographs
  if cp >= 0xFF21 and cp <= 0xFF3A then return true end -- fullwidth A-Z
  if cp >= 0xFF41 and cp <= 0xFF5A then return true end -- fullwidth a-z
  if cp >= 0x20000 and cp <= 0x3FFFD then return true end -- CJK Ext-B and beyond
  return false
end

--- Digits are weak: never strong enough to set the paragraph direction, but always read
--- left to right, so "12" inside a Hebrew sentence keeps its digits in typing order.
local function digit_cp(cp)
  return (cp >= 0x0030 and cp <= 0x0039) -- ASCII
      or (cp >= 0x0660 and cp <= 0x0669) -- Arabic-Indic
      or (cp >= 0x06F0 and cp <= 0x06F9) -- Extended Arabic-Indic
end

--- One of "rtl", "ltr", "digit", "neutral" for a codepoint. Everything unlisted - spaces,
--- punctuation, symbols, emoji, control codes - is neutral and follows its neighbours.
--- Digits are tested first: U+0660..U+0669 sits inside the Arabic block, and a numeral is
--- never strong even when its neighbours are.
function bidi.classify(cp)
  if not cp then return NEUTRAL end
  if digit_cp(cp) then return DIGIT end
  if rtl_script(cp) then return RTL end
  if ltr_script(cp) then return LTR end
  return NEUTRAL
end

--------------------------------------------------------------------------------
-- Scanning and resolution
--------------------------------------------------------------------------------

--- Every codepoint together with the byte range it occupies. Working from byte ranges is
--- what keeps slices safe: a run is cut from the original string at a codepoint boundary,
--- so a multibyte character can never be split across two runs.
local function scan(text)
  local items = {}
  local i, n = 1, #text
  while i <= n do
    local cp, next_at = utf8x.decode_at(text, i)
    if not cp then break end
    items[#items + 1] = { cp = cp, from = i, to = next_at - 1 }
    i = next_at
  end
  return items
end

--- First strong character decides the paragraph direction; nil when there is none.
local function base_of(items)
  for index = 1, #items do
    local kind = bidi.classify(items[index].cp)
    if kind == RTL then return "rtl" end
    if kind == LTR then return "ltr" end
  end
  return nil
end

-- A deliberately small bracket-pair pass. Neutral brackets otherwise attach to the
-- preceding run, which can pull `[abc]` into an RTL sentence and mirror the wrong side.
-- For a pair whose contents are wholly one direction, the brackets take that direction.
local BRACKETS = {
  [0x28] = 0x29, [0x5B] = 0x5D, [0x7B] = 0x7D, [0x3C] = 0x3E,
  [0xAB] = 0xBB, [0x2039] = 0x203A,
}

local function bracket_directions(items)
  local forced = {}
  local stack = {}
  for index, item in ipairs(items) do
    local close = BRACKETS[item.cp]
    if close then
      stack[#stack + 1] = { index = index, close = close }
    else
      for at = #stack, 1, -1 do
        if item.cp == stack[at].close then
          local has_ltr, has_rtl = false, false
          for inner = stack[at].index + 1, index - 1 do
            local kind = bidi.classify(items[inner].cp)
            if kind == LTR or kind == DIGIT then has_ltr = true
            elseif kind == RTL then has_rtl = true end
          end
          if has_ltr and not has_rtl then
            forced[stack[at].index] = LTR
            forced[index] = LTR
          elseif has_rtl and not has_ltr then
            forced[stack[at].index] = RTL
            forced[index] = RTL
          end
          for nested = #stack, at, -1 do table.remove(stack, nested) end
          break
        end
      end
    end
  end
  return forced
end

--- Per-codepoint direction ("ltr" or "rtl") after neutrals are resolved.
local function directions(items, base)
  local dirs, n = {}, #items
  local forced = bracket_directions(items)
  for index = 1, n do
    local kind = forced[index] or bidi.classify(items[index].cp)
    if kind == RTL then dirs[index] = RTL
    elseif kind == LTR or kind == DIGIT then dirs[index] = LTR end
  end

  -- Neutrals follow what precedes them: a trailing space belongs to the run it trails,
  -- and the space between two Hebrew words does not chop the sentence into three runs.
  local last
  for index = 1, n do
    if dirs[index] then last = dirs[index] else dirs[index] = last end
  end

  -- Leading neutrals have nothing behind them, so they take what follows; text that is
  -- nothing but neutrals (or empty) falls back to the paragraph direction.
  local upcoming
  for index = n, 1, -1 do
    if dirs[index] then upcoming = dirs[index] else dirs[index] = upcoming or base end
  end

  return dirs
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

--- Paragraph direction: the first strong character wins, default left to right.
-- The lowest RTL codepoint, U+0590, starts with byte 0xD6, and a malformed byte decodes to
-- itself (below U+0100): a string with no byte from 0xD6 up cannot hold an RTL character. That
-- is nearly every label, and it is answered without a table per codepoint.
local MAY_BE_RTL = "[\214-\255]"

function bidi.base_direction(text)
  if not text or not text:find(MAY_BE_RTL) then return "ltr" end
  return base_of(scan(text)) or "ltr"
end

--- True when the text contains at least one strong RTL character. This is the question a
--- renderer asks to decide whether to reserve RTL shaping or a mirrored cursor.
function bidi.is_rtl(text)
  if not text or not text:find(MAY_BE_RTL) then return false end
  local items = scan(text)
  for index = 1, #items do
    if bidi.classify(items[index].cp) == RTL then return true end
  end
  return false
end

--- Runs in LOGICAL order: `{ text = <exact slice>, rtl = <bool> }`, adjacent runs always
--- differing in direction, and concatenating their texts reproduces the input exactly.
function bidi.runs(text)
  text = text or ""
  local items = scan(text)
  if #items == 0 then return {} end

  local dirs = directions(items, base_of(items) or "ltr")
  local out, start_index = {}, 1

  for index = 2, #items + 1 do
    if index > #items or dirs[index] ~= dirs[start_index] then
      out[#out + 1] = {
        text = sub(text, items[start_index].from, items[index - 1].to),
        rtl = dirs[start_index] == RTL,
      }
      start_index = index
    end
  end

  return out
end

--- Runs in VISUAL order for the paragraph direction of `text`.
---
--- In an RTL paragraph the first logical run is drawn furthest right, so the list of runs
--- is reversed; the characters inside each run are untouched, because an RTL run's own
--- right-to-left drawing is the renderer's job, not this module's. In an LTR paragraph the
--- runs already appear left to right, so the order stands.
function bidi.visual_runs(text)
  text = text or ""
  local logical = bidi.runs(text)
  local out = {}

  local function copy(run) out[#out + 1] = { text = run.text, rtl = run.rtl } end

  if bidi.base_direction(text) == "rtl" then
    for index = #logical, 1, -1 do copy(logical[index]) end
  else
    for index = 1, #logical do copy(logical[index]) end
  end

  return out
end

-- What a full UBA (UAX #9) would add, for whoever needs it later:
--   * explicit embeddings and overrides: LRE/RLE/LRO/RLO/PDF and the isolates LRI/RLI/FSI/PDI;
--   * the real weak-type rules W1-W7 (EN vs AN, ES/ET/CS joining, AL -> R) and the
--     neutral rules N0-N2, including bracket pairs (BD16) resolved by mirrored pairing;
--   * implicit levels I1-I2 and the level-run reordering (L2) that reverses *characters*
--     within odd levels, which is what makes a whole RTL paragraph read right to left;
--   * mirroring of paired punctuation (parentheses, brackets, angle quotes) in RTL runs;
--   * contextual Arabic/Hebrew shaping and joining forms, which are separate from bidi;
--   * the full DerivedBidiClass table (~1500 ranges) instead of coarse script blocks.

return bidi
