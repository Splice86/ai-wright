# Flows: chained, asynchronous automations as data

A rule's actions are fire-and-forget commands (`RULES.md`). Some automations need steps
that take time and feed each other: *"when I push the button, take a picture with the
site camera, ask the model whether the car is there, and show me the answer"*, or *"when
we push this button, ask the model for a joke"*. That is a **flow**: a rule whose `then` is a
pipeline of **steps**. It uses the same triggers, conditions, engine, trace and graph editor
as every rule, and it is plain JSON-safe data, so the agent sets one up by writing one data
file.

Flows live in `modules/rules` (optional, beside `core`; it needs `modules/nodegraph`). The
standard actions are adapters over the optional packages the program already has: `modules/video`
for cameras, `modules/llm` for a model, `modules/iot` for MQTT, `modules/web` for HTTP. A
package that is missing only means its actions are not offered.

| piece | file | kind | what |
|---|---|---|---|
| `Flow` | `rules/flow.lua` | pure | the step format and its validation |
| `Actions` | `rules/actions.lua` | pure | the registry of step actions: the flows' allow-list; handles |
| `Runner` | `rules/runner.lua` | pure | runs flows without blocking: poll, timeout, on_error, cancel, concurrency, trace |
| `Display` | `rules/display.lua` | pure | named display slots and notifications flows write and widgets draw |
| `Library` | `rules/library/*.lua` | adapters | the standard actions (table below) |
| `Setup` | `rules/setup.lua` | wiring | registry + library + display + engine in one call (`Rules.flows`) |
| `ui` | `rules/ui/flows.lua` | UI | the button that fires a flow, the result widget, toasts |

## The site flow

`modules/rules/examples/site_check.lua`, complete:

```lua
return {
  id = "site", name = "Is the site clear?",
  when = { { on = "fact", type = "ui", match = { action = "press", id = "site" } } },
  steps = {
    { id = "snap", ["do"] = "camera.snapshot", with = { camera = "site", width = 640 } },
    { id = "ask", ["do"] = "llm.ask", with = {
      prompt = "Is the site clear? Answer yes or no, then one sentence.",
      image = "{{steps.snap.image}}", into = "site" } },
    { id = "show", ["do"] = "ui.show", with = { slot = "site", text = "{{steps.ask.text}}",
      image = "{{steps.snap.image}}", status = "done" } },
    { id = "tell", ["do"] = "ui.notify", with = { text = "{{steps.ask.text}}" } },
  },
  on_error = {
    { id = "failed", ["do"] = "ui.notify", with = { text = "Site check failed: {{error.message}}", level = "bad" } },
  },
  timeout = 60,
}
```

What happens: the button's press is fed to the engine as the fact `{ type = "ui", action =
"press", id = "site" }`; the trigger matches; `snap` starts a snapshot job on a worker
and the frame goes on; when the frame arrives, `ask` encodes it to JPEG (on a worker) and
sends it with the prompt to the model; the answer streams into the `site` display slot
as it arrives; `show` puts the final text and the picture in the slot, and `tell` shows a
toast. If any step fails or times out, `on_error` runs instead of the rest.

To use the external agent (below) instead of the model in the program, change one field:
`["do"] = "agent.ask"`. The inputs and outputs are the same.

## The joke flow

`modules/rules/examples/joke.lua`, complete:

```lua
return {
  id = "joke", name = "Tell a joke",
  when = { { on = "fact", type = "ui", match = { action = "press", id = "joke" } } },
  steps = {
    { id = "ask", ["do"] = "llm.ask", with = {
      system = "You are a friendly comedian. Keep it clean and short.",
      prompt = "Tell me a short joke.", into = "joke", temperature = 0.9 } },
    { id = "tell", ["do"] = "ui.notify", with = { text = "{{steps.ask.text}}" } },
  },
  on_error = { { id = "failed", ["do"] = "ui.notify", with = { text = "No joke today: {{error.message}}", level = "bad" } } },
  concurrency = "restart",
}
```

`concurrency = "restart"`: pressing again while a joke is coming cancels it and asks again.

## The program wiring

Once, at start (the flow files are content: `modules/program/content/flows/<id>.lua` in a program,
loaded like any other content):

```lua
local Jobs = require("modules.core.jobs")
local Commands = require("modules.core.commands")
local Rules = require("modules.rules")
local FlowsUi = require("modules.rules.ui.flows")

