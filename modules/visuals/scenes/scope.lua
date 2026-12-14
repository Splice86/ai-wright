-- Vector Scope: a phosphor oscilloscope graphing `wave` and `hist`: waveform trace, XY (Lissajous), polar ring,
-- and a 3D waterfall of past waveforms. Draws into its own fading canvas for phosphor persistence.
local Palette = require("modules.fx.palette")
local Shape = require("modules.fx.shape")

local Visual = {}
Visual.__index = Visual

local MAXROWS = 40
local TRACES = setmetatable({}, { __mode = "k" }) -- cached mask outline: { aspect=, segs={ {n=, x={}, y={}, buf={}}, ... } } (coords -0.5..0.5 of mask box)

-- the outline of the shape, once per ImageData, with a screen buffer for each line
local function buildTrace(data)
  if not data then return nil end
  local trace = TRACES[data]
  if not trace then
    trace = {}
    for i, line in ipairs(Shape.outline(data)) do trace[i] = { points = line, buf = {} } end
    TRACES[data] = trace
  end
  return trace
end

local function S(self, k) return self.ctx.settings:get("scope." .. k) end

function Visual:update(dt, heard)
  self.heard = heard
  self.t = self.t + dt * (S(self, "spin") or 0.3) * (heard.pace or 1)
  self.kick = math.max(heard.snap or 0, self.kick - dt * 3)
  if heard.beat then
    self.rings[#self.rings + 1] = { age = 0, s = 0.4 + (heard.strength or 0.5) * 0.6 }
    if #self.rings > 8 then table.remove(self.rings, 1) end
    self.kick = 1
  end
  for i = #self.rings, 1, -1 do
    local r = self.rings[i]
    r.age = r.age + dt * 1.1
    if r.age >= 1 then table.remove(self.rings, i) end
  end
  -- waterfall: push a row (waveform + the current kick level) ~24 times a second, faster on kicks
  self.rowt = self.rowt + dt * (heard.pace or 1)
  if self.rowt > 1 / 24 or heard.beat then
    self.rowt = 0
    self.head = self.head % MAXROWS + 1
    local row = self.rows[self.head]
    local w = heard.wave
    if w then for i = 1, 128 do row[i] = w[i] or 0 end end
    row.e = heard.energy or 0
    self.count = math.min(MAXROWS, self.count + 1)
  end
end

local function pt(self, pts, x, y) pts[#pts + 1] = x; pts[#pts + 1] = y end

local function strip(g, pts)
  if #pts >= 4 then g.line(pts) end
end

function Visual:draw(w, h)
  local g = love.graphics
  local heard = self.heard or {}
  local wave, hist = heard.wave, heard.hist
  local fx = math.max(0, heard.fx or 1)
  local mode = S(self, "mode")
  local lw = S(self, "width")
  local scale = S(self, "scale")
  local dots = S(self, "dots")
  local fill = S(self, "fill")
  local mirror = S(self, "mirror")
  local traces = math.floor(S(self, "traces"))
  local persist = S(self, "persistence")
  local wob = (heard.wobble or 0) * (1 + (heard.shake or 0))
  local pal = heard.palette or "neon"
  local K = self.kick

  if not self.canvas or self.cw ~= w or self.ch ~= h then
    self.canvas = g.newCanvas(w, h); self.cw, self.ch = w, h
    g.push("all"); g.setCanvas(self.canvas); g.clear(0, 0, 0, 1); g.pop()
  end

  local bg = heard.bg or { 0, 0, 0.02 }
  local cx, cy = w / 2, h / 2
  local base = math.min(w, h) * 0.5 * scale * (1 + K * 0.12 * fx)
  local function jit() return wob > 0.05 and (love.math.random() - 0.5) * wob * 10 or 0 end

  g.push("all")
  g.setCanvas(self.canvas)
  g.setBlendMode("alpha")
  g.setColor(0, 0, 0, 1 - persist)
  g.rectangle("fill", 0, 0, w, h)
  g.setBlendMode("add")
  g.setLineStyle("smooth")
  g.setLineJoin("none")

  local function stroke(pts, t, a)
    local r, gg, b = Palette.color(pal, t)
    for pass = 1, 2 do
      g.setLineWidth(pass == 1 and lw * 3 or lw)
      local k = pass == 1 and 0.18 or 1
      g.setColor(r * k, gg * k, b * k, a * (0.55 + 0.45 * K * fx) * k)
      if dots then
        g.setPointSize(pass == 1 and lw * 4 or lw * 1.8)
        g.points(pts)
      else
        strip(g, pts)
      end
    end
  end

  local function waveform(x0, y0, wd, amp, t, a)
    local pts = {}
    for i = 1, 128 do
      pt(self, pts, x0 + (i - 1) / 127 * wd + jit(), y0 - (wave and wave[i] or 0) * amp * (1 + K * 0.6 * fx) + jit())
    end
    if fill and not dots then
      local r, gg, b = Palette.color(pal, t)
      g.setColor(r, gg, b, 0.03 * a)
      for i = 1, 127 do
        local x1, y1, x2, y2 = pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2]
        g.polygon("fill", x1, y0, x1, y1, x2, y2, x2, y0)
      end
    end
    stroke(pts, t, a)
  end

  local function xy(ccx, ccy, r, t, a)
    local k = 4 + math.floor((heard.level or 0) * 20) + math.floor(self.t * 3) % 6
    for tr = 1, traces do
      local pts = {}
      local delay = k + (tr - 1) * 3
      local ca, sa = math.cos(self.t * 0.4 + tr * 0.3), math.sin(self.t * 0.4 + tr * 0.3)
      for i = 1, 128 do
        local x = wave and wave[i] or 0
        local y = wave and wave[(i + delay - 1) % 128 + 1] or 0
        pt(self, pts, ccx + (x * ca - y * sa) * r * 1.6 + jit(), ccy + (x * sa + y * ca) * r * 1.6 + jit())
      end
      stroke(pts, t + tr * 0.12, a / (1 + (tr - 1) * 0.35))
    end
  end

  local function polar(ccx, ccy, r, t, a)
    for tr = 1, traces do
      local pts = {}
      local rr = r * (0.55 + (tr - 1) * 0.18) * (1 + K * 0.15 * fx)
      for i = 1, 129 do
        local j = (i - 1) % 128 + 1
        local ang = (i - 1) / 128 * math.pi * 2 + self.t
        local d = rr + (wave and wave[j] or 0) * r * 0.5
        pt(self, pts, ccx + math.cos(ang) * d + jit(), ccy + math.sin(ang) * d + jit())
      end
      stroke(pts, t + tr * 0.1, a / (1 + (tr - 1) * 0.3))
    end
  end

  local function waterfall(x0, y0, wd, ht, t, a)
    local depth = S(self, "depth")
    local rows = math.max(2, math.floor(MAXROWS * depth))
    rows = math.min(rows, self.count)
    for n = rows - 1, 0, -1 do
      local row = self.rows[(self.head - 1 - n) % MAXROWS + 1]
      local z = n / math.max(1, rows - 1)
      local persp = 1 - z * 0.6
      local yy = y0 - ht * (1 - persp) * 1.0
      local xs = x0 + wd * (1 - persp) / 2
      local pts = {}
      local amp = ht * 0.28 * persp
      for i = 1, 128 do
        local v = (row[i] or 0) * amp + (row.e or 0) * amp * 0.5 * math.sin(i * 0.3) * 0
        pt(self, pts, xs + (i - 1) / 127 * wd * persp, yy - v - (row.e or 0) * amp * 0.6)
      end
      if fill and not dots then
        local r, gg, b = Palette.color(pal, t + z * 0.4)
        g.setColor(r, gg, b, 0.02)
        for i = 1, 127 do
          if pts[i * 2 + 2] then
            g.polygon("fill", pts[i * 2 - 1], yy, pts[i * 2 - 1], pts[i * 2], pts[i * 2 + 1], pts[i * 2 + 2], pts[i * 2 + 1], yy)
          end
        end
      end
      local sv = g.getLineWidth()
      stroke(pts, t + z * 0.4, a * (1 - z * 0.75))
    end
    -- hist ribbon along the front edge
    if hist then
      local pts = {}
      for i = 1, #hist do
        pt(self, pts, x0 + (i - 1) / (#hist - 1) * wd, y0 + 8 + 28 - hist[i] * ht * 0.2)
      end
      stroke(pts, t + 0.5, a)
    end
  end

  local t0 = heard.hue or 0.3
  if mode == "waveform" then
    waveform(w * 0.05, cy, w * 0.9, base * 0.6, t0, 1)
    if mirror then waveform(w * 0.05, cy, w * 0.9, -base * 0.6, t0 + 0.3, 0.6) end
    if hist then
      local pts = {}
      for i = 1, #hist do pt(self, pts, w * 0.05 + (i - 1) / (#hist - 1) * w * 0.9, h * 0.92 - hist[i] * h * 0.2) end
      stroke(pts, t0 + 0.5, 0.9)
    end
  elseif mode == "xy" then
    xy(cx, cy, base * 0.6, t0, 1)
    if mirror then xy(cx, cy, base * 0.3, t0 + 0.4, 0.6) end
  elseif mode == "polar" then
    polar(cx, cy, base * 0.6, t0, 1)
  elseif mode == "waterfall" then
    waterfall(w * 0.1, h * 0.88, w * 0.8, h * 0.8, t0, 1)
  else
    waveform(w * 0.03, h * 0.14, w * 0.45, base * 0.18, t0, 0.9)
    xy(w * 0.76, h * 0.26, base * 0.28, t0 + 0.2, 0.9)
    polar(w * 0.25, h * 0.7, base * 0.34, t0 + 0.4, 0.9)
    waterfall(w * 0.52, h * 0.92, w * 0.44, h * 0.45, t0 + 0.6, 0.9)
  end

  -- the mask, traced by the beam: edge path wobbled by the waveform, brightened and scaled by kicks
  local mask = heard.mask
  local bs = S(self, "mask") or 1
  if mask and mask.image and (mask.alpha or 0) > 0.01 and bs > 0.01 then
    local tr = buildTrace(mask.data)
    if tr then
      local lh = mask.size * h
      local sc = lh * (1 + K * 0.08 * fx * bs)
      local lx, ly = mask.cx * w, mask.cy * h
      local col = mask.color or { 1, 1, 1 }
      local pr, pg, pb = Palette.color(pal, t0 + 0.1)
      local cr, cg, cb = (col[1] + pr) / 2, (col[2] + pg) / 2, (col[3] + pb) / 2
      local a = math.min(1, mask.alpha * bs) * (0.55 + 0.45 * K * fx)
      local amp = lh * 0.035 * (1 + K * fx) + wob * lh * 0.05
      local rot = mask.rot or 0
      local rc, rs = math.cos(rot), math.sin(rot)
      local yx = math.max(0.15, math.cos((mask.yaw or 0) * 1.2))
      for si = 1, #tr do
        local pts, buf = tr[si].points, tr[si].buf
        local n = #pts / 2
        for i = 1, n do
          local x, y = pts[i * 2 - 1], pts[i * 2]
          local wv = wave and wave[(i * 3 + si * 7) % 128 + 1] or 0
          local len = math.sqrt(x * x + y * y) + 1e-6
          local o = wv * amp / sc
          local px = (x + x / len * o) * sc * yx
          local py = (y + y / len * o) * sc
          buf[i * 2 - 1] = lx + px * rc - py * rs + jit() * 0.4
          buf[i * 2] = ly + px * rs + py * rc + jit() * 0.4
        end
        for pass = 1, 2 do
          g.setLineWidth(pass == 1 and lw * 3 or math.max(1, lw * 0.8))
          local k = pass == 1 and 0.2 or 1
          g.setColor(cr * k, cg * k, cb * k, a * k)
          if dots then g.setPointSize(pass == 1 and lw * 3 or lw * 1.5); g.points(buf) else g.line(buf) end
        end
      end
    end
  end

  g.pop()

  -- screen: backdrop, graticule, then the phosphor canvas
  g.push("all")
  g.clear(bg[1], bg[2], bg[3])
  if S(self, "grid") then
    local r, gg, b = Palette.color(pal, t0 + 0.25)
    g.setLineWidth(1)
    g.setColor(r, gg, b, 0.10 + 0.08 * K * fx)
    for i = 0, 10 do g.line(w * i / 10, 0, w * i / 10, h) end
    for i = 0, 8 do g.line(0, h * i / 8, w, h * i / 8) end
    g.setColor(r, gg, b, 0.25)
    g.line(0, cy, w, cy); g.line(cx, 0, cx, h)
    for i = 0, 50 do
      g.line(w * i / 50, cy - 3, w * i / 50, cy + 3)
    end
  end
  g.setBlendMode("add", "premultiplied")
  g.setColor(1, 1, 1, 1)
  g.draw(self.canvas, 0, 0)
  g.setBlendMode("add")
  if S(self, "rings") and fx > 0.01 then
    local r, gg, b = Palette.color(pal, t0 + 0.5)
    for _, ring in ipairs(self.rings) do
      g.setLineWidth(1 + 4 * ring.s)
      g.setColor(r, gg, b, (1 - ring.age) * 0.7 * math.min(fx, 1.5))
      g.circle("line", cx, cy, ring.age * math.max(w, h) * 0.6 * ring.s)
    end
  end
  g.pop()
end

function Visual:release()
  if self.canvas then self.canvas:release(); self.canvas = nil end
end

return {
  id = "scope", label = "Vector Scope", order = 100, forms = true,
  traits = { calm = 0.6, groove = 0.6, wobble = 0.6, fast = 0.4, intense = 0.4 },
  settings = {
    { id = "scope.mode", label = "Mode", type = "choice", default = "all", options = {
      { value = "all", label = "All" }, { value = "waveform", label = "Waveform" }, { value = "xy", label = "XY / Lissajous" },
      { value = "polar", label = "Polar" }, { value = "waterfall", label = "Waterfall" } } },
    { id = "scope.width", label = "Line width", type = "number", min = 1, max = 8, step = 0.5, default = 2 },
    { id = "scope.traces", label = "Trace count", type = "number", min = 1, max = 6, step = 1, default = 3 },
    { id = "scope.persistence", label = "Persistence", type = "number", min = 0.5, max = 0.98, step = 0.01, default = 0.85 },
    { id = "scope.grid", label = "Graticule grid", type = "boolean", default = true },
    { id = "scope.mirror", label = "Mirror trace", type = "boolean", default = true },
    { id = "scope.scale", label = "Scale", type = "number", min = 0.4, max = 1.6, step = 0.05, default = 1 },
    { id = "scope.spin", label = "Rotation speed", type = "number", min = 0, max = 2, step = 0.05, default = 0.3 },
    { id = "scope.depth", label = "Waterfall depth", type = "number", min = 0.2, max = 1, step = 0.05, default = 0.8 },
    { id = "scope.fill", label = "Fill under curve", type = "boolean", default = false },
    { id = "scope.dots", label = "Dots instead of lines", type = "boolean", default = false },
    { id = "scope.mask", label = "Form the mask shape", type = "number", min = 0, max = 1.5, step = 0.05, default = 1 },
    { id = "scope.rings", label = "Kick ring bursts", type = "boolean", default = true },
  },
  new = function(ctx)
    local r = {}
    for i = 1, MAXROWS do r[i] = { e = 0 }; for j = 1, 128 do r[i][j] = 0 end end
    return setmetatable({ ctx = ctx, t = 0, kick = 0, rings = {}, rows = r, head = 0, count = 0, rowt = 0 }, Visual)
  end,
}
