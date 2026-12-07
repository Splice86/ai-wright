-- Rich text: a span list, laid out, drawn, and hit-tested.
--
-- A paragraph with three colours, one bold word and a link is not a different widget from a
-- label -- it is a *span list* plus a layout. Keeping `layout` pure (no backend, no ui, no
-- clock) is what makes wrapping testable without a window, and it is what lets a caller
-- measure a note before deciding how tall the panel has to be.
--
-- Wrapping is greedy and it happens *across* spans: a style change mid-line is normal, so the
-- wrapper cannot work one span at a time. It tokenises the whole list into words, spaces and
-- explicit breaks first, then fills lines. A bold word at the end of a line therefore wraps
-- exactly like a plain one, and a link keeps its style on both halves when it wraps.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local utf8x = require("modules.core.utf8x")

local rich = {}

local LINE = 1.38

--- Split the span list into atoms: a run of non-space, a run of space, or an explicit break.
--- Each atom carries its own resolved style, which is why the filler below never has to think
--- about spans at all -- only about widths.
local function tokenise(spans, font, color)
  local atoms = {}
  local link_serial = 0
  for _, span in ipairs(spans or {}) do
    local style = {
      font = span.font or font,
      color = span.color or color,
      underline = span.underline == true,
      link = span.link,
    }
    -- One logical link keeps one index across however many atoms and lines it becomes.
    if style.link then
      link_serial = link_serial + 1
      style.link_index = link_serial
    end
    -- \r\n and a lone \r both mean one break; a note pasted from a terminal arrives with both.
    local content = tostring(span.text == nil and "" or span.text):gsub("\r\n", "\n"):gsub("\r", "\n")
    local i, n = 1, #content
    while i <= n do
      local c = content:sub(i, i)
      if c == "\n" then
        atoms[#atoms + 1] = { kind = "break", style = style }
        i = i + 1
      elseif c == " " or c == "\t" then
        local _, stop = content:find("^[ \t]+", i)
        stop = stop or i
        atoms[#atoms + 1] = { kind = "space", text = content:sub(i, stop), style = style }
        i = stop + 1
      else
        -- Non-space runs stop at ASCII space only: U+00A0 is a no-break space and must stay
        -- glued to its word, which falls out for free because its bytes are not 0x20.
        local _, stop = content:find("^[^ \t\n]+", i)
        stop = stop or n
        atoms[#atoms + 1] = { kind = "word", text = content:sub(i, stop), style = style }
        i = stop + 1
      end
    end
  end
  return atoms
end

--- Lay out spans at `width`. Pure: same spans, same width, same opts, same table shape.
--- `opts`: font (required), color, line_height (leading factor, default 1.38).
--- Returns { lines = { { segments = {...}, y =, height = } }, height = }.
function rich.layout(spans, width, opts)
  opts = opts or {}
  local font = assert(opts.font, "rich.layout: opts.font is required")
  local factor = opts.line_height or LINE
  local base = text.line_height(font, factor)
  -- A nil width means "do not wrap": a caller that has not measured anything yet should get
  -- one long line rather than one codepoint per line.
  width = width == nil and math.huge or math.max(1, width)

  local layout = { lines = {}, height = 0 }
  local line, x
  local function start_line()
    line = { segments = {}, y = 0, height = base }
    layout.lines[#layout.lines + 1] = line
    x = 0
  end
  start_line()

  local function place(piece, piece_w, style, is_space)
    local link_piece = nil
    -- Spaces belong to the link visually but are not clickable on their own; counting only
    -- word segments keeps the zone ids stable and lets the space be skipped below.
    if style.link and not is_space then
      style.link_piece = (style.link_piece or 0) + 1
      link_piece = style.link_piece
    end
    line.segments[#line.segments + 1] = {
      text = piece, x = x, w = piece_w,
      font = style.font, color = style.color,
      underline = style.underline or nil, link = style.link,
      link_index = style.link_index, link_piece = link_piece,
      space = is_space or nil,
    }
    -- A line is as tall as the tallest face on it, so a 21px word in a 14px paragraph cannot
    -- collide with the line below it.
    local height = text.line_height(style.font, factor)
    if height > line.height then line.height = height end
    x = x + piece_w
  end

  --- A space at the end of a line is invisible, so dropping it is what makes wrapped text
  --- flush instead of ragged by one space. `ai-wright.text` does the same; two wrappers that
  --- disagree about trailing space produce paragraphs that jump when you switch APIs.
  local function trim()
    while #line.segments > 0 and line.segments[#line.segments].space do
      line.segments[#line.segments] = nil
    end
  end

  local function wrap_line()
    trim()
    start_line()
  end

  for _, atom in ipairs(tokenise(spans, font, opts.color)) do
    local style = atom.style
    if atom.kind == "break" then
      wrap_line()
    elseif atom.kind == "space" then
      -- Leading indentation is a paragraph style, not a glyph: skip it at the start of a line.
      if #line.segments > 0 then place(atom.text, style.font:getWidth(atom.text), style, true) end
    else
      local remaining = atom.text
      while remaining ~= "" do
        local piece_w = style.font:getWidth(remaining)
        if x + piece_w <= width then
          place(remaining, piece_w, style)
          remaining = ""
        elseif x > 0 then
          -- Does not fit after what is already here: break before the word, not inside it.
          wrap_line()
        else
          -- It does not fit on a line of its own either -- a URL, a hash, a long compound.
          -- Break by codepoint so we never emit half a UTF-8 sequence, and take at least one
          -- codepoint so a width narrower than a glyph still terminates.
          local total = utf8x.len(remaining)
          local take = total
          while take > 1 and style.font:getWidth(utf8x.sub(remaining, 1, take)) > width do
            take = take - 1
          end
          local piece = utf8x.sub(remaining, 1, take)
          place(piece, style.font:getWidth(piece), style)
          remaining = utf8x.sub(remaining, take + 1, total)
        end
      end
    end
  end
  trim()

  -- Heights are known only once every line has seen every font on it; assign y afterwards.
  local y = 0
  for _, each in ipairs(layout.lines) do
    each.y = y
    y = y + each.height
  end
  layout.height = y
  return layout
end

--- Height and lines for a span list. `measure` is `layout` without the ceremony: the common
--- caller wants one number for the panel and never touches the segments.
function rich.measure(spans, width, opts)
  local layout = rich.layout(spans, width, opts)
  return layout.height, layout.lines, layout
end

--- Draw a layout at `x, y`. Segments go at their own offsets with their own font and colour;
--- an underlined segment gets a 1px rule under the glyphs.
function rich.draw(ui, layout, x, y)
  x, y = x or 0, y or 0
  for _, line in ipairs(layout.lines) do
    for _, segment in ipairs(line.segments) do
      local sx = math.floor(x + segment.x)
      local sy = math.floor(y + line.y)
      text.draw(ui.backend, segment.text, sx, sy, { font = segment.font, color = segment.color })
      if segment.underline then
        -- Under the face, not under the line box: `line.height` carries leading, so anchoring
        -- the rule to it would leave the underline floating below the descenders.
        local ry = sy + segment.font:getHeight() - 1
        ui.backend.set_color(segment.color)
        ui.backend.line(sx, ry, sx + math.floor(segment.w), ry)
      end
    end
  end
  return layout.height
end

--- The span list as one flat string, for the text zone's accessible label.
local function plain(spans)
  local bits = {}
  for _, span in ipairs(spans or {}) do
    bits[#bits + 1] = (tostring(span.text == nil and "" or span.text):gsub("%s+", " "))
  end
  return (table.concat(bits):gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Draw a span list inside `rect`, clipped, with one zone for the paragraph and one zone per
--- visible link segment. Returns the link id that was clicked (or nil) and the content height.
--- `o`: id, rect, spans, on_link, font, color, line_height.
function rich.widget(ui, o)
  local id = assert(o.id, "rich.widget: an id is required")
  local r = o.rect
  local layout = rich.layout(o.spans, r.w, {
    font = o.font or ui.theme.font.body,
    color = o.color or ui.theme.color.ink,
    line_height = o.line_height,
  })

  -- Clipped, not squashed: a note taller than its box is the caller's scroll problem, and a
  -- half-drawn line of text is worse than a cut-off one.
  if r.w > 0 and r.h > 0 then
    ui.backend.push_clip(r.x, r.y, r.w, r.h)
    rich.draw(ui, layout, r.x, r.y)
    ui.backend.pop_clip()
  end

  -- The paragraph is one zone so a screen reader reads it as a sentence; the link zones below
  -- are registered *after* it and so win the backwards hit test.
  ui:zone({ id = id, rect = r, role = "text", label = plain(o.spans) })

  -- One zone per link per line: the words of "this is a link" and the spaces between them are
  -- one target, so a one-letter word is not a target of its own a finger cannot hit.
  local zones, pieces = {}, {}
  for _, line in ipairs(layout.lines) do
    local open = nil
    for _, segment in ipairs(line.segments) do
      if segment.link and open and segment.link_index == open.index then
        if not segment.space then open.right, open.text = segment.x + segment.w, open.text .. open.pending .. segment.text end
        open.pending = segment.space and (open.pending .. segment.text) or ""
      elseif segment.link and segment.link_piece and segment.w > 0 then
        open = { index = segment.link_index, link = segment.link, left = segment.x,
          right = segment.x + segment.w, text = segment.text, pending = "", line = line }
        zones[#zones + 1] = open
      else
        open = nil
      end
    end
  end
  local minimum = ui.theme.min_target or 0
  local shown = {}
  for _, zone in ipairs(zones) do
    pieces[zone.index] = (pieces[zone.index] or 0) + 1
    -- The id comes from layout order, not from how many links happen to be visible: a
    -- link that scrolls out of the rect must not renumber the ones below it.
    zone.id = tostring(id) .. ":link:" .. tostring(zone.index)
    if pieces[zone.index] > 1 then zone.id = zone.id .. ":" .. tostring(pieces[zone.index]) end
    zone.box = rect.intersect(rect.new(r.x + zone.left, r.y + zone.line.y, zone.right - zone.left,
      zone.line.height), r)
    if zone.box then
      zone.hit = rect.grow_to(zone.box, minimum, r)
      shown[#shown + 1] = zone
    end
  end
  -- Grown targets must not take each other's presses: where two would meet, they split the
  -- gap between the words they serve.
  for i = 1, #shown do
    for j = i + 1, #shown do
      local a, b = shown[i], shown[j]
      if rect.overlaps(a.hit, b.hit) then
        if b.box.y < a.box.y then a, b = b, a end
        if a.box.y + a.box.h <= b.box.y then
          local mid = math.floor((a.box.y + a.box.h + b.box.y) / 2)
          a.hit = rect.new(a.hit.x, a.hit.y, a.hit.w, math.min(a.hit.y + a.hit.h, mid) - a.hit.y)
          b.hit = rect.new(b.hit.x, math.max(b.hit.y, mid), b.hit.w, b.hit.y + b.hit.h - math.max(b.hit.y, mid))
        else
          if b.box.x < a.box.x then a, b = b, a end
          local mid = math.floor((a.box.x + a.box.w + b.box.x) / 2)
          a.hit = rect.new(a.hit.x, a.hit.y, math.min(a.hit.x + a.hit.w, mid) - a.hit.x, a.hit.h)
          b.hit = rect.new(math.max(b.hit.x, mid), b.hit.y, b.hit.x + b.hit.w - math.max(b.hit.x, mid), b.hit.h)
        end
      end
    end
  end
  local clicked
  for _, zone in ipairs(shown) do
    ui:zone({ id = zone.id, rect = zone.hit, role = "link", label = zone.text, cursor = "hand" })
    if ui:clicked(zone.id) then clicked = zone.link end
  end

  if clicked ~= nil and o.on_link then o.on_link(clicked) end
  return clicked, layout.height
end

return rich
