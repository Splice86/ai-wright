-- Batch: reorder a frame's draws so LÖVE can batch them, without changing the picture.
--
-- LÖVE 11 joins consecutive draws into one GPU draw call while nothing but the colour
-- changes. A different texture (shapes have none, text uses its font's, an image its own),
-- a scissor (even the same rect, set again), a shader, a blend mode or a canvas ends the
-- batch. A UI that draws "box, its label, box, its label" therefore costs a draw call per
-- draw. This module records the draws instead, then submits them grouped by texture and
-- scissor, moving a draw earlier only past draws whose pixels it cannot touch.
--
--   local Batch = require("modules.core.batch")
--   local order = Batch.plan({                  -- the pure planner, on plain tables
--     { key = "shape", x = 0,  y = 0, w = 10, h = 10 },
--     { key = "font",  x = 2,  y = 2, w = 6,  h = 6 },   -- over the first: stays after it
--     { key = "shape", x = 20, y = 0, w = 10, h = 10 },  -- touches neither: joins the first
--   })                                          -- { 1, 3, 2 }: two batches, not three
--
--   local planner = Batch.planner({ cell = 32 })  -- the same, allocation-free, for a frame
--   planner:begin(width, height); planner:add(key, clip, x1, y1, x2, y2) ... ; planner:plan()
--
--   local rec = Batch.recorder(love.graphics)     -- what the LÖVE backend uses
--   rec:set_color(r, g, b, a); rec:set_font(font); rec:set_clip(id, x, y, w, h)
--   rec:rect(...); rec:line(...); rec:circle(...); rec:polygon(...); rec:print(...); rec:image(...)
--   rec:flush()                                   -- submit everything pending, reordered
--
-- The rule that keeps the picture: two draws keep their relative order whenever their
-- screen-space bounds overlap. Draws that do not overlap cannot see each other's pixels,
-- so any order between them gives the same frame. Bounds are conservative: outlines grow by
-- their line width (and the miter at each corner), text by a margin for glyphs that overhang
-- their advance box, everything is carried through the current transform. A draw entirely
-- inside its clip needs no scissor, so it batches with unclipped draws; one entirely outside
-- is dropped (the scissor would have discarded every pixel of it).
--
-- How the planner places draw `c`, in recorded order: find `k`, the latest batch holding a
-- draw that overlaps `c` (a uniform grid of cells keeps this near O(1) per draw). Any batch
-- at or after `k` with the same texture and scissor can take `c` at its end; the latest such
-- batch does, or `c` starts a new batch. Batches are submitted in creation order, each in
-- insertion order, so everything `c` overlaps is still drawn before it, and everything
-- recorded after `c` that overlaps it lands in `c`'s batch or a later one.
--
-- What the planner never sees: anything that is not a recorded draw. A shader, a blend
-- mode, a transform push or pop, a canvas switch, a clear, or a direct `love.graphics` call
-- is a barrier: the backend flushes before it. See "Draw batching (opt-in)" in
-- docs/PERFORMANCE.md.
--
-- Boundaries: pure Lua. The planner touches nothing; the recorder calls only the graphics
-- table it was given (love.graphics, or a recorder in a spec). Both reuse their tables
-- across frames, so a steady frame makes no garbage.

local Batch = {}

local floor, max, min, abs, sqrt, ceil = math.floor, math.max, math.min, math.abs, math.sqrt, math.ceil
local HUGE = math.huge
local BIG_CELLS = 48     -- a draw over more cells than this goes in the planner's short "big" list

-- -- the planner ------------------------------------------------------------

local Planner = {}
Planner.__index = Planner

--- A reusable planner. `opts.cell` is the grid cell in pixels (default 32); `opts.width` and
--- `opts.height` the first area (`begin` sets it again per frame). Draws outside the area are
--- filed in its edge cells: still correct, only slower to look up.
function Batch.planner(opts)
  opts = opts or {}
  local self = setmetatable({
    cell = opts.cell or 32,
    n = 0, m = 0, gen = 0,
    x1 = {}, y1 = {}, x2 = {}, y2 = {}, of = {}, nxt = {},
    b_key = {}, b_clip = {}, b_prev = {}, b_head = {}, b_tail = {},
    -- key -> latest batch with that key, valid while last_gen[key] == gen. Weak keys: an image
    -- drawn once is not kept alive by having been batched.
    last = setmetatable({}, { __mode = "k" }), last_gen = setmetatable({}, { __mode = "k" }),
    clip_last = {}, clips_used = {},   -- scissor -> latest batch under it, cleared per `begin`
    cells = {}, counts = {}, tops = {}, stamps = {}, cols = 1, rows = 1, ncells = 0,
    big = {}, nbig = 0,
    order = {},
  }, Planner)
  self:begin(opts.width or 1024, opts.height or 640)
  return self
end

--- Start a new set of draws over an area `width` x `height` (the screen, or the canvas).
function Planner:begin(width, height)
  local cell = self.cell
  local cols, rows = max(1, ceil((width or 1) / cell)), max(1, ceil((height or 1) / cell))
  local ncells = cols * rows
  -- Cells are emptied lazily, when a draw first touches them in this set (`stamps`): a flush
  -- of three draws does not pay for clearing a thousand cells.
  local counts, cells, tops, stamps = self.counts, self.cells, self.tops, self.stamps
  for index = self.ncells + 1, ncells do
    counts[index], tops[index], stamps[index] = 0, 0, 0
    if not cells[index] then cells[index] = {} end
  end
  if ncells > self.ncells then self.ncells = ncells end
  self.cols, self.rows = cols, rows
  self.n, self.m, self.nbig = 0, 0, 0
  self.gen = self.gen + 1
  local used, clip_last = self.clips_used, self.clip_last
  for index = #used, 1, -1 do
    clip_last[used[index]] = nil
    used[index] = nil
  end
  return self
end

--- Record one draw: `key` is what it batches by (a texture; any value but nil), `clip` its
--- scissor (0 or false: none; else a value equal only to draws under the same scissor), and
--- x1, y1, x2, y2 its screen bounds (x1 < x2, y1 < y2; may be +-math.huge). Returns its index.
function Planner:add(key, clip, x1, y1, x2, y2)
  local n = self.n + 1
  self.n = n
  clip = clip or 0
  local X1, Y1, X2, Y2, of = self.x1, self.y1, self.x2, self.y2, self.of
  X1[n], Y1[n], X2[n], Y2[n], of[n] = x1, y1, x2, y2, 0

  local cell, cols, rows = self.cell, self.cols, self.rows
  local cx1 = x1 == -HUGE and 0 or min(cols - 1, max(0, floor(x1 / cell)))
  local cx2 = x2 == HUGE and cols - 1 or min(cols - 1, max(0, floor(x2 / cell)))
  local cy1 = y1 == -HUGE and 0 or min(rows - 1, max(0, floor(y1 / cell)))
  local cy2 = y2 == HUGE and rows - 1 or min(rows - 1, max(0, floor(y2 / cell)))

  -- k: the latest batch holding a draw this one overlaps. Once it is the newest batch no
  -- other draw can raise it, so the rest of the scan only files the draw. A cell whose
  -- latest batch is not past k cannot raise it either (`tops`).
  local k, m, gen = 0, self.m, self.gen
  -- A big draw (a panel, a backdrop) is kept in one short list every draw checks, instead of
  -- being filed in hundreds of cells.
  local big, nbig = self.big, self.nbig
  for i = nbig, 1, -1 do
    local j = big[i]
    local bj = of[j]
    if bj > k and X1[j] < x2 and x1 < X2[j] and Y1[j] < y2 and y1 < Y2[j] then
      k = bj
      if k == m then break end
    end
  end
  local cells, counts, tops, stamps = self.cells, self.counts, self.tops, self.stamps
  if (cx2 - cx1 + 1) * (cy2 - cy1 + 1) > BIG_CELLS then
    nbig = nbig + 1
    big[nbig] = n
    self.nbig = nbig
    -- It scans every cell it covers, but is filed in none.
    for cy = cy1, cy2 do
      local base = cy * cols + 1
      for cx = cx1, cx2 do
        local c = base + cx
        if stamps[c] == gen and tops[c] > k then
          local list = cells[c]
          for i = counts[c], 1, -1 do
            local j = list[i]
            local bj = of[j]
            if bj > k and X1[j] < x2 and x1 < X2[j] and Y1[j] < y2 and y1 < Y2[j] then
              k = bj
              if k == m then break end
            end
          end
        end
      end
    end
    cx2 = cx1 - 1                     -- so the filing loops below do nothing
  end
  for cy = cy1, cy2 do
    local base = cy * cols + 1
    for cx = cx1, cx2 do
      local c = base + cx
      if stamps[c] ~= gen then stamps[c], counts[c], tops[c] = gen, 0, 0 end
      local list, count = cells[c], counts[c]
      if tops[c] > k then
        for i = count, 1, -1 do         -- newest first: the highest batch tends to come early
          local j = list[i]
          local bj = of[j]
          if bj > k and X1[j] < x2 and x1 < X2[j] and Y1[j] < y2 and y1 < Y2[j] then
            k = bj
            if k == m then break end
          end
        end
      end
      list[count + 1] = n
      counts[c] = count + 1
    end
  end

  -- The latest batch at or after k with the same key and scissor takes it. Unclipped batches
  -- are chained per key, so the latest one is the only candidate; clipped ones are chained
  -- per scissor (a scissor holds a few keys at most), and the chain is walked down to k.
  local b_key, b_prev = self.b_key, self.b_prev
  local b, head
  if clip == 0 then
    head = self.last_gen[key] == gen and self.last[key] or 0
    b = head
  else
    head = self.clip_last[clip] or 0
    b = head
    while b > 0 and b >= k and b_key[b] ~= key do b = b_prev[b] end
  end
  local nxt = self.nxt
  nxt[n] = 0
  if b > 0 and b >= k then
    nxt[self.b_tail[b]] = n
    self.b_tail[b] = n
    of[n] = b
  else
    m = m + 1
    b = m
    self.m = m
    b_key[m], self.b_clip[m], b_prev[m] = key, clip, head
    self.b_head[m], self.b_tail[m] = n, n
    if clip == 0 then
      self.last[key], self.last_gen[key] = m, gen
    else
      if head == 0 then
        local used = self.clips_used
        used[#used + 1] = clip
      end
      self.clip_last[clip] = m
    end
    of[n] = m
  end
  -- Each cell it was filed in now holds a draw in batch b (none, for a big draw).
  for cy = cy1, cy2 do
    local base = cy * cols + 1
    for cx = cx1, cx2 do
      local c = base + cx
      if tops[c] < b then tops[c] = b end
    end
  end
  return n
end

--- The submission order: an array of draw indices (reused: read it before the next `plan`),
--- the number of draws, and the number of batches.
function Planner:plan()
  local order, nxt, head = self.order, self.nxt, self.b_head
  local at = 0
  for b = 1, self.m do
    local i = head[b]
    while i ~= 0 do
      at = at + 1
      order[at] = i
      i = nxt[i]
    end
  end
  for index = at + 1, #order do order[index] = nil end
  return order, at, self.m
end

--- Which batch draw `index` went into (1 = submitted first).
function Planner:batch_of(index)
  return self.of[index]
end

--- The planner on plain tables, for a spec or a tool: `commands` = { { key, clip?, x, y, w, h },
--- ... } in recorded order. Returns a new array of indices in submission order, and the batch count.
function Batch.plan(commands, opts)
  local planner = Batch.planner(opts)
  for _, c in ipairs(commands) do
    planner:add(c.key, c.clip or 0, c.x, c.y, c.x + c.w, c.y + c.h)
  end
  local order, count, batches = planner:plan()
  local out = {}
  for index = 1, count do out[index] = order[index] end
  return out, batches
end

-- -- the recorder -----------------------------------------------------------

local SHAPE = setmetatable({}, { __tostring = function() return "shape" end })
Batch.SHAPE = SHAPE   -- the key every untextured draw shares

local RECT, LINE, CIRCLE, POLYGON, PRINT, IMAGE = 1, 2, 3, 4, 5, 6

local Recorder = {}
Recorder.__index = Recorder

--- A recorder that submits to `graphics` (love.graphics, or anything with the same names:
--- setColor, setFont, getFont, setScissor, setLineWidth, getLineWidth, transformPoint,
--- getDimensions, rectangle, line, circle, polygon, print, draw, newQuad). `opts.cell` is the
--- planner's; `opts.text_margin` (default: an eighth of the line height, plus a pixel) is how
--- far a glyph may reach outside its advance box.
function Batch.recorder(graphics, opts)
  opts = opts or {}
  local self = setmetatable({
    graphics = graphics,
    planner = Batch.planner({ cell = opts.cell }),
    text_margin = opts.text_margin,
    cmds = {}, count = 0, started = false, color_stale = true, font_stale = true,
    r = 1, g = 1, b = 1, a = 1, font = nil,
    clip = 0, cx = 0, cy = 0, cw = 0, ch = 0,
    line_width = 1,
    ta = 1, tb = 0, tc = 0, td = 1, te = 0, tf = 0, identity = true,
    widths = setmetatable({}, { __mode = "k" }),
    stats = { flushes = 0, draws = 0, batches = 0, dropped = 0 },
  }, Recorder)
  return self
end

--- The colour the next draws take (components 0..1).
function Recorder:set_color(r, g, b, a)
  self.r, self.g, self.b, self.a = r, g, b, a or 1
  self.color_stale = false
end

--- The font the next prints take.
function Recorder:set_font(font)
  self.font = font
  self.font_stale = false
end

--- The scissor in force, in screen pixels: `id` names it (0 or nil: none), and must differ
--- from every other scissor's id in the same flush.
function Recorder:set_clip(id, x, y, w, h)
  if not id or id == 0 then
    self.clip = 0
  else
    self.clip, self.cx, self.cy, self.cw, self.ch = id, x, y, w, h
  end
  self.scissor_stale = true
end

--- The colour and font may have been changed behind the recorder's back (direct drawing):
--- the next draw that has not had `set_color`/`set_font` since takes the graphics' own.
function Recorder:resync()
  self.color_stale, self.font_stale = true, true
end

--- Drop every pending draw without submitting it (a frame that raised half way).
function Recorder:discard()
  for index = 1, self.count do
    local c = self.cmds[index]
    c.handle, c.text, c.font = nil, nil, nil
  end
  self.count = 0
  self.started = false
  self.color_stale, self.font_stale = true, true
end

--- How many draws are waiting.
function Recorder:pending()
  return self.count
end

-- The first draw after a flush reads what the frame looks like now: the transform (three
-- points give the affine), the line width, the size of the target.
local function start(self)
  local g = self.graphics
  local ox, oy = g.transformPoint(0, 0)
  local px, py = g.transformPoint(1, 0)
  local qx, qy = g.transformPoint(0, 1)
  self.ta, self.tb, self.tc, self.td, self.te, self.tf = px - ox, py - oy, qx - ox, qy - oy, ox, oy
  -- A direct draw since the last flush may have left another colour or font: draws that set
  -- none take that, as they would have without batching.
  if self.color_stale and g.getColor then self.r, self.g, self.b, self.a = g.getColor() end
  if self.font_stale and g.getFont then self.font = g.getFont() or self.font end
  self.color_stale, self.font_stale = false, false
  self.identity = self.ta == 1 and self.tb == 0 and self.tc == 0 and self.td == 1 and ox == 0 and oy == 0
  self.line_width = g.getLineWidth and g.getLineWidth() or 1
  local width, height = 1024, 640
  if g.getDimensions then width, height = g.getDimensions() end
  self.planner:begin(width, height)
  self.started = true
end

local function next_cmd(self)
  if not self.started then start(self) end
  local index = self.count + 1
  local c = self.cmds[index]
  if not c then
    c = {}
    self.cmds[index] = c
  end
  c.r, c.g, c.b, c.a = self.r, self.g, self.b, self.a
  return c
end

-- Local bounds to screen bounds, then the clip: inside it, no scissor; outside, dropped;
-- across its edge, the scissor and the clipped box. Commits the draw to the planner.
local function commit(self, c, key, x1, y1, x2, y2)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  if not self.identity and x1 ~= -HUGE then
    local a, b, cc, d, e, f = self.ta, self.tb, self.tc, self.td, self.te, self.tf
    local ax, ay = a * x1 + cc * y1 + e, b * x1 + d * y1 + f
    local bx, by = a * x2 + cc * y1 + e, b * x2 + d * y1 + f
    local qx, qy = a * x1 + cc * y2 + e, b * x1 + d * y2 + f
    local dx, dy = a * x2 + cc * y2 + e, b * x2 + d * y2 + f
    x1, x2 = min(ax, bx, qx, dx), max(ax, bx, qx, dx)
    y1, y2 = min(ay, by, qy, dy), max(ay, by, qy, dy)
  end
  local clip = self.clip
  if clip ~= 0 then
    local cx, cy = self.cx, self.cy
    local cx2, cy2 = cx + self.cw, cy + self.ch
    if x1 >= cx and y1 >= cy and x2 <= cx2 and y2 <= cy2 then
      clip = 0
    elseif x2 <= cx or x1 >= cx2 or y2 <= cy or y1 >= cy2 or self.cw <= 0 or self.ch <= 0 then
      self.stats.dropped = self.stats.dropped + 1
      return
    else
      x1, y1, x2, y2 = max(x1, cx), max(y1, cy), min(x2, cx2), min(y2, cy2)
      c.sx, c.sy, c.sw, c.sh = cx, cy, self.cw, self.ch
    end
  end
  c.clip = clip
  self.count = self.count + 1
  self.planner:add(key, clip, x1, y1, x2, y2)
end

-- How far an outline reaches past its path: half the width, the miter at a right angle
-- (half the width again times sqrt 2), and a pixel for the smooth line's fringe.
local function stroke_pad(width)
  return width * 0.71 + 1
end

--- rect(mode, x, y, w, h, radius, width): as backend.rect.
function Recorder:rect(mode, x, y, w, h, radius, width)
  local c = next_cmd(self)
  c.op, c.mode, c.x, c.y, c.w, c.h, c.radius = RECT, mode, x, y, w, h, radius or 0
  local pad = 0
  if mode == "line" then
    c.lw = width or self.line_width
    pad = stroke_pad(c.lw)
  end
  commit(self, c, SHAPE, x - pad, y - pad, x + w + pad, y + h + pad)
end

--- line(x1, y1, x2, y2, width): as backend.line.
function Recorder:line(x1, y1, x2, y2, width)
  local c = next_cmd(self)
  c.op, c.x, c.y, c.w, c.h = LINE, x1, y1, x2, y2
  c.lw = width or self.line_width
  local pad = c.lw * 0.5 + 1
  commit(self, c, SHAPE, min(x1, x2) - pad, min(y1, y2) - pad, max(x1, x2) + pad, max(y1, y2) + pad)
end

--- circle(mode, x, y, radius, width): as backend.circle.
function Recorder:circle(mode, x, y, radius, width)
  local c = next_cmd(self)
  c.op, c.mode, c.x, c.y, c.radius = CIRCLE, mode, x, y, radius
  local pad = 0
  if mode == "line" then
    c.lw = width or self.line_width
    pad = c.lw * 0.5 + 1
  end
  local r = abs(radius) + pad
  commit(self, c, SHAPE, x - r, y - r, x + r, y + r)
end

-- How far a closed outline's miter joins reach past its vertices: half the width over the
-- sine of half each corner's angle. A hairpin turn reaches arbitrarily far: unbounded.
local function miter_pad(points, count, width)
  local half = width * 0.5
  local reach = half
  for index = 1, count, 2 do
    local px, py = points[index], points[index + 1]
    local ax, ay = points[(index - 3) % count + 1], points[(index - 2) % count + 1]
    local bx, by = points[(index + 1) % count + 1], points[(index + 2) % count + 1]
    local ux, uy, vx, vy = ax - px, ay - py, bx - px, by - py
    local lu, lv = sqrt(ux * ux + uy * uy), sqrt(vx * vx + vy * vy)
    if lu > 0 and lv > 0 then
      local cos = (ux * vx + uy * vy) / (lu * lv)
      local sin_half = sqrt(max(0, (1 - cos) * 0.5))
      if sin_half < 1e-3 then return HUGE end
      reach = max(reach, half / sin_half)
    end
  end
  return reach + 1
end

--- polygon(mode, points, width): as backend.polygon. The points are copied.
function Recorder:polygon(mode, points, width)
  local c = next_cmd(self)
  c.op, c.mode = POLYGON, mode
  local own = c.points
  if not own then own = {}; c.points = own end
  local count = #points
  local x1, y1, x2, y2 = HUGE, HUGE, -HUGE, -HUGE
  for index = 1, count, 2 do
    local px, py = points[index], points[index + 1]
    own[index], own[index + 1] = px, py
    if px < x1 then x1 = px end
    if px > x2 then x2 = px end
    if py < y1 then y1 = py end
    if py > y2 then y2 = py end
  end
  for index = count + 1, #own do own[index] = nil end
  if count < 2 then x1, y1, x2, y2 = 0, 0, 0, 0 end
  local pad = 0
  if mode == "line" then
    c.lw = width or self.line_width
    pad = miter_pad(own, count, c.lw)
  end
  if pad == HUGE then
    commit(self, c, SHAPE, -HUGE, -HUGE, HUGE, HUGE)
  else
    commit(self, c, SHAPE, x1 - pad, y1 - pad, x2 + pad, y2 + pad)
  end
end

-- A font's width of a string, remembered per font (two generations, so the cache stays bounded).
local WIDTH_LIMIT = 8192
local function width_of(self, font, content)
  local cache = self.widths[font]
  if not cache then
    cache = { now = {}, old = {}, size = 0, height = font:getHeight(),
      line = font.getLineHeight and font:getLineHeight() or 1 }
    self.widths[font] = cache
  end
  local width = cache.now[content]
  if width then return width end
  width = cache.old[content] or font:getWidth(content)
  if cache.size >= WIDTH_LIMIT then
    cache.old, cache.now, cache.size = cache.now, {}, 0
  end
  cache.now[content] = width
  cache.size = cache.size + 1
  return width
end

--- print(content, x, y): as backend.print, at the colour and font in force. A coloured-text
--- table has no bounds the recorder can know, so it keeps its place against everything.
function Recorder:print(content, x, y)
  local c = next_cmd(self)
  local font = self.font or self.graphics.getFont()
  c.op, c.text, c.x, c.y, c.font = PRINT, content, x, y, font
  if type(content) ~= "string" then
    if type(content) == "number" then content = tostring(content); c.text = content
    else return commit(self, c, font, -HUGE, -HUGE, HUGE, HUGE) end
  end
  local width = width_of(self, font, content)
  local cache = self.widths[font]
  local height = cache.height
  local total = height
  if content:find("\n", 1, true) then
    for _ in content:gmatch("\n") do total = total + height * cache.line end
  end
  local margin = self.text_margin or (ceil(height * 0.125) + 1)
  commit(self, c, font, x - margin, y - margin, x + width + margin, y + total + margin)
end

--- image(handle, x, y, w, h, r, g, b, a, source?): as backend.draw_image, tint as numbers;
--- `source` {x, y, w, h} is copied.
function Recorder:image(handle, x, y, w, h, r, g, b, a, source)
  local c = next_cmd(self)
  c.r, c.g, c.b, c.a = r, g, b, a or 1
  c.op, c.handle, c.x, c.y, c.w, c.h = IMAGE, handle, x, y, w, h
  if source then
    c.qx, c.qy, c.qw, c.qh = source.x, source.y, source.w, source.h
  else
    c.qx = nil
  end
  commit(self, c, handle, x, y, x + w, y + h)
end

--- Submit every pending draw in the planned order, then put the graphics state back to
--- what the recorder holds as current (scissor, colour, font, line width), so a direct
--- draw after a flush sees what it would have seen without batching. Returns the draw count.
function Recorder:flush()
  local count = self.count
  self.started = false
  self.color_stale, self.font_stale = true, true
  local g = self.graphics
  if count == 0 then
    -- Nothing to draw, but clips may have been pushed and popped without touching the scissor.
    if self.scissor_stale then
      if self.clip == 0 then g.setScissor() else g.setScissor(self.cx, self.cy, self.cw, self.ch) end
      self.scissor_stale = false
    end
    return 0
  end
  local order, n, batches = self.planner:plan()
  local cmds = self.cmds
  local clip, font, lw = -1, nil, self.line_width
  local r, gg, b, a = nil, nil, nil, nil
  local quad = self.quad
  for index = 1, n do
    local c = cmds[order[index]]
    if c.clip ~= clip then
      clip = c.clip
      if clip == 0 then g.setScissor() else g.setScissor(c.sx, c.sy, c.sw, c.sh) end
    end
    if c.r ~= r or c.g ~= gg or c.b ~= b or c.a ~= a then
      r, gg, b, a = c.r, c.g, c.b, c.a
      g.setColor(r, gg, b, a)
    end
    local op = c.op
    if op == PRINT then
      if c.font ~= font then font = c.font; g.setFont(font) end
      g.print(c.text, c.x, c.y)
    elseif op == RECT then
      if c.mode == "line" and c.lw ~= lw then lw = c.lw; g.setLineWidth(lw) end
      g.rectangle(c.mode, c.x, c.y, c.w, c.h, c.radius, c.radius)
    elseif op == IMAGE then
      local handle = c.handle
      local width, height = handle:getDimensions()
      if c.qx then
        if quad then
          quad:setViewport(c.qx, c.qy, c.qw, c.qh, width, height)
        else
          quad = g.newQuad(c.qx, c.qy, c.qw, c.qh, width, height)
          self.quad = quad
        end
        g.draw(handle, quad, c.x, c.y, 0, c.w / c.qw, c.h / c.qh)
      else
        g.draw(handle, c.x, c.y, 0, c.w / width, c.h / height)
      end
    elseif op == LINE then
      if c.lw ~= lw then lw = c.lw; g.setLineWidth(lw) end
      g.line(c.x, c.y, c.w, c.h)
    elseif op == CIRCLE then
      if c.mode == "line" and c.lw ~= lw then lw = c.lw; g.setLineWidth(lw) end
      g.circle(c.mode, c.x, c.y, c.radius)
    elseif op == POLYGON then
      if c.mode == "line" and c.lw ~= lw then lw = c.lw; g.setLineWidth(lw) end
      g.polygon(c.mode, c.points)
    end
    c.handle, c.text, c.font = nil, nil, nil     -- hold no host object past the frame
  end
  -- Back to the state in force, for whatever draws next.
  if self.clip == 0 then g.setScissor() else g.setScissor(self.cx, self.cy, self.cw, self.ch) end
  self.scissor_stale = false
  g.setColor(self.r, self.g, self.b, self.a)
  if self.font then g.setFont(self.font) end
  if lw ~= self.line_width then g.setLineWidth(self.line_width) end
  self.count = 0
  local stats = self.stats
  stats.flushes, stats.draws, stats.batches = stats.flushes + 1, stats.draws + n, stats.batches + batches
  return n
end

return Batch
