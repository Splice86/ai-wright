-- Digital rain: columns of falling glyphs with a bright head and fading trail (rules/matrix).
-- Glyphs are drawn from a cached atlas through one SpriteBatch. Kicks light columns up, the wave shapes each
-- column's speed, the kick history glows as a band along the bottom that the rain flares inside, and wobble
-- makes columns jump sideways.
local Matrix = require("modules.visuals.rules.matrix")
local Palette = require("modules.fx.palette")
local Shape = require("modules.fx.shape")

local Visual = {}
Visual.__index = Visual

local function hash(a, b)
  local n = (a * 374761393 + b * 668265263) % 4294967296
  n = ((n * 1274126177) % 4294967296)
  return n / 4294967296
end

-- Mask-local alpha grid (built once); per frame each screen cell is mapped into mask space through the
-- host's transform (rot, yaw, cx, cy, size), so the mask can move/tip every frame with no rebuild.
local grids = setmetatable({}, { __mode = "k" })     -- one grid per ImageData
local function maskGrid(data)
  local grid = data and grids[data]
  if not grid and data then
    local iw, ih = data:getDimensions()
    local mw = 96
    local mh = math.max(1, math.floor(mw * ih / iw + 0.5))
    grid = { t = Shape.grid(data, mw, mh), mw = mw, mh = mh, aspect = iw / ih }
    grids[data] = grid
  end
  return grid
end

-- Per-cell mask coverage (0..1) for the current frame placement; reuses its tables.
function Visual:placeMask(w, h, mask, cols, rows)
  local cw, ch = self.cw, self.ch
  local n = cols * rows
  local grid, cells = self.grid, self.cells
  if not grid or self.gn ~= n or self.gcols ~= cols then
    grid, cells = {}, {}
    for i = 1, n do grid[i] = 0 end
    self.grid, self.cells, self.ncells, self.gn, self.gcols = grid, cells, 0, n, cols
    self.memo = {}
    for i = 1, n do self.memo[i] = 0 end
  end
  for i = 1, self.ncells do grid[cells[i]] = 0 end
  local cnt = 0
  local m = maskGrid(mask.data)
  if m then
    local lh = mask.size * h
    local lw = lh * m.aspect
    local cx, cy = mask.cx * w, mask.cy * h
    local rot = mask.rot or 0
    local co, si = math.cos(rot), math.sin(rot)
    local sx = 1 / math.max(0.15, math.cos((mask.yaw or 0) * 1.2))
    local R = 0.5 * math.sqrt(lw * lw + lh * lh) + cw
    local c0, c1 = math.max(1, math.floor((cx - R) / cw)), math.min(cols, math.ceil((cx + R) / cw) + 1)
    local r0, r1 = math.max(0, math.floor((cy - R) / ch)), math.min(rows - 1, math.ceil((cy + R) / ch))
    local mt, mw, mh = m.t, m.mw, m.mh
    for row = r0, r1 do
      local dy = (row + 0.5) * ch - cy
      for c = c0, c1 do
        local dx = (c - 0.5) * cw - cx
        local u = (dx * co + dy * si) * sx / lw + 0.5
        local v = (-dx * si + dy * co) / lh + 0.5
        if u >= 0 and u < 1 and v >= 0 and v < 1 then
          local a = mt[math.floor(v * mh) * mw + math.floor(u * mw) + 1]
          if a > 0.3 then
            local idx = row * cols + c
            grid[idx] = a
            cnt = cnt + 1
            cells[cnt] = idx
          end
        end
      end
    end
  end
  self.ncells = cnt
end

