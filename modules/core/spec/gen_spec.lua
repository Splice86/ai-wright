local Gen = require("modules.core.gen")
local Pathfind = require("modules.core.pathfind")
local RNG = require("modules.core.rng")
local Replay = require("modules.core.replay")

return function(t)
  t.test("a cave is the same for the same seed, walled at the edge, and mostly open inside", function()
    local a = Gen.cave(48, 32, RNG.new(11), { steps = 4 })
    local b = Gen.cave(48, 32, RNG.new(11), { steps = 4 })
    t.eq(Replay.hash(a:to_table().cells), Replay.hash(b:to_table().cells))
    t.ok(Replay.hash(a:to_table().cells) ~= Replay.hash(Gen.cave(48, 32, RNG.new(12)):to_table().cells))
    for x = 1, 48 do t.eq(a:get(x, 1), 1); t.eq(a:get(x, 32), 1) end
    for y = 1, 32 do t.eq(a:get(1, y), 1); t.eq(a:get(48, y), 1) end
    local open = a:count(0)
    t.ok(open > 200 and open < 48 * 32 - 200, "neither solid rock nor empty: " .. open)
  end)

  t.test("keep_largest leaves one connected region", function()
    local cave = Gen.cave(48, 32, RNG.new(11))
    local _, size = Gen.keep_largest(cave, 0, 1)
    t.eq(cave:count(0), size)
    local sx, sy
    cave:each(function(x, y, value) if value == 0 and not sx then sx, sy = x, y end end)
    t.eq(#cave:flood(sx, sy, function(value) return value == 0 end), size, "every open cell is reachable from any other")
  end)

  t.test("rooms do not overlap and every room can be reached from the first", function()
    local grid, rooms = Gen.rooms(60, 40, RNG.new(4), { count = 8, min = 4, max = 8 })
    t.ok(#rooms >= 4, "placed " .. #rooms)
    for i = 1, #rooms do
      for j = i + 1, #rooms do
        local a, b = rooms[i], rooms[j]
        t.ok(not (a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h), "rooms " .. i .. " and " .. j .. " overlap")
      end
    end
    local cost = function(x, y) return grid:get(x, y) == 0 and 1 or nil end
    for index = 2, #rooms do
      local path = Pathfind.find({ width = 60, height = 40, from = { x = rooms[1].cx, y = rooms[1].cy },
        to = { x = rooms[index].cx, y = rooms[index].cy }, cost = cost })
      t.ok(path, "room " .. index .. " is cut off")
    end
    local _, again = Gen.rooms(60, 40, RNG.new(4), { count = 8, min = 4, max = 8 })
    t.eq(again[#again].cx, rooms[#rooms].cx, "the same seed places the same rooms")
  end)

  t.test("scatter keeps its distance and fills the area", function()
    local points = Gen.scatter(400, 300, 30, RNG.new(9))
    t.ok(#points > 60, "only " .. #points .. " points")
    for i = 1, #points do
      t.ok(points[i].x >= 0 and points[i].x < 400 and points[i].y >= 0 and points[i].y < 300)
      for j = i + 1, #points do
        t.ok((points[i].x - points[j].x) ^ 2 + (points[i].y - points[j].y) ^ 2 >= 30 * 30 - 1e-6, "two points are too close")
      end
    end
    t.eq(#Gen.scatter(400, 300, 30, RNG.new(9), { limit = 10 }), 10)
  end)

  t.test("noise fills a grid with values in range from the function it is given", function()
    local grid = Gen.noise(16, 8, function(x, y) return (math.sin(x) * math.cos(y) + 1) / 2 end, { scale = 0.3, octaves = 3 })
    local low, high = 1, 0
    grid:each(function(_, _, value) low, high = math.min(low, value), math.max(high, value) end)
    t.ok(low >= 0 and high <= 1 and high > low)
    if love and (love.math or pcall(require, "love.math")) and love.math then
      local real = Gen.noise(16, 8, love.math.noise, { scale = 0.1, offset_x = 100 })
      t.ok(real:get(3, 3) >= 0 and real:get(3, 3) <= 1)
    end
  end)
end
