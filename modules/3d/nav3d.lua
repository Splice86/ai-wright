-- nav3d: where a creature can walk, and the way from here to there, on any ground.
--
-- It asks the ground one thing, the same `trace` everything else uses, so it works on a
-- level of brushes, on voxels, on open land, or on all of them combined. It finds the
-- places a body of a given size can stand (several above each other where there are caves
-- or floors), links the ones it can step, climb or drop between, and searches that.
--
--   local Nav3D = require("modules.3d.nav3d")
--   local nav = Nav3D.new({ world = ground, cell = 1, radius = 0.35, height = 1.8, step = 0.5, drop = 3 })
--   nav:build(0, -20, 0, 64, 30, 64)                 -- the box to map: min corner, max corner
--
--   local path, why = nav:find(ax, ay, az, bx, by, bz)
--   -- path = { { x, y, z }, ... } standing places from start to goal; nil and "no start" /
--   -- "no goal" / "unreachable" / "budget" otherwise
--
--   -- the ground changed (something was dug, a door opened): map that part again
--   field:dig(x, y, z, 1.5)
--   nav:rebuild(x - 2.5, y - 2.5, z - 2.5, x + 2.5, y + 2.5, z + 2.5)
--   if nav.version ~= path_version then ... plan again ... end
--
-- A link goes one way when it has to: down a drop a creature can jump but not climb back.
-- A pit that was dug stops being a place to stand, and a new tunnel becomes one, as soon as
-- that part is rebuilt.
--
-- Cost: on a level of brushes, mapping an area takes a noticeable fraction of a second and
-- a path or a small patch a few milliseconds. On voxel ground the same questions cost far
-- more, because each trace does. So map the area creatures are in, not the world; rebuild
-- only what changed; and on voxel ground do the rebuild a moment after the dig rather than
-- in the same frame.
-- A column is scanned only over the heights asked of it (`build` and `queue` each take a
-- box, and a column remembers the widest it was given), so queue open land with a shallow
-- box and a cave with a deep one. Mapping a column again works out only the links into and
-- out of it. A large area is queued and filled in a few columns a tick.
-- `find` is an A* search with a node budget, so a goal that cannot be reached returns
-- "budget" instead of stalling a frame.
--
-- Boundaries: pure Lua, no LÖVE, deterministic. The world is passed in. It knows nothing
-- about creatures: what they do with a path is `modules.core.steer` and the game.
local Heap = require("modules.core.heap")

local Nav3D = {}
Nav3D.__index = Nav3D

local floor, sqrt, abs, max, min, ceil = math.floor, math.sqrt, math.abs, math.max, math.min, math.ceil

--- opts.world (anything with `trace`), opts.cell (metres between standing places, default
--- 1), opts.radius and opts.height (the body), opts.step (how high it can step up, 0.5),
--- opts.drop (how far it will drop down, 3), opts.slope (minimum normal Y to stand on, 0.7).
function Nav3D.new(opts)
  assert(type(opts) == "table" and opts.world and opts.world.trace, "Nav3D.new needs a world with a trace")
  return setmetatable({
    world = opts.world, cell = opts.cell or 1, radius = opts.radius or 0.35, height = opts.height or 1.8,
    step = opts.step or 0.5, drop = opts.drop or 3, slope = opts.slope or 0.7,
    -- a little under the steepest slope a body can stand on: a route along the very limit is one it slips on
    climb = max(opts.step or 0.5, (opts.cell or 1) * 0.8 * sqrt(1 - (opts.slope or 0.7) ^ 2) / (opts.slope or 0.7)),
    x = {}, y = {}, z = {}, alive = {}, links = {}, col = {}, columns = {}, count = 0, last = 0, version = 0,
    low = {}, high = {},                                  -- the heights each column has been asked to be mapped over
  }, Nav3D)
end

local function column_key(i, k) return (k + 32768) * 65536 + (i + 32768) end

