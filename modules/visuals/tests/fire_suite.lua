local RNG = require("modules.core.rng")
local Fire = require("modules.visuals.rules.fire")

local function burn(energy, seconds, opts, wave)
  local fire = Fire.new({ rng = RNG.new(1), cols = 40, rows = 30 })
  for _ = 1, math.floor(seconds * 60) do fire:update(1 / 60, energy, wave, opts or {}) end
  return fire
end

local function total(fire)
  local sum = 0
  for _, h in ipairs(fire.heat) do sum = sum + h end
  return sum
end

return function(t)
  t.test("heat stays between 0 and 1", function()
    local fire = burn(1, 3, { wind = 1, sparks = 2 })
    for _, h in ipairs(fire.heat) do t.ok(h >= 0 and h <= 1) end
  end)

  t.test("a hard kick burns far more than a smoulder, and a smoulder still burns", function()
    local quiet, loud = total(burn(0, 3)), total(burn(1, 3))
    t.ok(quiet > 0, "should smoulder")
    t.ok(loud > quiet * 1.3, ("loud %.0f vs quiet %.0f"):format(loud, quiet))
  end)

  t.test("more cooling gives a smaller fire", function()
    t.ok(total(burn(0.6, 3, { cooling = 2.2 })) < total(burn(0.6, 3, { cooling = 0.4 })))
  end)

  t.test("the waveform shapes the base: loud on the left, flat on the right", function()
    local wave = {}
    for i = 1, 128 do wave[i] = i <= 64 and 1 or 0 end
    local fire = burn(0.3, 2, { wave = 2, sparks = 0 }, wave)
    local left, right = 0, 0
    local base = (fire.rows - 2) * fire.cols
    for c = 1, 10 do left = left + fire.heat[base + c] end
    for c = fire.cols - 9, fire.cols do right = right + fire.heat[base + c] end
    t.ok(left > right + 1, ("left %.1f right %.1f"):format(left, right))
  end)

  t.test("it steps at a fixed rate whatever the frame rate", function()
    local a = Fire.new({ rng = RNG.new(2), cols = 10, rows = 10 })
    local b = Fire.new({ rng = RNG.new(2), cols = 10, rows = 10 })
    for _ = 1, 60 do a:update(1 / 60, 0.5) end
    for _ = 1, 30 do b:update(1 / 30, 0.5) end
    t.ok(math.abs(a.tick - b.tick) <= 1, ("%d vs %d steps"):format(a.tick, b.tick))
  end)

  t.test("a fuelled shape stays hot and burns above a cold fire", function()
    local fuel = Fire.fuel_from(40, 30, function(c, r) return (c >= 18 and c <= 22 and r >= 20 and r <= 24) and 1 or 0 end)
    local lit = burn(0, 2, { sparks = 0, fuel = fuel, fuelLevel = 1 })
    local cold = burn(0, 2, { sparks = 0 })
    local i = (21 - 1) * 40 + 20
    t.ok(lit.heat[i] > 0.7)
    t.ok(lit.heat[i] > cold.heat[i] + 0.2)
  end)

  t.test("the same seed burns the same", function()
    local a, b = burn(0.5, 1), burn(0.5, 1)
    for i, h in ipairs(a.heat) do t.eq(h, b.heat[i]) end
  end)

  t.test("a jet makes a tall tongue where it is shot", function()
    local fire = Fire.new({ rng = RNG.new(3), cols = 40, rows = 30 })
    for _ = 1, 60 do fire:jet(10, 1.5, 2); fire:update(1 / 30, 0.2, nil, { sparks = 0, cooling = 1.5 }) end
    local row = 8 * 40
    t.ok(fire.heat[row + 10] > fire.heat[row + 30] + 0.1, ("%.2f vs %.2f"):format(fire.heat[row + 10], fire.heat[row + 30]))
  end)

  t.test("the history wave raises the fire where the history is high", function()
    local hist = {}
    for i = 1, 120 do hist[i] = i <= 60 and 1 or 0 end
    local fire = burn(0.3, 2, { hist = hist, histAmount = 2, sparks = 0 })
    local left, right = 0, 0
    local base = (fire.rows - 6) * fire.cols
    for c = 1, 10 do left = left + fire.heat[base + c] end
    for c = fire.cols - 9, fire.cols do right = right + fire.heat[base + c] end
    t.ok(left > right, ("%.1f vs %.1f"):format(left, right))
  end)

  t.test("a slow speed steps less often", function()
    local a = Fire.new({ rng = RNG.new(2), cols = 10, rows = 10 })
    for _ = 1, 60 do a:update(1 / 60, 0.5, nil, { speed = 0.5 }) end
    t.ok(a.tick >= 14 and a.tick <= 16, a.tick)
  end)

  t.test("turbulence keeps heat in range and noise is 0..1", function()
    local fire = burn(1, 2, { turb = 1.5, wind = 1 })
    for _, h in ipairs(fire.heat) do t.ok(h >= 0 and h <= 1) end
    for i = 1, 50 do local n = fire:noise(i * 0.37, i * 0.11); t.ok(n >= 0 and n <= 1) end
  end)

  t.test("colour ramps run from black to a bright core, and a palette ramp is built the same way", function()
    for _, name in ipairs({ "flame", "blue", "green", "magma" }) do
      local st = Fire.stops(name)
      local r0, g0, b0 = Fire.ramp_color(st, 0)
      local r1, g1, b1 = Fire.ramp_color(st, 1)
      t.eq(r0 + g0 + b0, 0)
      t.ok(r1 + g1 + b1 > 2.4, name)
    end
    local st = Fire.stops("palette", function(x) return 0.5, 0.2, 0.9 end, 0)
    local r, g, b = Fire.ramp_color(st, 0.5)
    t.ok(r > 0 and b > g)
  end)
end
