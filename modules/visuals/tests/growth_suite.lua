local Growth = require("modules.visuals.rules.growth")
local Beat = require("modules.beat.detector")
local RNG = require("modules.core.rng")
local Pipes = require("modules.visuals.rules.pipes")

return function(t)
  t.test("with no kick the pipes still creep, far slower than a kick", function()
    local idle = Growth.rate(0, 1)
    t.ok(idle > 0, "should creep, not stop")
    t.ok(idle < Growth.rate(1, 1) / 10, "the creep should be a fraction of a hard kick")
  end)

  t.test("a harder kick grows faster than proportionally", function()
    local soft, hard = Growth.rate(0.4, 1), Growth.rate(0.8, 1)
    t.ok(hard > soft * 3, ("hard %.1f vs soft %.1f"):format(hard, soft))
  end)

  t.test("the speed setting scales the rate", function()
    t.near(Growth.rate(0.5, 2), Growth.rate(0.5, 1) * 2, 1e-9)
  end)

  t.test("a loud kick grows more pipe than a soft one, from the same audio shape", function()
    local function cells_for(amplitude)
      local beat, total = Beat.new(), 0
      local rate, chunk, index = 44100, 735, 0
      -- 4 s of loud kicks to set the scale, then 2 s at `amplitude`
      for second = 1, 6 do
        local amp = second <= 4 and 0.8 or amplitude
        local samples = {}
        for c = 1, 60 do
          for i = 1, chunk do
            local time = index / rate
            samples[i] = amp * math.exp(-(time % 0.5) / 0.1) * math.sin(2 * math.pi * 60 * time)
            index = index + 1
          end
          local out = beat:feed(samples, chunk, rate)
          if second > 4 then total = total + Growth.cells(out.energy, chunk / rate, 1) end
        end
      end
      return total
    end
    t.ok(cells_for(0.8) > cells_for(0.25) * 2)
  end)

  t.test("growth feeds the pipes: more cells, more segments", function()
    local a = Pipes.new({ rng = RNG.new(3), pipes = 1, size = 40 })
    local b = Pipes.new({ rng = RNG.new(3), pipes = 1, size = 40 })
    a:grow(Growth.cells(1, 0.1, 1))
    b:grow(Growth.cells(0.3, 0.1, 1))
    t.ok(#a.segments > #b.segments)
  end)
  t.test("the same kick grows the same pipe whatever the tempo, only faster or slower", function()
    -- a kick's envelope lasts 1/pace as long, and the rate is scaled by pace: the totals match
    local function total(pace)
      local tau, sum, dt = 0.14 / pace, 0, 0.001
      for step = 0, 3000 do sum = sum + Growth.cells(math.exp(-step * dt / tau), dt, 1, pace) - Growth.cells(0, dt, 1, pace) end
      return sum
    end
    t.near(total(2), total(1), total(1) * 0.05)
    t.near(total(0.5), total(1), total(1) * 0.05)
  end)
end
