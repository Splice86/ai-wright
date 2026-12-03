-- End to end: "when a door opens after 22:00, show camera 3 and turn on the hall
-- light", fed with synthetic MQTT messages over two nights. Runs on a worker thread.
local Rules = require("modules.rules")
local Fixture = require("modules.rules.tests.fixture")

local at, mqtt = Fixture.at, Fixture.mqtt

return function(t)
  t.test("the door rule over two nights", function()
    local program = Fixture.setup({ now = at("20:00") })
    local count, problems = program.engine:load({ Fixture.door_rule() })
    t.eq(count, 1)
    t.eq(#problems, 0)
    local function door(payload, clock, days, topic)
      return program.engine:feed(mqtt(topic or "home/door/front", payload, at(clock, days)))
    end
    t.eq(#door("open", "21:00"), 0, "before 22:00")
    t.eq(program.camera, nil)
    local fires = door("open", "22:30")
    t.eq(#fires, 1)
    t.eq(program.camera, 3)
    t.eq(program.outbox[1], "home/hall/light/set=ON")
    t.eq(program.notes[1], "Door home/door/front opened at 22:30")
    t.eq(#door("closed", "22:30:10"), 0, "closing is not opening")
    t.eq(#door("open", "22:30:30"), 0, "inside the cooldown")
    t.eq(#door("open", "22:45", 0, "home/door/back"), 0, "another door")
    t.eq(#door("open", "05:59", 1), 1, "after midnight, still night")
    t.eq(#door("open", "06:00", 1), 0, "morning")
    t.eq(#door("open", "23:59:59", 1), 1, "the next night")
    t.eq(#program.outbox, 3)
    t.eq(program.notes[3], "Door home/door/front opened at 23:59")
    -- the commands are what a replay, the dev panel or a test sees
    local names = {}
    for _, record in ipairs(program.commands:history()) do names[#names + 1] = record.name end
    t.eq(#names, 9)
    t.eq(names[1] .. "," .. names[2] .. "," .. names[3], "ui.show_camera,mqtt.publish,notify")
    local text = program.engine:explain("door_night")
    t.contains(text, "fired 3 times, last at 23:59:59")
    t.contains(text, "06:00:00 fact mqtt home/door/front \"open\": when 1 matched; condition false: time 06:00 is not in 22:00-06:00")
  end)

  t.test("the same rule as a JSON payload from a device: payload.state", function()
    local program = Fixture.setup()
    local rule = Fixture.door_rule()
    rule.when[1].match = { ["payload.state"] = "open" }
    program.engine:load({ rule })
    t.eq(#program.engine:feed(mqtt("home/door/front", '{"state":"open","battery":80}', at("23:00"))), 1)
    t.eq(#program.engine:feed(mqtt("home/door/front", '{"state":"closed"}', at("23:05"))), 0)
  end)

  t.test("the door rule as a graph, edited, then run", function()
    local graph = Rules.to_graph(Fixture.door_rule())
    require("modules.nodegraph").Graph.node(graph, "if1").params.after = "21:00"
    local rule = assert(Rules.from_graph(graph))
    local program = Fixture.setup()
    program.engine:load({ rule })
    t.eq(#program.engine:feed(mqtt("home/door/front", "open", at("21:30"))), 1)
  end)
end
