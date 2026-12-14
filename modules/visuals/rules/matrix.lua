-- matrix: columns of falling characters, the old digital rain.
--
--   local rain = Matrix.new({ rng = rng, cols = 80, rows = 45 })
--   rain:update(dt, heard, { speed = 1, trail = 1, wave = 1 })      -- heard: { energy, pace, beat, strength, wave }
--   for each column in rain.columns: head (row, fractional), length, speed, seed, bright
--   Matrix.glyph(set, col, row, seed)    which character of a set is at a cell (changes as `seed` ticks)
--
-- Rain falls slowly between kicks and rushes on them; a kick also sets a burst of bright
-- columns falling, more of them the harder it hits. The audio waveform across the screen sets
-- each column's speed, so the loud parts of the wave rain faster.
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Matrix = {}
Matrix.__index = Matrix

Matrix.IDLE = 5            -- rows per second with no kick
Matrix.RUSH = 38           -- extra rows per second at energy 1

Matrix.SETS = {
  binary = "01",
  hex = "0123456789ABCDEF",
  letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ",
  symbols = "#$%&*+=<>?@[]{}~^|/\\",
}

function Matrix.glyph(set, col, row, seed)
  local chars = Matrix.SETS[set] or Matrix.SETS.hex
  local n = col * 7919 + row * 104729 + seed * 1299721
  n = (n * 2654435761) % 4294967296
  local index = math.floor(n / 4294967296 * #chars) + 1
  return chars:sub(index, index)
end

local function respawn(self, column, first)
  local rng = self.rng
  column.length = rng:int(6, 26)
  column.base = rng:range(0.5, 1.5)
  column.head = first and rng:range(-self.rows, self.rows) or -rng:range(0, 14)
  column.seed = rng:int(1, 1000)
  column.bright = 0
end

function Matrix.new(opts)
  local self = setmetatable({ rng = assert(opts.rng), cols = opts.cols or 80, rows = opts.rows or 45, columns = {}, flip = 0 }, Matrix)
  for c = 1, self.cols do
    local column = {}
    respawn(self, column, true)
    self.columns[c] = column
  end
  return self
end

function Matrix:update(dt, heard, opts)
  heard, opts = heard or {}, opts or {}
  local energy = math.max(0, math.min(1, heard.energy or 0))
  local speed, trail, wave_amount = opts.speed or 1, opts.trail or 1, opts.wave or 0
  local wave, n = heard.wave, heard.wave and #heard.wave or 0
  local rng = self.rng
  if heard.beat then
    for _ = 1, 2 + math.floor((heard.strength or 0) * 10) do self.columns[rng:int(1, self.cols)].bright = 1 end
  end
  local pace = heard.pace or 1
  for c, column in ipairs(self.columns) do
    local w = 0
    if n > 0 then w = math.abs(wave[math.max(1, math.min(n, math.floor((c - 1) / self.cols * n) + 1))] or 0) end
    local rate = (Matrix.IDLE + Matrix.RUSH * energy * energy * pace) * column.base * speed * (1 + wave_amount * w * 1.5)
    column.head = column.head + rate * dt
    column.bright = column.bright * math.exp(-dt / 0.5)
    if column.head - column.length * trail > self.rows then respawn(self, column, false) end
  end
  self.flip = self.flip + dt * (4 + 20 * energy)    -- how fast the characters change
end

return Matrix
