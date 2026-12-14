local RNG = require("modules.core.rng")
local Jitter = require("modules.fx.jitter")

return function(t)
  t.test("with no wobble it does nothing", function()
    local j = Jitter.new(RNG.new(1))
    for _ = 1, 60 do j:step(0.016, 0) end
    t.eq(j.shift, 0); t.eq(j.x, 0); t.eq(j.y, 0); t.eq(j.flicker, 1)
  end)

  t.test("a wobble jumps back and forth, and flickers", function()
    local j, signs, dimmest = Jitter.new(RNG.new(2)), {}, 1
    for _ = 1, 120 do
      j:step(1 / 30, 1)
      signs[#signs + 1] = j.shift > 0 and 1 or -1
      dimmest = math.min(dimmest, j.flicker)
    end
    for i = 2, #signs do t.ok(signs[i] ~= signs[i - 1], "it should alternate every re-roll") end
    t.ok(dimmest < 0.6, "should flicker down: " .. dimmest)
    t.ok(dimmest >= 0.25)
  end)

  t.test("a weak wobble is a weak shake", function()
    local function biggest(w)
      local j, most = Jitter.new(RNG.new(3)), 0
      for _ = 1, 200 do j:step(1 / 30, w); most = math.max(most, math.abs(j.shift)) end
      return most
    end
    t.ok(biggest(0.3) < biggest(1) * 0.5)
  end)

  t.test("the strength setting scales the shake, and 0 turns it off", function()
    local function biggest(strength)
      local j, most = Jitter.new(RNG.new(6)), 0
      for _ = 1, 200 do j:step(1 / 30, 0.8, strength); most = math.max(most, math.abs(j.shift)) end
      return most
    end
    t.ok(biggest(2) > biggest(1) * 1.5)
    t.eq(biggest(0), 0)
  end)

  t.test("it holds between re-rolls, so it jumps instead of gliding", function()
    local j = Jitter.new(RNG.new(4))
    j:step(1 / 30, 1)
    local shift = j.shift
    j:step(0.005, 1)
    t.eq(j.shift, shift)
  end)

  t.test("a cleared wobble rests again", function()
    local j = Jitter.new(RNG.new(5))
    for _ = 1, 30 do j:step(1 / 30, 1) end
    for _ = 1, 3 do j:step(1 / 30, 0) end
    t.eq(j.shift, 0); t.eq(j.flicker, 1)
  end)
end
