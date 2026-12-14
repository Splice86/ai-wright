-- The pipe growth rules: pipes stay in the cube, keep clear of each other, bend only by the allowed
-- angles, grow by the units asked for, fade away on request, and are the same for the same seed.
local RNG = require("modules.core.rng")
local Pipes = require("modules.visuals.rules.pipes")

local function sim(opts)
  opts = opts or {}
  opts.rng = RNG.new(opts.seed or 11)
  return Pipes.new(opts)
end

local function grown(opts, steps, per_step)
  local s = sim(opts)
  for _ = 1, steps do s:grow(per_step or 1) end
  return s
end

-- the angles (degrees, rounded) at which consecutive runs of each pipe meet
local function bend_angles(s)
  local last, seen = {}, {}
  for _, seg in ipairs(s.segments) do
    local before = last[seg.pipe]
    if before then
      local dot = before.dx * seg.dx + before.dy * seg.dy + before.dz * seg.dz
      seen[math.floor(math.deg(math.acos(math.max(-1, math.min(1, dot)))) + 0.5)] = true
    end
    last[seg.pipe] = seg
  end
  return seen
end

return function(t)
  t.test("a new field starts its pipes on the first growth", function()
    local s = sim({ pipes = 3 })
    t.eq(#s.heads, 0)
    s:grow(0)
    t.eq(#s.heads, 3)
    t.eq(#s.joints, 3, "each pipe starts with a ball")
  end)

  t.test("growing by whole units adds that many segments to each pipe", function()
    local s = sim({ pipes = 2, size = 40 })
    s:grow(5)
    t.eq(#s.segments, 10, "2 pipes x 5 units")
  end)

  t.test("a fraction of a unit moves the head but adds no segment", function()
    local s = sim({ pipes = 1, size = 40 })
    s:grow(0.4)
    t.eq(#s.segments, 0)
    t.near(s.heads[1].t, 0.4, 1e-9)
    s:grow(0.7)
    t.eq(#s.segments, 1)
    t.near(s.heads[1].t, 0.1, 1e-9)
  end)

  for _, n in ipairs({ 4, 6, 8, 12 }) do
    t.test("with bend " .. n .. ": inside the cube, no two pipes closer than the gap", function()
      local s = grown({ pipes = 4, size = 7, max_segments = 100000, bend = n }, 300, 1)
      t.ok(#s.segments > 50, "should have grown")
      for _, seg in ipairs(s.segments) do
        for _, c in ipairs({ { seg.x, seg.y, seg.z }, { seg.x + seg.dx, seg.y + seg.dy, seg.z + seg.dz } }) do
          for axis = 1, 3 do t.ok(c[axis] >= -1e-9 and c[axis] <= 7 + 1e-9, "left the cube") end
        end
      end
      -- brute force over every pair that is not touching end to end in the same pipe
      local worst = math.huge
      for i = 1, #s.segments, 3 do
        local a = s.segments[i]
        for j = 1, #s.segments do
          local b = s.segments[j]
          if i ~= j then
            local touching = a.pipe == b.pipe and (
              (math.abs(a.x + a.dx - b.x) + math.abs(a.y + a.dy - b.y) + math.abs(a.z + a.dz - b.z) < 1e-6) or
              (math.abs(b.x + b.dx - a.x) + math.abs(b.y + b.dy - a.y) + math.abs(b.z + b.dz - a.z) < 1e-6))
            if not touching then
              local mx, my, mz = a.x + a.dx / 2 - b.x - b.dx / 2, a.y + a.dy / 2 - b.y - b.dy / 2, a.z + a.dz / 2 - b.z - b.dz / 2
              worst = math.min(worst, math.sqrt(mx * mx + my * my + mz * mz))
            end
          end
        end
      end
      t.ok(worst > 0.45, "two runs' middles came within " .. worst)
    end)
  end

  t.test("pipes bend only by multiples of 360/n, never a U-turn", function()
    for _, n in ipairs({ 4, 6, 8, 5 }) do
      local s = grown({ pipes = 3, size = 10, max_segments = 100000, bend = n, turn_chance = 0.6 }, 200, 1)
      local step = 360 / n
      for angle in pairs(bend_angles(s)) do
        local multiple = angle / step
        t.ok(math.abs(multiple - math.floor(multiple + 0.5)) < 0.06 or angle == 0, ("n=%d: a bend of %d degrees"):format(n, angle))
        t.ok(angle < 179, "a U-turn")
      end
    end
  end)

  t.test("bend 4 is the classic 90 degrees; bend 8 includes 45 degrees", function()
    local four = bend_angles(grown({ pipes = 3, size = 10, max_segments = 100000, bend = 4, turn_chance = 0.6 }, 200, 1))
    local count = 0
    for _ in pairs(four) do count = count + 1 end
    t.ok(four[90] and four[0] and count == 2, "bend 4 should only go straight or 90")
    local eight = bend_angles(grown({ pipes = 3, size = 10, max_segments = 100000, bend = 8, turn_chance = 0.6 }, 400, 1))
    t.ok(eight[45], "bend 8 should make 45 degree bends")
  end)

  t.test("bend 4 on axis starts goes only along the axes", function()
    for _, d in ipairs(Pipes.directions(4)) do
      local nonzero = 0
      for axis = 1, 3 do if math.abs(d[axis]) > 1e-9 then nonzero = nonzero + 1 end end
      t.eq(nonzero, 1)
    end
    t.eq(#Pipes.directions(4), 6)
  end)

  t.test("a boxed-in pipe ends and another one starts", function()
    local s = sim({ pipes = 1, size = 2, max_segments = 100000 })
    for _ = 1, 20 do s:grow(1) end
    t.ok(#s.heads <= 1)
    t.ok(#s.joints > 1, "ended pipes leave balls and new pipes start")
  end)

  t.test("reaching max_segments clears the field and starts the next generation", function()
    local s = sim({ pipes = 2, size = 30, max_segments = 20 })
    for _ = 1, 30 do s:grow(1) end
    t.ok(s.generation >= 2, "never cleared")
    t.ok(#s.segments <= 20)
  end)

  t.test("the same seed grows the same pipes", function()
    local a, b = grown({ seed = 5, bend = 6 }, 80, 0.7), grown({ seed = 5, bend = 6 }, 80, 0.7)
    t.eq(#a.segments, #b.segments)
    for i, seg in ipairs(a.segments) do
      t.near(seg.dx, b.segments[i].dx, 1e-12)
      t.near(seg.x, b.segments[i].x, 1e-12)
    end
  end)

  t.test("a stalled frame cannot grow a pipe without limit", function()
    local s = sim({ pipes = 1, size = 40 })
    s:grow(1000)
    t.ok(#s.segments <= 8, "a huge step was not capped: " .. #s.segments)
  end)

  t.test("old pipes expire, new ones stay, and the room is free again", function()
    local s = sim({ pipes = 2, size = 12, max_segments = 100000 })
    for _ = 1, 20 do s:grow(1); s:tick(0.5) end              -- 10 seconds of growth
    local before = #s.segments
    s:expire(4)
    t.ok(#s.segments < before and #s.segments > 0, "some but not all should go")
    for _, seg in ipairs(s.segments) do t.ok(s.time - seg.born < 4 + 1e-9, "an old run was kept") end
    for _, joint in ipairs(s.joints) do t.ok(s.time - joint.born < 4 + 1e-9, "an old ball was kept") end
    s:expire(0)
    t.eq(#s.segments > 0, true, "0 keeps everything that is left")
    s:tick(100)
    s:expire(4)
    t.eq(#s.segments, 0, "everything is old after a long wait")
    -- and the room it held can be grown into again
    local hashed = 0
    for _ in pairs(s.hash) do hashed = hashed + 1 end
    t.ok(hashed <= #s.heads, "the room hash should hold only the growing runs, held " .. hashed)
  end)
end
