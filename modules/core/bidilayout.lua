-- One line of mixed-direction text, laid out in visual order.
--
-- The bidi module says which logical runs are RTL; this module shapes them, orders them
-- visually for the paragraph's base direction, and measures every segment. It also owns the
-- mapping between a logical caret and an x, which is what a text field needs to put its caret
-- in the right place in Arabic or Hebrew.
--
-- This is a simplified bidi (implicit levels 0/1, no overrides or isolates). It is enough for
-- a label or a form field. A full UBA belongs in a host with HarfBuzz and FriBidi, not here.

local utf8x = require("modules.core.utf8x")
local bidi = require("modules.core.bidi")
local shaping = require("modules.core.shaping")

local bidilayout = {}

local cache = setmetatable({}, { __mode = "k" })

local function bucket_for(font)
  local bucket = cache[font]
  if not bucket then
    bucket = {}
    cache[font] = bucket
  end
  return bucket
end

--- Reverse the clusters of an already-shaped RTL string for display. A base letter and its
--- combining marks are one cluster; reversing them separately would put a mark before its
--- letter.
-- UAX #9 L4: a bracket in an RTL run is displayed as its mirror. The pair table covers
-- the ASCII brackets, angle quotes and the common mathematical pairs; a host with a full
-- mirror table can extend it without touching layout.
local MIRROR = {
  [0x28] = 0x29, [0x29] = 0x28,
  [0x5B] = 0x5D, [0x5D] = 0x5B,
  [0x7B] = 0x7D, [0x7D] = 0x7B,
  [0x3C] = 0x3E, [0x3E] = 0x3C,
  [0xAB] = 0xBB, [0xBB] = 0xAB,
  [0x2039] = 0x203A, [0x203A] = 0x2039,
}

local function visual_rtl(shaped)
  local clusters = {}
  for cp in utf8x.codes(shaped) do
    if utf8x.combining(cp) and #clusters > 0 then
      clusters[#clusters][#clusters[#clusters] + 1] = cp
    else
      clusters[#clusters + 1] = { cp }
    end
  end
  local out = {}
  for index = #clusters, 1, -1 do
    for _, cp in ipairs(clusters[index]) do out[#out + 1] = utf8x.char(MIRROR[cp] or cp) end
  end
  return table.concat(out)
end

local function identity_map(length)
  local map = {}
  for index = 1, length do map[index] = index - 1 end
  return map
end

--- Lay out `content` as one line. Returns:
---   { width, base = "ltr"|"rtl", segments = { { display, shaped, logical, rtl,
---     x, w, from_cp, to_cp, map } } }
function bidilayout.line(content, font)
  content = content == nil and "" or tostring(content)
  local bucket = bucket_for(font)
  local cached = bucket[content]
  if cached then return cached end
  if #bucket > 256 then
    for key in pairs(bucket) do bucket[key] = nil end
  end

  local layout = { segments = {}, width = 0, base = bidi.base_direction(content) }
  local runs = bidi.runs(content)
  local at = 0
  for _, run in ipairs(runs) do
    local length = utf8x.len(run.text)
    run.from_cp = at
    run.to_cp = at + length
    at = run.to_cp

    local shaped, map = run.text, identity_map(length)
    if run.rtl and shaping.present(run.text) then
      shaped, map = shaping.shape(run.text)
    end
    local width = font:getWidth(shaped)
    layout.segments[#layout.segments + 1] = {
      display = run.rtl and visual_rtl(shaped) or shaped,
      shaped = shaped,
      logical = run.text,
      rtl = run.rtl,
      x = 0,
      w = width,
      from_cp = run.from_cp,
      to_cp = run.to_cp,
      map = map,
    }
  end

  local order = {}
  if layout.base == "rtl" then
    for index = #layout.segments, 1, -1 do order[#order + 1] = layout.segments[index] end
  else
    for index = 1, #layout.segments do order[#order + 1] = layout.segments[index] end
  end

  local x = 0
  for _, segment in ipairs(order) do
    segment.x = x
    x = x + segment.w
  end
  layout.segments = order
  layout.width = x

  bucket[content] = layout
  return layout
end

function bidilayout.width(content, font)
  return bidilayout.line(content, font).width
end

local function find_segment(layout, caret)
  -- A caret on a run boundary belongs to the run that *starts* there: that is the difference
  -- between "after the Latin word" and "at the start of the RTL run", which are two visual
  -- positions even though the logical index is the same.
  for _, segment in ipairs(layout.segments) do
    if caret >= segment.from_cp and caret < segment.to_cp then return segment end
  end
  for _, segment in ipairs(layout.segments) do
    if segment.from_cp == caret then return segment end
  end
  return layout.segments[#layout.segments]
end

--- Logical caret -> x inside the line.
function bidilayout.caret_x(layout, font, caret)
  if #layout.segments == 0 then return 0 end
  local segment = find_segment(layout, caret)
  local local_caret = caret - segment.from_cp
  if not segment.rtl then
    return segment.x + font:getWidth(utf8x.sub(segment.logical, 1, local_caret))
  end
  local count = 0
  for index = 1, #segment.map do
    if segment.map[index] < local_caret then count = index else break end
  end
  local prefix = font:getWidth(utf8x.sub(segment.shaped, 1, count))
  return segment.x + segment.w - prefix
end

local function caret_in_ltr(segment, font, x)
  local content = segment.logical
  local total = utf8x.len(content)
  if x <= segment.x then return segment.from_cp end
  if x >= segment.x + segment.w then return segment.to_cp end
  local low, high = 0, total
  while low < high do
    local mid = math.floor((low + high) / 2)
    local width = font:getWidth(utf8x.sub(content, 1, mid))
    if width < (x - segment.x) then low = mid + 1 else high = mid end
  end
  local before = low > 0 and font:getWidth(utf8x.sub(content, 1, low - 1)) or 0
  local after = font:getWidth(utf8x.sub(content, 1, low))
  local local_caret = (math.abs((x - segment.x) - before) <= math.abs(after - (x - segment.x)))
    and (low - 1) or low
  return segment.from_cp + local_caret
end

local function caret_in_rtl(segment, font, x)
  if x <= segment.x then return segment.to_cp end
  if x >= segment.x + segment.w then return segment.from_cp end
  local distance = segment.x + segment.w - x
  local count = 0
  for index = 1, #segment.map do
    local width = font:getWidth(utf8x.sub(segment.shaped, 1, index))
    if width <= distance then count = index else break end
  end
  local local_caret = count < #segment.map and segment.map[count + 1]
    or utf8x.len(segment.logical)
  return segment.from_cp + local_caret
end

--- x -> logical caret.
function bidilayout.caret_at(layout, font, x)
  if #layout.segments == 0 then return 0 end
  -- Half-open intervals: a boundary belongs to the segment on its right. That is what makes
  -- the left edge of an RTL run mean the run's logical *end*, not the previous run's end.
  for _, segment in ipairs(layout.segments) do
    if x >= segment.x and x < segment.x + segment.w then
      return segment.rtl and caret_in_rtl(segment, font, x)
        or caret_in_ltr(segment, font, x)
    end
  end
  local last = layout.segments[#layout.segments]
  if x >= last.x + last.w then
    return last.rtl and last.from_cp or last.to_cp
  end
  local first = layout.segments[1]
  return first.rtl and first.to_cp or first.from_cp
end

return bidilayout
