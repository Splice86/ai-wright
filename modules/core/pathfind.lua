-- Path finding on a grid: A* for one traveller, a distance field for many.
--
--   local Pathfind = require("modules.core.pathfind")
--   local path, why = Pathfind.find({
--     width = map.width, height = map.height,
--     from = { x = 2, y = 2 }, to = { x = 40, y = 30 },
--     cost = function(x, y) return map:get(x, y) == WALL and nil or 1 end,
--     diagonal = true,
--   })
--   -- path = { { x = 2, y = 2 }, ..., { x = 40, y = 30 } }, or nil and "blocked" /
--   -- "unreachable" / "budget"
--
--   -- A crowd heading for the same place: compute once, then every unit just walks downhill.
--   local field = Pathfind.field({ width = w, height = h, goals = { { x = 40, y = 30 } }, cost = cost })
--   local nx, ny = Pathfind.downhill(field, unit_x, unit_y)
--
-- `cost(x, y, from_x, from_y)` returns the price of stepping onto a cell (1 for open
-- ground, more for mud) or nil/false for a wall. Coordinates start at (1, 1), like
-- `modules.core.grid`. A diagonal step costs 1.414 times the cell and never cuts a corner.
--
-- The answer is the same on every run: neighbours are tried in a fixed order and ties are
-- broken by the order nodes were found. `max_nodes` bounds the work of one call, so a
-- search for an unreachable goal on a huge map returns "budget" instead of a frame spike.
-- A search that is still too slow belongs on a worker (`modules.core.jobs`): this module
-- is plain data in, plain data out, so it runs there unchanged.
--
-- Boundaries: pure Lua, no love.*. It knows nothing about maps or units: the caller's
-- `cost` function is the only thing that says what blocks movement.
local Heap = require("modules.core.heap")

local Pathfind = {}

local SQRT2 = math.sqrt(2)
local DIRS4 = { { 0, -1, 1 }, { 1, 0, 1 }, { 0, 1, 1 }, { -1, 0, 1 } }
local DIRS8 = {
  { 0, -1, 1 }, { 1, 0, 1 }, { 0, 1, 1 }, { -1, 0, 1 },
  { 1, -1, SQRT2 }, { 1, 1, SQRT2 }, { -1, 1, SQRT2 }, { -1, -1, SQRT2 },
}

local function heuristic(x, y, tx, ty, diagonal)
  local dx, dy = math.abs(tx - x), math.abs(ty - y)
  if diagonal then return (dx + dy) + (SQRT2 - 2) * math.min(dx, dy) end
  return dx + dy
end

--- A* from `from` to `to`. Returns the path (both ends included) and its cost, or nil and
--- a reason: "blocked" (an end is off the map or in a wall), "unreachable", "budget".
--- opts: width, height, from, to, cost, diagonal, max_nodes (default 20000)
function Pathfind.find(opts)
  local width, height = opts.width, opts.height
  local cost = assert(opts.cost, "Pathfind.find needs a cost(x, y) function")
  local sx, sy, tx, ty = opts.from.x, opts.from.y, opts.to.x, opts.to.y
  local function inside(x, y) return x >= 1 and y >= 1 and x <= width and y <= height end
  if not inside(sx, sy) or not inside(tx, ty) then return nil, "blocked" end
  if not cost(tx, ty, tx, ty) then return nil, "blocked" end
  local diagonal = opts.diagonal == true
  local dirs = diagonal and DIRS8 or DIRS4
  local budget = opts.max_nodes or 20000

  local start, goal = (sy - 1) * width + sx, (ty - 1) * width + tx
  local best = { [start] = 0 }
  local parent = {}
  local closed = {}
  local open = Heap.new()
  open:push(start, heuristic(sx, sy, tx, ty, diagonal))
  local expanded = 0

  while not open:empty() do
    local node = open:pop()
    if node == goal then
      local path = {}
      local at = goal
      while at do
        local zero = at - 1
        table.insert(path, 1, { x = zero % width + 1, y = math.floor(zero / width) + 1 })
        at = parent[at]
      end
      return path, best[goal]
    end
    if not closed[node] then
      closed[node] = true
      expanded = expanded + 1
      if expanded > budget then return nil, "budget" end
      local zero = node - 1
      local x, y = zero % width + 1, math.floor(zero / width) + 1
      for d = 1, #dirs do
        local dir = dirs[d]
        local nx, ny = x + dir[1], y + dir[2]
        if inside(nx, ny) then
          local next_node = (ny - 1) * width + nx
          if not closed[next_node] then
            local step = cost(nx, ny, x, y)
            -- A diagonal may not squeeze between two walls or clip a corner.
            if step and dir[3] ~= 1 and not (cost(x + dir[1], y, x, y) and cost(x, y + dir[2], x, y)) then
              step = nil
            end
            if step then
              local total = best[node] + step * dir[3]
              if not best[next_node] or total < best[next_node] then
                best[next_node] = total
                parent[next_node] = node
                open:push(next_node, total + heuristic(nx, ny, tx, ty, diagonal))
              end
            end
          end
        end
      end
    end
  end
  return nil, "unreachable"
