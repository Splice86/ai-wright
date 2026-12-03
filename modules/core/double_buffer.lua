-- Double buffering for grids and simulations.
--
-- One buffer is read while the other is written; swap only when the whole step is done.
-- This prevents a cell update from seeing another cell's update in the same step.
--
--   local DoubleBuffer = require("modules.core.double_buffer")
--   local buf = DoubleBuffer.new({ 0, 0 }, { 0, 0 })
--   local read, write = buf:buffers()
--   write[1] = read[2]
--   buf:swap()
--
-- For a deeper/new grid, pass a factory:
--   local buf = DoubleBuffer.new(function() return new_grid() end)
local DoubleBuffer = {}
DoubleBuffer.__index = DoubleBuffer

--- new(a, b) with two tables, or new(factory) with a factory function.
function DoubleBuffer.new(a, b)
  local front, back
  if type(a) == "function" then
    front, back = a(), a()
    assert(type(front) == "table" and type(back) == "table", "DoubleBuffer factory must return tables")
  else
    front, back = a or {}, b or {}
  end
  return setmetatable({ front = front, back = back, swaps = 0 }, DoubleBuffer)
end

--- `read`: the buffer this step reads (front). `write`: the buffer it writes (back).
function DoubleBuffer:read() return self.front end
function DoubleBuffer:write() return self.back end

--- The current pair in read/write order.
function DoubleBuffer:buffers() return self.front, self.back end

--- Exchange the buffers, so what was written is now read, and count the swap. Returns the
--- new read buffer.
function DoubleBuffer:swap()
  self.front, self.back = self.back, self.front
  self.swaps = self.swaps + 1
  return self.front
end

--- Replace both buffers from a factory and start counting swaps again.
function DoubleBuffer:reset(factory)
  assert(type(factory) == "function", "DoubleBuffer:reset needs a factory")
  self.front, self.back = factory(), factory()
  self.swaps = 0
  return self
end

--- Copy the read buffer into the write buffer, for a step that changes only a few cells
--- and must start from the current state. `copy(front, back)` does it for a custom
--- container; without it, array and hash fields are copied one level deep.
function DoubleBuffer:sync(copy)
  if copy then
    copy(self.front, self.back)
  else
    for key in pairs(self.back) do self.back[key] = nil end
    for key, value in pairs(self.front) do self.back[key] = value end
  end
  return self.back
end

--- { swaps, front, back }: the swap count and the two buffers themselves.
function DoubleBuffer:stats()
  return { swaps = self.swaps, front = self.front, back = self.back }
end

return DoubleBuffer
