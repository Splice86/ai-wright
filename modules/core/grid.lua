-- A 2D grid of cells: tile maps, fog, heat maps, cellular automata, flow fields.
--
--   local Grid = require("modules.core.grid")
--   local map = Grid.new(64, 48, { default = 0, cell = 32 })
--   map:set(3, 4, 1)
--   map:get(3, 4)                      --> 1; nil outside the grid
--   local cx, cy = map:to_cell(mouse_world_x, mouse_world_y)
--   local wx, wy = map:to_world(cx, cy)        -- the cell's top-left corner
--   for _, d in ipairs(Grid.DIRS4) do local v = map:get(x + d[1], y + d[2]) end
--   map:line(x0, y0, x1, y1, function(x, y, v) return v ~= WALL end)   -- line of sight
--
-- Cells are addressed (x, y) from (1, 1) at the top-left. Storage is one flat array,
-- `map.cells[(y - 1) * map.width + x]`, which a hot loop may index directly.
--
-- Storage. The default is a Lua table and holds any value. A numeric grid can ask for
-- typed storage: `Grid.new(w, h, { storage = "u8" })` ("u8", "i16", "i32", "f32", "f64").
-- Typed storage is an FFI array: on LuaJIT with the JIT on, it is about three
-- times faster to sweep and an eighth of the memory for bytes. Without the JIT (iOS, or
-- a build with it disabled) FFI access is several times *slower* than a table, so the grid
-- quietly uses a table there and `map.storage` says "table". The API is identical.
--
-- Boundaries: pure Lua, no love.*. A grid holds numbers or small plain values (a tile id,
-- not a tile object): what a tile id *means* is content data, looked up elsewhere.
-- `to_table`/`from_table` are JSON-safe.
local Grid = {}
Grid.__index = Grid

--- Neighbour offsets, in a fixed order so every search over them is repeatable.
Grid.DIRS4 = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } }
Grid.DIRS8 = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { 1, -1 }, { 1, 1 }, { -1, 1 }, { -1, -1 } }

local CTYPES = { u8 = "uint8_t", i16 = "int16_t", i32 = "int32_t", f32 = "float", f64 = "double" }

--- FFI arrays only pay off when the JIT compiles the loops that touch them.
local function typed_available()
  if not (jit and jit.status and jit.status()) then return nil end
  local ok, ffi = pcall(require, "ffi")
  return ok and ffi or nil
end

local function allocate(width, height, storage, default)
  local count = width * height
  local ffi = CTYPES[storage] and typed_available()
  if ffi then
    local cells = ffi.new(CTYPES[storage] .. "[?]", count + 1)     -- 1-based, like the table form
    if default ~= 0 then for index = 1, count do cells[index] = default end end
    return cells, storage
  end
  local cells = {}
  for index = 1, count do cells[index] = default end
  return cells, "table"
end

--- opts.default (the value every cell starts with; default 0), opts.storage ("table" or a typed
--- name), opts.cell (world units per cell, default 1), opts.origin_x, opts.origin_y
function Grid.new(width, height, opts)
  opts = opts or {}
  width, height = math.floor(width or 0), math.floor(height or 0)
  assert(width > 0 and height > 0, "Grid.new needs a positive width and height")
  local storage = opts.storage or "table"
  assert(storage == "table" or CTYPES[storage], "unknown grid storage: " .. tostring(storage))
  -- Every cell always holds a value: a grid with holes cannot be counted, copied or saved.
  local default = opts.default
  if default == nil then default = 0 end
  local cells, actual = allocate(width, height, storage, default)
  return setmetatable({
    width = width, height = height, cells = cells,
    storage = actual, requested = storage, default = default,
    cell = opts.cell or 1, origin_x = opts.origin_x or 0, origin_y = opts.origin_y or 0,
  }, Grid)
end

--- Is cell (x, y) on the grid? Cells count from 1.
function Grid:in_bounds(x, y)
  return x >= 1 and y >= 1 and x <= self.width and y <= self.height
end

--- The flat index of a cell. No bounds check: pair it with `in_bounds`.
function Grid:index(x, y)
  return (y - 1) * self.width + x
end

--- The cell of a flat index into `cells`: x, y.
function Grid:xy(index)
  local zero = index - 1
  return zero % self.width + 1, math.floor(zero / self.width) + 1
end

--- The value at (x, y), or `outside` (default nil) when the cell is off the grid.
function Grid:get(x, y, outside)
  if x < 1 or y < 1 or x > self.width or y > self.height then return outside end
  return self.cells[(y - 1) * self.width + x]
end

--- Set a cell. Returns false (and changes nothing) when it is off the grid.
function Grid:set(x, y, value)
  if x < 1 or y < 1 or x > self.width or y > self.height then return false end
  self.cells[(y - 1) * self.width + x] = value
  return true
end

--- Set every cell to `value`.
function Grid:fill(value)
  local cells = self.cells
  for index = 1, self.width * self.height do cells[index] = value end
  return self
end

--- Call fn(x, y, value) for every cell, row by row.
function Grid:each(fn)
  local cells, width = self.cells, self.width
  local index = 0
  for y = 1, self.height do
    for x = 1, width do
      index = index + 1
      fn(x, y, cells[index])
    end
  end
  return self
end

--- How many cells hold `value`.
function Grid:count(value)
  local cells, total = self.cells, 0
  for index = 1, self.width * self.height do
    if cells[index] == value then total = total + 1 end
  end
  return total
end

-- -- cells and the world ------------------------------------------------------

