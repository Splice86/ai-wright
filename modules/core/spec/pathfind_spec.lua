local Grid = require("modules.core.grid")
local Pathfind = require("modules.core.pathfind")

local function level(rows)
  local map = Grid.from_rows(rows, { ["."] = 1, ["#"] = 0, ["~"] = 5 })
  return map, function(x, y) local v = map:get(x, y) return v ~= 0 and v or nil end
end

local function text(path)
  local out = {}
  for index, step in ipairs(path) do out[index] = step.x .. "," .. step.y end
  return table.concat(out, " ")
end

return function(t)
  t.test("A* finds the shortest way round a wall, the same way every time", function()
    local map, cost = level({
      ".....",
      ".###.",
      ".....",
    })
    local opts = { width = map.width, height = map.height, from = { x = 1, y = 2 }, to = { x = 5, y = 2 }, cost = cost }
    local path, total = Pathfind.find(opts)
    t.eq(total, 6)
    t.eq(text(path), "1,2 1,1 2,1 3,1 4,1 5,1 5,2")
    t.eq(text(Pathfind.find(opts)), text(path), "ties are broken the same way on every run")
  end)

  t.test("it prefers cheap ground and reports why it failed", function()
    local map, cost = level({
      ".~.",
      "...",
    })
    local path, total = Pathfind.find({ width = 3, height = 2, from = { x = 1, y = 1 }, to = { x = 3, y = 1 }, cost = cost })
    t.eq(total, 4, "round the mud, not through it")
    t.eq(#path, 5)
    local walled, wall_cost = level({ ".#.", ".#." })
    local found, why = Pathfind.find({ width = 3, height = 2, from = { x = 1, y = 1 }, to = { x = 3, y = 1 }, cost = wall_cost })
    t.eq(found, nil); t.eq(why, "unreachable")
    found, why = Pathfind.find({ width = 3, height = 2, from = { x = 1, y = 1 }, to = { x = 2, y = 1 }, cost = wall_cost })
    t.eq(why, "blocked")
    found, why = Pathfind.find({ width = 3, height = 2, from = { x = 1, y = 1 }, to = { x = 9, y = 1 }, cost = wall_cost })
    t.eq(why, "blocked")
    t.ok(walled and map)
  end)

  t.test("a search that would run too long returns budget", function()
    local cost = function() return 1 end
    local found, why = Pathfind.find({ width = 200, height = 200, from = { x = 1, y = 1 }, to = { x = 200, y = 200 },
      cost = cost, max_nodes = 50 })
    t.eq(found, nil); t.eq(why, "budget")
  end)

  t.test("diagonals cost more and never cut a corner", function()
    local _, cost = level({
      "..",
      "#.",
    })
    local path, total = Pathfind.find({ width = 2, height = 2, from = { x = 1, y = 1 }, to = { x = 2, y = 2 }, cost = cost, diagonal = true })
    t.eq(text(path), "1,1 2,1 2,2", "the diagonal would clip the wall's corner")
    t.eq(total, 2)
    path, total = Pathfind.find({ width = 3, height = 3, from = { x = 1, y = 1 }, to = { x = 3, y = 3 },
      cost = function() return 1 end, diagonal = true })
    t.eq(#path, 3)
    t.near(total, 2 * math.sqrt(2), 1e-9)
  end)

  t.test("a distance field leads every cell downhill to the goal", function()
    local map, cost = level({
      ".....",
      ".###.",
      ".....",
    })
    local field = Pathfind.field({ width = 5, height = 3, goals = { { x = 5, y = 3 } }, cost = cost })
    t.eq(Pathfind.distance(field, 5, 3), 0)
    t.eq(Pathfind.distance(field, 1, 1), 6)
    t.eq(Pathfind.distance(field, 3, 2), math.huge, "walls are unreachable")
    local x, y, steps = 1, 1, 0
    while Pathfind.distance(field, x, y) > 0 and steps < 20 do
      x, y = Pathfind.downhill(field, x, y)
      steps = steps + 1
    end
    t.eq(steps, 6)
    t.eq(Pathfind.downhill(field, 3, 2), nil)
    t.ok(map)
  end)
end
