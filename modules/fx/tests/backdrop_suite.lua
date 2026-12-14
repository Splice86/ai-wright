local RNG = require("modules.core.rng")
local Backdrop = require("modules.fx.backdrop")

local function brightness(b) return math.max(b.color[1], b.color[2], b.color[3]) end

return function(t)
  t.test("hsv gives the primary colours", function()
    local r, g, b = Backdrop.hsv(0, 1, 1); t.near(r, 1, 1e-9); t.near(g, 0, 1e-9); t.near(b, 0, 1e-9)
    r, g, b = Backdrop.hsv(1 / 3, 1, 1); t.near(r, 0, 1e-9); t.near(g, 1, 1e-9)
    r, g, b = Backdrop.hsv(2 / 3, 1, 1); t.near(b, 1, 1e-9); t.near(r, 0, 1e-9)
  end)

  t.test("it rests dark, flashes brighter on a harder kick, and flash 0 stays dark", function()
    local function peak(energy, flash)
      local b = Backdrop.new(RNG.new(1))
      b:update(0.016, { energy = energy, beat = false }, { flash = flash })
      return brightness(b)
    end
    local rest = peak(0, 1)
    t.ok(rest < 0.06, "rest " .. rest)
    t.ok(peak(1, 1) > peak(0.5, 1) and peak(0.5, 1) > rest)
    t.ok(peak(1, 2) > peak(1, 1))
    t.near(peak(1, 0), rest, 1e-9)
  end)

  t.test("the colour jumps on a kick, further for a harder one, and not with hue_shift 0", function()
    local function turn(strength, shift)
      local b = Backdrop.new(RNG.new(2))
      local before = b.hue
      b:update(0.016, { beat = true, strength = strength, energy = 0 }, { hue_shift = shift })
      return (b.hue - before) % 1
    end
    t.ok(turn(1, 1) > turn(0.1, 1))
    t.ok(turn(0.5, 1) > 0)
    t.eq(turn(1, 0), 0)
    local b = Backdrop.new(RNG.new(2))
    local before = b.hue
    for _ = 1, 30 do b:update(0.016, { beat = false, strength = 1, energy = 0.5 }, { hue_shift = 1 }) end
    t.eq(b.hue, before, "no kick, no colour change")
  end)

  t.test("a wobble flickers the background, and flicker 0 or no wobble does not", function()
    local function spread(wobble, flicker)
      local b, lo, hi = Backdrop.new(RNG.new(3)), 9, 0
      for _ = 1, 120 do
        b:update(1 / 30, { energy = 0.5, wobble = wobble, beat = false }, { flash = 1, flicker = flicker })
        lo, hi = math.min(lo, brightness(b)), math.max(hi, brightness(b))
      end
      return hi - lo
    end
    t.ok(spread(1, 1) > 0.15, "wobble should flicker: " .. spread(1, 1))
    t.eq(spread(0, 1), 0)
    t.eq(spread(1, 0), 0)
  end)

  t.test("the same seed gives the same flicker", function()
    local function run()
      local b, sum = Backdrop.new(RNG.new(9)), 0
      for _ = 1, 60 do b:update(1 / 30, { energy = 0.4, wobble = 1, beat = false }, { flicker = 1, hue_shift = 1 }); sum = sum + b.color[1] + b.color[2] * 3 end
      return sum
    end
    t.eq(run(), run())
  end)
end
