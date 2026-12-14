local RNG = require("modules.core.rng")
local Drift = require("modules.show.drift")

local SPECS = {
  { id = "tunnel.speed", type = "number", min = 0.25, max = 3, step = 0.05 },
  { id = "tunnel.pattern", type = "choice", options = { "a", "b" } },
  { id = "pipes.count", type = "number", min = 1, max = 8, step = 1 },
  { id = "post.glitch", type = "number", min = 0, max = 1, step = 0.05 },
  { id = "logo.size", type = "number", min = 0.1, max = 0.9, step = 0.02, drift = false },
  { id = "input.sensitivity", type = "number", min = 0.2, max = 3, step = 0.05 },
}
local BASE = { ["tunnel.speed"] = 1, ["tunnel.pattern"] = "a", ["pipes.count"] = 3, ["post.glitch"] = 0, ["logo.size"] = 0.55, ["input.sensitivity"] = 1 }
local function base_of(id) return BASE[id] end

local function new(seed)
  return Drift.new({ rng = RNG.new(seed), rising = Drift.POST_RISING, skip = { "^input%." } })
end

local function run(drift, seconds, intensity, amount)
  local seen, last = {}, nil
  for _ = 1, math.floor(seconds * 10) do
    last = drift:update(0.1, SPECS, base_of, { intensity = intensity, amount = amount })
    for id, v in pairs(last) do seen[id] = seen[id] or { lo = v, hi = v }; seen[id].lo = math.min(seen[id].lo, v); seen[id].hi = math.max(seen[id].hi, v) end
  end
  return seen, last
end

return function(t)
  t.test("number settings wander around the saved value and stay in range", function()
    local seen = run(new(1), 120, 0.5, 1)
    local s = seen["tunnel.speed"]
    t.ok(s.hi - s.lo > 0.3, "it should move: " .. s.lo .. ".." .. s.hi)
    t.ok(s.lo >= 0.25 and s.hi <= 3)
  end)

  t.test("counts, choices, skipped ids and drift = false never drift", function()
    local seen = run(new(2), 60, 0.8, 1)
    for _, id in ipairs({ "tunnel.pattern", "pipes.count", "logo.size", "input.sensitivity" }) do t.eq(seen[id], nil, id) end
  end)

  t.test("the extra effects only appear in intense music, and only upward", function()
    local calm = run(new(3), 60, 0.1, 1)
    t.eq(calm["post.glitch"].hi, 0)
    local loud = run(new(3), 120, 1, 1)
    t.ok(loud["post.glitch"].hi > 0.1, "glitch should rise: " .. loud["post.glitch"].hi)
    t.ok(loud["post.glitch"].lo >= 0)
  end)

  t.test("amount 0 turns it off, and a bigger amount moves further", function()
    local _, none = run(new(4), 30, 0.5, 0)
    t.eq(next(none), nil)
    local small = run(new(4), 100, 0.5, 0.3)["tunnel.speed"]
    local big = run(new(4), 100, 0.5, 1.5)["tunnel.speed"]
    t.ok(big.hi - big.lo > small.hi - small.lo)
  end)

  t.test("values sit on the setting's step", function()
    local _, last = run(new(5), 50, 0.6, 1)
    local v = last["tunnel.speed"]
    t.near(v / 0.05, math.floor(v / 0.05 + 0.5), 1e-6)
  end)

  t.test("it moves smoothly: no jump bigger than a small step between frames", function()
    local drift = new(6)
    local prev
    for _ = 1, 600 do
      local over = drift:update(0.1, SPECS, base_of, { intensity = 0.7, amount = 1 })
      if prev then t.ok(math.abs(over["tunnel.speed"] - prev) < 0.1, "jump") end
      prev = over["tunnel.speed"]
    end
  end)

  t.test("shake picks new directions", function()
    local drift = new(7)
    local a = drift:update(0.1, SPECS, base_of, { intensity = 0.5, amount = 1 })["tunnel.speed"]
    drift:shake()
    local b = drift:update(0.1, SPECS, base_of, { intensity = 0.5, amount = 1 })["tunnel.speed"]
    t.ok(a ~= b)
  end)
end