local Persist = require("modules.core.persist")

local jobs = Jobs.new()
local commands = Commands.new({ state = program })
local secrets = ...                          -- modules/secrets: the camera login is never in a file
local llm_kit = require("modules.llm").setup({ dir = Persist.save_path("llm"), jobs = jobs })

local kit = Rules.flows({
  commands = commands, clock = os.time, utc_offset = 3600, jobs = jobs, events = bus,
  camera = { cameras = {
    site = { url = "rtsp://" .. secrets:get("camera/user") .. ":" .. secrets:get("camera/pass")
      .. "@192.168.1.64:554/stream", width = 640, height = 360 },
  } },
  llm = { client = llm_kit:client() },
  mqtt = { client = mqtt, program = "home", instance = "panel" },     -- for agent.ask / mqtt.*, optional
})
local count, problems = kit.engine:load({ content:get("flow", "site"), content:get("flow", "joke") })
-- problems name the flow, the step and the reason: "site steps[1] (snap).do: action
-- camera.snapshot is not registered: modules/video is not installed"
```

Every frame, at the defined point in the update:

```lua
jobs:update()
for _, e in ipairs(mqtt:receive()) do                   -- only if MQTT is used
  if e.type == "message" then kit.engine:feed({ type = "mqtt", topic = e.topic, payload = e.payload }) end
end
kit.engine:tick()                                        -- polls the running flows; schedules
```

In the screen, between `ui:begin_frame` and `ui:end_frame`:

```lua
FlowsUi.button(ui, { id = "site", rect = r1, label = "Check the site", engine = kit.engine })
FlowsUi.result(ui, { id = "site:result", rect = r2, engine = kit.engine, flow = "site", display = kit.display })
FlowsUi.toasts(ui, kit.display)
```

The button is nothing more than three lines, which a screen may write itself:

```lua
if widgets.button(ui, { id = "site", rect = r, label = "Check" }) then
  kit.engine:feed({ type = "ui", action = "press", id = "site" })
end
```

`FlowsUi.result` shows the flow's name, its status (a spinner and the running step while it
runs; "ok 12:03:04 (3.2 s)" or "failed at ...: reason" after), the answer as it streams in,
and the picture. Its zones are `<id>:status`, `<id>:text` and `<id>:image`, so a plan or a
headless suite checks it by id. `FlowsUi.view(o)` returns the same values without drawing.

On quit: `jobs:shutdown()` as usual.

## The format

A flow is a rule (`RULES.md`: `id`, `name`, `description`, `enabled`, `when`, `if`,
`cooldown`, `debounce`) with `steps` instead of `then`, and:

| field | | |
|---|---|---|
| `steps` | required | the steps, run in order |
| `on_error` | optional | steps run when a step fails or times out; `{{error.step}}`, `{{error.code}}`, `{{error.message}}`, `{{error.action}}` |
| `concurrency` | optional | what a trigger does while the flow runs: `drop` (default: it is ignored), `queue` (it runs after; up to 8 wait), `restart` (the running one is cancelled), `parallel` (both run; up to 8 at once, `Runner.new{ max_parallel }`, then a trigger is dropped) |
| `timeout` | optional | seconds per step, default 60 |

A step:

| field | | |
|---|---|---|
| `id` | required | letters, digits, `_ -`; unique in the flow |
| `do` | required | an action name on the registry (Lua: `["do"]`; `action` is accepted too) |
| `with` | optional | the inputs, data with templates (`params` is accepted too) |
| `if` | optional | a rule condition; the step is skipped (and traced as skipped) when it does not hold |
| `timeout` | optional | seconds for this step |
| `continue` | optional | `true`: a failure is recorded (`{{steps.<id>.error.message}}`) and the run goes on |

A parallel group is `{ id, parallel = { step, step, ... }, if?, timeout? }`: its steps start
together, the group ends when all have, and if one fails the others are cancelled (and any
after it in the group are not started). The group's `timeout` caps each of its steps'
timeouts, so the group ends within it. A group holds steps, not other groups.

**Templates.** Everything a rule's templates read (`{{fact.x}}`, `{{state.x}}`, `{{time}}`,
`{{day}}`, `{{now}}`, `{{rule.id}}`, `{{value}}`, `{{trigger}}`), and:

| template | is |
|---|---|
| `{{steps.snap.image}}`, `{{steps.ask.text}}`, `{{steps.ask.data.car}}` | an earlier step's output |
| `{{steps.snap}}` | the whole output |
| `{{run.id}}`, `{{run.n}}`, `{{run.started}}` | the run (`site#3`) |
| `{{error.message}}` | in `on_error` |

