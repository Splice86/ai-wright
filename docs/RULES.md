# Rules: automations as data

`modules/rules` runs automations like *"when a door opens after 22:00, show camera 3
and turn on the hall light"*. A rule is a JSON-safe table: triggers, conditions and named
actions. The engine evaluates rules deterministically and dispatches their actions as
commands. Each rule can be shown and edited as a node graph in the `modules/nodegraph`
editor. It is optional and separate from `modules/core`. A program, dashboard or tool that wants
it copies `modules/rules` and `modules/nodegraph` beside `core`.

A rule's actions are fire-and-forget. When one step must wait for another (take a picture,
then ask a model about it, then show the answer), write a **flow**: a rule whose `then` is a
pipeline of steps. Flows use the same triggers, conditions and engine; they are in
[`FLOWS.md`](FLOWS.md).

A rule never runs code. Its actions are command names on an allow-list the program passes in,
and its params are data with simple `{{...}}` templates.

| piece | kind | what |
|---|---|---|
| `Format` | pure | the format: canonical form, validation (a problem per rule and path), rules as text |
| `Eval` | pure | dotted paths (through JSON payloads), MQTT topic patterns, comparisons, time windows, templates |
| `Engine` | pure | load, feed, tick, set; cooldown, debounce, hysteresis; enable; trace and explain |
| `Graph` | pure | rules to and from `modules/nodegraph` graphs; the rule node types (data files) |
| `Build` | pure | a rule from short text lines, for an agent or a console |

## The door rule

```lua
{
  id = "door_night", name = "Door at night", enabled = true, cooldown = 60,
  when = { { on = "fact", type = "mqtt", topic = "home/door/front", match = { payload = "open" } } },
  ["if"] = { after = "22:00", before = "06:00" },
  ["then"] = {
    { action = "ui.show_camera", params = { camera = 3 } },
    { action = "mqtt.publish", params = { topic = "home/hall/light/set", payload = "ON" } },
    { action = "notify", params = { text = "Door {{fact.topic}} opened at {{time}}" } },
  },
}
```

As JSON it is `{"id":"door_night","when":[...],"if":{...},"then":[...]}`. In Lua, `if` and
`then` are keywords, so write `["if"]` and `["then"]`. The aliases `conditions` and `actions`
are also accepted and normalized to `if` and `then`.

| field | | |
|---|---|---|
| `id` | required | letters, digits, `_ . -`; unique in a set |
| `when` | required | a list of triggers; any one of them fires the rule |
| `then` | required | a list of actions, run in order |
| `if` | optional | one condition (a list means all of them) |
| `name`, `description` | optional | text for people |
| `enabled` | optional | default `true` |
| `cooldown` | optional | seconds after a fire during which the rule does not fire again |
| `debounce` | optional | seconds a trigger must be quiet before the rule fires; each new trigger restarts the wait |

A field the format does not know (`cooldwn`) is a problem, not ignored.

## Triggers

| trigger | fires when |
|---|---|
| `{ on = "fact", type?, topic?, match? }` | a fact fed in matches: `type` equal, `topic` an MQTT pattern (`+` one level, `#` the rest), each `match` field equal to its value or passing `{ op, value }` |
| `{ on = "schedule", at = "22:00", days? }` | the clock passes the time, every day or on `days = { "sat", "sun" }` |
| `{ on = "schedule", every = "5 min" }` | the clock passes a multiple of the interval in local time (`300`, `"30 s"`, `"2 h"`) |
| `{ on = "threshold", <source>, above = n, hysteresis? }` | the value rises above `n`; it re-arms once it is back at or below `n - hysteresis` |
| `{ on = "threshold", <source>, below = n, hysteresis? }` | the value falls below `n`; it re-arms at or above `n + hysteresis` |
| `{ on = "change", <source>, from?, to? }` | the value changes; with `from` / `to`, only that change |

`<source>` is either `value = "room.temp"`, a path in the state table, or a fact selector
(`type`, `topic`, `match`) with `field` naming the value in the fact (default `"payload"`).

