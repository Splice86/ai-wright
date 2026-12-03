-- UTF-8 without the `utf8` library.
--
-- LÖVE 11 runs LuaJIT 5.1, which has no `utf8` table; Lua 5.4 has one; Lua 5.1 does not.
-- A portable library cannot assume either, so the decoder is here, once, and every cursor
-- position in the toolkit is a *codepoint* index, never a byte offset. That single rule is
-- why backspace cannot eat half an emoji.
--
-- Caret convention: `caret = 0` is before the first codepoint, `caret = len` is after the
-- last. A string slice `sub(s, from, to)` takes 1-based, inclusive codepoint indices.

local utf8x = {}

local byte, sub, char = string.byte, string.sub, string.char
local floor = math.floor

--- Number of bytes in the sequence that starts with `b`, or 0 if `b` cannot start one.
local function seqlen(b)
  if b < 0x80 then return 1 end
  if b < 0xC0 then return 0 end
  if b < 0xE0 then return 2 end
  if b < 0xF0 then return 3 end
  if b < 0xF8 then return 4 end
  return 0
end

--- Decode one codepoint at byte index `i`. Returns the codepoint and the index of the next
--- byte. Malformed bytes decode as themselves, one byte at a time: a text field must never
--- refuse to show a file because one byte in it is broken.
local function decode_at(s, i)
  local b = byte(s, i)
  if not b then return nil, i end
  local n = seqlen(b)
  if n <= 1 then return b, i + 1 end
  if i + n - 1 > #s then return b, i + 1 end
  local cp
  if n == 2 then
    cp = b - 0xC0
  elseif n == 3 then
    cp = b - 0xE0
  else
    cp = b - 0xF0
  end
  for k = 1, n - 1 do
    local cb = byte(s, i + k)
    if not cb or cb < 0x80 or cb > 0xBF then return b, i + 1 end
    cp = cp * 64 + (cb - 0x80)
  end
  -- Overlong encodings and surrogates are not characters; treat the lead byte as literal.
  if (n == 2 and cp < 0x80) or (n == 3 and cp < 0x800) or (n == 4 and cp < 0x10000) then
    return b, i + 1
  end
  return cp, i + n
end

utf8x.decode_at = decode_at

--- Every codepoint, in order: `for cp in utf8x.codes(s) do ... end`.
function utf8x.codes(s)
  local i = 1
  return function()
    if i > #s then return nil end
    local cp, next_at = decode_at(s, i)
    i = next_at
    return cp
  end
end

--- Number of codepoints in `s` (a malformed byte counts as one).
function utf8x.len(s)
  local count, i = 0, 1
  local n = #s
  while i <= n do
    local _, next_at = decode_at(s, i)
    i = next_at
    count = count + 1
  end
  return count
end

--- Byte index (1-based) of codepoint boundary `cp`. `cp = 0` is 1; `cp = len` is #s + 1.
--- Out-of-range values clamp, so a caret that survived a shorter string is still valid.
function utf8x.byte_index(s, cp)
  if cp <= 0 then return 1 end
  local index, i = 0, 1
  local n = #s
  while i <= n and index < cp do
    local _, next_at = decode_at(s, i)
    i = next_at
    index = index + 1
  end
  return i
end

--- Codepoint index of the codepoint that starts at byte `i` (1-based).
function utf8x.caret_at_byte(s, i)
  if i <= 1 then return 0 end
  local index, at = 0, 1
  while at < i and at <= #s do
    local _, next_at = decode_at(s, at)
    at = next_at
    index = index + 1
  end
  return index
end

--- Codepoint slice, 1-based and inclusive, clamped. `sub(s, 1, 0)` is "".
function utf8x.sub(s, from, to)
  from = math.max(1, from or 1)
  to = math.min(utf8x.len(s), to or utf8x.len(s))
  if to < from then return "" end
  local a = utf8x.byte_index(s, from - 1)
  local b = utf8x.byte_index(s, to)
  return sub(s, a, b - 1)
end

--- The codepoint at 1-based codepoint index `i`, or nil.
function utf8x.at(s, i)
  if i < 1 then return nil end
  local at = utf8x.byte_index(s, i - 1)
  if at > #s then return nil end
  local cp = decode_at(s, at)
  return cp
end

