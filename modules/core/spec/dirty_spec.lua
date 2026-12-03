local Dirty = require("modules.core.dirty")

return function(t)
  t.test("recomputes only when invalidated", function()
    local calls = 0
    local value = Dirty.new(function() calls = calls + 1 return calls * 10 end)
    t.eq(value:get(), 10)
    t.eq(value:get(), 10)
    t.eq(calls, 1)
    value:invalidate()
    t.eq(value:get(), 20)
    t.eq(value.version, 2)
    t.eq(value:is_dirty(), false)
  end)

  t.test("set and peek do not recompute", function()
    local calls = 0
    local value = Dirty.new(function() calls = calls + 1 return 1 end)
    value:set(7)
    t.eq(value:peek(), 7)
    t.eq(value:get(), 7)
    t.eq(calls, 0)
  end)
end