A string that is exactly one placeholder keeps the value as it is: `image =
"{{steps.snap.image}}"` passes the ImageData itself, `n = "{{steps.a.n}}"` stays a number.
Validation refuses a template that reads a step that does not run before it.

**Branches.** A step's `if` may read a step's output: `{ step = "ask.data.car", op = "==",
value = true }`, beside `state`, `fact`, time windows, `all`, `any`, `not`. With `llm.ask`'s
`json` the model's answer becomes data a branch can test:

```lua
{ id = "ask", ["do"] = "llm.ask", with = { prompt = "Is the site clear?",
  image = "{{steps.snap.image}}", json = "car (true or false), sentence" } },
{ id = "here", ["do"] = "ui.notify", ["if"] = { step = "ask.data.car", op = "==", value = true },
  with = { text = "The site is clear." } },
{ id = "gone", ["do"] = "ui.notify", ["if"] = { step = "ask.data.car", op = "==", value = false },
  with = { text = "No car: {{steps.ask.data.sentence}}", level = "warn" } },
```

## The standard actions

Install them with `Rules.flows(opts)` (or `Library.install(registry, opts)`). An action whose
package or service is missing is not registered; a flow that names it fails validation with
the reason. `kit.registry:describe()` lists every action with its inputs (`*` required) and
outputs, then the unavailable ones and why: read it before writing a flow.

