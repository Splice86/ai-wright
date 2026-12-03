local Time = require("modules.core.time")

return function(t)
  t.test("fixed steps, pause and scale", function()
    local clock = Time.new({ step = 0.1, max_frame = 1 })
    t.eq(clock:advance(0.25), 2)
    t.near(clock.now, 0.2)
    clock:pause()
    t.eq(clock:advance(1), 0)
    t.near(clock.now, 0.2)
    clock:resume()
    clock:set_scale(2)
    t.eq(clock:advance(0.2), 4)
    t.near(clock.now, 0.6)
  end)

  t.test("timers, repeats and cancellation", function()
    local clock = Time.new({ step = 0.1 })
    local after, every = 0, 0
    local h = clock:after(0.2, function() after = after + 1 end)
    local r = clock:every(0.1, function() every = every + 1 end)
    clock:advance(0.5)
    t.eq(after, 1)
    t.ok(every >= 2)
    clock:cancel(r)
    local before = every
    clock:advance(0.5)
    t.eq(every, before)
    t.eq(h.live, false)
  end)

  t.test("max frame clamps a long stall", function()
    local clock = Time.new({ step = 0.1, max_frame = 0.2 })
    t.eq(clock:advance(10), 2)
    t.near(clock.now, 0.2)
    t.near(clock.dropped, 9.8, 1e-9, "the time cut by max_frame is counted as dropped")
    clock:set_scale(2)
    clock:advance(0.5)
    t.near(clock.dropped, 9.8 + 0.6, 1e-9, "dropped is in program seconds")
  end)

  t.test("clock state round-trips", function()
    local clock = Time.new({ step = 0.1 })
    clock:advance(0.3)
    local data = clock:to_table()
    local copy = Time.new()
    t.eq(copy:from_table(data), true)
    t.near(copy.now, clock.now)
    t.eq(copy.ticks, clock.ticks)
  end)

  -- `now = now + step` would drift (ten steps of 0.1 make 0.9999999999999999), and a timer due at
  -- 1.0 would fire on tick 11.
  t.test("a timer fires on the tick it is due, however the step rounds", function()
    for _, case in ipairs({ { 0.1, 1.0, 10 }, { 1 / 60, 1.0, 60 }, { 1 / 60, 0.5, 30 }, { 0.1, 0.3, 3 } }) do
      local step, after, expected = case[1], case[2], case[3]
      local clock = Time.new({ step = step })
      local fired
      clock:after(after, function(c) fired = c.ticks end)
      for _ = 1, 200 do clock:step_once(step); if fired then break end end
      t.eq(fired, expected, "step " .. step .. ", after " .. after)
      local advanced = Time.new({ step = step })
      local fired_advance
      advanced:after(after, function(c) fired_advance = c.ticks end)
      for _ = 1, 200 do advanced:advance(step); if fired_advance then break end end
      t.eq(fired_advance, expected, "advance: step " .. step .. ", after " .. after)
    end
    local clock = Time.new({ step = 0.1 })
    for _ = 1, 10 do clock:advance(0.1) end
    t.eq(clock.now, 1, "ten steps of 0.1 are exactly 1")
    clock.now = 5                                         -- set from outside: counting restarts there
    clock:step_once(0.1)
    t.near(clock.now, 5.1)
  end)
end
