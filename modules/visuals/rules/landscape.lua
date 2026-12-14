-- landscape: an endless generated mountain range, scrolling towards you.
--
--   local land = Landscape.new({ rng = rng, cols = 41, rows = 38 })
--   land:update(dt, energy, pace)       -- scroll; energy 0..1 and pace from rules.beat
--   land:row(i)                         -- heights 0..1 of the i-th row from the nearest (0), `cols` of them left to right
--   land.offset                         -- 0..1: how far the nearest row has come towards you; row i is at depth i + 1 - offset
--   Landscape.column_x(j, cols)         -- world x of column j (1..cols); the road is the middle
--
-- The ground is a function of (x, row number), so it never repeats and costs nothing to keep:
-- ridged noise for the mountains, flattened to a valley road down the middle. Heights are
-- normalised 0..1; the view decides how tall 1 is. The scroll creeps between kicks and rushes on them.
--
-- Boundaries: pure Lua, no love.*. The rng only picks the seed.
local Landscape = {}
Landscape.__index = Landscape

Landscape.IDLE = 1.4       -- rows per second with no kick
Landscape.RUSH = 15        -- extra rows per second at energy 1 (and pace 1)
Landscape.ROAD = 2.4       -- half width of the flat road, in columns' worth of units
Landscape.SPACING = 1      -- world distance between columns

local floor, sin, abs = math.floor, math.sin, math.abs

local function hash(ix, iz, seed)
  local n = sin(ix * 12.9898 + iz * 78.233 + seed * 37.719) * 43758.5453
  return n - floor(n)
end

local function smooth(t) return t * t * (3 - 2 * t) end

local function value_noise(x, z, seed)
  local ix, iz = floor(x), floor(z)
  local fx, fz = smooth(x - ix), smooth(z - iz)
  local a, b = hash(ix, iz, seed), hash(ix + 1, iz, seed)
  local c, d = hash(ix, iz + 1, seed), hash(ix + 1, iz + 1, seed)
  return (a + (b - a) * fx) + ((c + (d - c) * fx) - (a + (b - a) * fx)) * fz
end

--- The ground height 0..1 at world x and row number z.
function Landscape.height(seed, x, z)
  local n = value_noise(x * 0.11, z * 0.11, seed) * 0.62 + value_noise(x * 0.25, z * 0.25, seed + 5) * 0.28
    + value_noise(x * 0.6, z * 0.6, seed + 9) * 0.10
  local ridge = 1 - abs(2 * n - 1)                          -- peaks where the noise crosses the middle
  local edge = math.max(0, math.min(1, (abs(x) - Landscape.ROAD) / 7))
  return (ridge ^ 2.4) * smooth(edge)
end

function Landscape.column_x(j, cols) return (j - (cols + 1) / 2) * Landscape.SPACING end

--- The bass wave at row i of rows (0 = nearest): past kicks travel away down the terrain. hist is the 0..1 kick history, oldest first.
function Landscape.ripple(hist, i, rows)
  local n = hist and #hist or 0
  if n == 0 then return 0 end
  local pos = 1 + (n - 1) * (1 - math.max(0, math.min(1, i / math.max(1, rows - 1))))
  local lo = floor(pos)
  local hi = math.min(n, lo + 1)
  local a, b = hist[lo] or 0, hist[hi] or 0
  return a + (b - a) * (pos - lo)
end

--- How far the road is bent sideways at row i of rows, -1..1: the audio waveform laid along the distance. Straight at the nearest row.
function Landscape.bend(wave, i, rows)
  local n = wave and #wave or 0
  if n == 0 then return 0 end
  local t = math.max(0, math.min(1, i / math.max(1, rows - 1)))
  local pos = 1 + (n - 1) * t
  local lo = floor(pos)
  local hi = math.min(n, lo + 1)
  local a, b = wave[lo] or 0, wave[hi] or 0
  return math.max(-1, math.min(1, (a + (b - a) * (pos - lo)) * 1.6)) * smooth(t)
end

function Landscape.new(opts)
  local rng = assert(opts.rng)
  return setmetatable({
    seed = rng:int(1, 997), cols = opts.cols or 41, rows = opts.rows or 38,
    base = 0, offset = 0, cache = {},
  }, Landscape)
end

function Landscape.speed(energy, pace)
  local e = math.max(0, math.min(1, energy or 0))
  return Landscape.IDLE + Landscape.RUSH * e * e * (pace or 1)
end

--- The heights of the i-th row from the nearest (i = 0 is the nearest).
function Landscape:row(i)
  local world = self.base + i
  local heights = self.cache[world]
  if not heights then
    heights = {}
    for j = 1, self.cols do heights[j] = Landscape.height(self.seed, Landscape.column_x(j, self.cols), world) end
    self.cache[world] = heights
  end
  return heights
end

function Landscape:update(dt, energy, pace)
  self.offset = self.offset + Landscape.speed(energy, pace) * dt
  while self.offset >= 1 do
    self.offset = self.offset - 1
    self.cache[self.base] = nil
    self.base = self.base + 1
  end
end

return Landscape