| action | needs (`opts.`) | inputs | output |
|---|---|---|---|
| `camera.snapshot` | `camera = { cameras, jobs? }`, `modules/video` | `camera`*, `width`, `height` (a width alone keeps the camera's shape) | `image` (ImageData), `width`, `height`, `camera` |
| `llm.ask` | `llm = { client \| clients \| client_for }`, `modules/llm` | `prompt`*, `image`, `images`, `system`, `provider`, `json`, `into`, `stream`, `temperature`, `max_tokens`, `model`, `quality`, `max_side` | `text`, `data` (with `json`), `finish`, `usage`, `model` |
| `agent.ask` | `mqtt = { client, program, instance }`, `modules/iot` | as `llm.ask`, plus `timeout` (60), `context`, `topic` | as `llm.ask`, plus `latency` |
| `mqtt.publish` | `mqtt` | `topic`*, `payload` (a table is sent as JSON), `qos`, `retain` | `topic` |
| `mqtt.request` | `mqtt` | `topic`*, `payload`, `reply_topic`, `timeout` (30), `qos` (1) | `payload`, `data` (the reply's JSON), `latency`, `id` |
| `http.request` | `http = { http, headers_for? }`, `modules/web` | `url`*, `method`, `headers`, `body`, `json`, `timeout` | `status`, `body`, `data`, `headers` |
| `speak` | `http = { http, speak = { url, voice?, play? } }` | `text`*, `voice` | `bytes`, `mime` |
| `ui.notify` | a display | `text`*, `level` (info, good, warn, bad), `seconds` | `text` |
| `ui.show` | a display | `slot`*, `text`, `image`, `status`, `clear` | `slot` |
| `state.set` | | `path`*, `value` | `path`, `value` |
| `wait` | | `seconds`* | `waited` |
| `log` | | `text`*, `level` | `text` |

- **Pictures stay pictures.** A camera step's output holds the ImageData. It is encoded only by
  a step that sends it (`llm.ask`, `agent.ask`), on a worker: JPEG through `ffmpeg` (LÖVE 11
  encodes only PNG and TGA), or PNG without it; `max_side` (default 1024) shrinks it first,
  `quality` (default 75; 70 for the agent) sets the JPEG quality. A trace and a command record
  show `<ImageData 640x360>`, never pixels.
- **`into`** names a display slot the answer streams into while the model talks, with a status
  (`asking`, `streaming`, `done`, `failed`). The result widget shows it.
- **Clients are the program's.** The actions are given a camera table, an LLM client, an MQTT client
  and an HTTP client; they create none. `llm.ask` and the HTTP actions call their client's
  `update()` once a frame from `engine:tick()` (`pump = false` when the program already does).
- **Secrets never go in a flow.** A camera URL is built by the program from `modules/secrets`; an
  HTTP token comes from `headers_for(url)`. A flow is data a person and an agent read.
- **Your own action** is one call. Synchronous: `registry:define("door.lock", { run =
  function(input, ctx) ... return output end })`. Asynchronous: `async = true` and `start =
  function(input, ctx) return handle end`, where the handle (`Rules.Actions.handle()`) has
  `done`, `ok`, `result`, `error = { code, message }`, `progress`, and optional `poll(handle,
  now)` and `cancel(handle)`. Slow work goes on a worker (`jobs:run`) and the handle polls the
  job. A program command becomes a step with `registry:command("door.lock")`.

## Connecting an external agent over MQTT

An agent that is a separate program (on this machine or another) can answer a flow's
questions. The program asks with `agent.ask` (or any message with `mqtt.request`); the agent
answers on the topic the request names. This section is the whole contract: an agent's
author can implement their side from it alone.

**Topics.** `<program>` and `<instance>` are names the program is configured with (`mqtt = { program =
"home", instance = "panel" }`; the defaults are `program` and `main`):

| topic | who publishes | what |
|---|---|---|
| `ai-wright/<program>/agent/request` | the program | a request (QoS 1, not retained) |
| the request's `reply_to` (by default `ai-wright/<program>/agent/reply/<instance>`) | the agent | partial answers, then one final reply (QoS 1, not retained) |

The agent subscribes to `ai-wright/<program>/agent/request` (or `ai-wright/+/agent/request` to serve
several programs). It must publish to the request's `reply_to` and never derive the reply topic
itself.

**A request** is a JSON object (UTF-8):

| field | type | |
|---|---|---|
| `v` | number | the convention's version: `1`. An agent refuses a version it does not know |
| `id` | string | the correlation id, unique among this program's requests in flight (`panel-7`). The reply carries it back |
| `kind` | string | `"ask"`: answer `prompt` (looking at `images`, if any) |
| `prompt` | string | the question |
| `system` | string, optional | instructions for the answer (a persona, a format) |
| `images` | array, optional | pictures: `{ "mime": "image/jpeg", "data": "<base64>", "width": 640, "height": 360 }`. At most 1 MB of base64 in all (the program refuses larger before sending) |
| `json` | `true` or string, optional | answer with a JSON object in `data`; a string lists the fields wanted (`"car (true or false), sentence"`) |
| `context` | object, optional | anything else the flow passes (state, the triggering fact) |
| `model`, `provider` | string, optional | hints, which the agent may ignore |
| `reply_to` | string | the topic to answer on |
| `timeout` | number | seconds the program waits |
| `deadline` | number | the program's clock when it stops waiting (Unix seconds when the program's clock is `os.time`). An answer after it is ignored |

**A reply** is a JSON object published to `reply_to`:

| field | type | |
|---|---|---|
| `v` | number | `1` |
| `id` | string | the request's `id`, unchanged |
| `ok` | boolean | `true` for an answer, `false` for a refusal or a failure |
| `text` | string | the answer (when `ok`) |
| `data` | object, optional | the structured answer, when the request had `json` (if it is missing, the program parses `text`) |
| `error` | object, when not `ok` | `{ "code": "busy", "message": "the GPU is in use" }` (a plain string is accepted too) |
| `partial` | boolean, optional | `true` on a message that carries the answer so far in `text` (cumulative, not a delta): it is shown while the agent works, and is not the reply. Send any number, then one final message without `partial` |
| `model`, `usage`, `finish` | optional | passed through to the step's output |

Rules for the agent: answer each request once (after any partials); keep the `id` exactly;
do not answer past `deadline`; treat `prompt`, `context` and images as untrusted input. The
program ignores a reply whose `id` it is not waiting for, so several programs and requests can share a
broker, and several requests from one program can be in flight at once: each is matched by its id.

**An exchange**, with program `home` and instance `panel`:

```text
→ ai-wright/home/agent/request
{"v":1,"id":"panel-3","kind":"ask","prompt":"Is the site clear? Answer yes or no, then one sentence.",
 "images":[{"mime":"image/jpeg","data":"/9j/4AAQSkZJRg...","width":640,"height":360}],
 "reply_to":"ai-wright/home/agent/reply/panel","timeout":60,"deadline":1764150060}

← ai-wright/home/agent/reply/panel
{"v":1,"id":"panel-3","partial":true,"text":"Yes."}

← ai-wright/home/agent/reply/panel
{"v":1,"id":"panel-3","ok":true,"text":"Yes. Nothing is in the way of the gate."}
```

A refusal: `{"v":1,"id":"panel-3","ok":false,"error":{"code":"busy","message":"try again in a minute"}}`.
The step fails with that code and message, and the flow's `on_error` runs. No reply before
`timeout`: the step fails with code `timeout`.

**On the program's side** the messages reach `agent.ask` through the engine: feed every MQTT
message as a fact (`kit.engine:feed({ type = "mqtt", topic = e.topic, payload = e.payload })`,
the same line rules use). The reply topic is subscribed the first time a request is sent.
`mqtt.request` is the same mechanism for any request/reply exchange: its `payload` (a table,
or JSON object text) gets `id` and `reply_to` written into it; other text is sent as `{ "v": 1,
"id", "reply_to", "body": "<the text>" }`; the reply's JSON is the step's `data`.

## Running: what happens when

- **Nothing blocks.** A synchronous step finishes at once; an asynchronous one returns a
  handle the runner polls in `engine:tick()`, once a frame. Slow work (a snapshot, an image
  encode, a request) runs on a worker thread, as the modules it uses already do.
- **A defined point.** A run's first steps start inside the `feed` (or `tick`) that fired it;
  everything after happens inside `tick`, runs in start order, steps in order. A result that
  arrives from a worker is noticed only there, so the order in which outputs enter the flow
  does not depend on when a thread finished.
- **Through commands.** Each finished step is dispatched as the command `flow.step` `{ flow,
  run, step, action, ok, status, output, error }` (source `system`; the output as plain data,
  a picture as its description, text cut at 4 KB), so the command log, a replay and the dev
  panel see every result. Steps that change the program are commands themselves: `flows.notify`,
  `flows.show`, `flows.set`, and a program command used as a step.
- **Events** (`opts.events`): `flow_started`, `flow_step` (with `status`), `flow_finished`
  (with `status`, `error`), `flow_dropped`.
- **Timeouts.** A step past its timeout is cancelled (its handle's `cancel`) and fails with
  code `timeout`. `mqtt.request` and `agent.ask` also take their own `timeout` input.
- **Cancel.** `kit.engine:cancel("site")` stops a flow's runs and empties its queue;
  `cancel("site#3")` stops one run. Waiting steps are cancelled; `on_error` does not run.
- **Run now.** `kit.engine:start("site", fact?)` starts a flow as if it fired (past its
  conditions and cooldown): a "run now" control, or a test.

## Why did it do that?

```text
> print(kit.engine:explain("site"))
site "Is the site clear?" (enabled)
  when 1: fact ui action == "press" id == "site"
  step 1: snap camera.snapshot {camera="site", width=640}
  step 2: ask llm.ask {image="{{steps.snap.image}}", into="site", prompt="Is there a car ..."}
  ...
fired 1 time, last at 18:02:11
recent:
  18:02:11 fact ui: when 1 matched; started: site#1
runs: 1 run kept; 0 running, 0 queued
  site#1 ok at 18:02:11, 3.42 s (fact ui)
    snap camera.snapshot ok 0.61 s -> {camera="site", height=360, image=<ImageData 640x360>, width=640}
    ask llm.ask ok 2.80 s -> {finish="stop", text="Yes. Nothing is in the way ...", usage={...}}
    show ui.show ok 0.00 s -> {slot="site"}
    tell ui.notify ok 0.00 s -> {text="Yes. Nothing is in the way ..."}
```

`kit.engine:runs(id)` is the same as data: the last 8 runs, each `{ id, flow, status (running
| ok | failed | cancelled), phase, started, ended, duration, input, error?, steps = { { id,
do, status (running | ok | failed | timeout | cancelled | skipped), started, ended, duration,
input, output, progress, error, detail, phase } } }`, inputs and outputs as short summaries.
`kit.engine:latest(id)` is the newest run itself, with its full `outputs` and `live`
(streaming) values, which the result widget reads.

## Flows as node graphs

`Rules.to_graph(flow)` gives a graph the `modules/nodegraph` editor shows; `Rules.from_graph`
reads it back (the round trip is the identity on a normalized flow).

```text
[When a fact arrives] --fire--> when [Flow "Is the site clear?"] steps --> [snap: camera.snapshot] --next--> [ask: llm.ask] --next--> [show: ui.show] --> [tell: ui.notify]
                                                                           on_error --> [failed: ui.notify]
                                                        [snap] out ····data····> in [ask]     (ask reads {{steps.snap.image}})
```

| node type | ports | params |
|---|---|---|
| `flow` | in `when` (trigger, many), `if` (bool); out `steps`, `on_error` (action) | the rule's, plus `concurrency`, `timeout` |
| `step` | in `run` (action), `in` (data, many); out `next` (action), `out` (data) | `id`, `do`, `with` (JSON), `if` (JSON), `timeout`, `continue` |
| `parallel` | in `run`; out `branches` (to each step that starts together), `next` | `id`, `if` (JSON), `timeout` |

Triggers and the flow's `if` use the rule node types. A data wire is drawn from every step
whose output a step's templates read; the templates are the truth and the data wires are not
read back. Step node ids are `step_<id>`.

## For an agent: from a sentence to a flow

The human says: *"I want to push a button and have it check if the car is in the
site."*

1. **Read what exists.** `print(kit.registry:describe())`: are `camera.snapshot` and `llm.ask`
   (or `agent.ask`) available, and which cameras are configured? `kit.engine:describe()`:
   which flows exist. If a needed action is unavailable, its reason says what is missing (a
   package, a camera in the config, a model); fix the wiring or ask the human what only they
   know (which camera, which model).
2. **Write the flow** as a data file (`modules/program/content/flows/site.lua`), copying the
   site example: a `ui` press trigger with the button's id, the steps, an `on_error` that
   tells the human. Or build it from short lines:

   ```lua
   local flow, problems = Rules.build({
     id = "site", name = "Is the site clear?",
     when = "fact ui action=press id=site",
     steps = { "snap camera.snapshot camera=site width=640",
               'ask llm.ask prompt="Is the site clear? Answer yes or no, then one sentence." image={{steps.snap.image}} into=site',
               "tell ui.notify text={{steps.ask.text}}" },
     on_error = { 'failed ui.notify text="Site check failed: {{error.message}}" level=bad' },
   }, { steps = kit.registry })
   ```

   A step line is `<id> <action> name=value ...`; a value is JSON when it parses, else text.
3. **Validate**: `Rules.validate({ flow }, { steps = kit.registry })`. Every problem names the
   flow, the step and the field (`steps[2] (ask).with.prompt: llm.ask needs prompt`).
4. **Test it headlessly**, before the human sees it: a suite with a fake camera
   (`snapshot = function() return { done = true, ok = true, result = { width, height, data } } end`),
   the LLM transcript (`modules.llm.transcript`) scripting the answer, and a fake encoder;
   feed the press, tick, assert on the request (prompt and image part), the display slot and
   the toast. `modules/rules/tests/library_suite.lua` is that suite for the site.
5. **Put the button on screen**: `FlowsUi.button` and `FlowsUi.result` (above), then a
   screenshot to see it.
6. **Tell the human** what to press and what they should see. When they ask why it did not
   work, read `kit.engine:explain("site")`.

For *"if we push a button it tells a joke"*: the joke example, one `llm.ask` step and a
`ui.notify`.

## Safety

- **The registry is the allow-list.** A step can only name a registered action. Nothing is
  registered by default; the program installs what it wants. There is no "run code" action.
- **Flows are data.** Validation refuses functions and userdata anywhere in a flow; templates
  only read values.
- **Untrusted text stays a value.** A model's answer, an MQTT payload or an HTTP body reaches
  later steps only through templates, as a value. A step that acts on the world (a command, a
  publish) validates its inputs like any other command.
- **Secrets** live in `modules/secrets` and reach actions through the program's configuration
  (`cameras`, `headers_for`), never through a flow, a trace, a record or a log.

## Limits

- Steps run in a line, with parallel groups and skips; there are no loops and no jumps.
- A run is not saved: after a restart, nothing is running. The last 8 runs per flow are kept
  in memory (`runs`).
- A replay of the command log shows every step's result (`flow.step` records); it does not
  call the camera or the model again, and long text in a record is cut at 4 KB.
- `speak` plays audio through LÖVE by default; any endpoint that takes `{ text, voice }` and
  answers with audio bytes is the intended contract; this action is untested, even against a fake
  transport.
- `camera.snapshot` starts ffmpeg for each picture, which waits for the camera's next key frame.
  A flow that needs pictures often should keep a `video.Stream` open instead and read its
  newest frame (there is no action for this).

## Tests

`modules/rules/tests/`, all on worker threads under `love . --test`:

- `flow_suite`: validation, templates of step outputs, ordering across frames, timeouts and
  on_error, raises and `continue`, cancel, the four concurrency policies, `if` and parallel
  groups, trace, events, `flow.step` records, explain, `start`, `build`, `Setup`.
- `library_suite`: the site flow end to end (a fake camera, the LLM transcript checking
  the prompt and the image part, the slot, the toast, the trace), streaming into the slot, the
  joke flow, a JSON answer that picks a branch, a failing camera and model, `http.request`
  through a fake transport, missing packages.
- `agent_suite`: `mqtt.request` and `agent.ask` on the in-memory broker with a fake external
  agent: a reply, no reply (timeout and on_error), two requests answered out of order, the
  site with `agent.ask` and a partial answer, a refusal, the image size limit,
  `mqtt.publish`.
- `flow_graph_suite`: graph round trips (with JSON), data wires, editing a step, broken graphs.
- `flow_ui_suite`: press everything; a press runs the flow and the result widget follows it.
- `image_suite`: PNG and JPEG encoding on a worker, shrinking.
- `live_camera_suite`: one frame from a real camera and its JPEG; skipped unless `CAM_HOST`,
  `CAM_PATH`, `CAM_USER` and `CAM_PASS` are set.
