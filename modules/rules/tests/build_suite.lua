-- The compact builder: rules from short text, parse problems, and the entry point.
-- Runs on a worker thread.
local json = require("modules.core.json")
local Rules = require("modules.rules")
local Build = require("modules.rules.build")
local Fixture = require("modules.rules.tests.fixture")

return function(t)
  t.test("the door rule from four lines is the hand-written one", function()
    local rule, problems = Rules.build({
      id = "door_night", name = "Door at night", cooldown = 60,
      when = "fact mqtt home/door/front payload=open",
      ["if"] = "after 22:00 before 06:00",
      ["then"] = { "ui.show_camera camera=3", "mqtt.publish topic=home/hall/light/set payload=ON",
        'notify text="Door {{fact.topic}} opened at {{time}}"' },
    }, { actions = Fixture.ACTIONS })
    t.eq(problems, nil)
    t.eq(json.encode(rule), json.encode(Fixture.door_rule()))
  end)

  t.test("triggers from text", function()
    local function one(text) return json.encode((assert(Build.trigger(text)))) end
    t.eq(one("every 5 min"), '{"every":"5 min","on":"schedule"}')
    t.eq(one("every 300"), '{"every":300,"on":"schedule"}')
    t.eq(one("every day 22:00"), '{"at":"22:00","on":"schedule"}')
    t.eq(one("every day at 22:00"), '{"at":"22:00","on":"schedule"}')
    t.eq(one("at 07:30 on mon,fri"), '{"at":"07:30","days":["mon","fri"],"on":"schedule"}')
    t.eq(one("every weekend 09:00"), '{"at":"09:00","days":["sat","sun"],"on":"schedule"}')
    t.eq(one("fact zigbee payload.contact=false payload.battery<20"),
      '{"match":{"payload.battery":{"op":"<","value":20},"payload.contact":false},"on":"fact","type":"zigbee"}')
    t.eq(one("threshold state.room.temp above 30 hysteresis 2"), '{"above":30,"hysteresis":2,"on":"threshold","value":"room.temp"}')
    t.eq(one("change state.door from closed to open"), '{"from":"closed","on":"change","to":"open","value":"door"}')
  end)

  t.test("conditions and actions from text", function()
    local function cond(text) return json.encode((assert(Build.condition(text)))) end
    t.eq(cond("between 22:00 and 06:00 on weekdays"), '{"after":"22:00","before":"06:00","days":["mon","tue","wed","thu","fri"]}')
    t.eq(cond("state.mode == away"), '{"op":"==","state":"mode","value":"away"}')
    t.eq(cond("fact.payload.battery < 20"), '{"fact":"payload.battery","op":"<","value":20}')
    t.eq(cond("state.temp between [18,24]"), '{"op":"between","state":"temp","value":[18,24]}')
    t.eq(cond("state.who in [\"ann\",\"bob\"]"), '{"op":"in","state":"who","value":["ann","bob"]}')
    t.eq(cond("state.alarm exists"), '{"op":"exists","state":"alarm"}')
    local action = assert(Build.action('notify text="hello there" level=2 loud=true'))
    t.eq(json.encode(action), '{"action":"notify","params":{"level":2,"loud":true,"text":"hello there"}}')
  end)

  t.test("bad text is a problem with its path; the rest is kept", function()
    local rule, problems = Rules.build({ id = "r", when = { "every day 22:00", "sometimes" },
      ["if"] = { "state.mode is away", "after 22:00" }, ["then"] = { "notify text=hi", "shutdown now" } },
      { actions = Fixture.ACTIONS })
    local codes = {}
    for _, p in ipairs(problems) do codes[#codes + 1] = p.code .. "@" .. p.path end
    t.eq(table.concat(codes, " "), "bad_text@when[2] bad_text@if[1] bad_text@then[2]")
    t.contains(problems[1].message, "a trigger starts with fact, at, every, threshold or change")
    t.eq(#rule.when, 1)
    t.eq(rule["if"].after, "22:00")
    t.eq(#rule["then"], 1)
    local _, more = Rules.build({ id = "r", when = "every 5 min", ["then"] = "shutdown" }, { actions = Fixture.ACTIONS })
    t.eq(more[1].code, "unknown_action")
  end)

  t.test("a built rule loads and runs, and its graph round-trips", function()
    local rule = assert(Rules.build({ id = "morning", when = "every weekday 07:00", ["then"] = 'notify text="Good morning, {{day}}"' }))
    local program = Fixture.setup({ now = Fixture.at("06:00") })
    t.eq(program.engine:load({ rule }), 1)
    program.engine:tick(Fixture.at("07:00"))
    t.eq(program.notes[1], "Good morning, fri")
    t.eq(json.encode(Rules.from_graph(Rules.to_graph(rule))), json.encode(rule))
  end)

  t.test("the entry point is lazy and has every piece", function()
    for _, name in ipairs({ "Format", "Eval", "Engine", "Graph", "Build", "new", "validate", "normalize",
      "describe", "to_graph", "from_graph", "types", "build",
      "Flow", "Actions", "Runner", "Display", "Library", "Setup", "flows" }) do
      t.ok(Rules[name] ~= nil, name)
    end
    t.eq(Rules.nothing, nil)
    local Manifest = require("modules.rules.manifest")
    t.eq(#Manifest.modules, 13)
  end)
end
