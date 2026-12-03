local Pool = require("modules.core.pool")

return function(t)
  t.test("acquire, release and reuse", function()
    local created = 0
    local pool = Pool.new({
      create = function() created = created + 1; return { id = created, dirty = true } end,
      reset = function(o) o.dirty = false end,
      initial = 1,
      max = 2,
    })
    local a = pool:acquire()
    a.value = 1
    t.eq(pool:release(a), true)
    local b = pool:acquire()
    t.eq(b, a, "the released object is reused")
    t.eq(b.dirty, false, "reset ran")
    t.eq(pool:release(b), true)
    t.eq(pool:release(b), false, "double release is refused")
  end)

  t.test("max and stats", function()
    local pool = Pool.new({ create = function() return {} end, max = 1 })
    t.ok(pool:acquire())
    local extra, why = pool:acquire()
    t.eq(extra, nil)
    t.contains(why, "exhausted")
    t.eq(pool:stats().active, 1)
    t.eq(pool:stats().created, 1)
  end)

  t.test("each_active and release_all", function()
    local pool = Pool.new({ create = function() return {} end, initial = 2 })
    local a, b = pool:acquire(), pool:acquire()
    local seen = 0
    pool:each_active(function() seen = seen + 1 end)
    t.eq(seen, 2)
    pool:release_all()
    t.eq(pool:stats().active, 0)
    t.ok(not pool:is_active(a) and not pool:is_active(b))
  end)
  t.test("each_active visits each object once when fn releases another object", function()
    local pool = Pool.new({ create = function() return {} end })
    local items = {}
    for index = 1, 5 do items[index] = pool:acquire(); items[index].n = index end
    local seen, count = {}, {}
    pool:each_active(function(object)
      seen[#seen + 1] = object.n
      count[object.n] = (count[object.n] or 0) + 1
      if object.n == 5 then pool:release(items[1]) end   -- a lower slot, not yet visited
      if object.n == 3 then pool:release(items[5]) end   -- already visited
      if object.n == 2 then pool:acquire().n = 6 end     -- acquired during the visit
    end)
    t.eq(count[1], nil, "released before it was reached")
    for n = 2, 5 do t.eq(count[n], 1, "object " .. n .. " visited once") end
    t.eq(count[6], nil, "an object acquired during the visit is not visited")
    t.eq(#seen, 4)
    t.eq(pool:stats().active, 4)
    local again = {}
    pool:each_active(function(object) again[#again + 1] = object.n end)
    table.sort(again)
    t.eq(table.concat(again, ","), "2,3,4,6", "the list is still dense and consistent")
    for _, object in ipairs({ items[2], items[3], items[4] }) do t.ok(pool:is_active(object)) end
  end)

  t.test("each_active re-raises an error from fn and can run again", function()
    local pool = Pool.new({ create = function() return {} end })
    pool:acquire()
    local ok = pcall(pool.each_active, pool, function() error("boom") end)
    t.eq(ok, false)
    local seen = 0
    pool:each_active(function() seen = seen + 1 end)
    t.eq(seen, 1)
  end)
end
