-- fire: the old demoscene fire, a grid of heat that rises and cools.
--
--   local fire = Fire.new({ rng = rng, cols = 160, rows = 90 })
--   fire:update(dt, energy, wave, { cooling = 1, wind = 0.3, wave = 1, sparks = 1, fuel = Fire.fuel_from(...), fuelLevel = 0..1, fuelBreak = 0..1,
--     turb = 0..1.5 (noise tongues), profile = per-column fuel multiplier, hist = values 0..1 + histAmount, speed = rate factor })
--   fire:jet(col, power, radius)   a tall tongue for a moment
--   fire.heat[(row - 1) * fire.cols + col]    0..1; row 1 is the top of the screen, row `rows` the burning base
--
-- The base is fuelled by the kick (`energy`): a hard kick roars, and between kicks it smoulders.
-- The audio waveform `wave` (-1..1 samples) shapes the base left to right, so the flames stand
-- tall where the wave swings. Each step every cell takes the average of the three cells below it,
-- a little wind sideways, and loses a bit to cooling. It steps 30 times a second whatever the frame rate.
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Fire = {}
Fire.__index = Fire

Fire.STEP = 1 / 30
Fire.SMOULDER = 0.35       -- base heat with no kick

function Fire.new(opts)
  local self = setmetatable({ rng = assert(opts.rng), cols = opts.cols or 160, rows = opts.rows or 90, heat = {}, clock = 0, tick = 0, boost = {}, colcool = {}, lattice = {} }, Fire)
  for i = 1, self.cols * self.rows do self.heat[i] = 0 end
  for c = 1, self.cols do self.boost[c] = 0; self.colcool[c] = 1 end
  for i = 1, 64 * 64 do self.lattice[i] = self.rng:float() end
  return self
end

local function clamp(v) return v < 0 and 0 or (v > 1 and 1 or v) end

-- Colour ramps: 6 stops (black .. white-hot) at fixed positions, linear between them.
Fire.POS = { 0, 0.2, 0.4, 0.62, 0.82, 1 }
Fire.ramps = {
  flame = { { 0, 0, 0 }, { 0.42, 0.03, 0.0 }, { 0.85, 0.17, 0.02 }, { 1, 0.5, 0.05 }, { 1, 0.85, 0.25 }, { 1, 0.97, 0.82 } },
  blue = { { 0, 0, 0 }, { 0, 0.03, 0.25 }, { 0.02, 0.2, 0.8 }, { 0.1, 0.55, 1 }, { 0.5, 0.85, 1 }, { 0.95, 1, 1 } },
  green = { { 0, 0, 0 }, { 0, 0.14, 0.02 }, { 0.05, 0.5, 0.05 }, { 0.4, 0.9, 0.1 }, { 0.8, 1, 0.3 }, { 0.97, 1, 0.85 } },
  magma = { { 0, 0, 0 }, { 0.2, 0, 0.05 }, { 0.6, 0.03, 0.1 }, { 0.95, 0.25, 0.05 }, { 1, 0.65, 0.1 }, { 1, 0.95, 0.6 } },
}

--- Fill (or make) 6 stops: a named ramp, or, with `colorfn(t) -> r,g,b`, a ramp built from that colour cycle starting at t0.
function Fire.stops(name, colorfn, t0, into)
  into = into or { {}, {}, {}, {}, {}, {} }
  local src = Fire.ramps[name]
  if src then
    for i = 1, 6 do local s, d = src[i], into[i]; d[1], d[2], d[3] = s[1], s[2], s[3] end
    return into
  end
  t0 = t0 or 0
  local function mix(d, r, g, b, k, wr) d[1], d[2], d[3] = r * k + wr, g * k + wr, b * k + wr end
  local d = into[1]; d[1], d[2], d[3] = 0, 0, 0
  local r, g, b = colorfn(t0);        mix(into[2], r, g, b, 0.35, 0)
  r, g, b = colorfn(t0 + 0.04);       mix(into[3], r, g, b, 0.75, 0)
  r, g, b = colorfn(t0 + 0.08);       mix(into[4], r, g, b, 1, 0.04)
  r, g, b = colorfn(t0 + 0.12);       mix(into[5], r, g, b, 0.65, 0.35)
  r, g, b = colorfn(t0 + 0.16);       mix(into[6], r, g, b, 0.2, 0.8)
  for i = 2, 6 do for k = 1, 3 do local v = into[i][k]; into[i][k] = v > 1 and 1 or v end end
  return into
