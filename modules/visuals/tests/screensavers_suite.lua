-- The rules of the 2D screensavers: they follow the bass, and stay in their space.
local RNG = require("modules.core.rng")
local Starfield = require("modules.visuals.rules.starfield")
local Mystify = require("modules.visuals.rules.mystify")

return function(t)
  t.test("stars move towards the eye faster with a harder kick", function()
    local function travelled(energy)
      local field = Starfield.new({ rng = RNG.new(1), count = 1 })
      field.stars[1].z, field.stars[1].pz = 0.9, 0.9
      field:update(0.1, energy)
      return 0.9 - field.stars[1].z
    end
    t.ok(travelled(1) > travelled(0.5) * 3)
    t.ok(travelled(0) > 0, "they drift in silence")
  end)

  t.test("a star that reaches the eye comes back far away; none leave 0..1", function()
    local field = Starfield.new({ rng = RNG.new(2), count = 200 })
    for _ = 1, 100 do field:update(0.1, 1) end
    for _, s in ipairs(field.stars) do
      t.ok(s.z > 0.02 and s.z <= 1 and math.abs(s.x) <= 1 and math.abs(s.y) <= 1)
    end
  end)

  t.test("mystify corners bounce and stay on the screen", function()
    local m = Mystify.new({ rng = RNG.new(3) })
    for _ = 1, 500 do m:update(0.05, 1) end
    for _, shape in ipairs(m.shapes) do
      for _, c in ipairs(shape.corners) do t.ok(c.x >= 0 and c.x <= 1 and c.y >= 0 and c.y <= 1) end
    end
  end)

  t.test("the trail is capped, grows much faster with the kick, and only creeps in silence", function()
    local function trail_after(energy)
      local m = Mystify.new({ rng = RNG.new(4), trail = 1000 })
      for _ = 1, 10 do m:update(0.016, energy) end
      return #m.shapes[1].trail
    end
    t.ok(trail_after(0) < trail_after(1) / 10)
    t.ok(Mystify.speed(0) > 0, "it still drifts between kicks")
    t.ok(trail_after(1) > trail_after(0.5) * 2)
    local m = Mystify.new({ rng = RNG.new(4), trail = 5 })
    for _ = 1, 200 do m:update(0.05, 1) end
    t.eq(#m.shapes[1].trail, 5)
  end)

  t.test("faster kicks make stars and mystify move faster, half-time slower", function()
    t.ok(Starfield.speed(0.8, 2) > Starfield.speed(0.8, 1) and Starfield.speed(0.8, 0.5) < Starfield.speed(0.8, 1))
    t.ok(Mystify.speed(0.8, 2) > Mystify.speed(0.8, 1) and Mystify.speed(0.8, 0.5) < Mystify.speed(0.8, 1))
  end)
end
