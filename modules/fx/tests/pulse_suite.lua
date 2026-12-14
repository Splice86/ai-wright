local RNG = require("modules.core.rng")
local Pulse = require("modules.fx.pulse")

local function kick(p, strength) p:update(0.016, { beat = true, strength = strength }) end

return function(t)
  t.test("a kick sends out a shockwave that grows, fades and is gone", function()
    local p = Pulse.new(RNG.new(1))
    kick(p, 0.8)
    t.eq(#p.rings, 1)
    local r0 = p.rings[1].r
    p:update(0.2, {})
    t.ok(p.rings[1].r > r0 and p.rings[1].age > 0)
    for _ = 1, 100 do p:update(0.02, {}) end
    t.eq(#p.rings, 0)
  end)

  t.test("a harder kick sends a faster ring", function()
    local soft, hard = Pulse.new(RNG.new(1)), Pulse.new(RNG.new(1))
    kick(soft, 0.1); kick(hard, 1)
    t.ok(hard.rings[1].speed > soft.rings[1].speed)
  end)

  t.test("rings are capped", function()
    local p = Pulse.new(RNG.new(2))
    for _ = 1, 30 do kick(p, 0.5) end
    t.ok(#p.rings <= Pulse.MAX_RINGS)
  end)

  t.test("only hard kicks flash, and the flash dies quickly", function()
    local p = Pulse.new(RNG.new(3))
    kick(p, 0.3)
    t.eq(p.flash < 0.01, true)
    kick(p, 0.95)
    t.ok(p.flash > 0.5)
    for _ = 1, 20 do p:update(0.016, {}) end
    t.ok(p.flash < 0.05)
  end)

  t.test("the spin is pushed left, then right, then left", function()
    local function pushed(kicks)
      local p = Pulse.new(RNG.new(4))
      for _ = 1, kicks do kick(p, 0.8) end
      return p.turn
    end
    t.ok(pushed(1) ~= 0)
    t.ok(math.abs(pushed(2)) < math.abs(pushed(1)), "the second kick pushes back")
    local p = Pulse.new(RNG.new(4))
    kick(p, 0.8)
    for _ = 1, 100 do p:update(0.016, {}) end
    t.ok(p.spin ~= 0)
  end)

  t.test("the symmetry steps 1, 2, 4, 1 on every fourth kick", function()
    local p, seen = Pulse.new(RNG.new(5)), {}
    for i = 1, 12 do kick(p, 0.5); seen[i] = p.symmetry end
    t.eq(seen[3], 1); t.eq(seen[4], 2); t.eq(seen[8], 4); t.eq(seen[12], 1)
  end)

  t.test("without a kick nothing happens", function()
    local p = Pulse.new(RNG.new(6))
    for _ = 1, 100 do p:update(0.016, { beat = false, strength = 1 }) end
    t.eq(#p.rings, 0); t.eq(p.spin, 0); t.eq(p.symmetry, 1)
  end)
end