end

--- Colour of heat `v` (0..1) in a set of stops.
function Fire.ramp_color(stops, v)
  local P = Fire.POS
  if v <= 0 then local s = stops[1]; return s[1], s[2], s[3] end
  for i = 2, 6 do
    if v <= P[i] then
      local f = (v - P[i - 1]) / (P[i] - P[i - 1])
      local a, b = stops[i - 1], stops[i]
      return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f
    end
  end
  local s = stops[6]
  return s[1], s[2], s[3]
end

-- smooth value noise 0..1 from a wrapped lattice
function Fire:noise(x, y)
  local lat = self.lattice
  local xi, yi = math.floor(x), math.floor(y)
  local fx, fy = x - xi, y - yi
  fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy)
  local x0, y0 = xi % 64, yi % 64
  local x1, y1 = (x0 + 1) % 64, (y0 + 1) % 64
  local a = lat[y0 * 64 + x0 + 1] + (lat[y0 * 64 + x1 + 1] - lat[y0 * 64 + x0 + 1]) * fx
  local b = lat[y1 * 64 + x0 + 1] + (lat[y1 * 64 + x1 + 1] - lat[y1 * 64 + x0 + 1]) * fx
  return a + (b - a) * fy
end

--- Shoot a jet: columns around `col` get extra fuel and less cooling for a moment (a tall tongue).
function Fire:jet(col, power, radius)
  radius = math.max(1, radius or 3)
  local boost = self.boost
  for c = math.max(1, math.floor(col - radius * 2)), math.min(self.cols, math.ceil(col + radius * 2)) do
    local d = (c - col) / radius
    local v = power * math.exp(-d * d)
    if v > boost[c] then boost[c] = v end
  end
end

