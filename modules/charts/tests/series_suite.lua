-- charts.series: the ring buffer, range queries, stats and downsampling. Pure, no window.
local Series = require("modules.charts.series")

local function filled(n, capacity)
  local s = Series.new({ capacity = capacity or n, name = "x" })
  for i = 1, n do s:push(i, i * 10) end
  return s
end

return function(t)
  t.test("push keeps samples oldest first; last and first read both ends", function()
    local s = filled(3, 8)
    t.eq(s:count(), 3)
    local time, value = s:at(1)
    t.eq(time, 1); t.eq(value, 10)
    t.eq(select(2, s:at(3)), 30)
    t.eq(s:at(4), nil)
    local v, at = s:last()
    t.eq(v, 30); t.eq(at, 3)
    t.eq((s:first()), 10)
    t.eq(Series.new():last(), nil, "an empty series has no last")
  end)

  t.test("a full buffer drops the oldest sample and keeps order across the wrap", function()
    local s = filled(10, 4)
    t.eq(s:count(), 4); t.eq(s:capacity(), 4)
    for i = 1, 4 do t.eq((s:at(i)), 6 + i, "sample " .. i) end
    local a, b = s:span()
    t.eq(a, 7); t.eq(b, 10)
    t.eq(s:min(), 70); t.eq(s:max(), 100)
  end)

  t.test("bad samples are refused, not stored", function()
    local s = Series.new()
    t.ok(s:push(5, 1))
    local ok, why = s:push(4, 1)
    t.eq(ok, false); t.contains(why, "backwards")
    t.eq(s:push(6, 0 / 0), false, "NaN")
    t.eq(s:push(6, math.huge), false, "infinity")
    t.eq(s:push("6", 1), false, "time as a string")
    t.ok(s:push(5, 2), "an equal time is kept")
    t.eq(s:count(), 2)
  end)

  t.test("range and slice select [t0, t1] by binary search, across the wrap", function()
    local s = filled(20, 8)                       -- holds t = 13..20
    local a, b = s:range(15, 17)
    t.eq(a, 3); t.eq(b, 5)
    local cut = s:slice(14.5, 16)
    t.eq(#cut.t, 2); t.eq(cut.t[1], 15); t.eq(cut.v[2], 160)
    a, b = s:range(100, 200)
    t.ok(a > b, "nothing after the newest")
    a, b = s:range()
    t.eq(a, 1); t.eq(b, 8)
  end)

  t.test("stats over a window", function()
    local s = Series.new({ capacity = 16 })
    for i, v in ipairs({ 5, 3, 9, 1, 7 }) do s:push(i, v) end
    local st = s:stats(2, 4)
    t.eq(st.count, 3); t.eq(st.min, 1); t.eq(st.max, 9); t.eq(st.first, 3); t.eq(st.last, 1)
    t.near(st.mean, 13 / 3, 1e-9); t.eq(st.max_t, 3); t.eq(st.min_t, 4)
    t.eq(s:stats(10, 20).count, 0)
  end)

  t.test("nearest finds the closest sample in time", function()
    local s = filled(5)
    t.eq((s:nearest(2.4)), 20)
    t.eq((s:nearest(2.6)), 30)
    t.eq((s:nearest(-10)), 10)
    t.eq((s:nearest(99)), 50)
  end)

  t.test("buckets keep min, max, first and last per column", function()
    local s = Series.new({ capacity = 100 })
    for i = 0, 99 do s:push(i, i % 10) end          -- 0..9 repeating
    local b = s:buckets(0, 100, 10)
    t.eq(b.n, 10)
    for k = 1, 10 do
      t.eq(b.count[k], 10, "bucket " .. k); t.eq(b.min[k], 0); t.eq(b.max[k], 9)
      t.eq(b.first[k], 0); t.eq(b.last[k], 9)
    end
    local sparse = s:buckets(0, 10, 20)
    t.eq(sparse.count[2], 0, "an empty bucket"); t.eq(sparse.min[2], nil)
  end)

  t.test("downsampling preserves a one-sample spike and dip at any reduction", function()
    local s = Series.new({ capacity = 10000 })
    for i = 1, 10000 do
      local v = 20 + math.sin(i / 300)
      if i == 5003 then v = 99 elseif i == 7777 then v = -50 end
      s:push(i, v)
    end
    for _, n in ipairs({ 800, 100, 7, 1 }) do
      local b = s:buckets(1, 10000, n)
      local high, low, total = -math.huge, math.huge, 0
      for k = 1, n do
        total = total + b.count[k]
        if b.count[k] > 0 then high, low = math.max(high, b.max[k]), math.min(low, b.min[k]) end
      end
      t.eq(high, 99, "spike at " .. n .. " buckets")
      t.eq(low, -50, "dip at " .. n .. " buckets")
      t.eq(total, 10000, "every sample in a bucket at " .. n)
    end
  end)

  t.test("buckets are cached until the series changes", function()
    local s = filled(50, 64)
    local a = s:buckets(0, 50, 10)
    t.ok(s:buckets(0, 50, 10) == a, "same call, same table")
    s:push(51, 1)
    t.ok(s:buckets(0, 50, 10) ~= a, "a push invalidates")
    s:clear()
    t.eq(s:count(), 0)
    t.eq(s:buckets(0, 50, 10).count[1], 0)
  end)
end
