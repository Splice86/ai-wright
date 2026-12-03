-- The agent's half: building a graph from a short description (ports inferred, problems
-- reported, layout applied), describing a graph as text, and the package's entry point.
-- Runs on a worker thread.
local NodeGraph = require("modules.nodegraph")
local Graph = require("modules.nodegraph.graph")
local Layout = require("modules.nodegraph.layout")
local Fixture = require("modules.nodegraph.tests.fixture")

return function(t)
  t.test("build: a validated, laid-out graph from nodes and wire strings", function()
    local types = Fixture.types()
    local graph, problems = NodeGraph.build(Fixture.workflow_spec(types))
    t.eq(problems, nil)
    t.eq(#graph.nodes, 12)
    t.eq(#graph.wires, 14)
    t.eq(#Graph.validate(graph, types), 0)
    t.eq(Layout.overlap(graph, types), nil)
    -- "hourly -> fetch" picked the flow ports; "merge -> cheap" the rows ones.
    local first = Graph.wire(graph, "w1") or graph.wires[1]
    t.eq(Graph.wire_text(first), "hourly.tick -> fetch.go")
    local found = false
    for _, wire in ipairs(graph.wires) do
      if Graph.wire_text(wire) == "merge.rows -> cheap.rows" then found = true end
    end
    t.ok(found)
  end)

  t.test("build: port inference prefers a free, same-kind input", function()
    local types = Fixture.types()
    local graph, problems = NodeGraph.build({ types = types,
      nodes = { { id = "p1", type = "parse_json" }, { id = "p2", type = "parse_json" }, { id = "m", type = "merge" },
        { id = "c", type = "count" }, { id = "n", type = "notify" } },
      wires = { "p1 -> m", "p2 -> m", "m -> c", "c -> n" } })
    t.eq(problems, nil)
    local text = {}
    for _, wire in ipairs(graph.wires) do text[#text + 1] = Graph.wire_text(wire) end
    t.eq(table.concat(text, "; "),
      "p1.rows -> m.a; p2.rows -> m.b; m.rows -> c.rows; c.n -> n.message")
  end)

  t.test("build: problems are listed and the sound part is kept", function()
    local types = Fixture.types()
    local graph, problems = NodeGraph.build({ types = types,
      nodes = { { id = "a", type = "parse_json" }, { id = "b", type = "count" }, { id = "c", type = "ghost" },
        { id = "a", type = "log" } },
      wires = { "a -> b", "b.n -> a.text", "a.rows -> nowhere.in", "nonsense", "b -> a" } })
    t.ok(problems and #problems >= 5)
    local codes = {}
    for _, p in ipairs(problems) do codes[p.code] = (codes[p.code] or 0) + 1 end
    t.ok(codes.unknown_type and codes.duplicate_id and codes.bad_wire)
    t.eq(#graph.nodes, 2)
    t.eq(#graph.wires, 1)
  end)

  t.test("build: given positions are kept; a map of nodes is accepted", function()
    local types = Fixture.types()
    local graph = NodeGraph.build({ types = types, nodes = {
      a = { type = "parse_json", x = 500, y = 70 }, b = { type = "count" } }, wires = { "a -> b" } })
    local a, b = Graph.node(graph, "a"), Graph.node(graph, "b")
    t.eq(a.x, 500)
    t.eq(a.y, 70)
    t.ok(b.x > a.x, "the unplaced node goes right of its upstream")
  end)

  t.test("describe: nodes in dependency order with params and connections", function()
    local types = Fixture.types()
    local text = NodeGraph.describe(Fixture.workflow(types), types)
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    t.eq(lines[1], "12 nodes, 14 wires")
    t.eq(lines[2], '1. hourly [schedule] "Every hour" | {every=3600} | out: tick->fetch.go')
    t.contains(text, '[parse_json] "Parse JSON" | in: text<-fetch.body | out: rows->merge.a')
    t.contains(text, 'in: go<-branch.yes, message<-count.n')
    local order = {}
    for _, line in ipairs(lines) do
      local id = line:match("^%d+%. (%S+)")
      if id then order[id] = #order + 1; order[#order + 1] = id end
    end
    t.ok(order.fetch < order.parse and order.count < order.branch and order.branch < order.notify)
    local broken = Fixture.workflow(types)
    broken.wires[1].to.port = "nope"
    t.contains(NodeGraph.describe(broken, types), "problems:")
  end)

  t.test("the entry point and the manifest name every piece", function()
    for _, name in ipairs({ "Types", "Graph", "Edits", "Layout", "Build", "View" }) do
      t.ok(type(NodeGraph[name]) == "table", name)
    end
    for _, name in ipairs({ "build", "describe", "install", "view", "pan", "zoom_at", "fit", "new_state" }) do
      t.ok(type(NodeGraph[name]) == "function", name)
    end
    t.eq(NodeGraph.nothing, nil)
    local Manifest = require("modules.nodegraph.manifest")
    for _, module in ipairs(Manifest.modules) do
      local name = module.path:gsub("%.lua$", ""):gsub("/init$", ""):gsub("/", ".")
      t.ok(pcall(require, name), name)
    end
  end)
end
