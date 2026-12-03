-- Arabic contextual shaping: letters have up to four forms, and which one is used depends on
-- whether the neighbours join them.
--
-- This is not a font-shaping engine. It maps base Arabic codepoints to the Unicode
-- Presentation Forms that every font carries, which is enough to render connected Arabic on a
-- backend whose font API has no OpenType features (LÖVE's, for instance). A host with HarfBuzz
-- should bypass this and let the font do it.
--
-- The mapping is deliberately data, not code: one row per letter, four forms, and whether the
-- letter joins to the next. Lam-alef is the one ligature handled, because it is mandatory and
-- changes the character count.

local utf8x = require("modules.core.utf8x")

local shaping = {}

local LETTERS = {}

local function dual(base, isolated, final, initial, medial)
  LETTERS[base] = { isolated = isolated, final = final, initial = initial, medial = medial,
    joins_prev = true, joins_next = true }
end

local function right(base, isolated, final)
  LETTERS[base] = { isolated = isolated, final = final, joins_prev = true, joins_next = false }
end

local function nonjoining(base, isolated)
  LETTERS[base] = { isolated = isolated, joins_prev = false, joins_next = false }
end

-- Arabic
nonjoining(0x0621, 0xFE80)
right(0x0622, 0xFE81, 0xFE82)
right(0x0623, 0xFE83, 0xFE84)
right(0x0624, 0xFE85, 0xFE86)
right(0x0625, 0xFE87, 0xFE88)
dual(0x0626, 0xFE89, 0xFE8A, 0xFE8B, 0xFE8C)
right(0x0627, 0xFE8D, 0xFE8E)
dual(0x0628, 0xFE8F, 0xFE90, 0xFE91, 0xFE92)
right(0x0629, 0xFE93, 0xFE94)
dual(0x062A, 0xFE95, 0xFE96, 0xFE97, 0xFE98)
dual(0x062B, 0xFE99, 0xFE9A, 0xFE9B, 0xFE9C)
dual(0x062C, 0xFE9D, 0xFE9E, 0xFE9F, 0xFEA0)
dual(0x062D, 0xFEA1, 0xFEA2, 0xFEA3, 0xFEA4)
dual(0x062E, 0xFEA5, 0xFEA6, 0xFEA7, 0xFEA8)
right(0x062F, 0xFEA9, 0xFEAA)
right(0x0630, 0xFEAB, 0xFEAC)
right(0x0631, 0xFEAD, 0xFEAE)
right(0x0632, 0xFEAF, 0xFEB0)
dual(0x0633, 0xFEB1, 0xFEB2, 0xFEB3, 0xFEB4)
dual(0x0634, 0xFEB5, 0xFEB6, 0xFEB7, 0xFEB8)
dual(0x0635, 0xFEB9, 0xFEBA, 0xFEBB, 0xFEBC)
dual(0x0636, 0xFEBD, 0xFEBE, 0xFEBF, 0xFEC0)
dual(0x0637, 0xFEC1, 0xFEC2, 0xFEC3, 0xFEC4)
dual(0x0638, 0xFEC5, 0xFEC6, 0xFEC7, 0xFEC8)
dual(0x0639, 0xFEC9, 0xFECA, 0xFECB, 0xFECC)
dual(0x063A, 0xFECD, 0xFECE, 0xFECF, 0xFED0)
dual(0x0640, 0x0640, 0x0640, 0x0640, 0x0640)
dual(0x0641, 0xFED1, 0xFED2, 0xFED3, 0xFED4)
dual(0x0642, 0xFED5, 0xFED6, 0xFED7, 0xFED8)
dual(0x0643, 0xFED9, 0xFEDA, 0xFEDB, 0xFEDC)
dual(0x0644, 0xFEDD, 0xFEDE, 0xFEDF, 0xFEE0)
dual(0x0645, 0xFEE1, 0xFEE2, 0xFEE3, 0xFEE4)
dual(0x0646, 0xFEE5, 0xFEE6, 0xFEE7, 0xFEE8)
dual(0x0647, 0xFEE9, 0xFEEA, 0xFEEB, 0xFEEC)
right(0x0648, 0xFEED, 0xFEEE)
right(0x0649, 0xFEEF, 0xFEF0)
dual(0x064A, 0xFEF1, 0xFEF2, 0xFEF3, 0xFEF4)

-- Persian / Urdu letters that are common in real text.
dual(0x067E, 0xFB56, 0xFB57, 0xFB58, 0xFB59)
dual(0x0686, 0xFB7A, 0xFB7B, 0xFB7C, 0xFB7D)
right(0x0698, 0xFB8A, 0xFB8B)
dual(0x06A9, 0xFB8E, 0xFB8F, 0xFB90, 0xFB91)
dual(0x06AF, 0xFB92, 0xFB93, 0xFB94, 0xFB95)
dual(0x06CC, 0xFBFC, 0xFBFD, 0xFBFE, 0xFBFF)

-- Lam + alef: mandatory ligatures, and the only place two codepoints become one.
local LAM_ALEF = {
  [0x0622] = { 0xFEF5, 0xFEF6 },
  [0x0623] = { 0xFEF7, 0xFEF8 },
  [0x0625] = { 0xFEF9, 0xFEFA },
  [0x0627] = { 0xFEFB, 0xFEFC },
}

--- Combining marks do not break a join and are not shaped.
local MARKS = {
  { 0x0610, 0x061A }, { 0x064B, 0x065F }, { 0x0670, 0x0670 },
  { 0x06D6, 0x06DC }, { 0x06DF, 0x06E4 }, { 0x06E7, 0x06E8 },
  { 0x06EA, 0x06ED }, { 0x08D3, 0x08FF },
}

function shaping.is_mark(cp)
  if not cp then return false end
  for _, range in ipairs(MARKS) do
    if cp >= range[1] and cp <= range[2] then return true end
  end
  return false
end

--- Shape one logical string that is already known to be RTL.
--- Returns the presentation-form string and `map`, where `map[k]` is the 0-based input
--- codepoint index of output glyph `k`.
function shaping.shape(text)
  local cps = {}
  for cp in utf8x.codes(text) do cps[#cps + 1] = cp end

  local out, map = {}, {}
  local function push(cp, input_index)
    out[#out + 1] = utf8x.char(cp)
    map[#map + 1] = input_index
  end

  local function previous_base(index)
    local at = index - 1
    while at >= 1 and shaping.is_mark(cps[at]) do at = at - 1 end
    return at >= 1 and LETTERS[cps[at]] or nil
  end

  local function next_base(index)
    local at = index + 1
    while at <= #cps and shaping.is_mark(cps[at]) do at = at + 1 end
    return at <= #cps and LETTERS[cps[at]] or nil
  end

  local index = 1
  while index <= #cps do
    local cp = cps[index]
    local entry = LETTERS[cp]

    if cp == 0x0644 and cps[index + 1] and LAM_ALEF[cps[index + 1]] then
      local ligature = LAM_ALEF[cps[index + 1]]
      local previous = previous_base(index)
      local joined = previous and previous.joins_next
      push(joined and ligature[2] or ligature[1], index - 1)
      index = index + 2
    elseif entry then
      local previous = previous_base(index)
      local following = next_base(index)
      local joins_previous = previous and previous.joins_next and entry.joins_prev
      local joins_next = following and following.joins_prev and entry.joins_next
      local form
      if joins_previous and joins_next and entry.medial then
        form = entry.medial
      elseif joins_previous and entry.final then
        form = entry.final
      elseif joins_next and entry.initial then
        form = entry.initial
      else
        form = entry.isolated
      end
      push(form, index - 1)
      index = index + 1
    else
      push(cp, index - 1)
      index = index + 1
    end
  end

  return table.concat(out), map
end

--- Does this text contain a letter that needs shaping? Used to skip the work for Latin.
function shaping.present(text)
  for cp in utf8x.codes(text) do
    if LETTERS[cp] then return true end
  end
  return false
end

return shaping
