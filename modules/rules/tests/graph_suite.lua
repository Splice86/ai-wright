-- Rules as node graphs: the node types load, rule -> graph -> rule is the identity on
-- canonical rules, graphs survive JSON, edits in the graph become rule changes, and broken
-- graphs are reported. Runs on a worker thread.
local json = require("modules.core.json")
local NodeGraph = require("modules.nodegraph")
local Rules = require("modules.rules")
local RulesGraph = require("modules.rules.graph")
local Fixture = require("modules.rules.tests.fixture")

local function every_kind()
  return Rules.normalize({
    id = "everything", name = "Every kind", description = "one of each", enabled = false, cooldown = 30, debounce = 2,
    when = {
      { on = "fact", type = "mqtt", topic = "home/+/door", match = { payload = "open", ["payload.level"] = { op = ">", value = 3 } } },
      { on = "schedule", at = "07:30", days = { "mon", "fri" } },
      { on = "schedule", every = "5 min" },
      { on = "schedule", every = 90 },
      { on = "threshold", value = "room.temp", above = 30, hysteresis = 2 },
      { on = "threshold", type = "mqtt", topic = "home/temp", field = "payload.c", below = 5 },
      { on = "change", value = "door", from = "closed", to = "open" },
      { on = "change", type = "zigbee", match = { device = "lamp" }, to = "3" },
    },
    ["if"] = { all = {
      { after = "22:00", before = "06:00", days = { "sat", "sun" } },
      { any = { { state = "mode", op = "==", value = "away" }, { ["not"] = { fact = "payload.quiet", op = "==", value = true } } } },
      { state = "temp", op = "between", value = { 18, 24 } },
      { state = "who", op = "in", value = { "ann", "bob" } },
      { fact = "topic", op = "exists" },
      { state = "count", op = ">=", value = 2 },
      { state = "label", op = "==", value = "" },
    } },
    ["then"] = {
      { action = "ui.show_camera", params = { camera = 3 } },
      { action = "mqtt.publish", params = { topic = "home/hall/light/set", payload = "ON", qos = 1, retain = false } },
      { action = "notify", params = { text = "Door {{fact.topic}} at {{time}}", tags = { "door", "night" } } },
      { action = "notify" },
    },
  })
end