-- Every place a body can stand in the column over (x, z), from the top of the box down.
local function scan(self, i, k, y_min, y_max)
  local world, hx, hy = self.world, self.radius, self.height / 2
  local x, z = (i + 0.5) * self.cell, (k + 0.5) * self.cell
  local found = {}
  local y = y_max
  local guard = 0
  while y > y_min and guard < 400 do
    guard = guard + 1
    local fraction, _, ny, _, _, start_solid = world:trace(x, y + hy, z, x, y_min + hy, z, hx, hy, hx)
    if fraction < 1 and (start_solid or (y - y_min) * fraction < 0.01) then
      y = y - 0.5                                         -- it could not move: inside something. Look lower for a gap.
    elseif fraction >= 1 then
      break                                               -- nothing below
    else
      local feet = y + (y_min - y) * fraction
      if ny >= self.slope then found[#found + 1] = feet end
      y = feet - 0.5                                      -- carry on beneath this floor
    end
  end
  return x, z, found
end

local function unlink_column(self, key)
  local ids = self.columns[key]
  if not ids then return end
  for _, id in ipairs(ids) do
    self.alive[id], self.links[id] = nil, nil
    self.count = self.count - 1
  end
  self.columns[key] = nil
end

-- Can a body go from node a to node b? Up a step, along, or down a drop, with nothing between.
local function passable(self, a, b)
  local rise = self.y[b] - self.y[a]
  -- up: a step, or as much as the steepest walkable slope gains over one cell
  if rise > self.climb or rise < -self.drop then return false end
  local hx, hy = self.radius, self.height / 2
  local lift = max(rise, 0) + self.step * 0.5 + 0.05                 -- clear the lip between them
  local y = self.y[a] + hy + lift
  if self.world:trace(self.x[a], self.y[a] + hy + 0.02, self.z[a], self.x[a], y, self.z[a], hx, hy, hx) < 1 then return false end
  if self.world:trace(self.x[a], y, self.z[a], self.x[b], y, self.z[b], hx, hy, hx) < 1 then return false end
  -- and from there it must be able to come down onto b: a floor in between (the roof of a
  -- cave under the surface) is not a way in
  return self.world:trace(self.x[b], y, self.z[b], self.x[b], self.y[b] + hy + 0.02, self.z[b], hx, hy, hx) >= 1
end

local NEIGHBOURS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local function link_column(self, i, k)
  local ids = self.columns[column_key(i, k)]
  if not ids then return end
  for _, id in ipairs(ids) do
    local out = {}
    for _, offset in ipairs(NEIGHBOURS) do
      local others = self.columns[column_key(i + offset[1], k + offset[2])]
      if others then
        for _, other in ipairs(others) do
          if passable(self, id, other) then out[#out + 1] = other end
        end
      end
    end
    self.links[id] = out
  end
end

-- A column beside one that was mapped again: its links into that column are worked out
-- again, and the rest of its links are left alone.
local function relink_towards(self, i, k, ti, tk)
  local ids = self.columns[column_key(i, k)]
  if not ids then return end
  local target = column_key(ti, tk)
  local others = self.columns[target]
  for _, id in ipairs(ids) do
    local old, out = self.links[id] or {}, {}
    for _, other in ipairs(old) do
      if self.alive[other] and self.col[other] ~= target then out[#out + 1] = other end
    end
    for _, other in ipairs(others or {}) do
      if passable(self, id, other) then out[#out + 1] = other end
    end
    self.links[id] = out
  end
end

-- Map the columns of a box. Each column is scanned over the heights it has ever been asked
-- for (y0 and y1 widen that), so a column of open land costs little and one through a cave
-- box costs what the cave is deep.
local function map(self, x0, y0, z0, x1, y1, z1)
  local cell = self.cell
  local i0, i1, k0, k1 = floor(x0 / cell), floor(x1 / cell), floor(z0 / cell), floor(z1 / cell)
  for k = k0, k1 do
    for i = i0, i1 do
      local key = column_key(i, k)
      unlink_column(self, key)
      local low, high = min(self.low[key] or y0, y0), max(self.high[key] or y1, y1)
      self.low[key], self.high[key] = low, high
      local x, z, floors = scan(self, i, k, low, high)
      if #floors > 0 then
        local ids = {}
        for index, feet in ipairs(floors) do
          local id = self.last + 1
          self.last = id
          self.x[id], self.y[id], self.z[id], self.alive[id], self.col[id] = x, feet, z, true, key
          ids[index] = id
          self.count = self.count + 1
        end
        self.columns[key] = ids
      end
    end
  end
  -- the columns mapped, and the links into them from the columns beside the box (links
  -- run north, south, east and west, so nothing else can have changed)
  for k = k0, k1 do
    for i = i0, i1 do link_column(self, i, k) end
  end
  for k = k0, k1 do
    relink_towards(self, i0 - 1, k, i0, k); relink_towards(self, i1 + 1, k, i1, k)
  end
  for i = i0, i1 do
    relink_towards(self, i, k0 - 1, i, k0); relink_towards(self, i, k1 + 1, i, k1)
  end
  self.version = self.version + 1
  return self
end

--- Map a box of the world: min corner, max corner. Anything mapped before stays.
function Nav3D:build(x0, y0, z0, x1, y1, z1)
  self.y_min, self.y_max = min(self.y_min or y0, y0), max(self.y_max or y1, y1)
  return map(self, x0, y0, z0, x1, y1, z1)
end

--- Map part of it again after the ground there changed. The columns the box touches are
--- scanned over their full mapped height. `nav.version` goes up, so a path planned before
--- can be told from one planned after.
function Nav3D:rebuild(x0, _, z0, x1, _, z1)
  return map(self, x0, math.huge, z0, x1, -math.huge, z1)
end

--- Ask for a box to be mapped (or mapped again) a little at a time: `nav:work(n)` then does
--- up to n columns per call. Each column is scanned only over the heights asked of it, so
--- queue open land with a shallow box and a cave with a deep one. Mapping a large area, or re-mapping after every dig, all at
--- once is a stall; spread over ticks it is not, and creatures use what is mapped so far.
function Nav3D:queue(x0, y0, z0, x1, y1, z1)
  self.y_min, self.y_max = min(self.y_min or y0, y0), max(self.y_max or y1, y1)
  local cell = self.cell
  self.pending = self.pending or {}
  for k = floor(z0 / cell), floor(z1 / cell) do
    for i = floor(x0 / cell), floor(x1 / cell) do
      local key = column_key(i, k)
      self.low[key], self.high[key] = min(self.low[key] or y0, y0), max(self.high[key] or y1, y1)
      if not self.pending[key] then
        self.pending[key] = true
        self.todo = self.todo or {}
        self.todo[#self.todo + 1] = { i, k }
      end
    end
  end
  return self
end

--- Map up to `columns` of what was queued, oldest first. Returns how many are still waiting.
function Nav3D:work(columns)
  local todo = self.todo
  if not todo or #todo == 0 then return 0 end
  local cell = self.cell
  self.cursor = self.cursor or 1
  for _ = 1, columns or 8 do
    local item = todo[self.cursor]
    if not item then break end
    self.cursor = self.cursor + 1
    self.pending[column_key(item[1], item[2])] = nil
    map(self, item[1] * cell, math.huge, item[2] * cell, item[1] * cell, -math.huge, item[2] * cell)
  end
  if self.cursor > #todo then self.todo, self.cursor = {}, 1 end
  return #self.todo - (self.cursor - 1)
end

--- How many standing places are mapped.
function Nav3D:size() return self.count end

--- The standing place nearest a point (within `reach`, default 3 metres): id, or nil.
function Nav3D:nearest(x, y, z, reach)
  reach = reach or 3
  local cell = self.cell
  local best, best_distance = nil, reach * reach
  local span = ceil(reach / cell)
  local ci, ck = floor(x / cell), floor(z / cell)
  for k = ck - span, ck + span do
    for i = ci - span, ci + span do
      local ids = self.columns[column_key(i, k)]
      if ids then
        for _, id in ipairs(ids) do
          local dx, dy, dz = self.x[id] - x, self.y[id] - y, self.z[id] - z
          local distance = dx * dx + dy * dy + dz * dz
          if distance < best_distance then best, best_distance = id, distance end
        end
      end
    end
  end
  return best
end

--- The way from one place to another: a list of { x, y, z } standing places, or nil and
--- why. opts.max_nodes (default 20000), opts.reach (how far the ends may be from a mapped
--- place, default 3).
function Nav3D:find(ax, ay, az, bx, by, bz, opts)
  opts = opts or {}
  local start = self:nearest(ax, ay, az, opts.reach)
  if not start then return nil, "no start" end
  local goal = self:nearest(bx, by, bz, opts.reach)
  if not goal then return nil, "no goal" end
  local xs, ys, zs = self.x, self.y, self.z
  local function reckon(id)
    local dx, dy, dz = xs[goal] - xs[id], ys[goal] - ys[id], zs[goal] - zs[id]
    return sqrt(dx * dx + dy * dy + dz * dz)
  end
  local cost, from, closed = { [start] = 0 }, {}, {}
  local open = Heap.new()
  open:push(start, reckon(start))
  local budget = opts.max_nodes or 20000
  while not open:empty() do
    local id = open:pop()
    if id == goal then
      local path = {}
      while id do
        table.insert(path, 1, { x = xs[id], y = ys[id], z = zs[id] })
        id = from[id]
      end
      return path, cost[goal]
    end
    if not closed[id] then
      closed[id] = true
      budget = budget - 1
      if budget <= 0 then return nil, "budget" end
      for _, other in ipairs(self.links[id] or {}) do
        if self.alive[other] and not closed[other] then
          local dx, dy, dz = xs[other] - xs[id], ys[other] - ys[id], zs[other] - zs[id]
          local total = cost[id] + sqrt(dx * dx + dy * dy + dz * dz)
          if not cost[other] or total < cost[other] then
            cost[other], from[other] = total, id
            open:push(other, total + reckon(other))
          end
        end
      end
    end
  end
  return nil, "unreachable"
end

return Nav3D
