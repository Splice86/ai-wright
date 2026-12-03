-- Uniform-grid spatial partition for broad-phase queries.
--
-- Use when collision/proximity checks are measured as O(n²). A grid is the right first
-- step for roughly uniform object sizes; use a quadtree/BVH only when the profile says so.
--
--   local Spatial = require("modules.core.spatial")
--   local grid = Spatial.new({ cell = 64 })
--   grid:insert(id, x, y, w, h)           -- w/h optional (points)
--   grid:update(id, x2, y2, w, h)         -- free when the object stayed in its cells
--   local ids = grid:query(x, y, w, h)    -- candidates, not exact hits
--   local id, distance = grid:nearest(x, y, 200)
--   grid:remove(id)
--
-- A query returns IDs, sorted, so the same world gives the same list whatever order
-- things were inserted in. Run the exact shape test afterwards (`modules.core.collide`).
--
-- Boundaries: pure Lua, no love.*. This is an index, not a store: it holds IDs and
-- boxes, never the objects, and it is derived data. Rebuild it from the world after a
-- restore instead of saving it.
local Spatial = {}
Spatial.__index = Spatial

-- One number per cell: no string is built per lookup. Exact while |gx|, |gy| < 2^25.
local SPAN = 67108864
local HALF = 33554432

local function key(gx, gy) return (gx + HALF) * SPAN + (gy + HALF) end

local function by_id(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then return ta < tb end
  return a < b
end

--- opts.cell (world units per cell, default 64): about the size of a typical object.
function Spatial.new(opts)
  opts = opts or {}
  return setmetatable({
    cell = math.max(0.0001, opts.cell or 64),
    buckets = {},      -- key -> { id = true }
    records = {},      -- id -> { gx0, gx1, gy0, gy1, x, y, w, h }
    count = 0,
  }, Spatial)
end

function Spatial:_range(x, y, w, h)
  local c = self.cell
  w, h = w or 0, h or 0
  return math.floor(x / c), math.floor((x + w) / c),
    math.floor(y / c), math.floor((y + h) / c)
end

function Spatial:insert(id, x, y, w, h)
  assert(id ~= nil, "Spatial:insert needs an id")
  w, h = w or 0, h or 0
  local gx0, gx1, gy0, gy1 = self:_range(x, y, w, h)
  local record = self.records[id]
  if record then
    -- Most moves stay inside the same cells: then only the box changes.
    if record.gx0 == gx0 and record.gx1 == gx1 and record.gy0 == gy0 and record.gy1 == gy1 then
      record.x, record.y, record.w, record.h = x, y, w, h
      return self
    end
    self:remove(id)
  end
  for gx = gx0, gx1 do
    for gy = gy0, gy1 do
      local k = key(gx, gy)
      local bucket = self.buckets[k]
      if not bucket then bucket = {}; self.buckets[k] = bucket end
      bucket[id] = true
    end
  end
  self.records[id] = { gx0 = gx0, gx1 = gx1, gy0 = gy0, gy1 = gy1, x = x, y = y, w = w, h = h }
  self.count = self.count + 1
  return self
end

function Spatial:update(id, x, y, w, h)
  return self:insert(id, x, y, w, h)
end

function Spatial:remove(id)
  local record = self.records[id]
  if not record then return false end
  for gx = record.gx0, record.gx1 do
    for gy = record.gy0, record.gy1 do
      local k = key(gx, gy)
      local bucket = self.buckets[k]
      if bucket then
        bucket[id] = nil
        if next(bucket) == nil then self.buckets[k] = nil end
      end
    end
  end
  self.records[id] = nil
  self.count = self.count - 1
  return true
end

--- The box stored for `id`: x, y, w, h, or nil.
function Spatial:box(id)
  local record = self.records[id]
  if not record then return nil end
  return record.x, record.y, record.w, record.h
end

--- Candidate IDs whose cells overlap the query rectangle: deduplicated and sorted.
--- Pass `out` to reuse a list instead of allocating one per query.
function Spatial:query(x, y, w, h, out)
  out = out or {}
  for index = #out, 1, -1 do out[index] = nil end
  local gx0, gx1, gy0, gy1 = self:_range(x, y, w, h)
  local single = gx0 == gx1 and gy0 == gy1
  local seen = not single and {} or nil
  for gx = gx0, gx1 do
    for gy = gy0, gy1 do
      local bucket = self.buckets[key(gx, gy)]
      if bucket then
        for id in pairs(bucket) do
          if single then
            out[#out + 1] = id
          elseif not seen[id] then
            seen[id] = true
            out[#out + 1] = id
          end
        end
      end
    end
  end
  if #out > 1 then table.sort(out, by_id) end
  return out
end

--- IDs whose stored box really overlaps the rectangle (touching edges do not count).
function Spatial:query_rect(x, y, w, h, out)
  local candidates = self:query(x, y, w, h, out)
  local kept = 0
  for index = 1, #candidates do
    local record = self.records[candidates[index]]
    if record.x < x + w and x < record.x + record.w and record.y < y + h and y < record.y + record.h then
      kept = kept + 1
      candidates[kept] = candidates[index]
    end
  end
  for index = #candidates, kept + 1, -1 do candidates[index] = nil end
  return candidates
end

local function distance2(record, x, y)
  local nx = math.max(record.x, math.min(x, record.x + record.w))
  local ny = math.max(record.y, math.min(y, record.y + record.h))
  return (nx - x) ^ 2 + (ny - y) ^ 2
end

--- IDs whose box is within `radius` of (x, y), sorted. Also returns the raw candidates.
function Spatial:query_radius(x, y, radius)
  local candidates = self:query(x - radius, y - radius, radius * 2, radius * 2)
  local out = {}
  local r2 = radius * radius
  for _, id in ipairs(candidates) do
    if distance2(self.records[id], x, y) <= r2 then out[#out + 1] = id end
  end
  return out, candidates
end

--- The closest ID within `radius`, and its distance, or nil. `accept(id)` filters
--- candidates (skip yourself, skip allies). Ties go to the lower ID.
function Spatial:nearest(x, y, radius, accept)
  local best, best_d2 = nil, radius * radius
  for _, id in ipairs(self:query(x - radius, y - radius, radius * 2, radius * 2)) do
    local d2 = distance2(self.records[id], x, y)
    if (d2 < best_d2 or (best == nil and d2 <= best_d2)) and (not accept or accept(id)) then
      best, best_d2 = id, d2
    end
  end
  if best == nil then return nil end
  return best, math.sqrt(best_d2)
end

--- True when `id` is in the index.
function Spatial:has(id) return self.records[id] ~= nil end

--- Remove every object. Returns self.
function Spatial:clear()
  self.buckets = {}
  self.records = {}
  self.count = 0
  return self
end

--- { objects, buckets (occupied cells), cell (the cell size) }, for a debug readout.
function Spatial:stats()
  local buckets = 0
  for _ in pairs(self.buckets) do buckets = buckets + 1 end
  return { objects = self.count, buckets = buckets, cell = self.cell }
end

return Spatial
