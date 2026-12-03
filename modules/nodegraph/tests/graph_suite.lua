-- The model: types as data files, validation, queries, topological order, JSON round trip,
-- migration and the text diff. Runs on a worker thread.
local Fs = require("modules.core.fs")
local Types = require("modules.nodegraph.types")
local Graph = require("modules.nodegraph.graph")
local Fixture = require("modules.nodegraph.tests.fixture")

local function has(problems, code)
  for _, p in ipairs(problems) do if p.code == code then return true end end
  return false
end

local function small(types)
  return Graph.new({ next_id = 10, nodes = {
    { id = "a", type = "schedule", x = 0, y = 0, params = { every = 60 } },
    { id = "b", type = "http_get", x = 200, y = 0, params = {} },
    { id = "c", type = "parse_json", x = 400, y = 0, params = {} },
    { id = "d", type = "log", x = 600, y = 0, params = {} },
  }, wires = {
    { id = "w1", from = { node = "a", port = "tick" }, to = { node = "b", port = "go" } },
    { id = "w2", from = { node = "b", port = "body" }, to = { node = "c", port = "text" } },
    { id = "w3", from = { node = "c", port = "rows" }, to = { node = "d", port = "value" } },
  } })
end

return function(t)
  t.test("types load from data files, with defaults, and bad files are reported", function()
    local types = Fixture.types()
    t.eq(#types:ids(), 12)
    local def = types:get("save_table")
    t.eq(def.category, "Output")
    t.eq(types:defaults("save_table").mode, "append", "a choice defaults to its first choice")
    t.eq(types:defaults("schedule", { every = 5 }).every, 5)
    t.ok(types:compatible("number", "text"), "text accepts number")
    t.ok(not types:compatible("text", "number"))
    t.ok(types:compatible("rows", "any") and types:compatible("any", "flow"))
    local w, h = types:size("filter")
    t.eq(w, Types.metrics.width)
    t.eq(h, Types.metrics.header + 3 * Types.metrics.row + Types.metrics.pad)

    local bad = Types.new()
    local fs = Fs.memory({
      ["t/ok.lua"] = "return { title = 'Ok', outputs = { { name = 'out', kind = 'flow' } } }",
      ["t/dup.lua"] = "return { inputs = { { name = 'x' }, { name = 'x' } } }",
      ["t/typo.lua"] = "return { titel = 'oops' }",
      ["t/fn.lua"] = "return { title = function() end }",
      ["t/param.lua"] = "return { params = { { name = 'n', type = 'number', default = 'one' } } }",
    })
    local count, errors = bad:load_dir("t", fs)
    t.eq(count, 1)
    local failed = {}
    for _, entry in ipairs(errors) do failed[entry.id] = true end
    t.ok(failed.dup and failed.typo and failed.fn and failed.param and not failed.ok)
    t.ok(bad:has("ok") and not bad:has("dup"))
  end)

  t.test("a sound graph validates; each kind of problem is named", function()
    local types = Fixture.types()
    local g = small(types)
    t.eq(#Graph.validate(g, types), 0, Graph.format_problems(Graph.validate(g, types)))

    local broken = Graph.copy(g)
    broken.nodes[2].type = "nope"
    t.ok(has(Graph.validate(broken, types), "unknown_type"))

    broken = Graph.copy(g)
    broken.wires[1].to.port = "missing"
    t.ok(has(Graph.validate(broken, types), "bad_port"))

    broken = Graph.copy(g)
    broken.wires[2].to = { node = "b", port = "go" }       -- text into flow
    t.ok(has(Graph.validate(broken, types), "kind_mismatch"))

    broken = Graph.copy(g)
    broken.nodes[4].id = "a"
    t.ok(has(Graph.validate(broken, types), "duplicate_id"))

    broken = Graph.copy(g)
    broken.wires[4] = { id = "w4", from = { node = "a", port = "tick" }, to = { node = "b", port = "go" } }
    local p = Graph.validate(broken, types)
    t.ok(has(p, "duplicate_wire") and has(p, "input_taken"))

    broken = Graph.copy(g)
    broken.nodes[1].params.typo = 1
    t.ok(has(Graph.validate(broken, types), "unknown_param"))

    broken = Graph.copy(g)
    broken.wires[1].from.node = "ghost"
    t.ok(has(Graph.validate(broken, types), "missing_node"))

    -- A cycle, refused only by an acyclic type set.
    local loop = Graph.new({ nodes = {
      { id = "x", type = "filter", x = 0, y = 0, params = {} },
      { id = "y", type = "filter", x = 0, y = 0, params = {} },
    }, wires = {
      { id = "w1", from = { node = "x", port = "kept" }, to = { node = "y", port = "rows" } },
      { id = "w2", from = { node = "y", port = "kept" }, to = { node = "x", port = "rows" } },
    } })
    t.ok(has(Graph.validate(loop, types), "cycle"))
    t.eq(#Graph.validate(loop, Fixture.types({ cyclic = true })), 0)
  end)

  t.test("queries: ports' wires, upstream, downstream, topological order", function()
    local g = small(Fixture.types())
    t.eq(#Graph.wires_of(g, "b"), 2)
    t.eq(Graph.inputs(g, "c")[1].id, "w2")
    t.eq(Graph.outputs(g, "b", "body")[1].id, "w2")
    t.eq(#Graph.outputs(g, "b", "done"), 0)
    t.eq(table.concat(Graph.upstream(g, "d"), ","), "c,b,a")
    t.eq(table.concat(Graph.downstream(g, "a"), ","), "b,c,d")
    t.ok(Graph.would_cycle(g, "d", "a") and not Graph.would_cycle(g, "a", "d"))
    -- Order by dependency, ties in graph order, whatever order the nodes are stored in.
    local shuffled = Graph.copy(g)
    shuffled.nodes = { g.nodes[4], g.nodes[2], g.nodes[1], g.nodes[3] }
    local order, cyclic = Graph.topo_order(shuffled)
    t.eq(table.concat(order, ","), "a,b,c,d")
    t.ok(not cyclic)
    shuffled.wires[4] = { id = "w9", from = { node = "d", port = "x" }, to = { node = "a", port = "y" } }
    order, cyclic = Graph.topo_order(shuffled)
    t.ok(cyclic)
    t.eq(#order, 4)
  end)

  t.test("serialize and deserialize round-trip, byte for byte", function()
    local g = Fixture.workflow()
    local text = Graph.serialize(g)
    local back = assert(Graph.deserialize(text))
    t.eq(Graph.diff(g, back), "")
    t.eq(Graph.serialize(back), text)
    t.eq(back.next_id, g.next_id)
    -- An empty params table survives as an object, and the wires as an array.
    local empty = Graph.new({ nodes = { { id = "p", type = "parse_json", x = 1, y = 2, params = {} } } })
    local again = Graph.serialize(assert(Graph.deserialize(Graph.serialize(empty))))
    t.contains(again, '"params":{}')
    t.contains(again, '"wires":[]')
    t.ok(not Graph.deserialize("{not json"))
  end)

  t.test("an old version migrates; a missing step or a future version is refused", function()
    local old = '{"version":0,"nodes":[{"id":"a","kind":"log","x":0,"y":0}],"links":[]}'
    local migrations = { [0] = function(g)
      for _, node in ipairs(g.nodes) do node.type, node.kind = node.kind, nil end
      g.wires, g.links = g.links, nil
      return g
    end }
    local g = assert(Graph.deserialize(old, { migrations = migrations }))
    t.eq(g.version, Graph.VERSION)
    t.eq(g.nodes[1].type, "log")
    t.eq(#Graph.validate(g, Fixture.types()), 0)
    local _, why = Graph.deserialize(old)
    t.contains(why, "no migration from graph version 0")
    _, why = Graph.deserialize('{"version":99,"nodes":[],"wires":[]}')
    t.contains(why, "newer")
  end)

  t.test("diff: stable, sorted lines for added, removed and changed things", function()
    local types = Fixture.types()
    local a = small(types)
    local b = Graph.copy(a)
    b.nodes[1].x = 10
    b.nodes[2].title = "Get"
    b.nodes[1].params.every = 30
    table.remove(b.nodes, 4)
    table.remove(b.wires, 3)
    b.nodes[#b.nodes + 1] = { id = "e", type = "count", x = 5, y = 6, params = {} }
    b.wires[#b.wires + 1] = { id = "w7", from = { node = "c", port = "rows" }, to = { node = "e", port = "rows" } }
    t.eq(Graph.diff(a, b), table.concat({
      "+ node e (count) at 5,6",
      "+ wire c.rows -> e.rows",
      "- node d (log)",
      "- wire c.rows -> d.value",
      "~ node a: every 60 -> 30",
      "~ node a: moved 0,0 -> 10,0",
      "~ node b: title nil -> \"Get\"",
    }, "\n"))
    t.eq(Graph.diff(a, a), "")
    t.ok(not Graph.diff(a, b, { positions = false }):find("moved", 1, true))
  end)
end
