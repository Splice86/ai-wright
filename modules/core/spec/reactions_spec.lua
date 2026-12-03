local Events = require("modules.core.events")
local Reactions = require("modules.core.reactions")

local function setup()
  local played = {}
  local reactions = Reactions.new()
  reactions:effect("sound", function(p) played[#played + 1] = "sound:" .. p.id end)
  reactions:effect("shake", function(p) played[#played + 1] = "shake:" .. p.amount end)
  reactions:effect("puff", function(p, payload, fact) played[#played + 1] = string.format("puff@%s,%s from %s (%s)", p.x, p.y, fact, payload.kind) end)
  reactions:load({
    enemy_killed = {
      { effect = "sound", id = "pop" },
      { effect = "puff", x = "$x", y = "$y" },
      { effect = "shake", amount = 6, when = { field = "boss", equals = true } },
    },
    coin_taken = { { effect = "sound", id = "coin", cooldown = 0.1 } },
    hurt = { { effect = "shake", amount = 2, when = { field = "damage", at_least = 10 } } },
  })
  return reactions, played
end

return function(t)
  t.test("a fact runs its effects in order, with parameters read from the payload", function()
    local reactions, played = setup()
    t.eq(reactions:fire("enemy_killed", { x = 40, y = 8, kind = "rat" }), 2)
    t.eq(table.concat(played, " | "), "sound:pop | puff@40,8 from enemy_killed (rat)")
    reactions:fire("enemy_killed", { x = 1, y = 2, kind = "ogre", boss = true })
    t.eq(played[#played], "shake:6", "the condition let the boss shake through")
    t.eq(reactions:fire("nothing_listens"), 0)
    t.eq(reactions:recent()[1].effect, "sound"); t.eq(reactions:recent(1)[1].effect, "shake")
  end)

  t.test("conditions and cooldowns hold effects back", function()
    local reactions, played = setup()
    reactions:fire("hurt", { damage = 3 }); t.eq(#played, 0)
    reactions:fire("hurt", { damage = 12 }); t.eq(#played, 1)
    reactions:fire("coin_taken"); reactions:fire("coin_taken"); reactions:fire("coin_taken")
    t.eq(#played, 2, "three coins in one frame is one sound")
    reactions:update(0.05); reactions:fire("coin_taken"); t.eq(#played, 2)
    reactions:update(0.06); reactions:fire("coin_taken"); t.eq(#played, 3)
  end)

  t.test("bound to a bus it reacts to emitted facts, and unbind stops it", function()
    local reactions, played = setup()
    local bus = Events.new()
    reactions:bind(bus)
    bus:emit("coin_taken", {})
    t.eq(played[1], "sound:coin")
    reactions:unbind()
    reactions:update(1)
    bus:emit("coin_taken", {})
    t.eq(#played, 1)
  end)

  t.test("check finds reactions nobody can perform, and a failing effect is recorded", function()
    local reactions = Reactions.new()
    reactions:effect("sound", function() error("no speaker") end)
    reactions:load({ a = { { effect = "sound" }, { effect = "confetti" }, { id = "x" } }, b = "oops" })
    local ok, errors = reactions:check()
    t.eq(ok, false); t.eq(#errors, 3)
    t.eq(errors[1].error, "no effect named confetti"); t.eq(errors[3].fact, "b")
    t.eq(reactions:fire("a"), 0)
    t.contains(reactions:errors()[1].error, "no speaker")
    local good = setup()
    t.eq(good:check(), true)
  end)

  -- A later load (a content reload) adds facts to the table; bind must hear them, not only the
  -- facts present at bind time.
  t.test("a table loaded after bind is heard, and dropped facts are not", function()
    local Events = require("modules.core.events")
    local bus = Events.new()
    local reactions = Reactions.new()
    local played = {}
    reactions:effect("sound", function(p) played[#played + 1] = p.id end)
    reactions:load({ hit = { { effect = "sound", id = "thud" } } })
    reactions:bind(bus)
    reactions:load({ coin = { { effect = "sound", id = "ding" } } })
    bus:emit("coin", {}); bus:emit("hit", {})
    t.eq(table.concat(played, ","), "ding")
    bus:emit("coin", {})
    t.eq(#played, 2, "subscribed once, not once per load")
  end)
end
