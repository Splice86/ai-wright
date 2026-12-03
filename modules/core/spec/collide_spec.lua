local collide = require("modules.core.collide")

return function(t)
  t.test("overlap, touching edges, and the shortest way apart", function()
    t.eq(collide.overlap(0, 0, 10, 10, 5, 5, 10, 10), true)
    t.eq(collide.overlap(0, 0, 10, 10, 10, 0, 10, 10), false, "sharing an edge is not overlapping")
    local dx, dy = collide.push_out(0, 0, 10, 10, 8, 2, 10, 10)
    t.eq(dx, -2); t.eq(dy, 0)
    t.eq(collide.push_out(0, 0, 10, 10, 20, 0, 10, 10), nil)
    t.eq(collide.circles(0, 0, 5, 9, 0, 5), true)
    t.eq(collide.circle_box(0, 0, 5, 4, -2, 10, 4), true)
    t.eq(collide.circle_box(0, 0, 5, 6, 6, 10, 10), false)
  end)

  t.test("a ray reports where it enters and which face", function()
    local time, nx, ny = collide.ray(0, 5, 20, 5, 10, 0, 10, 10)
    t.eq(time, 0.5); t.eq(nx, -1); t.eq(ny, 0)
    t.eq(collide.ray(0, 20, 20, 20, 10, 0, 10, 10), nil)
    time, nx, ny = collide.ray(15, 30, 15, 0, 10, 0, 10, 10)
    t.near(time, 2 / 3, 1e-12); t.eq(ny, 1)
  end)

  t.test("a fast body cannot tunnel through a thin wall", function()
    local wall = { x = 100, y = 0, w = 2, h = 100 }
    local x, y, hits = collide.move(0, 40, 10, 10, 500, 0, { wall })
    t.eq(x, 90, "stopped flush against the wall, not past it")
    t.eq(y, 40)
    t.eq(#hits, 1); t.eq(hits[1].nx, -1); t.eq(hits[1].solid, wall)
  end)

  t.test("it lands, stays on the ground under gravity, and slides along it", function()
    local floor = { x = 0, y = 100, w = 400, h = 20 }
    local x, y, hits = collide.move(10, 50, 10, 10, 0, 80, { floor })
    t.eq(y, 90); t.eq(hits[1].ny, -1)
    -- Resting on the floor, pushed down and sideways: it must not sink, and must still move.
    for _ = 1, 30 do
      x, y, hits = collide.move(x, y, 10, 10, 3, 5, { floor })
      t.eq(y, 90, "resting contact holds")
      t.eq(hits[1] and hits[1].ny, -1, "the ground is reported every step")
    end
    t.eq(x, 100)
    -- And it can leave again.
    x, y = collide.move(x, y, 10, 10, 0, -20, { floor })
    t.eq(y, 70)
  end)

  t.test("a corner stops both axes; ignore and slide = false are honoured", function()
    local solids = { { x = 0, y = 100, w = 200, h = 10 }, { x = 100, y = 0, w = 10, h = 200 } }
    local x, y, hits = collide.move(50, 50, 10, 10, 100, 100, solids)
    t.eq(x, 90); t.eq(y, 90); t.eq(#hits, 2)
    x, y, hits = collide.move(50, 50, 10, 10, 100, 0, solids, { ignore = function(solid) return solid.x == 100 end })
    t.eq(x, 150); t.eq(#hits, 0)
    x, y, hits = collide.move(50, 50, 10, 10, 100, 100, solids, { slide = false })
    t.eq(#hits, 1)
    t.ok(y <= 90)
  end)
end