return function(t)
  t.test("the rule node types load from their data files", function()
    local types = RulesGraph.types()
    t.eq(#types:errors(), 0)
    t.eq(#types:ids(), 14)
    t.ok(types:compatible("trigger", "trigger"))
    t.ok(not types:compatible("bool", "trigger"))
  end)

  t.test("the door rule: rule -> graph -> rule is identical", function()
    local rule = Fixture.door_rule()
    local graph, problems = Rules.to_graph(rule)
    t.eq(problems, nil)
    t.eq(#graph.nodes, 6)
    t.eq(#graph.wires, 5)
    local back, back_problems = Rules.from_graph(graph, nil, { actions = Fixture.ACTIONS })
    t.eq(back_problems, nil)
    t.eq(json.encode(back), json.encode(rule))
  end)

  t.test("every trigger, condition and value kind survives the round trip", function()
    local rule = every_kind()
    t.eq(#Rules.validate({ rule }), 0)
    local types = Rules.types()
    local graph, problems = Rules.to_graph(rule, types)
    t.eq(problems and require("modules.rules.format").format_problems(problems), nil)
    local back, back_problems = Rules.from_graph(graph, types)
    t.eq(back_problems and require("modules.rules.format").format_problems(back_problems), nil)
    t.eq(json.encode(back), json.encode(rule))
  end)

  t.test("the graph is ordinary nodegraph data: JSON, validation, describe, layout", function()
    local types = Rules.types()
    local graph = Rules.to_graph(Fixture.door_rule(), types)
    t.eq(#NodeGraph.Graph.validate(graph, types), 0)
    t.eq(NodeGraph.Layout.overlap(graph, types), nil)
    local text = NodeGraph.Graph.serialize(graph)
    local loaded = assert(NodeGraph.Graph.deserialize(text))
    t.eq(json.encode(Rules.from_graph(loaded, types)), json.encode(Fixture.door_rule()))
    local described = NodeGraph.describe(graph, types)
    t.contains(described, '[trigger_fact] "When a fact arrives" | {match="{\\"payload\\":\\"open\\"}", topic="home/door/front", type="mqtt"} | out: fire->rule.when')
    t.contains(described, '[time] "Time of day" | {after="22:00", before="06:00", days=""} | out: ok->rule.if')
    t.contains(described, 'then2 [action] "mqtt.publish"')
    -- triggers and conditions sit left of the rule, actions right of it, in chain order.
    local by = NodeGraph.Graph.index(graph)
    t.ok(by.when1.x < by.rule.x and by.if1.x < by.rule.x)
    t.ok(by.rule.x < by.then1.x and by.then1.x < by.then2.x and by.then2.x < by.then3.x)
  end)

  t.test("an edit in the editor (a command) is a change to the rule", function()
    local types = Rules.types()
    local Commands = require("modules.core.commands")
    local program = { graph = Rules.to_graph(Fixture.door_rule(), types) }
    local commands = Commands.new({ state = program })
    NodeGraph.install({ commands = commands, types = types, graph = function(state) return state.graph end })
    t.ok(commands:dispatch("nodegraph.set_param", { node = "rule", name = "cooldown", value = 120 }))
    t.ok(commands:dispatch("nodegraph.set_param", { node = "if1", name = "after", value = "23:00" }))
    -- insert a log action between the camera and the light, rewiring the chain
    local id = commands:dispatch("nodegraph.add_node", { type = "action", x = 0, y = 0,
      params = { action = "notify", params = '{"text":"door"}' } })
    local wire
    for _, w in ipairs(program.graph.wires) do if w.from.node == "then1" then wire = w.id end end
    t.ok(commands:dispatch("nodegraph.disconnect", { id = wire }))
    t.ok(commands:dispatch("nodegraph.connect", { from = { node = "then1", port = "next" }, to = { node = id, port = "run" } }))
    t.ok(commands:dispatch("nodegraph.connect", { from = { node = id, port = "next" }, to = { node = "then2", port = "run" } }))
    local rule, problems = Rules.from_graph(program.graph, types)
    t.eq(problems, nil)
    t.eq(rule.cooldown, 120)
    t.eq(rule["if"].after, "23:00")
    local names = {}
    for _, action in ipairs(rule["then"]) do names[#names + 1] = action.action end
    t.eq(table.concat(names, ","), "ui.show_camera,notify,mqtt.publish,notify")
    t.eq(rule["then"][2].params.text, "door")
  end)

  t.test("param text: values read as JSON when they can, quoted when they would mislead", function()
    t.eq(RulesGraph.write_value("away"), "away")
    t.eq(RulesGraph.write_value("3"), '"3"')
    t.eq(RulesGraph.write_value(""), '""')
    t.eq(RulesGraph.write_value(3), "3")
    t.eq(RulesGraph.write_value(true), "true")
    t.eq(RulesGraph.read_value("away"), "away")
    t.eq(RulesGraph.read_value("3"), 3)
    t.eq(RulesGraph.read_value('"3"'), "3")
    t.eq(RulesGraph.read_value(""), nil)
    t.eq(RulesGraph.read_value("[1,2]")[2], 2)
  end)

  t.test("broken graphs: no rule node, an unused node, bad JSON, a wrong node", function()
    local types = Rules.types()
    local _, problems = Rules.from_graph(NodeGraph.Graph.new(), types)
    t.eq(problems[1].code, "rule_node")
    local graph = Rules.to_graph(Fixture.door_rule(), types)
    graph.nodes[#graph.nodes + 1] = { id = "stray", type = "compare", x = 0, y = 900, params = {} }
    NodeGraph.Graph.node(graph, "when1").params.match = "{not json"
    NodeGraph.Graph.node(graph, "then1").params.action = "shutdown"
    local rule, more = Rules.from_graph(graph, types, { actions = Fixture.ACTIONS })
    t.ok(rule)
    local codes = {}
    for _, p in ipairs(more) do codes[#codes + 1] = p.code end
    t.eq(table.concat(codes, " "), "bad_param unused_node unknown_action")
    local loose = Rules.to_graph(Fixture.door_rule(), types)
    NodeGraph.Graph.node(loose, "rule").params.id = ""
    local _, why = Rules.from_graph(loose, types)
    t.eq(why[1].code, "missing_field")
  end)

  t.test("an invalid rule still makes a graph, with its problems", function()
    local graph, problems = Rules.to_graph({ id = "half", when = { { on = "schedule", at = "25:00" } }, ["then"] = {} })
    t.ok(graph and #graph.nodes == 2)
    t.eq(problems[1].code, "bad_time")
  end)
end