function Fire:step(energy, wave, opts)
  local cols, rows, heat, rng = self.cols, self.rows, self.heat, self.rng
  local cooling, wind, wave_amount, sparks = opts.cooling or 1, opts.wind or 0, opts.wave or 0, opts.sparks or 1
  local turb, profile, hist, histAmt = opts.turb or 0, opts.profile, opts.hist, opts.histAmount or 0
  local boost, colcool = self.boost, self.colcool
  self.tick = self.tick + 1
  local tick = self.tick
  -- the fuel: smoulder, plus the kick, plus the waveform shaping it, plus random flecks, plus jets and the history wave
  local base = (rows - 1) * cols
  local n = wave and #wave or 0
  local nh = hist and #hist or 0
  for c = 1, cols do
    local w = 0
    if n > 0 then
      local at = (c - 1) / math.max(1, cols - 1) * (n - 1) + 1
      local lo = math.floor(at)
      local hi = math.min(n, lo + 1)
      local f = at - lo
      w = math.abs((wave[lo] or 0) * (1 - f) + (wave[hi] or 0) * f)
    end
    local hv = 0
    if nh > 0 and histAmt > 0 then hv = (hist[math.floor((c - 1) / math.max(1, cols - 1) * (nh - 1) + 1.5)] or 0) * histAmt end
    local prof = profile and profile[c] or 1
    local b = boost[c]
    local fuel = (Fire.SMOULDER + energy * 0.9 + wave_amount * w * (0.25 + 0.6 * energy) + rng:range(-0.12, 0.12) * sparks) * prof * (1 + hv * 0.7) + b * 0.7 * (prof > 0 and 1 or 0.6)
    heat[base + c] = clamp(fuel)
    heat[base - cols + c] = heat[base + c]
    colcool[c] = 1 / (1 + b * 2.4 + hv * 1.1)
    boost[c] = b * 0.94
  end
  -- everything rises: each cell is the mean of the cells under it, shifted by wind and turbulence, minus cooling
  local shift = wind * 1.2
  local tf = tick * 0.12
  for r = 1, rows - 2 do
    local row, below = (r - 1) * cols, r * cols
    local lift = (1 - r / rows)
    local rc = (0.6 + lift * 0.8) * cooling
    for c = 1, cols do
      local sway = rng:range(-1, 1) * 0.6 + shift
      local tongue = 1
      if turb > 0 then
        sway = sway + (self:noise(c * 0.1 + 3, r * 0.12 + tf * 0.7) * 2 - 1) * turb * 2.4
        tongue = 1 + turb * (0.5 - self:noise(c * 0.13, r * 0.07 + tf)) * 2.2
      end
      local x = c + (sway > 0.5 and 1 or (sway < -0.5 and -1 or 0))
      if x < 1 then x = 1 elseif x > cols then x = cols end
      local l, rr = x > 1 and x - 1 or x, x < cols and x + 1 or x
      local mean = (heat[below + l] + heat[below + x] * 2 + heat[below + rr] + heat[below + cols + x]) / 5
      local v = mean - (0.012 + 0.03 * rng:float()) * rc * tongue * colcool[c]
      heat[row + c] = v < 0 and 0 or (v > 1 and 1 or v)
    end
  end
  -- a fuelled shape (the mask): its cells are held hot, so flames pour off its edges as everything rises.
  -- Break-up is smooth blobs of noise, not per-cell chance, so it never turns into a checkerboard.
  local fuel = opts.fuel
  local level = opts.fuelLevel or 0
  if fuel and level > 0 then
    local brk = opts.fuelBreak or 0 -- 0..1: how much of the shape has gone out (wobble breaks it apart)
    local idx, wt = fuel.idx, fuel.w
    for k = 1, (fuel.n or #idx) do
      local i = idx[k]
      local v = wt[k] * level
      if brk > 0 then
        local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
        local nz = self:noise(c * 0.18 + tick * 0.06, r * 0.18 - tick * 0.04)
        local gate = (nz - brk * 0.9) / 0.15
        v = v * (gate < 0 and 0 or (gate > 1 and 1 or gate))
      end
      if v > heat[i] then heat[i] = v > 1 and 1 or v end
    end
  end
  -- a flash of sparks on a hard kick: bright specks thrown up from the base
  if energy > 0.6 and sparks > 0 and not opts.noflecks then
    for _ = 1, math.floor(energy * 4 * sparks) do
      local c, r = rng:int(1, cols), rng:int(math.floor(rows * 0.45), rows - 2)
      heat[(r - 1) * cols + c] = 1
    end
  end
end

--- Turn a coverage grid into fuel: `cover(col, row)` -> 0..1 for each cell; returns { idx = {...}, w = {...} }.
function Fire.fuel_from(cols, rows, cover)
  local idx, w = {}, {}
  for r = 1, rows do
    for c = 1, cols do
      local v = cover(c, r)
      if v > 0.1 then idx[#idx + 1] = (r - 1) * cols + c; w[#w + 1] = v end
    end
  end
  return { idx = idx, w = w }
end

--- Advance by `dt` seconds, in fixed steps of 1/30 s.
function Fire:update(dt, energy, wave, opts)
  self.clock = self.clock + math.min(dt, 0.2) * ((opts and opts.speed) or 1)
  local steps = 0
  while self.clock >= Fire.STEP and steps < 4 do
    self.clock = self.clock - Fire.STEP
    self:step(energy or 0, wave, opts or {})
    steps = steps + 1
  end
end

return Fire
