-- A binary min-heap: always hand back the item with the lowest priority.
--
--   local Heap = require("modules.core.heap")
--   local open = Heap.new()
--   open:push("b", 5); open:push("a", 2); open:push("c", 5)
--   open:pop()   --> "a", 2
--   open:pop()   --> "b", 5     equal priorities come out in the order they went in
--
-- That tie rule is the point: a path search or a turn queue built on this heap gives the
-- same answer on every run.
--
-- Boundaries: pure Lua, no love.*. Items are whatever the caller pushes; the heap never
-- looks inside them.
local Heap = {}
Heap.__index = Heap

function Heap.new()
  return setmetatable({ items = {}, priorities = {}, order = {}, count = 0, pushed = 0 }, Heap)
end

local function before(self, a, b)
  local pa, pb = self.priorities[a], self.priorities[b]
  if pa ~= pb then return pa < pb end
  return self.order[a] < self.order[b]
end

local function swap(self, a, b)
  self.items[a], self.items[b] = self.items[b], self.items[a]
  self.priorities[a], self.priorities[b] = self.priorities[b], self.priorities[a]
  self.order[a], self.order[b] = self.order[b], self.order[a]
end

function Heap:push(item, priority)
  assert(type(priority) == "number", "Heap:push needs a numeric priority")
  local at = self.count + 1
  self.count = at
  self.pushed = self.pushed + 1
  self.items[at], self.priorities[at], self.order[at] = item, priority, self.pushed
  while at > 1 do
    local parent = math.floor(at / 2)
    if not before(self, at, parent) then break end
    swap(self, at, parent)
    at = parent
  end
  return self
end

--- Remove and return the lowest item and its priority, or nil when empty.
function Heap:pop()
  local count = self.count
  if count == 0 then return nil end
  local item, priority = self.items[1], self.priorities[1]
  swap(self, 1, count)
  self.items[count], self.priorities[count], self.order[count] = nil, nil, nil
  count = count - 1
  self.count = count
  local at = 1
  while true do
    local left, right, least = at * 2, at * 2 + 1, at
    if left <= count and before(self, left, least) then least = left end
    if right <= count and before(self, right, least) then least = right end
    if least == at then break end
    swap(self, at, least)
    at = least
  end
  return item, priority
end

--- What `pop` would return, left where it is: item, priority. nil when empty.
function Heap:peek()
  if self.count == 0 then return nil end
  return self.items[1], self.priorities[1]
end

--- How many items it holds; and whether it holds none.
function Heap:size() return self.count end
function Heap:empty() return self.count == 0 end

--- Empty it.
function Heap:clear()
  self.items, self.priorities, self.order, self.count = {}, {}, {}, 0
  return self
end

return Heap
