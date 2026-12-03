local Tween = require("modules.core.tween")

return function(t)
  t.test("a tween reaches its target exactly and then stops", function()
    local tweens = Tween.new()
    local box = { x = 0, alpha = 1 }
    local done = 0
    tweens:to(box, 1, { x = 100, alpha = 0 }, { ease = "linear", on_complete = function() done = done + 1 end })
    tweens:update(0.25)
    t.near(box.x, 25, 1e-9)
    tweens:update(0.5); tweens:update(0.5)
    t.eq(box.x, 100); t.eq(box.alpha, 0)
    t.eq(done, 1)
    t.eq(tweens:count(), 0)
    tweens:update(1)
    t.eq(done, 1, "a finished tween does not fire again")
  end)

  t.test("delay, start values and last-writer-wins", function()
    local tweens = Tween.new()
    local box = { x = 0 }
    tweens:to(box, 1, { x = 10 }, { ease = "linear", delay = 0.5 })
    box.x = 4                              -- moved before the tween starts
    tweens:update(0.5)
    t.eq(box.x, 4, "nothing moves during the delay")
    tweens:update(0.5)
    t.near(box.x, 7, 1e-9, "it starts from where the value was when the delay ended")
    tweens:to(box, 1, { x = 0 }, { ease = "linear" })
    tweens:update(1); tweens:update(1)
    t.eq(box.x, 0, "the newer tween owns the field")
  end)

  t.test("a callback may start another tween", function()
    local tweens = Tween.new()
    local box = { x = 0 }
    tweens:to(box, 0.1, { x = 1 }, { on_complete = function() tweens:to(box, 0.1, { x = 5 }, { ease = "linear" }) end })
    tweens:update(0.1)
    t.eq(tweens:count(), 1, "the chained tween survived the update that created it")
    tweens:update(0.1)
    t.eq(box.x, 5)
  end)

  t.test("every curve starts at 0 and ends at 1; cancel and clear stop tweens", function()
    for name, curve in pairs(Tween.ease) do
      t.near(curve(0), 0, 1e-9, name .. " at 0")
      t.near(curve(1), 1, 1e-9, name .. " at 1")
    end
    t.eq(Tween.value(10, 20, 0.5, "linear"), 15)
    local tweens = Tween.new()
    local a, b = { x = 0 }, { x = 0 }
    local handle = tweens:to(a, 1, { x = 1 })
    tweens:to(b, 1, { x = 1 })
    t.eq(tweens:cancel(handle), true)
    t.eq(tweens:cancel_target(b), 1)
    tweens:update(1)
    t.eq(a.x, 0); t.eq(b.x, 0)
    local fired = false
    tweens:after(0.2, function() fired = true end)
    tweens:update(0.1); t.eq(fired, false)
    tweens:update(0.1); t.eq(fired, true)
  end)
end
