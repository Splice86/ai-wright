local RNG = require("modules.core.rng")
local steer = require("modules.core.steer")

local function length(x, y) return math.sqrt(x * x + y * y) end

return function(t)
  t.test("seek heads for the target at full speed; arrive slows in and stops on it", function()
    local vx, vy = steer.seek(0, 0, 30, 40, 10)
    t.near(vx, 6, 1e-9); t.near(vy, 8, 1e-9)
    vx, vy = steer.arrive(0, 0, 10, 0, 100, 50)
    t.near(vx, 20, 1e-9, "a fifth of the way in, a fifth of the speed")
    vx, vy = steer.arrive(5, 5, 5, 5, 100, 50)
    t.eq(vx, 0); t.eq(vy, 0)
    local x, speed = 0, 0
    for _ = 1, 600 do
      local wanted = steer.arrive(x, 0, 200, 0, 120, 60)
      speed = steer.apply(speed, 0, wanted, 0, 400, 120, 1 / 60)
      x = x + speed / 60
    end
    t.near(x, 200, 0.5, "it settles on the target instead of orbiting")
  end)

  t.test("flee runs away, only when close; pursue and evade lead a moving target", function()
    local vx = steer.flee(10, 0, 0, 0, 5)
    t.eq(vx, 5)
    t.eq(steer.flee(100, 0, 0, 0, 5, 50), 0, "outside the panic distance it does not care")
    local px, py = steer.pursue(0, 0, 100, 0, 0, 50, 100)
    t.ok(py > 0, "it aims ahead of a target moving down")
    local ex, ey = steer.evade(0, 0, 100, 0, 0, 50, 100)
    t.ok(ex < 0 and ey < 0, "and runs from where the threat will be")
    t.ok(px > 0)
  end)

  t.test("separation pushes apart harder the closer, cohesion pulls in, alignment matches", function()
    local near = { { x = 2, y = 0 } }
    local far = { { x = 8, y = 0 } }
    local nx = steer.separation(0, 0, near, 10)
    local fx = steer.separation(0, 0, far, 10)
    t.ok(nx < fx and fx < 0, "pushed away, more by the closer one")
    t.eq(steer.separation(0, 0, { { x = 50, y = 0 } }, 10), 0)
    local cx, cy = steer.cohesion(0, 0, { { x = 10, y = 0 }, { x = 0, y = 10 } }, 50, 7)
    t.near(length(cx, cy), 7, 1e-9); t.ok(cx > 0 and cy > 0)
    local ax, ay = steer.alignment(0, 0, { { x = 1, y = 1, vx = 4, vy = 0 }, { x = 2, y = 2, vx = 0, vy = 2 } }, 50)
    t.eq(ax, 2); t.eq(ay, 1)
  end)

  t.test("avoid steers round what is ahead and ignores what is behind or beside", function()
    local ax, ay = steer.avoid(0, 0, 10, 0, { { x = 30, y = 2, radius = 5 } }, 100, 3)
    t.eq(ax, 0); t.ok(ay < 0, "the rock is slightly below the heading, so steer up")
    t.eq(select(2, steer.avoid(0, 0, 10, 0, { { x = -30, y = 0, radius = 5 } }, 100)), 0)
    t.eq(select(2, steer.avoid(0, 0, 10, 0, { { x = 30, y = 40, radius = 5 } }, 100)), 0)
    t.eq(select(2, steer.avoid(0, 0, 0, 0, { { x = 30, y = 0, radius = 5 } }, 100)), 0)
  end)

  t.test("apply limits acceleration and speed; wander is repeatable from its seed", function()
    local vx, vy = steer.apply(0, 0, 1000, 0, 100, 50, 0.1)
    t.near(vx, 10, 1e-9, "one step of acceleration")
    for _ = 1, 100 do vx, vy = steer.apply(vx, vy, 1000, 0, 100, 50, 0.1) end
    t.near(vx, 50, 1e-9, "capped at top speed")
    local function roam(seed)
      local rng, state, sum = RNG.new(seed), {}, 0
      for _ = 1, 50 do sum = sum + steer.wander(state, rng, 10, 2, 0.1) end
      return sum
    end
    t.eq(roam(5), roam(5)); t.ok(roam(5) ~= roam(6))
  end)
end
