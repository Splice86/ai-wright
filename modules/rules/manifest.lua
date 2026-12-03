-- Machine-readable index of modules.rules, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.rules.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "rules"

Manifest.modules = {
  {
    name = "rules", path = "modules/rules/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the pieces, and shortcuts (new, validate, normalize, describe, to_graph, from_graph, types, build).",
    entry = "Rules.Format / Eval / Engine / Graph / Build; Rules.new(opts); Rules.describe(rules); Rules.to_graph(rule); Rules.from_graph(g)",
    dependencies = { "none" }, tests = "modules/rules/tests/engine_suite.lua",
  },
  {
    name = "rules.format", path = "modules/rules/format.lua", kind = "pure", deterministic = true,
    summary = "The rule format as JSON-safe data: canonical form, validation with a problem per rule/path, and rules as text.",
    entry = "Format.normalize(rule); validate(rule, {actions}); validate_all(rules, opts); describe(rules); rule_text; trigger_text; condition_text; action_text",
    dependencies = { "rules.eval" }, tests = "modules/rules/tests/format_suite.lua",
  },
  {
    name = "rules.eval", path = "modules/rules/eval.lua", kind = "pure", deterministic = true,
    summary = "Dotted paths (through JSON payloads), MQTT topic patterns, comparisons, clock and windows across midnight, conditions with reasons, {{templates}}.",
    entry = "Eval.get(t, path); topic_match(p, t); compare(a, op, b); parse_clock; parse_every; in_window; condition(c, ctx) -> ok, why; template(v, ctx)",
    dependencies = { "core.json" }, tests = "modules/rules/tests/engine_suite.lua",
  },
  {
    name = "rules.engine", path = "modules/rules/engine.lua", kind = "pure", deterministic = true,
    summary = "Evaluates rules: facts, ticks and state values in; allow-listed actions out as commands, in order; cooldown, debounce, hysteresis, trace, explain.",
    entry = "Engine.new{commands, clock, actions, state?, events?, utc_offset?, mode?}; load(rules) -> n, problems; put; remove; enable; disable; feed(fact); tick(now); set(path, v); trace(id); explain(id); describe()",
    dependencies = { "core.commands", "rules.format", "rules.eval" }, tests = "modules/rules/tests/engine_suite.lua",
  },
  {
    name = "rules.graph", path = "modules/rules/graph.lua", kind = "pure", deterministic = true,
    summary = "Rules as modules.nodegraph graphs and back (trigger, condition, logic, action and rule node types as data files).",
    entry = "Graph.types(); to_graph(rule, types?) -> graph, problems|nil; from_graph(graph, types?, {actions}) -> rule, problems|nil",
    dependencies = { "nodegraph", "rules.format" }, tests = "modules/rules/tests/graph_suite.lua",
  },
  {
    name = "rules.build", path = "modules/rules/build.lua", kind = "pure", deterministic = true,
    summary = "An agent's half: a rule from short text (\"fact mqtt home/door payload=open\", \"after 22:00 before 06:00\", \"notify text=hi\").",
    entry = "Build.build(spec, {actions}) -> rule, problems|nil; Build.trigger(text); condition(text); action(text)",
    dependencies = { "rules.format" }, tests = "modules/rules/tests/build_suite.lua",
  },
  {
    name = "rules.flow", path = "modules/rules/flow.lua", kind = "pure", deterministic = true,
    summary = "The flow step format: a rule whose then is a pipeline of steps (do, with, if, timeout, continue, parallel), on_error, concurrency; validation against the action registry.",
    entry = "Flow.normalize_steps(steps); Flow.validate(rule, add, {steps}); Flow.step_text(step); Flow.steps_text(steps)",
    dependencies = { "rules.eval", "rules.format" }, tests = "modules/rules/tests/flow_suite.lua",
  },
  {
    name = "rules.actions", path = "modules/rules/actions.lua", kind = "pure", deterministic = true,
    summary = "The registry of step actions (the flows' allow-list): sync run or async start -> handle (done/ok/result/error/progress, poll, cancel); commands as steps; unavailable reasons; describe.",
    entry = "Actions.new{commands}; define(name, spec); command(name, spec); unavailable(name, why); spec; names; describe; Actions.handle(); done(r); failed(code, msg)",
    dependencies = { "none" }, tests = "modules/rules/tests/flow_suite.lua",
  },
  {
    name = "rules.runner", path = "modules/rules/runner.lua", kind = "pure", deterministic = true,
    summary = "Runs flows without blocking: steps in order, async handles polled per frame, timeouts, on_error, cancel, drop/queue/restart/parallel, per-run trace, flow.step command records, status events.",
    entry = "Runner.new{registry, clock, commands?, events?, state?}; start(flow, ctx); update(now); cancel(id); busy(id); latest(id); run(id); trace(id); explain(id); Runner.summary(v)",
    dependencies = { "rules.eval", "rules.flow" }, tests = "modules/rules/tests/flow_suite.lua",
  },
  {
    name = "rules.display", path = "modules/rules/display.lua", kind = "pure", deterministic = true,
    summary = "What flows show: named display slots (text, image, status), notifications, a short log.",
    entry = "Display.new(); set(slot, fields, now); get(slot); clear(slot); notify(text, {level, seconds}, now); latest_toast(); log(level, text, now)",
    dependencies = { "none" }, tests = "modules/rules/tests/library_suite.lua",
  },
  {
    name = "rules.library", path = "modules/rules/library/init.lua", kind = "adapter", deterministic = false,
    summary = "The standard step actions, each over a module the program has: wait, log, state.set, ui.notify, ui.show, camera.snapshot (video), llm.ask (llm), mqtt.publish, mqtt.request, agent.ask (iot), http.request, speak (web). Missing packages are recorded as unavailable.",
    entry = "Library.install(registry, {commands, display, set, jobs, camera, llm, mqtt, http}) -> names, missing; library/basic|camera|llm|mqtt|http|image .install(registry, opts)",
    dependencies = { "rules.actions", "core.json", "video?", "llm?", "iot?", "web?" }, tests = "modules/rules/tests/library_suite.lua",
  },
  {
    name = "rules.setup", path = "modules/rules/setup.lua", kind = "pure", deterministic = true,
    summary = "Wiring for flows in one call: registry + standard library + display + engine.",
    entry = "Setup.new{commands, clock, jobs?, camera?, llm?, mqtt?, http?} -> { engine, registry, display, installed, missing } (also Rules.flows)",
    dependencies = { "rules.engine", "rules.library" }, tests = "modules/rules/tests/flow_suite.lua",
  },
  {
    name = "rules.ui.flows", path = "modules/rules/ui/flows.lua", kind = "ui", deterministic = true,
    summary = "A button that fires a flow (its press is a fact), a flow's live result (status, streamed text, picture, last run, error), and flow notifications as toasts.",
    entry = "FlowsUi.button(ui, {id, rect, label, engine}); result(ui, {id, rect, engine, flow, display}); view(o); toasts(ui, display)",
    dependencies = { "core.widgets", "core.image", "core.dialog" }, tests = "modules/rules/tests/flow_ui_suite.lua",
  },
}

return Manifest
