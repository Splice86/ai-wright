local Hit = require("modules.beat.hit")

local function run(hit, seconds, down, power)
  local landed = 0
  for _ = 1, math.floor(seconds * 60 + 0.5) do
    if hit:update(1 / 60, down, {}, { power = power }) then landed = landed + 1 end
  end
  return landed
end

return function(t)
  t.test("a tap is exactly one hit, and heard shows it", function()
    local hit, heard = Hit.new(), {}
    t.eq(hit:update(1 / 60, true, heard, { power = 1 }), true)
    t.eq(heard.beat, true); t.eq(heard.strength, 1); t.ok(heard.energy > 0.9)
    t.eq(run(hit, 0.2, true), 0, "no repeat before HOLD_AFTER")
    run(hit, 1, false)
    t.eq(hit.burst, 0); t.eq(hit.hold, 0); t.eq(hit.count, 1)
  end)

  t.test("holding strobes and raises hold; releasing lets it fall", function()
    local hit = Hit.new()
    local landed = run(hit, Hit.HOLD_AFTER + 2, true)
    t.ok(landed > 12 and landed <= 2 * Hit.RATE + 1, "landed " .. landed)
    t.eq(hit.hold, 1)
    t.near(hit.held, 2, 0.05)
    run(hit, 1, false)
    t.eq(hit.hold, 0); t.eq(hit.held, 0)
  end)

  t.test("power 0 gives the beat but leaves the levels alone", function()
    local hit, heard = Hit.new(), { energy = 0.2 }
    hit:update(1 / 60, true, heard, { power = 0 })
    t.eq(heard.beat, true); t.eq(heard.energy, 0.2); t.eq(heard.wobble, nil)
  end)
end
