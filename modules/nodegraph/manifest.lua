-- Machine-readable index of modules.nodegraph, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.nodegraph.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "ui" (draws through the ai-wright backend; no love.*)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "nodegraph"

Manifest.modules = {
  {
    name = "nodegraph", path = "modules/nodegraph/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the pieces, and shortcuts (build, describe, install, view, pan, zoom_at, fit).",
    entry = "NodeGraph.Types / Graph / Edits / Layout / Build / View; NodeGraph.build(spec); describe(g, types); view(ui, o)",
    dependencies = { "none" }, tests = "modules/nodegraph/tests/build_suite.lua",
  },
  {
    name = "nodegraph.types", path = "modules/nodegraph/types.lua", kind = "pure", deterministic = true,
    summary = "Node types and port kinds as data (content files): ports, params with defaults, categories, compatibility, card size.",
    entry = "Types.new{acyclic, kinds, types}; add(id, def); kind(name, def); load_dir(dir, fs); load_kinds(dir, fs); get; port; compatible; defaults; size; categories",
    dependencies = { "core.content" }, tests = "modules/nodegraph/tests/graph_suite.lua",
  },
  {
    name = "nodegraph.graph", path = "modules/nodegraph/graph.lua", kind = "pure", deterministic = true,
    summary = "The graph model as a JSON-safe table: validation, lookups, upstream/downstream, topological order, serialize/migrate, text diff.",
    entry = "Graph.new(); validate(g, types); node; wire; inputs; outputs; upstream; downstream; topo_order; serialize; deserialize(text, {migrations}); diff(a, b)",
    dependencies = { "core.json" }, tests = "modules/nodegraph/tests/graph_suite.lua",
  },
  {
    name = "nodegraph.edits", path = "modules/nodegraph/edits.lua", kind = "pure", deterministic = true,
    summary = "Every graph edit as a validated command (add, remove, move, connect, disconnect, set_param, rename, tidy, patch), undoable via history.",
    entry = "Edits.install{commands, history?, types, graph, prefix?}; Edits.check_wire(g, types, from, to)",
    dependencies = { "core.commands", "core.history", "nodegraph.graph", "nodegraph.layout" }, tests = "modules/nodegraph/tests/edits_suite.lua",
  },
  {
    name = "nodegraph.layout", path = "modules/nodegraph/layout.lua", kind = "pure", deterministic = true,
    summary = "Layered (Sugiyama-style) auto layout: cycle breaking, longest-path ranks, barycentre ordering, non-overlapping coordinates.",
    entry = "Layout.layered(g, types, {ids, origin, gap_x, gap_y, sweeps}) -> {positions, crossings, layers}; crossings(g, types, positions); overlap",
    dependencies = { "nodegraph.graph", "nodegraph.types" }, tests = "modules/nodegraph/tests/layout_suite.lua",
  },
  {
    name = "nodegraph.build", path = "modules/nodegraph/build.lua", kind = "pure", deterministic = true,
    summary = "An agent's half: build a validated, laid-out graph from nodes and \"a.out -> b.in\" wires; describe a graph as text.",
    entry = "Build.build{types, nodes, wires, layout} -> graph, problems|nil; Build.describe(g, types, {positions}); Build.parse_wire(s)",
    dependencies = { "nodegraph.graph", "nodegraph.layout", "nodegraph.edits" }, tests = "modules/nodegraph/tests/build_suite.lua",
  },
  {
    name = "nodegraph.view", path = "modules/nodegraph/view.lua", kind = "ui", deterministic = true,
    summary = "The editor widget: pan/zoom canvas, cards, bezier wires, select, marquee, drag-move, drag-connect, delete, add menu, rename; id'd zones.",
    entry = "View.draw(ui, {id, rect, graph, types, commands, state, prefix}); View.pan(state, dx, dy); zoom_at(state, sx, sy, f); fit; select; selected; new_state",
    dependencies = { "core.camera", "core.marquee", "core.menu", "core.field", "nodegraph.graph" }, tests = "modules/nodegraph/tests/view_suite.lua",
  },
}

return Manifest
