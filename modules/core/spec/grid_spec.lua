local Grid = require("modules.core.grid")
local Heap = require("modules.core.heap")
local json = require("modules.core.json")

return function(t)
  t.test("cells, bounds and world coordinates", function()
    local map = Grid.new(4, 3, { default = 0, cell = 32, origin_x = 100 })
    t.eq(map:set(4, 3, 7), true)
    t.eq(map:get(4, 3), 7)
    t.eq(map:set(5, 3, 1), false, "off the grid changes nothing")
    t.eq(map:get(0, 1), nil)
    t.eq(map:get(0, 1, "wall"), "wall")
    t.eq(map:index(4, 3), 12)
    local x, y = map:xy(12)
    t.eq(x, 4); t.eq(y, 3)
    local cx, cy = map:to_cell(100 + 33, 70)
    t.eq(cx, 2); t.eq(cy, 3)
    local wx, wy = map:to_world(2, 3)
    t.eq(wx, 132); t.eq(wy, 64)
    t.eq(map:count(0), 11)
  end)

  local function exercise(storage)
    local map = Grid.new(8, 8, { storage = storage })
    map:set(3, 3, 5)
    local other = map:clone()
    other:set(3, 3, 9)
    t.eq(map:get(3, 3), 5, "a clone does not alias")
    local back = Grid.from_table(json.decode(json.encode(map:to_table())))
    t.eq(back:get(3, 3), 5)
    t.eq(back:get(1, 1), 0)
    return map
  end

  t.test("typed storage has the same API and survives JSON; a table is the fallback", function()
    local plain = exercise("table")
    t.eq(plain.storage, "table")
    local typed = exercise("u8")
    t.ok(typed.storage == "u8" or typed.storage == "table", "u8 where the JIT is on, a table elsewhere")
    t.eq(typed.requested, "u8")
  end)

  t.test("a line of sight stops at the first blocking cell", function()
    local map = Grid.from_rows({ "......", "...#..", "......" }, { ["."] = 0, ["#"] = 1 })
    local open = function(_, _, value) return value == 0 end
    t.eq(map:line(1, 2, 3, 2, open), true)
    local reached, x, y = map:line(1, 2, 6, 2, open)
    t.eq(reached, false); t.eq(x, 4); t.eq(y, 2)
    local grid, why = Grid.from_rows({ "..", "..?" }, { ["."] = 0 })
    t.eq(grid, nil)
    t.contains(why, "row 2")
  end)

  t.test("flood fills the connected region only", function()
    local map = Grid.from_rows({ "..#..", "..#..", "###.." }, { ["."] = 0, ["#"] = 1 })
    t.eq(#map:flood(1, 1, function(v) return v == 0 end), 4)
    t.eq(#map:flood(5, 1, function(v) return v == 0 end), 6)
    t.eq(#map:flood(3, 1, function(v) return v == 0 end), 0, "starting in a wall finds nothing")
  end)

  t.test("the heap pops the lowest priority, and equal priorities in push order", function()
    local heap = Heap.new()
    for index, priority in ipairs({ 5, 1, 5, 3, 1, 5 }) do heap:push("item" .. index, priority) end
    local out = {}
    while not heap:empty() do out[#out + 1] = (heap:pop()) end
    t.eq(table.concat(out, " "), "item2 item5 item4 item1 item3 item6")
    t.eq(heap:pop(), nil)
  end)
end