A **fact** is any plain table with a `type`: an MQTT message (`{ type = "mqtt", topic, payload }`,
the `message` event of `docs/IOT.md`), a button, a UI event, a reading. A path reads through
a payload that holds JSON text, so `match = { ["payload.state"] = "open" }` works on
`payload = '{"state":"open"}'`. Values compare loosely: `"31.5" > 30`, `"1" == 1`.

Notes on when triggers fire:
- A threshold starts armed. The first value past the limit fires it, even if the value was
  already past the limit when the rule loaded.
- A state `change` starts from the state's value at load. A fact `change` starts from
  nothing, so the first message counts as a change. Use `from` to require a known previous
  value.
- A schedule fires once even if `tick` was not called for a long time and several slots
  were missed.

## Conditions

| condition | holds when |
|---|---|
| `{ state = "mode", op = "==", value = "away" }` | a state value compares true |
| `{ fact = "payload.battery", op = "<", value = 20 }` | a field of the fact that fired the rule compares true (false when a schedule fired it) |
| `{ after = "22:00", before = "06:00", days? }` | the local time is in the window. With `after` later than `before`, the window crosses midnight. `after` alone runs to midnight, `before` alone starts at midnight |
| `{ all = {...} }`, `{ any = {...} }`, `{ ["not"] = cond }` | the usual |

The ops are `== ~= < <= > >= in contains between exists`. `between` takes `{ min, max }`
(inclusive), `in` takes a list, and `exists` takes no value.

## Actions and templates

`{ action = "mqtt.publish", params = { topic = "...", payload = "ON" } }` is dispatched as
`commands:dispatch("mqtt.publish", params, { source = "system" })` on the program's
`modules.core.commands`. Strings in params may hold:

