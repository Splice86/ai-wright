local RNG = require("modules.core.rng")
local Matrix = require("modules.visuals.rules.matrix")

return function(t)
  t.test("glyphs come from the chosen set and are stable until the seed changes", function()
    for set, chars in pairs(Matrix.SETS) do
      for c = 1, 20 do
        local g = Matrix.glyph(set, c, c * 3, 5)
        t.ok(chars:find(g, 1, true), set .. " gave " .. g)
        t.eq(g, Matrix.glyph(set, c, c * 3, 5))
      end
    end
    local differ = false
    for c = 1, 40 do if Matrix.glyph("hex", c, 3, 1) ~= Matrix.glyph("hex", c, 3, 2) then differ = true end end
    t.ok(differ, "a new seed should change some characters")
  end)

  t.test("rain falls slowly with no kick and far faster on a hard one", function()
    local function fall(energy)
      local rain = Matrix.new({ rng = RNG.new(1), cols = 20, rows = 40 })
      local before = rain.columns[1].head
      rain:update(0.1, { energy = energy, pace = 1 }, { speed = 1 })
      return rain.columns[1].head - before
    end
    t.ok(fall(0) > 0, "it never stops")
    t.ok(fall(1) > fall(0) * 5)
  end)

  t.test("a kick lights up columns, more when harder, and they fade", function()
    local function lit(strength)
      local rain = Matrix.new({ rng = RNG.new(2), cols = 60, rows = 40 })
      rain:update(0.016, { beat = true, strength = strength, energy = 0 }, {})
      local n = 0
      for _, c in ipairs(rain.columns) do if c.bright > 0.5 then n = n + 1 end end
      return n
    end
    t.ok(lit(1) > lit(0.1))
    local rain = Matrix.new({ rng = RNG.new(2), cols = 30, rows = 40 })
    rain:update(0.016, { beat = true, strength = 1, energy = 0 }, {})
    for _ = 1, 200 do rain:update(0.05, { energy = 0 }, {}) end
    for _, c in ipairs(rain.columns) do t.ok(c.bright < 0.05) end
  end)

  t.test("the waveform makes the loud columns fall faster", function()
    local wave = {}
    for i = 1, 100 do wave[i] = i <= 50 and 1 or 0 end
    local rain = Matrix.new({ rng = RNG.new(3), cols = 40, rows = 40 })
    local before = {}
    for i, c in ipairs(rain.columns) do before[i] = { head = c.head, base = c.base } end
    rain:update(0.1, { energy = 0, wave = wave }, { wave = 2 })
    local left, right = 0, 0
    for i = 1, 10 do left = left + (rain.columns[i].head - before[i].head) / before[i].base end
    for i = 31, 40 do right = right + (rain.columns[i].head - before[i].head) / before[i].base end
    t.ok(left > right * 1.5, ("%.2f vs %.2f"):format(left, right))
  end)

  t.test("a column that has fallen off the bottom starts again at the top", function()
    local rain = Matrix.new({ rng = RNG.new(4), cols = 10, rows = 20 })
    for _ = 1, 400 do rain:update(0.05, { energy = 1, pace = 1 }, {}) end
    for _, c in ipairs(rain.columns) do t.ok(c.head < rain.rows + c.length + 5) end
  end)
end
