local Anim = require("modules.core.anim")

local CLIPS = {
  idle = { frames = { 1, 2 }, fps = 2 },
  walk = { frames = { 3, 4, 5, 6 }, fps = 10 },
  attack = { frames = { 7, 8, 9 }, durations = { 0.05, 0.05, 0.2 }, loop = false, next = "idle", events = { [2] = "hit" } },
  die = { frames = { 10, 11 }, fps = 10, loop = false },
}

return function(t)
  t.test("frames advance by time and loop", function()
    local anim = Anim.new(CLIPS, "walk")
    t.eq(anim:frame(), 3)
    anim:update(0.1)
    t.eq(anim:frame(), 4)
    anim:update(0.35)
    t.eq(anim:frame(), 3, "0.45 s at 10 fps wraps past the fourth frame")
    t.eq(anim:finished(), false)
  end)

  t.test("an event fires once when its frame is entered, even across a long step", function()
    local anim = Anim.new(CLIPS, "idle")
    anim:play("attack")
    t.eq(anim:update(0.04), nil)
    local fired = anim:update(0.02)
    t.eq(fired[1], "hit")
    t.eq(anim:frame(), 8)
    t.eq(anim:update(0.01), nil)
    anim:play("attack", { restart = true })
    fired = anim:update(1)
    t.eq(#fired, 1, "one long update still reports the frame it passed through")
    t.eq(anim.clip, "idle", "a finished clip moves on to its `next`")
  end)

  t.test("a one-shot holds its last frame and reports finished", function()
    local anim = Anim.new(CLIPS, "die")
    anim:update(0.5)
    t.eq(anim:frame(), 11)
    t.eq(anim:finished(), true)
    anim:update(0.5)
    t.eq(anim:frame(), 11)
    t.eq(anim:play("die"), true)
    t.eq(anim:finished(), false, "playing a finished clip again restarts it")
  end)

  t.test("bad clips are refused when checked; state saves and restores", function()
    local ok, why = Anim.check({ run = { frames = {} } })
    t.eq(ok, false); t.contains(why, "run")
    ok, why = Anim.check({ a = { frames = { 1 }, next = "missing" } })
    t.contains(why, "missing")
    local anim = Anim.new(CLIPS, "walk")
    local played, reason = anim:play("fly")
    t.eq(played, false); t.contains(reason, "fly")
    t.eq(anim.clip, "walk")
    anim:update(0.25)
    local other = Anim.new(CLIPS, "idle")
    t.eq(other:from_table(anim:to_table()), true)
    t.eq(other:frame(), anim:frame())
    other:update(0.05); anim:update(0.05)
    t.eq(other:frame(), anim:frame())
  end)
end
