-- Gen: procedural building blocks for maps, on a grid, from a seed.
--
--   local Gen = require("modules.core.gen")
--   local rng = RNG.new(seed):stream("map")
--
--   local cave = Gen.cave(80, 50, rng, { fill = 0.45, steps = 4 })         -- 1 = wall, 0 = floor
--   Gen.keep_largest(cave, 0, 1)                                           -- one connected cave
--
--   local dungeon, rooms = Gen.rooms(80, 50, rng, { count = 12, min = 4, max = 10 })
--   -- rooms = { { x, y, w, h, cx, cy } }: put the player in rooms[1], the exit in rooms[#rooms]
--
--   local points = Gen.scatter(800, 600, 40, rng)                          -- trees no closer than 40 apart
--   local height = Gen.noise(128, 128, love.math.noise, { scale = 0.05, octaves = 4 })   -- 0..1 per cell
--
-- The same seed gives the same map on every machine, so a level is its seed: save the seed,
-- not the grid, and regenerate. Generation is slow enough to belong on a worker
-- (`modules.core.jobs`): these functions are plain data in, plain data out, so they run
-- there unchanged, and `grid:to_table()` is how the result comes back.
--
-- Boundaries: pure Lua, no love.*. Randomness comes only from the RNG passed in. `noise`
-- takes the noise function as an argument (`love.math.noise` in a program) so this module
-- stays free of the host. It makes shapes; what a 1 or a 0 *means* is the program's content.
local Grid = require("modules.core.grid")
local DoubleBuffer = require("modules.core.double_buffer")

local Gen = {}

--- A cave by cellular automaton. opts.fill (chance a cell starts as wall, default 0.45),
--- opts.steps (smoothing passes, default 4), opts.wall / opts.floor (cell values, default
--- 1 / 0), opts.storage (grid storage). The border is always wall. Returns a Grid.
function Gen.cave(width, height, rng, opts)
  opts = opts or {}
  local wall, floor = opts.wall or 1, opts.floor or 0
  local fill = opts.fill or 0.45
  local buffers = DoubleBuffer.new(function() return Grid.new(width, height, { default = wall, storage = opts.storage }) end)
  local first = buffers:read()
  for y = 2, height - 1 do
    for x = 2, width - 1 do first:set(x, y, rng:chance(fill) and wall or floor) end
  end
  for _ = 1, opts.steps or 4 do
    local read, write = buffers:buffers()
    for y = 2, height - 1 do
      for x = 2, width - 1 do
        local walls = 0
        for dy = -1, 1 do
          for dx = -1, 1 do
            if (dx ~= 0 or dy ~= 0) and read:get(x + dx, y + dy, wall) == wall then walls = walls + 1 end
          end
        end
        -- The classic 4-5 rule: crowded cells become rock, open ones stay open.
        write:set(x, y, (walls >= 5 or (walls == 4 and read:get(x, y) == wall)) and wall or floor)
      end
    end
    buffers:swap()
  end
  return buffers:read()
end

--- Keep only the largest connected region of `open` cells; fill every other open cell with
--- `closed`. Returns the grid and the number of cells in the region kept.
function Gen.keep_largest(grid, open, closed, diagonal)
  local seen, best = {}, {}
  for y = 1, grid.height do
    for x = 1, grid.width do
      local index = grid:index(x, y)
      if not seen[index] and grid.cells[index] == open then
        local region = grid:flood(x, y, function(value) return value == open end, diagonal)
        for _, cell in ipairs(region) do seen[cell] = true end
        if #region > #best then best = region end
      end
    end
  end
  local keep = {}
  for _, cell in ipairs(best) do keep[cell] = true end
  for index = 1, grid.width * grid.height do
    if grid.cells[index] == open and not keep[index] then grid.cells[index] = closed end
  end
  return grid, #best
end

--- Rooms joined by corridors. opts.count (rooms to try for, default 10), opts.min /
--- opts.max (room side, default 4 / 9), opts.margin (cells between rooms, default 1),
--- opts.attempts (placements tried, default count * 20), opts.wall / opts.floor.
--- Returns the Grid and the rooms placed, in the order they were connected:
--- { { x, y, w, h, cx, cy } }. Every room can be reached from every other.
function Gen.rooms(width, height, rng, opts)
  opts = opts or {}
  local wall, floor = opts.wall or 1, opts.floor or 0
  local min, max = opts.min or 4, opts.max or 9
  local margin = opts.margin or 1
  local grid = Grid.new(width, height, { default = wall, storage = opts.storage })
  local rooms = {}
  local wanted = opts.count or 10
  for _ = 1, opts.attempts or wanted * 20 do
    if #rooms >= wanted then break end
    local w, h = rng:int(min, max), rng:int(min, max)
    if w < width - 2 and h < height - 2 then
      local x, y = rng:int(2, width - w), rng:int(2, height - h)
      local clear = true
      for _, other in ipairs(rooms) do
        if x - margin < other.x + other.w and other.x < x + w + margin and y - margin < other.y + other.h and other.y < y + h + margin then
          clear = false
          break
        end
      end
      if clear then
        rooms[#rooms + 1] = { x = x, y = y, w = w, h = h, cx = x + math.floor(w / 2), cy = y + math.floor(h / 2) }
        for ry = y, y + h - 1 do
          for rx = x, x + w - 1 do grid:set(rx, ry, floor) end
        end
      end
    end
  end
  -- Join each room to the one placed before it with an L-shaped corridor.
  for index = 2, #rooms do
    local a, b = rooms[index - 1], rooms[index]
    local x, y = a.cx, a.cy
    local horizontal_first = rng:chance(0.5)
    local function dig_x() while x ~= b.cx do grid:set(x, y, floor); x = x + (b.cx > x and 1 or -1) end end
    local function dig_y() while y ~= b.cy do grid:set(x, y, floor); y = y + (b.cy > y and 1 or -1) end end
    if horizontal_first then dig_x(); dig_y() else dig_y(); dig_x() end
    grid:set(x, y, floor)
  end
  return grid, rooms
end

--- Points spread over a width x height area, no two closer than `spacing` (Poisson-disc
--- sampling). opts.tries (candidates per point, default 30), opts.limit (most points).
--- Returns a list of { x, y }.
function Gen.scatter(width, height, spacing, rng, opts)
  opts = opts or {}
  local tries = opts.tries or 30
  local cell = spacing / math.sqrt(2)
  local columns, rows = math.ceil(width / cell), math.ceil(height / cell)
  local cells, points, active = {}, {}, {}
  local function place(x, y)
    local point = { x = x, y = y }
    points[#points + 1] = point
    active[#active + 1] = point
    cells[math.floor(y / cell) * columns + math.floor(x / cell)] = point
  end
  local function far_enough(x, y)
    local gx, gy = math.floor(x / cell), math.floor(y / cell)
    for ny = math.max(0, gy - 2), math.min(rows - 1, gy + 2) do
      for nx = math.max(0, gx - 2), math.min(columns - 1, gx + 2) do
        local other = cells[ny * columns + nx]
        if other and (other.x - x) ^ 2 + (other.y - y) ^ 2 < spacing * spacing then return false end
      end
    end
    return true
  end
  place(rng:range(0, width), rng:range(0, height))
  while #active > 0 and (not opts.limit or #points < opts.limit) do
    local pick = rng:int(1, #active)
    local origin = active[pick]
    local placed = false
    for _ = 1, tries do
      local angle, distance = rng:angle(), rng:range(spacing, spacing * 2)
      local x, y = origin.x + math.cos(angle) * distance, origin.y + math.sin(angle) * distance
      if x >= 0 and y >= 0 and x < width and y < height and far_enough(x, y) then
        place(x, y)
        placed = true
        break
      end
    end
    if not placed then
      active[pick] = active[#active]
      active[#active] = nil
    end
  end
  return points
end

--- A grid of smooth values in 0..1 from a noise function `noise(x, y) -> 0..1`
--- (`love.math.noise`). opts.scale (how fast it varies, default 0.05), opts.octaves
--- (layers of detail, default 1), opts.persistence (how much each layer adds, default
--- 0.5), opts.offset_x / opts.offset_y (move through the noise: derive them from the seed).
function Gen.noise(width, height, noise, opts)
  opts = opts or {}
  local scale, octaves, persistence = opts.scale or 0.05, opts.octaves or 1, opts.persistence or 0.5
  local ox, oy = opts.offset_x or 0, opts.offset_y or 0
  local grid = Grid.new(width, height, { default = 0, storage = opts.storage })
  for y = 1, height do
    for x = 1, width do
      local value, amplitude, frequency, total = 0, 1, scale, 0
      for _ = 1, octaves do
        value = value + noise((x + ox) * frequency, (y + oy) * frequency) * amplitude
        total = total + amplitude
        amplitude, frequency = amplitude * persistence, frequency * 2
      end
      grid.cells[(y - 1) * width + x] = value / total
    end
  end
  return grid
end

return Gen
