-- Text: measure, wrap, ellipsize, draw. One place, so one font decision is one decision.
--
-- Wrapping is cached per font, width and string. A frame that draws the same paragraph every
-- frame should not re-run the wrap engine every frame; that is the difference between a
-- toolkit that idles at 2% CPU and one that idles at 20%.

local utf8x = require("modules.core.utf8x")
local bidi = require("modules.core.bidi")
local bidilayout = require("modules.core.bidilayout")

local text = {}

--: Cache entries are keyed by font (weak, so a released font's cache goes with it), then by
--: width and content. Capped: a long-lived window editing a log is not a memory leak.
--:
--: Each cache has two generations. Entries go into `now`; when `now` holds `limit` of them it
--: becomes `old` and a fresh `now` starts, and a hit in `old` is carried forward. A screen
--: that draws the same strings every frame keeps hitting, and memory stays under twice the
--: limit, without a sweep or a clock.
local function generations(limit)
  return setmetatable({}, { __mode = "k", __index = function(caches, font)
    local cache = { now = {}, old = {}, count = 0, limit = limit }
    caches[font] = cache
    return cache
  end })
end

local function remember(cache, key, value)
  if cache.count >= cache.limit then
    cache.old, cache.now, cache.count = cache.now, {}, 0
  end
  cache.now[key] = value
  cache.count = cache.count + 1
  return value
end

-- A cache keyed by font, width, then content: the width level keeps the key a plain lookup
-- (no string built per call). Returns the cached value or nil.
local function recall2(cache, width, content)
  local row = cache.now[width]
  local value = row and row[content]
  if value ~= nil then return value end
  row = cache.old[width]
  value = row and row[content]
  if value == nil then return nil end
  local fresh = cache.now[width]
  if not fresh then fresh = {}; cache.now[width] = fresh end
  fresh[content] = value
  return value
end

local function remember2(cache, width, content, value)
  if width ~= width then return value end   -- NaN cannot be a key; it is simply not kept
  if cache.count >= cache.limit then
    cache.old, cache.now, cache.count = cache.now, {}, 0
  end
  local row = cache.now[width]
  if not row then row = {}; cache.now[width] = row end
  row[content] = value
  cache.count = cache.count + 1
  return value
end

local wrap_cache = generations(2048)
local width_cache = generations(8192)
local ellipsis_cache = generations(8192)

-- Widths and ellipses are remembered only for a host font (userdata: its metrics are fixed
-- once it is made). A table font is a test's or a port's, and is asked every time, as before.
local function host_font(font)
  return type(font) == "userdata"
end

-- `font:getWidth`, remembered per font and string. A label measures the same string every
-- frame, and a measurement is a call into the host's font engine.
local function width_of(font, content)
  if not host_font(font) then return font:getWidth(content) end
  local cache = width_cache[font]
  local value = cache.now[content]
  if value ~= nil then return value end
  value = cache.old[content]
  if value == nil then value = font:getWidth(content) end
  return remember(cache, content, value)
end

-- `font:getHeight`, remembered per host font: every label and button asks it once a frame.
local heights = setmetatable({}, { __mode = "k" })
local function height_of(font)
  if not host_font(font) then return font:getHeight() end
  local value = heights[font]
  if not value then
    value = font:getHeight()
    heights[font] = value
  end
  return value
end

local WHITE = { 1, 1, 1, 1 }

--- Line height as a multiple of the face. 1.38 is dense enough for a table and loose enough
--- to read; every widget uses this so a list row and a paragraph agree about leading.
local LINE = 1.38

function text.line_height(font, factor)
  return math.floor(height_of(font) * (factor or LINE) + 0.5)
end

--- The `y` that centres **one line of a font** in a box of height `height`, starting at `top`.
---
--- Centring a single line is not the same sum as centring a paragraph. The glyph box a backend paints is
--- `font:getHeight()` tall; `line_height` is taller on purpose, so a wrapped paragraph has leading between
--- lines. Using the taller number for a single line lifts the text by `(line_height - getHeight) / 2`,
--- which reads as "the label is not centred".
---
--- A caller that *wants* the leading (a multi-line block, or a deliberately loose row) passes `height` as the line
--- height; the difference is which box it says it is centring in.
function text.middle(top, height, font)
  return top + (height - (height_of(font) or 0)) / 2
end

--- Greedy word wrap, used when a backend's font has no `getWrap`. Explicit newlines are
--- always honoured, and a word wider than the line is broken rather than allowed to overflow.
local function greedy(font, content, width)
  local lines = {}
  width = math.max(1, width)
  for paragraph in (content .. "\n"):gmatch("([^\n]*)\n") do
    if paragraph == "" then
      lines[#lines + 1] = ""
    else
      local line = ""
      for word in paragraph:gmatch("%S+%s*") do
        local candidate = line .. word
        if line ~= "" and font:getWidth(candidate) > width then
          lines[#lines + 1] = line
          line = word
        else
          line = candidate
        end
        -- Break a single word that cannot fit on any line.
        while font:getWidth(line) > width and #line > 1 do
          local cut = #line
          while cut > 1 and font:getWidth(line:sub(1, cut)) > width do cut = cut - 1 end
          lines[#lines + 1] = line:sub(1, cut)
          line = line:sub(cut + 1)
        end
      end
      lines[#lines + 1] = line:gsub("%s+$", "")
    end
  end
  if #lines == 0 then lines[1] = "" end
  return lines
end

--- The visual lines a string becomes at `width`. Cached; returns the same table every frame,
--- so callers must not mutate it.
function text.wrap(content, font, width)
  content = content == nil and "" or tostring(content)
  local cache = wrap_cache[font]
  local cached = recall2(cache, width, content)
  if cached then return cached end
  local lines
  if font.getWrap and width > 0 then
    local ok, _, wrapped = pcall(font.getWrap, font, content, width)
    if ok and wrapped then lines = wrapped end
  end
  if not lines then lines = greedy(font, content, width) end
  return remember2(cache, width, content, lines)
end

function text.measure(font, content)
  return width_of(font, content or "")
end

--- The width a string actually occupies when drawn, which is not the logical width for
--- shaped Arabic (ligatures) or a bidi line.
function text.width(font, content)
  if bidi.is_rtl(content) then return bidilayout.width(content, font) end
  return width_of(font, content or "")
end

--- Height of `content` wrapped to `width`, in pixels.
function text.height(content, font, width, factor)
  return #text.wrap(content, font, width) * text.line_height(font, factor)
end

local ellipsize

--- A single line cut to `width` with an ellipsis, measured, never guessed. Remembered per
--- host font, width and string: the cut is a search of measurements, and a label asks for
--- the same one every frame.
function text.ellipsize(content, font, width)
  content = content == nil and "" or tostring(content)
  if width <= 0 then return "" end
  if not host_font(font) then return ellipsize(content, font, width) end
  local cache = ellipsis_cache[font]
  local shown = recall2(cache, width, content)
  if shown ~= nil then return shown end
  return remember2(cache, width, content, ellipsize(content, font, width))
end

function ellipsize(content, font, width)
  if bidi.is_rtl(content) then
    local layout = bidilayout.line(content, font)
    if layout.width <= width then return content end
    local total = utf8x.len(content)
    local cut = total
    while cut > 0 and bidilayout.width(utf8x.sub(content, 1, cut) .. "...", font) > width do
      cut = cut - 1
    end
    return utf8x.sub(content, 1, cut) .. "..."
  end
  if width_of(font, content) <= width then return content end
  local dots = "..."
  local budget = width - width_of(font, dots)
  if budget <= 0 then return "" end
  -- Back off whole codepoints: cutting mid-sequence produces a replacement glyph.
  local total = utf8x.len(content)
  local cut = total
  while cut > 0 and font:getWidth(utf8x.sub(content, 1, cut)) > budget do
    cut = cut - 1
  end
  return utf8x.sub(content, 1, cut) .. dots
end

-- -- shadow and outline ---------------------------------------------------

-- Readable over a busy scene without a plate: offset copies of the line, drawn first, in a dark colour.
-- Each copy is one more print of a string the font has already shaped, so the cost is the copies
-- (a shadow 1, an outline 8), not a second layout.
local SHADOW_COLOR = { 0, 0, 0, 0.85 }
local OUTLINE_COLOR = { 0, 0, 0, 0.9 }
local RING = { { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }

-- The decoration fades with the text: a label drawn at half alpha gets a half-alpha shadow.
local function faded(color, alpha)
  if alpha >= 1 then return color end
  return { color[1], color[2], color[3], (color[4] or 1) * alpha }
end

-- `runs` is flat {string, x, y, ...}, already rounded.
local function decorate(backend, runs, opts, alpha)
  local shadow, outline = opts.shadow, opts.outline
  if shadow then
    if shadow == true then shadow = {} end
    local dx, dy = shadow.dx or 1, shadow.dy or 1
    backend.set_color(faded(shadow.color or SHADOW_COLOR, alpha))
    for index = 1, #runs, 3 do
      backend.print(runs[index], runs[index + 1] + dx, runs[index + 2] + dy, true)
    end
  end
  if outline then
    if outline == true then outline = {} end
    local width = outline.width or 1
    backend.set_color(faded(outline.color or OUTLINE_COLOR, alpha))
    for _, offset in ipairs(RING) do
      local ox, oy = offset[1] * width, offset[2] * width
      for index = 1, #runs, 3 do
        backend.print(runs[index], runs[index + 1] + ox, runs[index + 2] + oy, true)
      end
    end
  end
end

--- Draw one line. `opts`: font, color, align ("left"|"right"|"center"), width (for align),
--- shadow (true | {dx = 1, dy = 1, color = {0,0,0,0.85}}): one offset copy under the text,
--- outline (true | {width = 1, color = {0,0,0,0.9}}): eight copies around it. Both fade with
--- `color`'s alpha. Returns the advance width.
function text.draw(backend, content, x, y, opts)
  opts = opts or {}
  local font = opts.font
  if not font then error("text.draw: opts.font is required", 2) end
  local shown = content == nil and "" or tostring(content)
  local color = opts.color or WHITE
  local decorated = opts.shadow or opts.outline
  backend.set_font(font)
  if not decorated then backend.set_color(color) end

  local runs, advance
  -- A string with no RTL is drawn as one run: the common case pays for one width call.
  if bidi.is_rtl(shown) then
    local layout = bidilayout.line(shown, font)
    local draw_x = x
    if opts.width and opts.align == "right" then
      draw_x = x + opts.width - layout.width
    elseif opts.width and opts.align == "center" then
      draw_x = x + (opts.width - layout.width) / 2
    end
    runs = {}
    for _, segment in ipairs(layout.segments) do
      runs[#runs + 1] = segment.display
      runs[#runs + 1] = math.floor(draw_x + segment.x)
      runs[#runs + 1] = math.floor(y)
    end
    advance = layout.width
  else
    advance = width_of(font, shown)
    local draw_x = x
    if opts.width and opts.align == "right" then
      draw_x = x + opts.width - advance
    elseif opts.width and opts.align == "center" then
      draw_x = x + (opts.width - advance) / 2
    end
    if not decorated then
      backend.print(shown, math.floor(draw_x), math.floor(y))
      return advance
    end
    runs = { shown, math.floor(draw_x), math.floor(y) }
  end

  if decorated then
    decorate(backend, runs, opts, color[4] or 1)
    backend.set_color(color)
  end
  for index = 1, #runs, 3 do
    backend.print(runs[index], runs[index + 1], runs[index + 2])
  end
  return advance
end

--- Draw wrapped text. Returns the height used. `opts.shadow` and `opts.outline` are as `text.draw`.
function text.paragraph(backend, content, x, y, width, opts)
  opts = opts or {}
  local font = assert(opts.font, "text.paragraph: opts.font is required")
  local lh = text.line_height(font, opts.line_height)
  local lines = text.wrap(content, font, width)
  local limit = opts.limit
  local align = opts.align
  if not align and bidi.base_direction(content) == "rtl" then align = "right" end
  local used = 0
  -- One options table for every line: text.draw only reads it.
  local line_opts = {
    font = font, color = opts.color, align = align, width = width,
    shadow = opts.shadow, outline = opts.outline,
  }
  for _, line in ipairs(lines) do
    if limit and y + used + lh > limit then break end
    text.draw(backend, line, x, y + used, line_opts)
    used = used + lh
  end
  return used
end

--- The x offset of `caret` inside `content`, measured on the real font. Bidi text maps a
--- logical caret to a visual x; in an RTL run the line's start is its right edge.
function text.caret_x(font, content, caret)
  if caret <= 0 then
    if bidi.is_rtl(content) then return bidilayout.caret_x(bidilayout.line(content, font), font, 0) end
    return 0
  end
  if bidi.is_rtl(content) then
    return bidilayout.caret_x(bidilayout.line(content, font), font, caret)
  end
  return font:getWidth(utf8x.sub(content, 1, caret))
end

--- Logical caret nearest to `x`, ignoring bidi. Wrapping measures logical prefixes.
function text.caret_at_ltr(font, content, x)
  local total = utf8x.len(content)
  if total == 0 then return 0 end
  if x <= 0 then return 0 end
  if x >= font:getWidth(content) then return total end
  local low, high = 0, total
  while low < high do
    local mid = math.floor((low + high) / 2)
    local width = font:getWidth(utf8x.sub(content, 1, mid))
    if width < x then
      low = mid + 1
    else
      high = mid
    end
  end
  local before = low > 0 and font:getWidth(utf8x.sub(content, 1, low - 1)) or 0
  local after = font:getWidth(utf8x.sub(content, 1, low))
  if math.abs(x - before) <= math.abs(after - x) then return low - 1 end
  return low
end

--- Which caret is nearest to `x`, bidi-aware.
function text.caret_at(font, content, x)
  if bidi.is_rtl(content) then
    return bidilayout.caret_at(bidilayout.line(content, font), font, x)
  end
  return text.caret_at_ltr(font, content, x)
end

return text
