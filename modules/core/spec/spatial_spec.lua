local Spatial = require("modules.core.spatial")

return function(t)
  t.test("insert, query, update and remove", function()
    local grid = Spatial.new({ cell = 10 })
    grid:insert("a", 1, 1)
    grid:insert("b", 11, 1)
    grid:insert("c", 31, 31)
    local near = grid:query(0, 0, 9, 9)
    local seen = {}
    for _, id in ipairs(near) do seen[id] = true end
    t.eq(seen.a, true)
    t.eq(seen.b, nil)
    grid:update("b", 2, 2)
    near = grid:query(0, 0, 9, 9)
    seen = {}
    for _, id in ipairs(near) do seen[id] = true end
    t.eq(seen.b, true)
    t.eq(grid:remove("b"), true)
    t.eq(grid:has("b"), false)
    t.eq(grid:stats().objects, 2)
  end)

  t.test("wide boxes and radius filter", function()
    local grid = Spatial.new({ cell = 10 })
    grid:insert("wide", 0, 0, 25, 5)
    local seen = {}
    for _, id in ipairs(grid:query(20, 0, 1, 1)) do seen[id] = true end
    t.eq(seen.wide, true)
    local hits = grid:query_radius(0, 0, 4)
    t.eq(hits[1], "wide")
  end)
end
