-- The engine: each trigger type, conditions (time windows across midnight), hysteresis,
-- cooldown, debounce, enable/disable, actions as templated commands, order, the trace and
-- explain, reloads, and determinism over a replayed fact stream. Runs on a worker thread.
local json = require("modules.core.json")
local Events = require("modules.core.events")
local Eval = require("modules.rules.eval")
local Fixture = require("modules.rules.tests.fixture")

local at, mqtt, fired = Fixture.at, Fixture.mqtt, Fixture.fired

local function rule(id, when, cond, actions, extra)
  local r = { id = id, when = when, ["if"] = cond, ["then"] = actions or { { action = "notify", params = { text = id } } } }
  for key, value in pairs(extra or {}) do r[key] = value end
  return r
end

local function load(program, rules)
  local count, problems = program.engine:load(rules)
  assert(#problems == 0, problems[1] and problems[1].message)
  return count
end

return function(t)
  t.test("eval: paths through JSON payloads, topic patterns, loose comparisons", function()
    t.eq(Eval.get({ payload = '{"state":"open","n":[4,5]}' }, "payload.state"), "open")
    t.eq(Eval.get({ payload = '{"state":"open","n":[4,5]}' }, "payload.n.2"), 5)
    t.eq(Eval.get({ payload = "plain" }, "payload.state"), nil)
    t.ok(Eval.topic_match("home/+/door", "home/hall/door"))
    t.ok(not Eval.topic_match("home/+/door", "home/hall/x/door"))
    t.ok(Eval.topic_match("home/#", "home"))
    t.ok(Eval.topic_match("home/#", "home/a/b"))
    t.ok(not Eval.topic_match("home/door", "home/door/x"))
    t.ok(Eval.compare("31.5", ">", 30))
    t.ok(Eval.compare("1", "==", 1))
    t.ok(not Eval.compare(nil, "<", 3))
    t.ok(Eval.compare(20, "between", { 18, 24 }))
    t.ok(Eval.compare("b", "in", { "a", "b" }))
    t.ok(Eval.compare("door open", "contains", "open"))
    t.eq(Eval.parse_every("5 min"), 300)
    t.eq(Eval.parse_every("1.5 h"), 5400)
    t.eq(Eval.parse_clock("7:05"), 7 * 3600 + 5 * 60)
  end)

  t.test("fact trigger: type, topic pattern and field match", function()
    local program = Fixture.setup()
    load(program, { rule("door", { { on = "fact", type = "mqtt", topic = "home/+/door", match = { payload = "open" } } }),
      rule("level", { { on = "fact", type = "sensor", match = { ["payload.level"] = { op = ">=", value = 3 } } } }) })
    t.eq(fired(program.engine:feed(mqtt("home/hall/door", "open"))), "door:notify")
    t.eq(fired(program.engine:feed(mqtt("home/hall/door", "closed"))), "")
    t.eq(fired(program.engine:feed(mqtt("home/hall/window", "open"))), "")
    t.eq(fired(program.engine:feed({ type = "sensor", payload = '{"level":2}' })), "")
    t.eq(fired(program.engine:feed({ type = "sensor", payload = '{"level":4}' })), "level:notify")
    t.eq(fired(program.engine:feed({ type = "sensor", payload = { level = 3 } })), "level:notify")
  end)

  t.test("schedule at: once a day at the time, on the listed days, coalesced", function()
    local program = Fixture.setup({ now = at("21:00") })
    load(program, { rule("night", { { on = "schedule", at = "22:00" } }),
      rule("weekend", { { on = "schedule", at = "08:00", days = { "sat", "sun" } } }) })
    t.eq(fired(program.engine:tick(at("21:59:59"))), "")
    local fires = program.engine:tick(at("22:00"))
    t.eq(fired(fires), "night:notify")
    t.eq(fires[1].input, "tick 22:00:00")
    t.eq(fired(program.engine:tick(at("22:00:01"))), "")
    t.eq(fired(program.engine:tick(at("23:30"))), "")
    -- day 0 is a Friday: Saturday 08:00 fires, and a long gap fires once, not once per day.
    t.eq(fired(program.engine:tick(at("08:00", 1))), "weekend:notify")
    t.eq(fired(program.engine:tick(at("09:00", 4))), "night:notify, weekend:notify")
    t.eq(fired(program.engine:tick(at("21:00", 5))), "night:notify", "day 4 22:00 was due")
    t.eq(fired(program.engine:tick(at("21:59", 5))), "")
  end)

  t.test("schedule every: on each multiple of the interval", function()
    local program = Fixture.setup({ now = at("10:01") })
    load(program, { rule("five", { { on = "schedule", every = "5 min" } }) })
    t.eq(fired(program.engine:tick(at("10:04:59"))), "")
    t.eq(fired(program.engine:tick(at("10:05"))), "five:notify")
    t.eq(fired(program.engine:tick(at("10:06"))), "")
    t.eq(fired(program.engine:tick(at("10:10:30"))), "five:notify")
    t.eq(fired(program.engine:tick(at("10:40"))), "five:notify")
  end)

  t.test("threshold on a state value: fires on the crossing, re-arms past the hysteresis", function()
    local program = Fixture.setup()
    load(program, { rule("hot", { { on = "threshold", value = "room.temp", above = 30, hysteresis = 2 } }, nil,
      { { action = "notify", params = { text = "hot: {{value}}" } } }) })
    local seq = {}
    for _, v in ipairs({ 29, 31, 32, 29, 31, 28, 30, 30.5, 27 }) do
      seq[#seq + 1] = fired(program.engine:set("room.temp", v)) ~= "" and "F" or "."
    end
    -- 31 fires; 32 and 31 do not (still above or not re-armed at 29); 28 re-arms; 30.5 fires.
    t.eq(table.concat(seq), ".F.....F.")
    t.eq(program.notes[1], "hot: 31")
    t.eq(program.notes[2], "hot: 30.5")
  end)

  t.test("threshold below, on a field of matching facts", function()
    local program = Fixture.setup()
    load(program, { rule("cold", { { on = "threshold", type = "mqtt", topic = "home/temp", field = "payload", below = 5, hysteresis = 1 } }) })
    local seq = {}
    for _, v in ipairs({ "6", "4.5", "3", "5.5", "6", "4" }) do
      seq[#seq + 1] = fired(program.engine:feed(mqtt("home/temp", v))) ~= "" and "F" or "."
    end
    t.eq(table.concat(seq), ".F...F")
    t.eq(fired(program.engine:feed(mqtt("home/other", "1"))), "")
  end)

  t.test("change: a state value written by set or by the program, with from / to", function()
    local program = Fixture.setup({ state = { door = "closed" } })
    load(program, { rule("any", { { on = "change", value = "door" } }, nil,
        { { action = "notify", params = { text = "{{previous}} -> {{value}}" } } }),
      rule("opened", { { on = "change", value = "door", from = "closed", to = "open" } }) })
    t.eq(fired(program.engine:set("door", "closed")), "")
    t.eq(fired(program.engine:set("door", "open")), "any:notify, opened:notify")
    t.eq(program.notes[1], "closed -> open")
    t.eq(fired(program.engine:set("door", "ajar")), "any:notify")
    t.eq(fired(program.engine:set("door", "open")), "any:notify")
    program.state.door = "closed"                           -- the program wrote it directly: a tick sees it
    t.eq(fired(program.engine:tick()), "any:notify")
  end)

  t.test("change on facts: the first message counts as a change from nothing", function()
    local program = Fixture.setup()
    load(program, { rule("mode", { { on = "change", type = "mqtt", topic = "home/mode" } }) })
    t.eq(fired(program.engine:feed(mqtt("home/mode", "home"))), "mode:notify")
    t.eq(fired(program.engine:feed(mqtt("home/mode", "home"))), "")
    t.eq(fired(program.engine:feed(mqtt("home/mode", "away"))), "mode:notify")
  end)

  t.test("conditions: a time window across midnight, days, and/or/not, state and fact", function()
    local program = Fixture.setup({ state = { mode = "away" } })
    load(program, { rule("night", { { on = "fact", type = "ping" } }, { after = "22:00", before = "06:00" }),
      rule("weekend", { { on = "fact", type = "ping" } }, { days = { "sat", "sun" } }),
      rule("mixed", { { on = "fact", type = "ping" } }, { all = {
        { any = { { state = "mode", op = "==", value = "away" }, { fact = "level", op = ">", value = 5 } } },
        { ["not"] = { fact = "quiet", op = "==", value = true } } } }) })
    local function ping(clock, days, fact)
      fact = fact or {}
      fact.type = "ping"
      return fired(program.engine:feed(fact, at(clock, days)))
    end
    t.eq(ping("23:00"), "night:notify, mixed:notify")
    t.eq(ping("03:00", 1), "night:notify, weekend:notify, mixed:notify")
    t.eq(ping("06:00", 1), "weekend:notify, mixed:notify")
    t.eq(ping("12:00"), "mixed:notify")
    t.eq(ping("12:00", 0, { quiet = true }), "")
    program.state.mode = "home"
    t.eq(ping("12:00", 0), "")
    t.eq(ping("12:00", 0, { level = 7 }), "mixed:notify")
    t.eq(ping("21:59:59", 0, { level = 7 }), "mixed:notify")
  end)

  t.test("cooldown: no second fire until the cooldown has passed", function()
    local program = Fixture.setup()
    load(program, { rule("bell", { { on = "fact", type = "bell" } }, nil, nil, { cooldown = 30 }) })
    local seq = {}
    for _, s in ipairs({ 0, 10, 29, 30, 45, 61 }) do
      seq[#seq + 1] = fired(program.engine:feed({ type = "bell" }, at("12:00") + s)) ~= "" and "F" or "."
    end
    t.eq(table.concat(seq), "F..F.F")
    local trace = program.engine:trace("bell")
    t.eq(trace[2].result, "cooldown")
    t.eq(trace[2].detail, "cooldown, 20 s left")
  end)

  t.test("debounce: fires once, after the triggers have been quiet", function()
    local program = Fixture.setup()
    load(program, { rule("motion", { { on = "fact", type = "motion" } }, nil,
      { { action = "notify", params = { text = "motion in {{fact.room}}" } } }, { debounce = 5 }) })
    local t0 = at("12:00")
    t.eq(fired(program.engine:feed({ type = "motion", room = "hall" }, t0)), "")
    t.eq(fired(program.engine:feed({ type = "motion", room = "hall" }, t0 + 2)), "")
    t.eq(fired(program.engine:feed({ type = "motion", room = "room1" }, t0 + 4)), "")
    t.eq(fired(program.engine:tick(t0 + 8)), "")
    t.eq(fired(program.engine:tick(t0 + 9)), "motion:notify")
    t.eq(program.notes[1], "motion in room1")
    t.eq(fired(program.engine:tick(t0 + 20)), "")
  end)

  t.test("enable and disable", function()
    local program = Fixture.setup()
    load(program, { rule("bell", { { on = "fact", type = "bell" } }) })
    t.ok(program.engine:disable("bell"))
    t.eq(fired(program.engine:feed({ type = "bell" })), "")
    t.eq(program.engine:trace("bell")[1].result, "disabled")
    t.eq(program.engine:rule("bell").enabled, false)
    t.ok(program.engine:enable("bell"))
    t.eq(fired(program.engine:feed({ type = "bell" })), "bell:notify")
    t.ok(not program.engine:enable("ghost"))
    load(program, { rule("off", { { on = "fact", type = "bell" } }, nil, nil, { enabled = false }) })
    t.eq(fired(program.engine:feed({ type = "bell" })), "")
  end)

  t.test("actions are commands: templated params, source system, in rule then action order", function()
    local program = Fixture.setup({ state = { who = "Ann" } })
    load(program, {
      rule("a", { { on = "fact", type = "door" } }, nil, {
        { action = "ui.show_camera", params = { camera = "{{fact.camera}}" } },
        { action = "notify", params = { text = "{{state.who}}: {{fact.room}} at {{time}} ({{rule.id}}, {{day}})", missing = "[{{fact.nope}}]" } } }),
      rule("b", { { on = "fact", type = "door" } }, nil, { { action = "mqtt.publish", params = { topic = "log/{{fact.room}}", payload = "fact: {{fact}}" } } }),
    })
    local fires = program.engine:feed({ type = "door", room = "hall", camera = 3 }, at("22:15"))
    t.eq(fired(fires), "a:ui.show_camera, a:notify, b:mqtt.publish")
    t.eq(program.camera, 3)
    t.eq(fires[1].actions[1].params.camera, 3, "a whole placeholder keeps the number")
    t.eq(program.notes[1], "Ann: hall at 22:15 (a, fri)")
    t.eq(fires[1].actions[2].params.missing, "[]")
    t.eq(program.outbox[1], 'log/hall=fact: {"camera":3,"room":"hall","type":"door"}')
    local names = {}
    for _, record in ipairs(program.commands:history()) do names[#names + 1] = record.name .. "/" .. record.source end
    t.eq(table.concat(names, " "), "ui.show_camera/system notify/system mqtt.publish/system")
  end)

  t.test("a refused command is reported in the fire, the trace and an event", function()
    local bus = Events.new()
    local program = Fixture.setup({ events = bus })
    load(program, { rule("bad", { { on = "fact", type = "x" } }, nil, {
      { action = "ui.show_camera", params = { camera = "three" } }, { action = "notify", params = { text = "still runs" } } }) })
    local fires = program.engine:feed({ type = "x" })
    t.eq(fires[1].actions[1].ok, false)
    t.eq(fires[1].actions[1].error, "camera is a number")
    t.eq(fires[1].actions[2].ok, true)
    t.eq(program.engine:trace("bad")[1].result, "fired_with_errors")
    t.eq(bus.emitted.rule_action_failed, 1)
    t.eq(bus.emitted.rule_fired, 1)
  end)

  t.test("modes: none returns the actions only; enqueue queues them", function()
    local program = Fixture.setup({ mode = "none" })
    load(program, { rule("a", { { on = "fact", type = "x" } }) })
    local fires = program.engine:feed({ type = "x" })
    t.eq(fired(fires), "a:notify")
    t.eq(#program.commands:history(), 0)
    local queued = Fixture.setup({ mode = "enqueue" })
    load(queued, { rule("a", { { on = "fact", type = "x" } }) })
    queued.engine:feed({ type = "x" })
    t.eq(queued.commands:pending(), 1)
    queued.commands:drain()
    t.eq(queued.notes[1], "a")
  end)

  t.test("load: invalid rules are left out and explained; unchanged rules keep their runtime", function()
    local program = Fixture.setup()
    local count, problems = program.engine:load({ rule("bell", { { on = "fact", type = "bell" } }, nil, nil, { cooldown = 60 }),
      rule("bad", { { on = "fact", type = "x" } }, nil, { { action = "shutdown" } }) })
    t.eq(count, 1)
    t.eq(problems[1].code, "unknown_action")
    t.contains(program.engine:explain("bad"), "bad: not loaded, because:\n  unknown_action: bad then[1]: action shutdown is not on the allow-list")
    t.eq(program.engine:explain("ghost"), "ghost: no such rule")
    t.eq(fired(program.engine:feed({ type = "bell" })), "bell:notify")
    load(program, { rule("bell", { { on = "fact", type = "bell" } }, nil, nil, { cooldown = 60 }) })
    t.eq(fired(program.engine:feed({ type = "bell" })), "", "the cooldown survived the reload")
    load(program, { rule("bell", { { on = "fact", type = "bell" } }, nil, nil, { cooldown = 10 }) })
    t.eq(fired(program.engine:feed({ type = "bell" })), "bell:notify", "a changed rule starts fresh")
    t.ok(program.engine:put(rule("other", { { on = "fact", type = "bell" } })))
    t.eq(#program.engine:rules(), 2)
    t.ok(program.engine:remove("other"))
    t.eq(#program.engine:rules(), 1)
    local ok, why = program.engine:put({ id = "x" })
    t.eq(ok, nil)
    t.eq(why[1].code, "missing_field")
  end)

  t.test("explain: the rule, its fires, and why it did not fire", function()
    local program = Fixture.setup()
    load(program, { Fixture.door_rule() })
    program.engine:feed(mqtt("home/door/front", "open"), at("21:30"))
    program.engine:feed(mqtt("home/door/front", "open"), at("22:15"))
    program.engine:feed(mqtt("home/door/front", "open"), at("22:15:20"))
    program.engine:feed(mqtt("home/door/back", "open"), at("22:16"))
    local text = program.engine:explain("door_night")
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    t.eq(lines[1], 'door_night "Door at night" (enabled, cooldown 60 s)')
    t.eq(lines[2], '  when 1: fact mqtt home/door/front payload == "open"')
    t.eq(lines[3], "  if: time 22:00-06:00")
    t.eq(lines[4], "  then 1: ui.show_camera {camera=3}")
    t.eq(lines[7], "fired 1 time, last at 22:15:00")
    t.eq(lines[8], "recent:")
    t.eq(lines[9], '  21:30:00 fact mqtt home/door/front "open": when 1 matched; condition false: time 21:30 is not in 22:00-06:00')
    t.eq(lines[10], '  22:15:00 fact mqtt home/door/front "open": when 1 matched; fired: ui.show_camera ok; mqtt.publish ok; notify ok')
    t.eq(lines[11], '  22:15:20 fact mqtt home/door/front "open": when 1 matched; cooldown, 40 s left')
    t.eq(lines[12], 'last miss: 22:16:00 fact mqtt home/door/back "open": when 1: topic home/door/back does not match home/door/front')
    local fresh = Fixture.setup()
    load(fresh, { Fixture.door_rule() })
    t.contains(fresh.engine:explain("door_night"), "never fired\nno trigger has matched yet")
    t.contains(fresh.engine:describe(), "1 rule\n1. door_night")
  end)

  t.test("determinism: the same fact stream and clock give the same fires and commands", function()
    local function run()
      local program = Fixture.setup({ now = at("20:00"), state = { temp = 20 } })
      load(program, { Fixture.door_rule(),
        rule("hot", { { on = "threshold", value = "temp", above = 25, hysteresis = 1 } }),
        rule("tick", { { on = "schedule", every = "30 min" } }, { state = "temp", op = ">", value = 21 }),
        rule("motion", { { on = "fact", type = "motion" } }, nil, nil, { debounce = 30 }) })
      local out = {}
      local stream = {
        { "feed", mqtt("home/door/front", "open"), at("21:00") },
        { "set", "temp", 26, at("21:10") },
        { "tick", nil, at("21:30") },
        { "feed", { type = "motion" }, at("21:31") },
        { "feed", { type = "motion" }, at("21:40") },
        { "tick", nil, at("22:05") },
        { "feed", mqtt("home/door/front", "open"), at("22:30") },
        { "set", "temp", 24.5, at("22:31") },
        { "set", "temp", 25.5, at("22:32") },
        { "tick", nil, at("23:00") },
        { "feed", mqtt("home/door/front", "open"), at("23:30") },
      }
      for _, step in ipairs(stream) do
        program.now = step[#step]
        local fires
        if step[1] == "feed" then fires = program.engine:feed(step[2])
        elseif step[1] == "set" then fires = program.engine:set(step[2], step[3])
        else fires = program.engine:tick() end
        out[#out + 1] = fires
      end
      return json.encode(out), json.encode(program.commands:history()), program
    end
    local fires1, commands1, program = run()
    local fires2, commands2 = run()
    t.eq(fires1, fires2)
    t.eq(commands1, commands2)
    t.eq(#program.commands:history(), 11)
    t.eq(table.concat(program.notes, ","), "hot,tick,tick,motion,Door home/door/front opened at 22:30,tick,Door home/door/front opened at 23:30")
  end)
end
