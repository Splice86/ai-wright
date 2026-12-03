-- The rule format: validation problems (codes, paths, messages), the canonical form, and
-- rules as text. Runs on a worker thread.
local Rules = require("modules.rules")
local Format = require("modules.rules.format")
local Fixture = require("modules.rules.tests.fixture")

local function codes(problems)
  local out = {}
  for _, p in ipairs(problems) do out[#out + 1] = p.code .. "@" .. tostring(p.path) end
  return table.concat(out, " ")
end

return function(t)
  t.test("the door rule is sound against its allow-list", function()
    t.eq(#Format.validate(Fixture.door_rule(), { actions = Fixture.ACTIONS }), 0)
    t.eq(#Rules.validate({ Fixture.door_rule() }, { actions = Fixture.ACTIONS }), 0)
  end)

  t.test("an action off the allow-list is unknown_action", function()
    local rule = Fixture.door_rule()
    rule["then"][2].action = "shutdown"
    local problems = Format.validate(rule, { actions = Fixture.ACTIONS })
    t.eq(codes(problems), "unknown_action@then[2]")
    t.contains(problems[1].message, "door_night then[2]: action shutdown is not on the allow-list")
  end)

  t.test("missing fields, bad triggers and typos are each reported with their path", function()
    local problems = Format.validate({ id = "r", when = {}, ["then"] = {} })
    t.eq(codes(problems), "missing_field@when missing_field@then")
    problems = Format.validate({ name = "no id", when = { { on = "sometimes" } }, ["then"] = { { action = "notify" } } })
    t.eq(codes(problems), "missing_field@id bad_trigger@when[1].on")
    t.contains(problems[2].message, "unknown trigger \"sometimes\" (fact, schedule, threshold, change)")
    problems = Format.validate({ id = "r", cooldwn = 5, when = { { on = "fact", type = "mqtt", topc = "a/b" } },
      ["then"] = { { action = "notify", parms = {} } } })
    t.eq(codes(problems), "unknown_field@cooldwn unknown_field@when[1].topc unknown_field@then[1].parms")
  end)

  t.test("fact triggers: a selector is required, topic patterns are checked", function()
    local function one(trigger)
      return codes(Format.validate({ id = "r", when = { trigger }, ["then"] = { { action = "notify" } } }))
    end
    t.eq(one({ on = "fact" }), "bad_trigger@when[1]")
    t.eq(one({ on = "fact", topic = "home/#/x" }), "bad_trigger@when[1].topic")
    t.eq(one({ on = "fact", topic = "home/a+b" }), "bad_trigger@when[1].topic")
    t.eq(one({ on = "fact", topic = "home/+/door/#" }), "")
    t.eq(one({ on = "fact", type = "mqtt", match = { level = { op = "near", value = 3 } } }), "bad_trigger@when[1].match.level")
  end)

  t.test("schedules: one of at or every, valid times, intervals and days", function()
    local function one(trigger)
      return codes(Format.validate({ id = "r", when = { trigger }, ["then"] = { { action = "notify" } } }))
    end
    t.eq(one({ on = "schedule" }), "bad_schedule@when[1]")
    t.eq(one({ on = "schedule", at = "22:00", every = 60 }), "bad_schedule@when[1]")
    t.eq(one({ on = "schedule", at = "25:00" }), "bad_time@when[1].at")
    t.eq(one({ on = "schedule", at = "22:00", days = { "mon", "funday" } }), "bad_time@when[1].days[2]")
    t.eq(one({ on = "schedule", every = "5 fortnights" }), "bad_schedule@when[1].every")
    t.eq(one({ on = "schedule", every = 0 }), "bad_schedule@when[1].every")
    t.eq(one({ on = "schedule", every = "5 min" }), "")
    t.eq(one({ on = "schedule", at = "07:30", days = { "mon", "fri" } }), "")
  end)

  t.test("thresholds and changes: a source, and one limit", function()
    local function one(trigger)
      return codes(Format.validate({ id = "r", when = { trigger }, ["then"] = { { action = "notify" } } }))
    end
    t.eq(one({ on = "threshold", value = "temp" }), "bad_trigger@when[1]")
    t.eq(one({ on = "threshold", value = "temp", above = 30, below = 10 }), "bad_trigger@when[1]")
    t.eq(one({ on = "threshold", value = "temp", above = "hot" }), "bad_trigger@when[1].above")
    t.eq(one({ on = "threshold", above = 30 }), "bad_trigger@when[1]")
    t.eq(one({ on = "threshold", value = "temp", topic = "a/b", above = 30 }), "bad_trigger@when[1]")
    t.eq(one({ on = "threshold", value = "temp", above = 30, hysteresis = -1 }), "bad_trigger@when[1].hysteresis")
    t.eq(one({ on = "threshold", type = "mqtt", topic = "home/temp", above = 30, hysteresis = 1 }), "")
    t.eq(one({ on = "change", value = "door", to = "open" }), "")
    t.eq(one({ on = "change", from = "a" }), "bad_trigger@when[1]")
  end)

  t.test("conditions: shapes, ops, values and times", function()
    local function one(cond)
      return codes(Format.validate({ id = "r", when = { { on = "schedule", every = 60 } }, ["if"] = cond,
        ["then"] = { { action = "notify" } } }))
    end
    t.eq(one({ state = "mode", op = "is", value = "x" }), "bad_condition@if.op")
    t.eq(one({ state = "mode", op = ">" }), "bad_condition@if.value")
    t.eq(one({ state = "temp", op = "between", value = { 1 } }), "bad_condition@if.value")
    t.eq(one({ state = "temp", op = "in", value = 3 }), "bad_condition@if.value")
    t.eq(one({ state = "mode", op = "exists" }), "")
    t.eq(one({ after = "22:00", before = "6am" }), "bad_time@if.before")
    t.eq(one({ any = { { state = "a", value = 1 }, { weird = true } } }), "bad_condition@if.any[2]")
    t.eq(one({ ["not"] = { after = "22:00" } }), "")
    t.eq(one({ all = { { fact = "payload.x", op = "<", value = 3 }, { days = { "sat", "sun" } } } }), "")
  end)

  t.test("templates must name a known root; params must be a table; rules must be data", function()
    local rule = { id = "r", when = { { on = "schedule", every = 60 } },
      ["then"] = { { action = "notify", params = { text = "{{fact.topic}} {{secret.key}}" } } } }
    t.eq(codes(Format.validate(rule)), "bad_template@then[1].params.text")
    rule["then"][1].params = { "a", "b" }
    t.eq(codes(Format.validate(rule)), "bad_action@then[1].params")
    rule["then"][1].params = { run = function() end }
    t.eq(codes(Format.validate(rule)), "not_data@")
  end)

  t.test("a rule set: duplicate ids are reported", function()
    local problems = Rules.validate({ Fixture.door_rule(), Fixture.door_rule() })
    t.eq(codes(problems), "duplicate_id@id")
  end)

  t.test("normalize: lists, aliases, defaults left out", function()
    local rule = Format.normalize({ id = "r", when = { on = "schedule", at = "07:00" },
      conditions = { { state = "mode", value = "home" }, { after = "06:00" } },
      actions = { action = "notify", params = {} }, cooldown = 0,
    })
    t.eq(rule.enabled, true)
    t.eq(#rule.when, 1)
    t.eq(rule.when[1].at, "07:00")
    t.eq(rule["if"].all[1].op, "==")
    t.eq(rule["if"].all[2].after, "06:00")
    t.eq(rule["then"][1].action, "notify")
    t.eq(rule["then"][1].params, nil)
    t.eq(rule.cooldown, nil)
    t.eq(rule.conditions, nil)
    t.eq(rule.actions, nil)
  end)

  t.test("describe: one line per rule, then the problems", function()
    local text = Rules.describe({ Fixture.door_rule(), { id = "bad", when = {}, ["then"] = { { action = "notify" } } } },
      { actions = Fixture.ACTIONS })
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    t.eq(lines[1], "2 rules")
    t.eq(lines[2], '1. door_night "Door at night" [on, cooldown 60 s]: when fact mqtt home/door/front payload == "open"'
      .. ' if time 22:00-06:00 then ui.show_camera {camera=3}; mqtt.publish {payload="ON", topic="home/hall/light/set"};'
      .. ' notify {text="Door {{fact.topic}} opened at {{time}}"}')
    t.eq(lines[3], "2. bad [on]: when  then notify")
    t.eq(lines[4], "problems:")
    t.eq(lines[5], "  missing_field: bad when: a rule needs at least one trigger in when")
  end)

  t.test("trigger and condition text", function()
    t.eq(Format.trigger_text({ on = "schedule", every = "5 min" }), "every 5 min")
    t.eq(Format.trigger_text({ on = "schedule", every = 300 }), "every 300 s")
    t.eq(Format.trigger_text({ on = "schedule", at = "07:30", days = { "mon", "fri" } }), "at 07:30 on mon,fri")
    t.eq(Format.trigger_text({ on = "threshold", value = "temp", above = 30, hysteresis = 2 }),
      "state.temp rises above 30 (re-arms at 28)")
    t.eq(Format.trigger_text({ on = "threshold", type = "mqtt", topic = "home/temp", below = 5 }),
      "fact mqtt home/temp .payload falls below 5")
    t.eq(Format.trigger_text({ on = "change", value = "door", from = "closed", to = "open" }),
      'state.door changes from "closed" to "open"')
    t.eq(Format.condition_text({ any = { { ["not"] = { state = "mode", op = "==", value = "away" } }, { before = "06:00", days = { "sat" } } } }),
      'any(not(state.mode == "away"), time 00:00-06:00 on sat)')
  end)
end