--- The cell containing a world point. It may be off the grid: check `in_bounds`.
function Grid:to_cell(wx, wy)
  return math.floor((wx - self.origin_x) / self.cell) + 1, math.floor((wy - self.origin_y) / self.cell) + 1
end

--- The world position of a cell's top-left corner.
function Grid:to_world(x, y)
  return self.origin_x + (x - 1) * self.cell, self.origin_y + (y - 1) * self.cell
end

--- The world position of the middle of cell (x, y).
function Grid:center(x, y)
  return self.origin_x + (x - 0.5) * self.cell, self.origin_y + (y - 0.5) * self.cell
end

--- The whole grid in world units: x, y, w, h.
function Grid:bounds()
  return self.origin_x, self.origin_y, self.width * self.cell, self.height * self.cell
end

-- -- walking the grid ---------------------------------------------------------

--- Visit the cells on the straight line from (x0, y0) to (x1, y1), ends included.
--- `visit(x, y, value)` may return false to stop. Returns true when the line reached its
--- end, else false and the cell that stopped it. Cells off the grid stop it too.
function Grid:line(x0, y0, x1, y1, visit)
  local dx, dy = math.abs(x1 - x0), math.abs(y1 - y0)
  local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
  local err = dx - dy
  local x, y = x0, y0
  while true do
    if not self:in_bounds(x, y) then return false, x, y end
    if visit and visit(x, y, self.cells[(y - 1) * self.width + x]) == false then return false, x, y end
    if x == x1 and y == y1 then return true end
    local doubled = err * 2
    if doubled > -dy then err = err - dy; x = x + sx end
    if doubled < dx then err = err + dx; y = y + sy end
  end
end

--- Every cell connected to (x, y) through cells `passable(value, x, y)` accepts, as a list
--- of flat indices in the order found. 4-way unless `diagonal`. The start must pass too.
function Grid:flood(x, y, passable, diagonal)
  local found = {}
  if not self:in_bounds(x, y) then return found end
  local dirs = diagonal and Grid.DIRS8 or Grid.DIRS4
  local cells, width = self.cells, self.width
  local start = self:index(x, y)
  if not passable(cells[start], x, y) then return found end
  local seen = { [start] = true }
  found[1] = start
  local head = 1
  while head <= #found do
    local cx, cy = self:xy(found[head])
    head = head + 1
    for d = 1, #dirs do
      local nx, ny = cx + dirs[d][1], cy + dirs[d][2]
      if nx >= 1 and ny >= 1 and nx <= width and ny <= self.height then
        local index = (ny - 1) * width + nx
        if not seen[index] then
          seen[index] = true
          if passable(cells[index], nx, ny) then found[#found + 1] = index end
        end
      end
    end
  end
  return found
end

-- -- copies and saves ---------------------------------------------------------

--- Copy every cell into `other` (same size). This is the copy a double buffer needs.
function Grid:copy_to(other)
  assert(other.width == self.width and other.height == self.height, "Grid:copy_to needs a grid of the same size")
  local from, to = self.cells, other.cells
  for index = 1, self.width * self.height do to[index] = from[index] end
  return other
end

--- A copy with its own cells.
function Grid:clone()
  local copy = Grid.new(self.width, self.height, {
    storage = self.requested, default = self.default, cell = self.cell,
    origin_x = self.origin_x, origin_y = self.origin_y,
  })
  return self:copy_to(copy)
end

--- JSON-safe: { width, height, storage, cell, origin_x, origin_y, cells = { ... } }.
function Grid:to_table()
  local cells = {}
  for index = 1, self.width * self.height do cells[index] = self.cells[index] end
  return {
    width = self.width, height = self.height, storage = self.requested, default = self.default,
    cell = self.cell, origin_x = self.origin_x, origin_y = self.origin_y, cells = cells,
  }
end

--- Rebuild a grid from `to_table`'s data, or from a hand-written map:
--- Grid.from_table({ width = 3, height = 2, cells = { 1, 1, 1,  0, 0, 1 } })
--- Returns the grid, or nil and why.
function Grid.from_table(data)
  if type(data) ~= "table" or type(data.cells) ~= "table" then return nil, "not a grid table" end
  local width, height = tonumber(data.width), tonumber(data.height)
  if not width or not height or width < 1 or height < 1 then return nil, "grid needs a width and a height" end
  if #data.cells ~= width * height then
    return nil, string.format("grid is %dx%d but has %d cells", width, height, #data.cells)
  end
  local grid = Grid.new(width, height, {
    storage = data.storage, default = data.default, cell = data.cell,
    origin_x = data.origin_x, origin_y = data.origin_y,
  })
  for index = 1, width * height do
    local value = data.cells[index]
    if value ~= nil then grid.cells[index] = value end
  end
  return grid
end

--- Build a grid from rows of text, one character per cell: the readable way to write a
--- small map in a content file. `legend` maps a character to a value; unmapped characters
--- are an error. Returns the grid, or nil and why.
---   Grid.from_rows({ "####", "#..#", "####" }, { ["#"] = 1, ["."] = 0 })
function Grid.from_rows(rows, legend, opts)
  if type(rows) ~= "table" or #rows == 0 then return nil, "no rows" end
  local width = #rows[1]
  local grid = Grid.new(width, #rows, opts)
  for y, row in ipairs(rows) do
    if #row ~= width then return nil, string.format("row %d is %d wide, expected %d", y, #row, width) end
    for x = 1, width do
      local char = row:sub(x, x)
      local value = legend[char]
      if value == nil then return nil, string.format("row %d, column %d: no legend for %q", y, x, char) end
      grid.cells[(y - 1) * width + x] = value
    end
  end
  return grid
end

return Grid
