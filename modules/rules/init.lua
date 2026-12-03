-- modules.rules: automations as data. "When the door opens after 22:00, show camera 3 and
-- turn on the hall light" is a rule: triggers, conditions and named actions in a JSON-safe
-- table, evaluated deterministically, shown and edited as a node graph. Optional, and a
-- sibling of `modules/core`, not part of it. It needs `modules/nodegraph` for the graph form.
--
--   local Rules = require("modules.rules")
--   local engine = Rules.new({ commands = commands, clock = os.time, utc_offset = 3600,
--     actions = { "mqtt.publish", "ui.show_camera", "notify" } })
--   local count, problems = engine:load(rules)
--   engine:feed({ type = "mqtt", topic = "home/door/front", payload = "open" })
--   engine:tick()
--   print(engine:explain("door_night"))
--   local graph = Rules.to_graph(rules[1])            -- for the nodegraph editor
--   local rule = Rules.from_graph(graph)               -- and back
--   local rule2 = Rules.build({ id = "x", when = "every day 07:00", ["then"] = "notify text=Morning" })
--
-- The pieces (see docs/RULES.md):
--   Rules.Format   pure: the rule format: normalize, validate, rule/trigger/condition text, describe
--   Rules.Eval     pure: paths, topic patterns, comparisons, time windows, conditions, templates
--   Rules.Engine   pure: load, feed, tick, set, cooldown, debounce, enable, trace, explain
--   Rules.Graph    pure: rules <-> modules.nodegraph graphs; the rule node types
--   Rules.Build    pure: a rule from short text lines (an agent's or a console's)
-- Flows (rules whose `then` is a pipeline of async steps; docs/FLOWS.md):
--   Rules.Flow     pure: the step format: normalize, validate, text
--   Rules.Actions  pure: the registry of step actions (the flows' allow-list), handles
--   Rules.Runner   pure: runs flows step by step without blocking: poll, timeout, cancel, trace
--   Rules.Display  pure: named display slots and notifications that flows write and widgets draw
--   Rules.Library  adapters: the standard actions (camera, llm, agent over MQTT, http, ui, state)
--   Rules.Setup    wiring: registry + library + display + engine in one call
--   Rules.ui       ui: a button that fires a flow, and a flow's live result (modules/rules/ui/flows.lua)
-- and shortcuts: Rules.new, .validate, .normalize, .describe, .to_graph, .from_graph,
-- .types, .build, .flows (Setup.new).
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state. Rules never
-- execute code: actions are command names on an allow-list.
local Rules = {}

local MODULES = {
  Format = "modules.rules.format", Eval = "modules.rules.eval", Engine = "modules.rules.engine",
  Graph = "modules.rules.graph", Build = "modules.rules.build",
  Flow = "modules.rules.flow", Actions = "modules.rules.actions", Runner = "modules.rules.runner",
  Display = "modules.rules.display", Library = "modules.rules.library", Setup = "modules.rules.setup",
  ui = "modules.rules.ui.flows",
}
local SHORTCUTS = {
  new = { "Engine", "new" }, validate = { "Format", "validate_all" }, normalize = { "Format", "normalize" },
  describe = { "Format", "describe" }, to_graph = { "Graph", "to_graph" }, from_graph = { "Graph", "from_graph" },
  types = { "Graph", "types" }, build = { "Build", "build" }, flows = { "Setup", "new" },
}

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
setmetatable(Rules, { __index = function(self, name)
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

return Rules
