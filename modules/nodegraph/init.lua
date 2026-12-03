-- modules.nodegraph: node graphs for workflows, pipelines and designs, as data an agent can
-- write and a person can edit. Optional, and a sibling of `modules/core`, not part of it.
--
--   local NodeGraph = require("modules.nodegraph")
--   local types = NodeGraph.Types.new({ acyclic = true })
--   types:load_kinds("modules/program/content/port_kinds", fs)
--   types:load_dir("modules/program/content/node_types", fs)
--   local graph = NodeGraph.build({ types = types, nodes = { ... }, wires = { "a -> b" } })
--   NodeGraph.install({ commands = commands, history = history, types = types,
--                       graph = function() return program.graph end })
--   NodeGraph.view(ui, { id = "ng", rect = r, graph = program.graph, types = types,
--                        commands = commands, state = program.view })
--   print(NodeGraph.describe(program.graph, types))
--
-- The pieces (see docs/NODEGRAPH.md):
--   NodeGraph.Types     pure: node types and port kinds as data
--   NodeGraph.Graph     pure: the model, validation, queries, topological order, JSON, diff
--   NodeGraph.Edits     pure: the edit commands, undoable through modules.core.history
--   NodeGraph.Layout    pure: layered auto layout
--   NodeGraph.Build     pure: build a graph from a description; describe one as text
--   NodeGraph.View      ui: the editor widget, and its pan / zoom / fit / select API
-- and shortcuts to the calls used most: NodeGraph.build, .describe, .install, .view, .pan,
-- .zoom_at, .fit, .new_state.
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state. There is no
-- evaluator: a graph is a description, and running one is a separate decision.
local NodeGraph = {}

local MODULES = {
  Types = "modules.nodegraph.types", Graph = "modules.nodegraph.graph",
  Edits = "modules.nodegraph.edits", Layout = "modules.nodegraph.layout",
  Build = "modules.nodegraph.build", View = "modules.nodegraph.view",
}
local SHORTCUTS = {
  build = { "Build", "build" }, describe = { "Build", "describe" },
  install = { "Edits", "install" }, view = { "View", "draw" }, pan = { "View", "pan" },
  zoom_at = { "View", "zoom_at" }, fit = { "View", "fit" }, new_state = { "View", "new_state" },
}

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
setmetatable(NodeGraph, { __index = function(self, name)
  local value
  if MODULES[name] then
    value = require(MODULES[name])
  elseif SHORTCUTS[name] then
    local entry = SHORTCUTS[name]
    value = require(MODULES[entry[1]])[entry[2]]
  else
    return nil
  end
  rawset(self, name, value)
  return value
end })

return NodeGraph
