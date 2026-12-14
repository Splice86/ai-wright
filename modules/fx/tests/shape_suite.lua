local Shape = require("modules.fx.shape")
local RNG = require("modules.core.rng")

-- a w x h image whose alpha is 1 where inside(x, y)
local function image(w, h, inside)
  return {
    getDimensions = function() return w, h end,
    getPixel = function(_, x, y) assert(x >= 0 and x < w and y >= 0 and y < h); return 1, 1, 1, inside(x, y) and 1 or 0 end,
  }
end

local LEFT = image(80, 40, function(x) return x < 40 end)
local BOX = image(64, 64, function(x, y) return x >= 16 and x < 48 and y >= 16 and y < 48 end)

return function(t)
  t.test("points fall inside the shape, in height units about the middle", function()
    local points = Shape.points(LEFT, RNG.new(1), { count = 100 })
    t.eq(#points, 100)
    for _, p in ipairs(points) do t.ok(p[1] >= -1 and p[1] < 0 and p[2] >= -0.5 and p[2] < 0.5) end
    t.eq(Shape.points(image(8, 8, function() return false end), RNG.new(1), { count = 5 }), nil)
  end)

  t.test("the grid is coverage per cell", function()
    local grid = Shape.grid(LEFT, 4, 2)
    t.eq(#grid, 8)
    t.eq(grid[1], 1); t.eq(grid[2], 1); t.eq(grid[3], 0); t.eq(grid[8], 0)
  end)

  t.test("the outline runs along the edge only", function()
    local lines = Shape.outline(BOX, { detail = 64 })
    t.ok(#lines >= 1)
    local n = 0
    for _, line in ipairs(lines) do
      for i = 1, #line, 2 do
        local x, y = line[i], line[i + 1]
        n = n + 1
        t.ok(math.abs(x) <= 0.25 and math.abs(y) <= 0.25)
        t.ok(math.abs(x) > 0.2 or math.abs(y) > 0.2, "a point in the middle")
      end
    end
    t.ok(n > 100, "points " .. n)
  end)

  t.test("place scales, turns, narrows and moves", function()
    local x, y = Shape.place(0.5, 0, 100, 50, 10)
    t.near(x, 105, 1e-9); t.near(y, 50, 1e-9)
    x, y = Shape.place(0.5, 0, 100, 50, 10, math.pi / 2)
    t.near(x, 100, 1e-9); t.near(y, 55, 1e-9)
    x = Shape.place(0.5, 0, 0, 0, 10, 0, 1)
    t.ok(x < 2.5)
  end)
end
