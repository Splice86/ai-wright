-- Flows as node graphs: "button -> snapshot -> ask -> notify" as boxes and wires, back to the
-- same flow; parallel groups, conditions, on_error; data wires from the templates; edits.
local json = require("modules.core.json")
local NodeGraph = require("modules.nodegraph")
local Rules = require("modules.rules")

local site = require("modules.rules.examples.site_check")

local function everything()
  return Rules.normalize({
    id = "every_step", name = "Every step kind", concurrency = "queue", timeout = 30, cooldown = 5,
    when = { { on = "fact", type = "ui", match = { action = "press", id = "go" } }, { on = "schedule", at = "07:00" } },
    ["if"] = { state = "mode", op = "==", value = "home" },
    steps = {
      { id = "both", parallel = {
        { id = "a", ["do"] = "camera.snapshot", with = { camera = "front" } },
        { id = "b", ["do"] = "camera.snapshot", with = { camera = "back" }, timeout = 5 },
      } },
      { id = "ask", ["do"] = "llm.ask", with = { prompt = "Any people?", images = { "{{steps.a.image}}", "{{steps.b.image}}" }, json = true } },
      { id = "yes", ["do"] = "ui.notify", ["if"] = { step = "ask.data.people", op = "==", value = true }, with = { text = "People!" }, continue = true },
      { id = "done", ["do"] = "log", with = { text = "{{steps.ask.text}}" } },
    },
    on_error = { { id = "oops", ["do"] = "ui.notify", with = { text = "{{error.message}}" } } },
  })
end

local function find(graph, id)
  for _, node in ipairs(graph.nodes) do if node.id == id then return node end end
end

local function wire_texts(graph)
  local out = {}
  for _, w in ipairs(graph.wires) do out[#out + 1] = w.from.node .. "." .. w.from.port .. "->" .. w.to.node .. "." .. w.to.port end
  return table.concat(out, " ")
end

return function(t)
  t.test("the site flow as boxes and wires, and back", function()
    local flow = Rules.normalize(site)
    local graph, problems = Rules.to_graph(flow)
    t.eq(problems, nil)
    t.eq(find(graph, "rule").type, "flow")
    t.eq(find(graph, "step_ask").title, "ask: llm.ask")
    local wires = wire_texts(graph)
    t.contains(wires, "when1.fire->rule.when")
    t.contains(wires, "rule.steps->step_snap.run")
    t.contains(wires, "step_snap.next->step_ask.run")
    t.contains(wires, "step_ask.next->step_show.run")
    t.contains(wires, "step_snap.out->step_ask.in", "the picture's data wire")
    t.contains(wires, "step_ask.out->step_show.in")
    t.contains(wires, "rule.on_error->step_failed.run")
    local again, back = Rules.from_graph(graph)
    t.eq(back, nil)
    t.eq(json.encode(again), json.encode(flow))
  end)

  t.test("every step kind survives the round trip, and JSON", function()
    local flow = everything()
    local graph = Rules.to_graph(flow)
    t.eq(find(graph, "step_both").type, "parallel")
    t.contains(wire_texts(graph), "step_both.branches->step_a.run")
    t.contains(wire_texts(graph), "step_both.branches->step_b.run")
    t.contains(wire_texts(graph), "step_ask.out->step_yes.in", "a step condition reads ask")
    local text = NodeGraph.Graph.serialize(graph)
    local loaded = NodeGraph.Graph.deserialize(text)
    local again, problems = Rules.from_graph(loaded)
    t.eq(problems, nil)
    t.eq(json.encode(again), json.encode(flow))
  end)

  t.test("an edit in the graph is an edit to the flow", function()
    local graph = Rules.to_graph(Rules.normalize(site))
    local types = Rules.types()
    local Commands = require("modules.core.commands")
    local commands = Commands.new({ state = { graph = graph } })
    NodeGraph.install({ commands = commands, types = types, graph = function(state) return state.graph end })
    t.ok(commands:dispatch("nodegraph.set_param", { node = "step_ask", name = "do", value = "agent.ask" }))
    t.ok(commands:dispatch("nodegraph.set_param", { node = "step_snap", name = "with", value = '{"camera":"site","width":320}' }))
    local flow = Rules.from_graph(graph)
    t.eq(flow.steps[2]["do"], "agent.ask")
    t.eq(flow.steps[1].with.width, 320)
  end)

  t.test("a broken step graph is reported", function()
    local graph = Rules.to_graph(Rules.normalize(site))
    graph.nodes[#graph.nodes + 1] = { id = "loose", type = "step", x = 0, y = 0, params = { id = "loose", ["do"] = "log" } }
    for _, node in ipairs(graph.nodes) do
      if node.id == "step_snap" then node.params.with = "{not json" end
    end
    local _, problems = Rules.from_graph(graph)
    local codes = {}
    for _, p in ipairs(problems or {}) do codes[#codes + 1] = p.code end
    t.contains(table.concat(codes, ","), "bad_param")
    t.contains(table.concat(codes, ","), "unused_node")
  end)
end
