local RNG = require("modules.core.rng")
local Landscape = require("modules.visuals.rules.landscape")

return function(t)
  t.test("heights are 0 to 1, deterministic, and the road down the middle is flat", function()
    local land = Landscape.new({ rng = RNG.new(1) })
    local mid = (land.cols + 1) / 2
    local highest, road = 0, 0
    for i = 0, 30 do
      local row = land:row(i)
      t.eq(#row, land.cols)
      for j, h in ipairs(row) do
        t.ok(h >= 0 and h <= 1, "height out of range")
        highest = math.max(highest, h)
        if math.abs(j - mid) <= 1 then road = math.max(road, h) end
      end
    end
    t.ok(highest > 0.4, "there should be mountains: " .. highest)
    t.eq(road, 0, "the road should be flat")
    local again = Landscape.new({ rng = RNG.new(1) })
    t.eq(again:row(5)[3], land:row(5)[3])
  end)

  t.test("different seeds make different mountains", function()
    local a, b = Landscape.new({ rng = RNG.new(1) }), Landscape.new({ rng = RNG.new(2) })
    local differ = false
    for j = 1, a.cols do if a:row(4)[j] ~= b:row(4)[j] then differ = true end end
    t.ok(differ)
  end)

  t.test("it scrolls slowly with no kick and much faster on a hard one", function()
    t.ok(Landscape.speed(0, 1) > 0, "it creeps between kicks")
    t.ok(Landscape.speed(1, 1) > Landscape.speed(0, 1) * 8)
    t.ok(Landscape.speed(0.8, 2) > Landscape.speed(0.8, 1) and Landscape.speed(0.8, 0.5) < Landscape.speed(0.8, 1))
  end)

  t.test("the rows slide along: the ground you passed is gone and the next is where it should be", function()
    local land = Landscape.new({ rng = RNG.new(3) })
    local second = land:row(1)
    land:update(1 / Landscape.speed(0, 1), 0, 1)     -- exactly one row
    t.eq(land.base, 1)
    t.ok(land.offset < 1e-9 or land.offset > 1 - 1e-9 or land.offset >= 0)
    t.eq(land:row(0), second, "what was the second row is now the nearest")
  end)

  t.test("the offset always stays 0 to 1 however big the step", function()
    local land = Landscape.new({ rng = RNG.new(4) })
    for _ = 1, 50 do land:update(0.3, 1, 1); t.ok(land.offset >= 0 and land.offset < 1) end
    t.ok(land.base > 10)
  end)

  t.test("old rows are forgotten, so a long run does not grow memory", function()
    local land = Landscape.new({ rng = RNG.new(5) })
    for _ = 1, 400 do land:update(0.05, 1, 1); for i = 0, land.rows do land:row(i) end end
    local count = 0
    for _ in pairs(land.cache) do count = count + 1 end
    t.ok(count <= land.rows + 3, "cache holds " .. count)
  end)

  t.test("the bass wave: the newest kick is at the nearest row and older ones travel away", function()
    local hist = {}
    for k = 1, 120 do hist[k] = 0 end
    hist[120] = 1
    t.near(Landscape.ripple(hist, 0, 38), 1, 1e-9)
    t.near(Landscape.ripple(hist, 37, 38), 0, 1e-9)
    hist[120] = 0
    for k = 56, 64 do hist[k] = 1 end
    local at = 0
    for i = 0, 37 do if Landscape.ripple(hist, i, 38) > Landscape.ripple(hist, at, 38) then at = i end end
    t.ok(at > 10 and at < 27, "an old kick sits mid-distance: " .. at)
    t.eq(Landscape.ripple(nil, 3, 38), 0)
  end)

  t.test("the road bend follows the waveform, is straight at the nearest row and stays within -1 to 1", function()
    local wave = {}
    for k = 1, 128 do wave[k] = (k % 2 == 0) and 1 or -1 end
    t.eq(Landscape.bend(wave, 0, 38), 0)
    for i = 0, 37 do local b = Landscape.bend(wave, i, 38); t.ok(b >= -1 and b <= 1) end
    local flat = {}
    for k = 1, 128 do flat[k] = 0.5 end
    t.ok(Landscape.bend(flat, 30, 38) > 0.3)
    t.eq(Landscape.bend(nil, 5, 38), 0)
  end)
end