--- Encode one codepoint as a UTF-8 string (1 to 4 bytes). The value is not range-checked.
function utf8x.char(cp)
  if cp < 0x80 then return char(cp) end
  if cp < 0x800 then
    return char(0xC0 + floor(cp / 0x40), 0x80 + cp % 0x40)
  end
  if cp < 0x10000 then
    return char(0xE0 + floor(cp / 0x1000),
      0x80 + floor(cp / 0x40) % 0x40,
      0x80 + cp % 0x40)
  end
  return char(0xF0 + floor(cp / 0x40000),
    0x80 + floor(cp / 0x1000) % 0x40,
    0x80 + floor(cp / 0x40) % 0x40,
    0x80 + cp % 0x40)
end

--- True for codepoints that attach to the previous character: combining marks, zero-width
--- joiners, variation selectors, skin-tone modifiers. A caret never sits between a base and
--- its mark, which is the difference between deleting "e" and deleting half of "é".
function utf8x.combining(cp)
  if not cp then return false end
  return (cp >= 0x0300 and cp <= 0x036F)
    or (cp >= 0x0483 and cp <= 0x0489)
    or (cp >= 0x0591 and cp <= 0x05BD)
    or (cp >= 0x0610 and cp <= 0x061A)
    or (cp >= 0x064B and cp <= 0x065F)
    or (cp >= 0x0670 and cp <= 0x0670)
    or (cp >= 0x06D6 and cp <= 0x06DC)
    or (cp >= 0x0900 and cp <= 0x0903)
    or (cp >= 0x093A and cp <= 0x094F)
    or (cp >= 0x0E31 and cp <= 0x0E3A)
    or (cp >= 0x1AB0 and cp <= 0x1AFF)
    or (cp >= 0x1DC0 and cp <= 0x1DFF)
    or (cp >= 0x200B and cp <= 0x200F)
    or (cp >= 0x20D0 and cp <= 0x20F0)
    or (cp >= 0xFE00 and cp <= 0xFE0F)
    or (cp >= 0xFE20 and cp <= 0xFE2F)
    or (cp >= 0x1F3FB and cp <= 0x1F3FF)
    or (cp >= 0xE0100 and cp <= 0xE01EF)
end

--- Step one cluster to the left: over trailing combining marks, then over the base.
function utf8x.left(s, caret)
  if caret <= 0 then return 0 end
  local at = caret
  while at > 0 and utf8x.combining(utf8x.at(s, at)) do at = at - 1 end
  return math.max(0, at - 1)
end

--- Step one cluster to the right: over the base, then over the combining marks after it.
--- Stops at `len(s)`.
function utf8x.right(s, caret)
  local total = utf8x.len(s)
  if caret >= total then return total end
  local at = caret + 1
  while at < total and utf8x.combining(utf8x.at(s, at + 1)) do at = at + 1 end
  return at
end

--- What a codepoint is for word motion: whitespace, a word character, or punctuation.
function utf8x.class(cp)
  if not cp then return "space" end
  if cp == 32 or cp == 9 or cp == 10 or cp == 13 or cp == 0x00A0 then return "space" end
  if cp >= 48 and cp <= 57 then return "word" end
  if cp >= 65 and cp <= 90 then return "word" end
  if cp >= 97 and cp <= 122 then return "word" end
  if cp == 95 then return "word" end
  if cp < 0x80 then return "punct" end
  -- Non-Latin scripts are words, not punctuation; treating them as punctuation makes
  -- ctrl+arrow stop at every glyph, which is not what anyone means.
  return "word"
end

--- Start of the word to the left of `caret`: skip space, then skip one class backwards.
function utf8x.word_left(s, caret)
  local at = caret
  while at > 0 and utf8x.class(utf8x.at(s, at)) == "space" do at = at - 1 end
  if at == 0 then return 0 end
  local kind = utf8x.class(utf8x.at(s, at))
  while at > 0 and utf8x.class(utf8x.at(s, at)) == kind do at = at - 1 end
  return at
end

--- End of the word to the right of `caret`: skip space, then skip one class forwards.
function utf8x.word_right(s, caret)
  local total = utf8x.len(s)
  local at = caret
  while at < total and utf8x.class(utf8x.at(s, at + 1)) == "space" do at = at + 1 end
  if at >= total then return total end
  local kind = utf8x.class(utf8x.at(s, at + 1))
  while at < total and utf8x.class(utf8x.at(s, at + 1)) == kind do at = at + 1 end
  return at
end

--- Normalise line endings: every "\r\n" becomes "\n". Despite the name, a trailing
--- newline is kept.
function utf8x.strip_newline(s)
  s = s:gsub("\r\n", "\n")
  return s
end

return utf8x