end

--- Distance from every cell to the nearest goal (Dijkstra, outwards from the goals).
--- Returns { width, height, diagonal, distance = { flat array; math.huge where unreachable } }.
--- opts: width, height, goals = { { x, y }... }, cost, diagonal, max_distance
function Pathfind.field(opts)
  local width, height = opts.width, opts.height
  local cost = assert(opts.cost, "Pathfind.field needs a cost(x, y) function")
  local diagonal = opts.diagonal == true
  local dirs = diagonal and DIRS8 or DIRS4
  local limit = opts.max_distance or math.huge
  local distance = {}
  for index = 1, width * height do distance[index] = math.huge end
  local open = Heap.new()
  for _, goal in ipairs(opts.goals or {}) do
    if goal.x >= 1 and goal.y >= 1 and goal.x <= width and goal.y <= height then
      local index = (goal.y - 1) * width + goal.x
      distance[index] = 0
      open:push(index, 0)
    end
  end
  while not open:empty() do
    local node, priority = open:pop()
    if priority <= distance[node] then
      local zero = node - 1
      local x, y = zero % width + 1, math.floor(zero / width) + 1
      for d = 1, #dirs do
        local dir = dirs[d]
        local nx, ny = x + dir[1], y + dir[2]
        if nx >= 1 and ny >= 1 and nx <= width and ny <= height then
          -- Walking towards the goal, a unit steps from (nx, ny) onto (x, y).
          local step = cost(nx, ny, x, y) and cost(x, y, nx, ny)
          if step and dir[3] ~= 1 and not (cost(x + dir[1], y, x, y) and cost(x, y + dir[2], x, y)) then
            step = nil
          end
          if step then
            local total = distance[node] + step * dir[3]
            local index = (ny - 1) * width + nx
            if total < distance[index] and total <= limit then
              distance[index] = total
              open:push(index, total)
            end
          end
        end
      end
    end
  end
  return { width = width, height = height, diagonal = diagonal, distance = distance }
end

--- The distance stored for a cell, or math.huge off the map.
function Pathfind.distance(field, x, y)
  if x < 1 or y < 1 or x > field.width or y > field.height then return math.huge end
  return field.distance[(y - 1) * field.width + x]
end

--- The neighbouring cell one step closer to a goal: x, y. Returns the cell itself when it
--- is a goal, and nil when no goal can be reached from it.
function Pathfind.downhill(field, x, y)
  local here = Pathfind.distance(field, x, y)
  if here == math.huge then return nil end
  local dirs = field.diagonal and DIRS8 or DIRS4
  local best_x, best_y, best = x, y, here
  for d = 1, #dirs do
    local nx, ny = x + dirs[d][1], y + dirs[d][2]
    local there = Pathfind.distance(field, nx, ny)
    local allowed = there < best
    if allowed and dirs[d][3] ~= 1 then
      -- The same corner rule the field was built with.
      allowed = Pathfind.distance(field, nx, y) < math.huge and Pathfind.distance(field, x, ny) < math.huge
    end
    if allowed then best_x, best_y, best = nx, ny, there end
  end
  return best_x, best_y
end

return Pathfind