function Visual:atlas(set, size)
  if self.set == set and self.size == size then return end
  self.set, self.size = set, size
  local g = love.graphics
  local chars = Matrix.SETS[set] or Matrix.SETS.hex
  local font = g.newFont(size)
  local cw = math.ceil(size * 0.9)
  local ch = math.ceil(size * 1.25)
  local canvas = g.newCanvas(cw * #chars, ch)
  g.push("all")
  g.setCanvas(canvas)
  g.clear(0, 0, 0, 0)
  g.setFont(font)
  g.setColor(1, 1, 1, 1)
  self.quads = {}
  for i = 1, #chars do
    local c = chars:sub(i, i)
    g.print(c, (i - 1) * cw + (cw - font:getWidth(c)) / 2, (ch - font:getHeight()) / 2)
    self.quads[c] = g.newQuad((i - 1) * cw, 0, cw, ch, canvas:getDimensions())
  end
  g.pop()
  self.canvas, self.cw, self.ch = canvas, cw, ch
  self.batch = g.newSpriteBatch(canvas, 6000, "stream")
  self.rain = nil
end

function Visual:update(dt, heard)
  self.heard = heard
  self.time = self.time + dt
  local s = self.ctx.settings
  self.size_wanted = math.floor(s:get("matrix.size") or 18)
  local mask = heard.mask
  local bk = (mask and mask.image and mask.alpha > 0.01) and (mask.alpha * (s:get("matrix.mask") or 1)) or 0
  self.bk = bk
  local rain = self.rain
  local prev = self.prev
  if rain and bk > 0 and self.grid and self.sw then
    prev = prev or {}
    self.prev = prev
    for c, col in ipairs(rain.columns) do prev[c] = col.head end
  end
  if bk > 0 and rain and self.cw and mask then self:placeMask(self.sw, self.sh, mask, rain.cols, rain.rows) end
  if self.memo then
    local f = math.exp(-dt / 1.4)
    local memo = self.memo
    for i = 1, #memo do memo[i] = memo[i] * f end
  end
  if self.rain then
    self.rain:update(dt, heard, {
      speed = s:get("matrix.speed") or 1, trail = s:get("matrix.trail") or 1, wave = s:get("matrix.wave") or 1,
    })
    if bk > 0 and self.grid and self.sw and prev then
      local cols, rows, grid, memo = self.gcols, self.rain.rows, self.grid, self.memo
      for c, col in ipairs(self.rain.columns) do
        local row = math.floor(col.head)
        if prev[c] and row >= 0 and row < rows and col.head > prev[c] then
          local idx = row * cols + c
          if grid[idx] and grid[idx] > 0 then
            col.head = prev[c] + (col.head - prev[c]) * (1 - 0.55 * math.min(1, bk))
            memo[idx] = 1
          end
        end
      end
    end
    if s:get("matrix.bursts") and heard.beat then
      local fx = math.max(0, heard.fx or 1)
      for _ = 1, math.floor(3 * fx * (0.5 + (heard.strength or 0))) do
        self.rain.columns[self.ctx.rng:int(1, self.rain.cols)].head = -1
      end
    end
  end
  self.flash = math.max(heard.beat and (heard.strength or 0.5) or 0, self.flash * math.exp(-dt / 0.12))
end

function Visual:draw(w, h)
  local g = love.graphics
  local heard = self.heard or {}
  local s = self.ctx.settings
  local set = s:get("matrix.set") or "hex"
  self:atlas(set, self.size_wanted or 18)
  local cw, ch = self.cw, self.ch
  local cols, rows = math.ceil(w / cw), math.ceil(h / ch) + 1
  if not self.rain or self.rain.cols ~= cols or self.rain.rows ~= rows then
    self.rain = Matrix.new({ rng = self.ctx.rng, cols = cols, rows = rows })
  end
  local rain, batch, quads = self.rain, self.batch, self.quads
  self.sw, self.sh = w, h
  local fx = math.max(0, heard.fx or 1)
  local palette = heard.palette or "toxic"
  local bg = heard.bg or { 0, 0.02, 0 }
  local trail = s:get("matrix.trail") or 1
  local headb = s:get("matrix.head") or 1
  local layers = math.max(1, math.floor(s:get("matrix.layers") or 3))
  local mirror = s:get("matrix.mirror")
  local flashon = s:get("matrix.flash")
  local hist = heard.hist
  local nh = hist and #hist or 0
  local wob = (heard.wobble or 0) * (1 + (heard.shake or 0))
  local tick = math.floor(self.time * 30)
  local energy = heard.energy or 0
  local flip = math.floor(rain.flip)

  g.push("all")
  g.clear(bg[1] * 0.3, bg[2] * 0.3, bg[3] * 0.3)

  -- kick-history band along the bottom (bars), and the same heights light the rain
  local bandh = h * 0.35
  if s:get("matrix.band") and nh > 0 then
    local bw = w / nh
    for i = 1, nh do
      local v = hist[i]
      local r, gg, b = Palette.color(palette, 0.1 + i / nh * 0.3)
      g.setColor(r, gg, b, 0.12 + 0.2 * v)
      g.rectangle("fill", (i - 1) * bw, h - v * bandh, bw + 1, v * bandh)
    end
  end

  local mask = heard.mask
  local bk = self.bk or 0
  if not (bk > 0 and mask and mask.image and self.grid) then bk = 0 end
  local grid, memo, gcols = self.grid, self.memo, self.gcols
  local snap = heard.snap or 0
  local bcol = mask and mask.color or { 1, 1, 1 }
  local bscr = bk > 0 and wob > 0.1 and wob or 0

  batch:clear()
  for c, col in ipairs(rain.columns) do
    local layer = (c * 7) % layers
    local depth = layers > 1 and layer / (layers - 1) or 1          -- 0 far .. 1 near
    local sc = 0.6 + 0.4 * depth
    local dim = 0.35 + 0.65 * depth
    local jump = 0
    if wob > 0.05 and hash(c, tick) < wob * 0.6 then jump = (hash(c + 91, tick) - 0.5) * 4 * cw * wob end
    local x0 = (c - 0.5) * cw + jump
    local hi = math.max(0, math.min(1, (hist and hist[math.max(1, math.min(nh, math.floor((c - 1) / cols * nh) + 1))]) or 0))
    local len = col.length * trail
    local top = math.max(0, math.floor(col.head - len))
    local bot = math.min(rows - 1, math.floor(col.head))
    local lit = col.bright * fx
    for row = top, bot do
      local age = (col.head - row) / len                -- 0 at head .. 1 at tail end
      if age >= 0 and age <= 1 then
        local a = (1 - age) ^ 1.5
        local y = row * ch
        local band = (s:get("matrix.band") and y > h - hi * bandh) and 1 or 0
        local t = 0.15 + 0.25 * (1 - age) + col.seed * 0.0003
        local r, gg, b = Palette.color(palette, t)
        local boost = lit + band * 0.5
        local k = a * dim * (0.7 + 0.5 * energy) + boost * a
        local isHead = row == bot
        if isHead then
          local m = math.min(1, headb * 0.7)
          r, gg, b = r + (1 - r) * m, gg + (1 - gg) * m, b + (1 - b) * m
          k = (0.8 + 0.4 * headb) * dim + boost
        end
        local gseed = col.seed + (isHead and flip or math.floor(flip / 3))
        if bk > 0 then
          local idx = row * gcols + c
          local cov = grid[idx]
          if cov > 0 then
            local m = math.min(1, bk * cov)
            r, gg, b = r + (bcol[1] - r) * m * 0.6, gg + (bcol[2] - gg) * m * 0.6, b + (bcol[3] - b) * m * 0.6
            k = k * (1 + m * (0.8 + 1.2 * snap))
            if bscr > 0 and hash(idx, tick) < bscr then gseed = gseed + tick end
          end
        end
        batch:setColor(r, gg, b, math.min(1, k * (isHead and 1 or 0.9)))
        local glyph = Matrix.glyph(set, c, row, gseed)
        local sx = mirror and -sc or sc
        batch:add(quads[glyph], x0 + (mirror and cw * sc / 2 or -cw * sc / 2), y + ch * (1 - sc) / 2, 0, sx, sc)
      end
    end
  end
  -- the mask "remembered" by the rain: cells a head passed through linger and glow in the mask colour
  if bk > 0 then
    for i = 1, self.ncells do
      local idx = self.cells[i]
      local mv = memo[idx]
      local cov = grid[idx]
      local a = (mv * 1.0 + 0.2 * snap + 0.1) * cov * math.min(1, bk)
      if a > 0.02 then
        local c = (idx - 1) % gcols + 1
        local row = (idx - c) / gcols
        local gseed = flip
        if bscr > 0 and hash(idx, tick) < bscr then gseed = gseed + tick end
        local rr, gg2, bb = Palette.color(palette, 0.3 + 0.3 * mv)
        local m = 0.5 + 0.3 * snap
        batch:setColor(rr + (bcol[1] - rr) * m, gg2 + (bcol[2] - gg2) * m, bb + (bcol[3] - bb) * m, math.min(1, a))
        local jx = bscr > 0 and (hash(idx + 7, tick) - 0.5) * cw * bscr or 0
        batch:add(quads[Matrix.glyph(set, c, row, math.floor(gseed / 4))], (c - 1) * cw + jx, row * ch)
      end
    end
  end
  g.setBlendMode("add")
  g.setColor(1, 1, 1, 1)
  g.draw(batch)

  if flashon and self.flash > 0.02 then
    local r, gg, b = Palette.color(palette, 0.2)
    g.setColor(r, gg, b, self.flash * 0.18 * math.min(fx, 1.5))
    g.rectangle("fill", 0, 0, w, h)
  end
  g.pop()
end

return {
  id = "matrix", label = "Digital Rain", order = 50, forms = true,
  traits = { calm = 0.5, groove = 0.5, wobble = 0.6, fast = 0.6, intense = 0.6 },
  settings = {
    { id = "matrix.speed", label = "Fall speed", type = "number", min = 0.2, max = 3, step = 0.1, default = 1 },
    { id = "matrix.size", label = "Glyph size", type = "number", min = 10, max = 40, step = 1, default = 18 },
    { id = "matrix.set", label = "Characters", type = "choice", default = "hex", options = {
      { value = "binary", label = "Binary" }, { value = "hex", label = "Hex" },
      { value = "letters", label = "Letters" }, { value = "symbols", label = "Symbols" } } },
    { id = "matrix.trail", label = "Trail length", type = "number", min = 0.3, max = 2.5, step = 0.1, default = 1 },
    { id = "matrix.head", label = "Head brightness", type = "number", min = 0, max = 1.5, step = 0.1, default = 1 },
    { id = "matrix.wave", label = "Wave influence", type = "number", min = 0, max = 3, step = 0.1, default = 1 },
    { id = "matrix.layers", label = "Depth layers", type = "number", min = 1, max = 5, step = 1, default = 3 },
    { id = "matrix.mirror", label = "Mirror text", type = "boolean", default = false },
    { id = "matrix.flash", label = "Beat flash", type = "boolean", default = true },
    { id = "matrix.bursts", label = "Kick bursts", type = "boolean", default = true },
    { id = "matrix.band", label = "Kick history band", type = "boolean", default = true },
    { id = "matrix.mask", label = "Form the mask shape", type = "number", min = 0, max = 1.5, step = 0.05, default = 1 },
  },
  new = function(ctx)
    return setmetatable({ ctx = ctx, time = 0, flash = 0 }, Visual)
  end,
}
