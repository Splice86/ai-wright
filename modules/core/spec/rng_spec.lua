local RNG = require("modules.core.rng")

return function(t)
  t.test("same seed gives the same sequence", function()
    local a, b = RNG.new(42), RNG.new(42)
    for _ = 1, 20 do t.eq(a:next_int(), b:next_int()) end
  end)

  t.test("int is inclusive and streams are independent", function()
    local rng = RNG.new(7)
    for _ = 1, 100 do
      local n = rng:int(3, 5)
      t.ok(n >= 3 and n <= 5)
    end
    local loot = rng:stream("loot")
    local combat = rng:stream("combat")
    local a, b = loot:next_int(), combat:next_int()
    t.ok(a >= 1 and b >= 1)
    t.ok(loot ~= combat)
  end)

  t.test("pick, weighted, shuffle and save/restore", function()
    local rng = RNG.new(3)
    local list = { "a", "b", "c" }
    t.ok(rng:pick(list) ~= nil)
    t.eq(rng:weighted({ { id = "only", weight = 0 }, { id = "yes", weight = 5 } }, "weight").id, "yes")
    local shuffled = rng:shuffle({ 1, 2, 3, 4 })
    t.eq(#shuffled, 4)
    local saved = rng:save()
    local next_value = rng:next_int()
    rng:restore(saved)
    t.eq(rng:next_int(), next_value)
  end)
  t.test("weighted: a weight spec that yields nothing means weight 0", function()
    local rng = RNG.new(7)
    local list = { { id = "none", weight = 9 }, { id = "some", weight = 9, chance = 1 } }
    for _ = 1, 50 do
      t.eq(rng:weighted(list, function(item) return item.chance end).id, "some", "nil from the function is 0")
      t.eq(rng:weighted(list, function(item) return item.id == "some" and 1 or false end).id, "some", "false is 0")
      t.eq(rng:weighted(list, "chance").id, "some", "a missing named field is 0")
    end
    t.eq(rng:weighted({ { id = "x" } }).id, "x")
    t.eq(rng:weighted(list, function() return nil end), nil, "all weights 0 picks nothing, like an empty list")
    t.eq(rng:weighted({ { weight = 0 }, { weight = 0 } }), nil)
    t.eq(rng:weighted({}), nil)
  end)
end