| template | is |
|---|---|
| `{{fact.topic}}`, `{{fact.payload.state}}` | a field of the fact that fired the rule |
| `{{state.mode}}` | a state value |
| `{{value}}`, `{{previous}}` | the value that crossed or changed, and the one before it (for a schedule, the slot's time) |
| `{{time}}`, `{{day}}`, `{{now}}` | local `HH:MM`, `mon`..`sun`, the clock's seconds |
| `{{rule.id}}`, `{{rule.name}}`, `{{trigger}}` | the rule, and the kind of trigger that fired |

A string that is exactly one placeholder takes the value as it is: `camera = "{{fact.camera}}"`
stays a number. A missing value becomes an empty string. Nothing else is evaluated.

## The engine

```lua
local Rules = require("modules.rules")
local engine = Rules.new({
  commands = commands,                 -- modules.core.commands; actions are dispatched here
  clock = os.time,                     -- seconds; a test passes a counter
  utc_offset = 3600,                   -- seconds added for local time (schedules, windows, {{time}})
  actions = { "mqtt.publish", "ui.show_camera", "notify" },   -- the allow-list (required)
  state = program.home,                    -- the table conditions read (optional)
  events = bus,                        -- emits rule_fired, rule_action_failed (optional)
})
local count, problems = engine:load(rules)

-- the MQTT client's message event, at a defined point in the frame:
engine:feed({ type = "mqtt", topic = e.topic, payload = e.payload })
engine:tick()                          -- once a frame or a second: schedules, debounce, polled state
engine:set("mode", "away")             -- write a state value; change and threshold triggers see it
```

- **Order.** Rules are visited in load order. A rule's triggers are tried in their order, and
  the first one that matches fires the rule, once per input. The rule's actions are dispatched
  in order before the next rule is visited. `feed`, `tick` and `set` return the fires in that
  order: `{ rule, at, trigger, input, actions = { { action, params, ok, result | error } } }`.
- **A fire** passes these steps: enabled, then debounce (the fire waits for `tick`), then
  cooldown, then the conditions, then the actions. A refused command is recorded in the fire
  and the trace and does not stop the other actions.
- **Loading.** Valid rules are loaded and invalid ones are left out, with their problems
  returned. A rule whose definition is unchanged keeps its cooldown, hysteresis and trace
  across a reload. `put(rule)` adds or replaces one rule, `remove(id)` removes one, and
  `enable(id)` / `disable(id)` switch one on or off.
- **Modes.** `mode = "enqueue"` queues the actions for the program's next `commands:drain()`.
  `mode = "none"` only returns them.
- **Determinism.** Nothing reads a wall clock: time is `clock()` or the `now` passed to
  `feed`, `tick` or `set` (a fact may carry `at`). The same facts and times give the same
  fires and the same command records. To replay a run, feed the same stream.

### Why did it fire, or not?

```text
> print(engine:explain("door_night"))
door_night "Door at night" (enabled, cooldown 60 s)
  when 1: fact mqtt home/door/front payload == "open"
  if: time 22:00-06:00
  then 1: ui.show_camera {camera=3}
  then 2: mqtt.publish {payload="ON", topic="home/hall/light/set"}
  then 3: notify {text="Door {{fact.topic}} opened at {{time}}"}
fired 1 time, last at 22:15:00
recent:
  21:30:00 fact mqtt home/door/front "open": when 1 matched; condition false: time 21:30 is not in 22:00-06:00
  22:15:00 fact mqtt home/door/front "open": when 1 matched; fired: ui.show_camera ok; mqtt.publish ok; notify ok
  22:15:20 fact mqtt home/door/front "open": when 1 matched; cooldown, 40 s left
last miss: 22:16:00 fact mqtt home/door/back "open": when 1: topic home/door/back does not match home/door/front
```

A rule that failed to load explains its problems. `engine:trace(id)` gives the same entries
as data (`result` is `fired`, `fired_with_errors`, `condition_false`, `cooldown`, `debounced`
or `disabled`; for a flow, `started`, `dropped` or `queued`). The trace keeps the last 32 entries per rule (`opts.trace`). A fact that
matched no trigger is not traced, except that the rule keeps the last near miss: a fact of
the right type that failed on its topic or a field.

## Rules as node graphs

`Rules.to_graph(rule)` gives a `modules/nodegraph` graph, laid out, that the editor shows and
edits like any other graph. `Rules.from_graph(graph)` reads the rule back. For a rule in
canonical form (`Rules.normalize`), the round trip gives an identical rule.

```text
[When a fact arrives] --fire--> when [Rule "Door at night"] then --run--> [Action ui.show_camera] --next--> [Action mqtt.publish] --> ...
[Time of day 22:00-06:00] --ok--> if
```

| node type | ports | params |
|---|---|---|
| `rule` | in `when` (trigger, many), `if` (bool); out `then` (action) | `id`, `name`, `description`, `enabled`, `cooldown`, `debounce` |
| `trigger_fact` | out `fire` | `type`, `topic`, `match` (JSON) |
| `trigger_schedule` | out `fire` | `at`, `every`, `days` (`mon,fri`) |
| `trigger_threshold` | out `fire` | `value` (state path) or `type`/`topic`/`match`/`field`; `direction` (above/below), `limit`, `hysteresis` |
| `trigger_change` | out `fire` | the same source; `from`, `to` |
| `compare` | out `ok` | `source` (state/fact), `path`, `op`, `value` |
| `time` | out `ok` | `after`, `before`, `days` |
| `and`, `or` | in `in` (bool, many); out `ok` | |
| `not` | in `in`; out `ok` | |
| `action` | in `run`, out `next` (action) | `action`, `params` (JSON) |

- The triggers come in the order of their wires into `rule.when`. The actions run in chain
  order: `rule.then` feeds the first action's `run`, whose `next` feeds the second's. The
  children of `and` / `or` come in wire order.
- A param holding a value of any type (`value`, `from`, `to`, `every`) reads JSON when it can:
  `3` is a number, `true` a boolean, `[18,24]` a list. Anything else (`away`) is text. Text
  that would read as something else is written quoted (`"3"`). An empty param means the
  field is left out.
- The node types are data files in `modules/rules/node_types/` and the port kinds in
  `modules/rules/port_kinds/`. `Rules.types()` loads them into a `nodegraph` `Types` registry.
- `from_graph` reports a graph with no `rule` node or with more than one (`rule_node`), a
  node not connected to the rule (`unused_node`), a param that is not JSON (`bad_param`), and
  the graph's and the rule's own problems. It still returns what it could read.

To edit a rule in the editor, show `Rules.to_graph(rule)` with `types = Rules.types()`. When
the person is done, call `Rules.from_graph(program.graph)` and `engine:put(rule)`.

## For an agent

The agent can write a rule as a table, as a graph, or in short text:

```lua
local rule, problems = Rules.build({
  id = "door_night", name = "Door at night", cooldown = 60,
  when = "fact mqtt home/door/front payload=open",
  ["if"] = "after 22:00 before 06:00",
  ["then"] = { "ui.show_camera camera=3", "mqtt.publish topic=home/hall/light/set payload=ON",
               'notify text="Door {{fact.topic}} opened at {{time}}"' },
}, { actions = engine.allowed_list })
```

| part | text |
|---|---|
| when | `fact <type> [<topic>] [field=value field>value ...]`, `every 5 min`, `every day 22:00`, `at 07:30 on mon,fri`, `every weekday 07:00`, `threshold state.temp above 30 hysteresis 2`, `change state.door from closed to open` |
| if | `after 22:00 before 06:00 [on sat,sun]`, `between 22:00 and 06:00`, `state.mode == away`, `fact.payload.battery < 20`, `state.temp between [18,24]`, `state.alarm exists` |
| then | `notify text="Door opened" level=2` |

A value is read as JSON when it can be, and as text otherwise. The tables above have more
forms than the text does: a fact-sourced threshold, `any` and `not` are written as tables.

The workflow:
1. Read what exists: `engine:describe()` (or `Rules.describe(rules)`) gives one line per rule,
   then any problems.
2. Write the rule (`Rules.build`, a table, or a graph) and validate it: `Rules.validate({ rule },
   { actions = ... })`. Every problem names the rule, the path (`when[1].at`) and the reason.
3. Load it with `engine:put(rule)`. Test it headlessly by feeding the facts the person
   described, with a fake clock, and asserting on the commands.
4. When the person asks why something did or did not happen, read `engine:explain(id)`.

## Safety

- **Actions are an allow-list.** `Rules.new` requires `actions`. A rule naming anything else
  fails validation (`unknown_action`) and is not loaded. Even then the engine refuses to
  dispatch a name that is not on the list. Put only the commands an automation may trigger
  on the list. `nodegraph.remove_node` or a save command does not belong there.
- **Rules are data.** Validation refuses a function or userdata anywhere in a rule. Templates
  only read values. There is no expression language, no `load`, and no string that becomes
  code.
- **The command layer still validates.** An action is an ordinary command, so its `validate`
  runs and the dispatch is recorded with `source = "system"`, like any other command.
- **Facts are untrusted.** A fact's fields can reach action params only through templates, as
  values. Validate params in the command, as for player input. For example, a `topic` built
  from `{{fact.room}}` should be checked by `mqtt.publish`.

## Limits

- One rule per graph. Sunrise and sunset, and "above 30 for 5 minutes" (a duration), are not
  supported.
- `utc_offset` is fixed. A daylight-saving change means passing a new offset (a new engine,
  or `engine.offset = ...`).
- The runtime state (cooldowns, hysteresis, traces) is not saved. After a restart, rules start
  fresh.
- Debounced fires happen in `tick`, not in `feed`.

## Tests

`modules/rules/tests/` holds these suites:
- `format_suite`: validation problems, the canonical form, text.
- `engine_suite`: each trigger, conditions across midnight, hysteresis, cooldown, debounce,
  enable, templated commands, order, modes, reloads, explain, determinism.
- `graph_suite`: node types, round trips for every kind, JSON, editor commands, broken graphs.
- `build_suite`: text forms, problems, the entry point.
- `door_suite`: the door rule over two nights of synthetic MQTT messages.
- the flow suites (`flow_suite`, `library_suite`, `agent_suite`, `flow_graph_suite`,
  `flow_ui_suite`, `image_suite`, `live_camera_suite`) are listed in `FLOWS.md`.

All of them run on worker threads under `love . --test`.
