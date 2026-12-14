local RNG = require("modules.core.rng")
local Director = require("modules.show.director")

local ENTRIES = {
  { id = "calm", traits = { calm = 1, groove = 0.2, wobble = 0, fast = 0.1, intense = 0.1 } },
  { id = "wub", traits = { calm = 0, groove = 0.2, wobble = 1, fast = 0.3, intense = 0.9 } },
  { id = "rave", traits = { calm = 0.1, groove = 1, wobble = 0.1, fast = 0.8, intense = 0.8 } },
}

local function run(d, seconds, heard_of, current)
  local switched
  for i = 1, math.floor(seconds * 30) do
    local id = d:update(1 / 30, heard_of(i / 30), ENTRIES, current)
    if id then switched, current = id, id end
  end
  return switched, current
end

return function(t)
  t.test("half-time bpm folds into 90..180", function()
    t.near(Director.fold(70), 140, 1e-9)
    t.near(Director.fold(174), 174, 1e-9)
    t.near(Director.fold(87), 174, 1e-9)
    t.eq(Director.fold(nil), nil)
  end)

  t.test("steady four-on-the-floor drifts to the groove effect, wub to the wobble one", function()
    local d = Director.new({ rng = RNG.new(1) })
    local _, now = run(d, 40, function(s) return { level = 0.3, energy = 0.5, beat = (s * 2) % 1 < 1 / 30, bpm = 128, wobble = 0 } end, "calm")
    t.eq(now, "rave")
    local d2 = Director.new({ rng = RNG.new(1) })
    local _, now2 = run(d2, 40, function(s) return { level = 0.4, energy = 0.6, beat = (s * 1.2) % 1 < 1 / 30, bpm = 72, wobble = 0.9 } end, "calm")
    t.eq(now2, "wub")
  end)

  t.test("it does not flap: nothing changes inside the minimum hold", function()
    local d = Director.new({ rng = RNG.new(2) })
    local switched = run(d, Director.MIN_HOLD - 1, function(s) return { level = 0.4, energy = 0.6, beat = (s * 2) % 1 < 1 / 30, bpm = 128, wobble = 0 } end, "calm")
    t.eq(switched, nil)
  end)

  t.test("a long silence (breakdown) goes to the calm effect", function()
    local d = Director.new({ rng = RNG.new(3) })
    local _, now = run(d, 20, function() return { level = 0.4, energy = 0.5, beat = false, bpm = nil, wobble = 0 } end, "rave")
    t.eq(now, "calm")
  end)

  t.test("a drop after quiet cuts to an intense effect", function()
    local d = Director.new({ rng = RNG.new(4) })
    local current = "calm"
    local cut_to
    for i = 1, 30 * 30 do
      local s = i / 30
      local loud = s > 22
      local heard = { level = loud and 0.6 or 0.05, energy = loud and 0.9 or 0, beat = loud and (s * 2) % 1 < 1 / 30, bpm = loud and 140 or nil, wobble = 0 }
      local id, cut = d:update(1 / 30, heard, ENTRIES, current)
      if id then current = id; if cut then cut_to = id end end
    end
    t.ok(cut_to == "wub" or cut_to == "rave", tostring(cut_to))
  end)

  t.test("with a single effect it just stays", function()
    local d = Director.new({ rng = RNG.new(5) })
    t.eq(d:update(1, { level = 1 }, { ENTRIES[1] }, "calm"), nil)
  end)
  t.test("a surge of bass after a steady build-up changes the effect on a kick", function()
    local d = Director.new({ rng = RNG.new(9) })
    local current, cut_at = "calm", nil
    for i = 1, 40 * 30 do
      local s = i / 30
      local drop = s > 30
      local heard = { level = drop and 0.7 or 0.12, energy = drop and 0.9 or 0.15, beat = (s * 2) % 1 < 1 / 30, bpm = 128, wobble = 0 }
      local id, cut = d:update(1 / 30, heard, ENTRIES, current, { drop = 1 })
      if id then current = id; if cut and not cut_at then cut_at = s end end
    end
    t.ok(cut_at and cut_at > 30 and cut_at < 32, "cut at " .. tostring(cut_at))
  end)

  t.test("drop sensitivity 0 ignores drops", function()
    local d = Director.new({ rng = RNG.new(10) })
    local cuts = 0
    for i = 1, 40 * 30 do
      local s = i / 30
      local drop = s > 20
      local id, cut = d:update(1 / 30, { level = drop and 0.7 or 0.1, energy = drop and 0.9 or 0.1, beat = (s * 2) % 1 < 1 / 30, bpm = 128 }, ENTRIES, "calm", { drop = 0 })
      if cut then cuts = cuts + 1 end
    end
    t.eq(cuts, 0)
  end)
  t.test("over a long set it shows most of the library, not just a couple of effects", function()
    local entries = {}
    for i = 1, 10 do
      entries[i] = { id = "e" .. i, traits = { calm = (i % 5) / 4, groove = ((i * 3) % 5) / 4, wobble = (i % 3) / 2, fast = ((i * 2) % 5) / 4, intense = ((i * 7) % 5) / 4 } }
    end
    local d = Director.new({ rng = RNG.new(21) })
    local current, seen, switches = "e1", { e1 = true }, 0
    for i = 1, 30 * 60 * 20 do           -- twenty minutes of a steady four-on-the-floor set
      local s = i / 30
      local heard = { level = 0.3, energy = 0.5, beat = (s * 2.1) % 1 < 1 / 30, bpm = 126, wobble = 0 }
      local id = d:update(1 / 30, heard, entries, current, { drop = 0 })
      if id then current, seen[id], switches = id, true, switches + 1 end
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    t.ok(n >= 8, "only saw " .. n .. " effects in " .. switches .. " switches")
  end)
end
