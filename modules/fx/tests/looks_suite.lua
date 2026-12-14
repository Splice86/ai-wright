local Looks = require("modules.fx.looks")

return function(t)
  t.test("there are several different looks", function()
    t.ok(Looks.COUNT >= 6)
    local seen = {}
    for i = 0, Looks.COUNT - 1 do
      local p = Looks.at(0, i)
      seen[("%d|%g|%g|%g|%g"):format(p.mirror, p.zoom, p.swirl, p.tile, p.pixelate)] = true
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    t.ok(n >= 6, "distinct looks: " .. n)
  end)

  t.test("every value is a finite number in a sane range at any time", function()
    for step = 0, 400 do
      local p = Looks.at(step * 0.1, step % 5)
      for k, v in pairs(p) do t.ok(v == v and v > -2 and v < 8, k .. " = " .. tostring(v)) end
      t.ok(p.mirror >= 0 and p.mirror <= 3 and p.mirror == math.floor(p.mirror))
    end
  end)

  t.test("it morphs smoothly: continuous values move gradually from frame to frame", function()
    local prev = Looks.at(0, 0)
    for step = 1, 2000 do
      local p = Looks.at(step / 100, 0)
      for _, k in ipairs({ "zoom", "swirl", "ripple", "invert", "pixelate", "chroma", "glitch", "scanlines", "trails", "hue" }) do
        t.ok(math.abs(p[k] - prev[k]) < 0.06, k .. " jumped at " .. step / 100)
      end
      prev = p
    end
  end)

  t.test("it keeps changing for as long as it is held, and the start look can differ", function()
    local first, later = Looks.at(0.2, 0), Looks.at(Looks.LENGTH * 3 + 0.2, 0)
    local same = true
    for k, v in pairs(first) do if later[k] ~= v then same = false end end
    t.ok(not same)
    local a, b = Looks.at(0.2, 0), Looks.at(0.2, 3)
    local differ = false
    for k, v in pairs(a) do if b[k] ~= v then differ = true end end
    t.ok(differ)
  end)

  t.test("a program can bring its own list", function()
    local mine = { { zoom = 1 }, { pixelate = 0.5 } }
    t.eq(Looks.at(0, 0, mine).zoom, 1)
    t.eq(Looks.at(Looks.LENGTH, 0, mine).pixelate, 0.5)
    t.eq(Looks.at(Looks.LENGTH * 2, 0, mine).zoom, 1)
  end)

  t.test("it cycles round without end", function()
    local p = Looks.at(Looks.LENGTH * Looks.COUNT * 3 + 0.1, 0)
    local q = Looks.at(0.1, 0)
    for k, v in pairs(q) do t.near(p[k], v, 1e-9) end
  end)
end
