# Development platform

How a person, an agent and a running program work on the same thing at once.

The person uses the program in its window. The agent runs in a real terminal beside it (Pi,
or any tool that speaks MCP) and reaches the program through a small set of tools. Nothing
about the agent is embedded in the program: there is no chat in the window.

```text
 the person                    the agent, in a terminal
     |                                  |  MCP (stdio)
     v                                  v
 program window <-- JSONL files ---->  tools/bridge (love, no window)
     |            .ai-wright/run/
     +-- the ` panel: pause, pin, log, step, reload, test
     +-- screenshots that never include the panel
     +-- a file watcher: saved modules reload, the program does not restart
     +-- worker-thread tests, a ledger of what happened
```

## What is in the box

| Path | What |
|---|---|
| `modules/core/dev/` | program side: the panel, the bridge, reload, tests, ledger, context |
| `modules/core/host.lua` | `host.dev(opts)`: installs the dev layer when the build has one |
| `tools/bridge/` | the MCP server: a LÖVE program with no window, `love tools/bridge --root .` |
| `agent/` (in a program: `.pi/`, `.mcp.json`) | give Pi and Claude Code the program's tools |
| `AGENTS.md`, `START_HERE.md` | what the agent reads first |
| `agent/skills/` (in a program: `.agents/skills/`) | the detailed workflow, loaded on demand |

## Start a program

```sh
tools/new-project.sh "My Program" ~/Projects/my-program
cd ~/Projects/my-program
love .            # the program, in its window
pi                # the agent, in a terminal in the same directory
```

The scaffold is a self-contained program: `modules/core`, the bridge, a reloadable screen, a
pure rules module, content as data files, `assets/` folders, worker-thread suites
(`love . --test`), the docs, `.pi/mcp.json` and `.mcp.json`.

## The dev layer is in every program until it is packaged

Call `host.dev` once, after the LÖVE callbacks are defined (it wraps them):

```lua
local host = require("modules.core.host")
local backend = require("modules.core.backend.love")

local dev = host.dev({
  backend = backend,
  title = "My Program",
  state = function() return program:snapshot() end,           -- program_state, and every pin
  events = function(n) return program.events:recent(n) end,    -- program_events
  pause = function(on) program.paused = on end,                -- the panel and program_time
  step = function(dt) program:step(dt) end,                    -- STEP and program_time
  reload = {
    watch = { "modules/program/" },                     -- a trailing / is a directory: every .lua under it
    ignore = { "modules/program/init.lua" },            -- except the host adapter: it needs a restart
    all = true,                -- optional: any change reloads every watched module together
    rebuild = function() Program = require("modules.program.program"); Program.reload() end,
    snapshot = function() return program:snapshot() end,
    restore = function(s) program:restore(s) end,
    smoke = function() Program.update(0); Program.draw() end,
  },
  ui = ui, audit = audit,                                   -- optional: recent human steps in pins
})
if dev then dev:context({ scene = "menu" }) end
```

`host.dev` returns the dev object, or `nil` when there is nothing to install. Check the
result before using it. It returns `nil`:

- in a packaged build: `tools/package.sh` removes `modules/core/dev`, the specs and every
  module's `tests/` folder, so a shipped program has no panel, no bridge and no `` ` `` key;
- in an automated run (`--drive`, `--shot`, `--test`, `--spec`), which must not depend on a
  development session;
- with `--no-dev` or `AI_WRIGHT_DEV=0`.

Every option but `backend` is optional. A program that passes only `backend` still gets the
panel, pause, pins with a frame, the log, screenshots and tests; STEP and RELOAD are
disabled.

A program with an on-demand frame loop (`loop.run` with `needs_frame`) asks the dev layer
too, or the agent's requests wait for the next mouse move:

```lua
if dev and dev:wants_frame() then return true end
```

## The ` panel

`` ` `` pauses the program and opens the panel. `` ` `` or Esc closes it and resumes.

| Control | What it does |
|---|---|
| note field + **PIN** | Capture this moment for the agent. Enter in the field pins too. |
| **RESUME** | Close the panel and unpause. |
| **STEP** | Advance one frame while paused (needs `step`). |
| **RELOAD** | Reload every watched module now (needs `reload`). |
| **TEST** | Run every suite on worker threads; the result is a log line. |
| filter | Everything / Errors and warnings / What the agent did / Commands and events / Pins, reloads, tests. |
| the log | What happened, newest at the bottom; errors in red. |

### Pin: "look at exactly this"

A pin is how the person shows the agent what they see. Pause on the moment, optionally type
a note ("the timer overlaps the health bar"), press PIN. The program then:

1. captures the frame **without the panel**: the picture is the program as the person sees it;
2. records the state (`state()`), the frame, tick and scene, and the person's last steps
   (when an `audit` is attached);
3. writes it to `.ai-wright/run/pins/pin-NNN.json`;
4. copies one line to the clipboard: `See pin 3 in the running program: <note>`.

The person pastes that line into the terminal, or just says "look at my pin". The agent
calls `program_pin` and receives the image, the state and the note. `program_pin { n = 2 }`
returns an earlier one; the last 20 are kept. The latest pin is also part of
`program_context`.

### The log

The panel's log is the ledger (`.ai-wright/run/ledger.jsonl`), read live: commands, events,
errors, reloads, test results, pins, and **every tool call the agent makes** (kind
`agent`: `tool_request` with the names of its arguments, never their values, and
`tool_response` with its duration; a request answered in a later frame logs only
`tool_request`). The person can see what the
agent is doing to the program, and the agent reads the same records with `program_logs`.

Write a fact from program code with `dev:log(kind, name, data)`. The "Commands and events"
filter shows records of kind `command` or `event`.

## The agent's tools

| Tool | What it does |
|---|---|
| `program_pin` | what the person pinned: frame, state, note, recent steps |
| `program_screenshot` | the current frame as an image; the panel is never in it |
| `program_state` | data-only state snapshot |
| `program_logs` | recent ledger records |
| `program_events` | recent program events |
| `program_context` | a token-budgeted packet: state, events, logs, last screenshot, latest pin |
| `program_reload` | reload now: the given paths, or every watched module |
| `program_resume` | leave the error state: continue, or `restart = true` to rebuild the scene first |
| `program_test` | run suites in the engine, on worker threads |
| `program_time` | pause, resume, step |
| `program_control` | lock, warn or unlock the window for human input |
| `program_text` | the text field the person is in: text, caret (offset, line, col), selection, line, rect |
| `program_text_edit` | type into or edit that field the way typing does; the person can Ctrl+Z it |
| `program_ui` | the interface as data: every control's id, role, label, value, rect, state, actions; layers |
| `program_act` | do one thing to the interface as a person would (press, type, drag, tap, pinch...); answers what changed |
| `program_steps` | what the person did, as semantic steps, with a cursor so nothing is missed or repeated |
| `program_watch`, `program_unwatch`, `program_watches` | listen for something the person does; hits reach the agent through `program_wait` or by following `watch.jsonl` ("Watches" below) |
| `program_wait` | wait (long poll) for the next watch hit |

Add the server to an MCP client (a created program already has it in `.pi/mcp.json` for Pi and `.mcp.json` for
Claude Code):

```json
{
  "mcpServers": {
    "ai-wright-program": {
      "command": "love",
      "args": ["tools/bridge", "--root", "."]
    }
  }
}
```

The server is Lua, run by LÖVE with no window (`tools/bridge`); nothing else needs
installing. It takes `--root DIR`, not `--game`: LÖVE reads `--game` itself and would run
that directory instead. `love tools/bridge --test` runs its tests against a fake program.

Pi names the tools `mcp__ai-wright_program__program_screenshot` and so on. Run Pi once in the program
root and accept the trust prompt so it loads `.pi/mcp.json`; Claude Code asks once to
approve the project's `.mcp.json`.

The tools need a running program: start `love .` first. A program that starts later ignores
requests left over from before it started.

### Seeing what the person sees

A screenshot is the frame the person would see with the panel closed, whether or not the
panel is open: the panel is left out of the frame that is captured and returns on the
next. While paused, successive screenshots are the same frame, so the agent can look,
change something, reload and compare against a still picture.

### The window lock

`program_control { mode = "locked" }` blocks human input and shows a banner; `"warn"` allows
input with a warning; `"off"` clears it. An agent locks the window while it drives the
program and unlocks it when it is done. Nothing locks the window implicitly. The program passes
`control` and `ui` to `host.dev` to enable it; see [`AI_CONTROL.md`](AI_CONTROL.md).

### Typing for the person

When the person asks the agent to type, fix or change text in the field they are in ("fix
the typo on this line", "replace that with my address"), the agent calls `program_text` to see
the field and then `program_text_edit`. Both work on the focused field, or `{ id = ... }`.

`program_text` returns `id`, `label`, `multiline`, `read_only`, `max_length`, `text`, `length`,
`caret = { offset, line, col, rect }`, `selection = { from, to, text }` (or none),
`current_line`, `line_count` and the field's `rect` in screenshot pixels. Positions are
characters, never bytes: an offset counts the characters before it, lines are 1-based, and
`col` counts the characters before the caret on its line.

`program_text_edit { op = ..., ... }` ops: `insert { text }` at the caret, `replace_selection
{ text }`, `replace_line { line?, text }` and `delete_line { line? }` (the caret's line by
default), `replace_range { from, to, text }`, `set_text { text }`, `set_caret { offset }` or
`{ line, col }`, `select { from, to }` or `{ line }`, and `undo`. A change is queued as agent
input (`source = "agent"`) and the field takes it on the next frame through the same path as
typing, so read-only, `max_length`, the program's `changed` return and undo apply: the person's
Ctrl+Z takes back exactly the agent's edit. The answer is the field after that frame, with
`applied`; a field that refused the edit is an error that says why. Each edit is a ledger
record (kind `agent`, `text_edit`) and, with an audit, agent-tagged `type` steps and a note.
A locked window still takes the agent's edit.

A password field never returns its text, only its length, and refuses edits unless the program
passes `allow_secret_text = true` to `host.dev`; even then nothing it types is logged or
audited. The tools need the program's `ui` passed to `host.dev`. The Lua side is
`modules/core/dev/text.lua` (`Text.describe`, `Text.edit`, `Text.settle`).

### Reading and operating the interface

`program_ui` and `program_act` are how the agent sees and uses the program's controls without guessing
from pixels. Read with `program_ui`, act with `program_act`, and take a `program_screenshot` (or
`program_act { shot = true }`) only to judge how something looks. They need the program's `ui` (pass it
to `host.dev`, or call `dev:attach_ui(ui)` once the program has made it, as the gallery does in
`love.load`).

`program_ui { id?, depth?, visible_only?, roles?, max_nodes? }` is the last drawn frame: `screen
{ w, h }`, `scale`, `focus`, `hover`, and `nodes`, each with `id`, `role`, `label`, `value`,
`rect = [x, y, w, h]` (screenshot pixels), `focused`, `hovered`, `disabled`, `checked` (checkbox,
switch), `selected` (row, tab, radio), `secret`, `actions` and `children` (rows under their list,
tabs under their tablist). A menu, dialog or window's controls are under `layers` (bottom to
top), `top_layer` names the top one and `modal` the topmost that captures input. Empty and
false fields are left out; `id` gives one control's subtree, `depth` limits nesting (`more`
counts what was cut), `roles` keeps only some roles. A password field never shows its value.

```json
{"focus":"check","frame":243,"scale":1,"screen":{"h":760,"w":1180},"top_layer":"dialog:confirm","modal":"dialog:confirm",
 "nodes":[{"id":"check","role":"checkbox","label":"Checkbox with a label","checked":true,"focused":true,
   "rect":[307,208,404,24],"actions":["press"]},
  {"id":"pages","role":"list","label":"Sections","value":1,"rect":[20,50,251,664],"children":[
   {"id":"pages:1","role":"row","label":"Controls","selected":true,"rect":[20,50,251,34],"actions":["press"]}, ...]}],
 "layers":[{"id":"dialog:confirm","modal":true,"capture":true,"nodes":[...]}], "count":42, "clock":{...}}
```

`program_act { action, target, ... }` performs one step through `modules.core.automation`, the same
events a person makes: `press`/`click` `{ button = 1|2|3, double, mods }`, `set_value { value }`,
`focus`, `type { text }`, `key { key, mods }` (`"ctrl+s"` works), `scroll { dx, dy }`,
`drag { to }`, `hover`, and touch: `tap`, `touch_drag { to }`, `swipe { dx, dy }`,
`long_press { seconds }`, `pinch { from, to }`, `rotate { radians }`. `target` (or `id`) is an
exact id, a selector (`"label=Save"`, `"role=checkbox"`, `{ "role": "tab", "label": "Lists" }`, a
plain label) or `{ x, y }`; `type`, `key` and `scroll` may leave it out. The step is queued and
played over the program's next frames (a press is down, up and a settle frame), tagged `source =
"agent"`: a locked window still takes it, the audit records it as the agent's, and the person's
watches ignore it. The answer comes after the frame that shows the result:

```json
{"ok":true,"applied":true,"action":"press","target":{"id":"pages:3","role":"row","label":"Lists"},
 "focused":"pages","focus":{"from":"check","to":"pages"},
 "changed":[{"id":"pages","field":"value","from":1,"to":3},{"id":"pages:3","field":"selected","from":false,"to":true}],
 "appeared":["..."],"appeared_count":58,"gone":["..."],"frames":8,"frame":243,"clock":{...},"shot":{"path":"...png"}}
```

`tree = true` adds the target's subtree after the step, and `shot = true` a screenshot (the MCP
answer carries the PNG first). A target that is not there is an error with close matches: `no
control matches svae. Close matches: save (Save)`. A password field refuses `type` and
`set_value` unless the program passes `allow_secret_text`. `host = true` sends the step through the
host instead (`love.event.push`: the program's own LÖVE callbacks, untagged), as if the person did
it: a lock blocks it and watches hit. It is for testing the program's input wiring and the agent's
own watches, never for working around a lock. The Lua side is `modules/core/dev/uitree.lua` and
`modules/core/dev/act.lua`.

## Working alongside the human

The agent can run beside the person and see what they did, when, and react to it.

**Steps.** In a development run with a Ui, the dev layer attaches an audit
(`modules/core/audit.lua`; `audit = false` turns it off) that writes down what the person does
in the interface's terms: `click` (target id, `role`, `label`, `click_count`, `button`), `type`
(the text, `<secret>` in a password field), `key`, `scroll`, `focus`, `change` (a checkbox,
switch, slider, spinbutton or select took a `value`, with `from`; a row, tab, radio or tree item
became `selected`), `gesture` (`tap`, `swipe`, `touch_drag`, `long_press`, `pinch`, `rotate`, with
`dx`, `dy`, `seconds`, `fingers`), `layer_open` / `layer_close` (a menu, dialog or window) and
`error` (the program stopped). Each step has a `seq` that only grows and a `source`: `human`, `agent`
(automation and the agent's tools), `program` (a value changed with no input), `system`. A slider
dragged is one `change`, not one per frame.

`program_steps { since?, limit?, agent? }` returns `{ steps, cursor, more?, missed?, reset?, now }`.
Pass `cursor` back as `since` next time: every step after it comes exactly once (`more` means
call again now). The cursor is `"run:seq"`: one from before the program restarted is not this run's,
so the answer starts over from the oldest step kept and says `reset = true`. Without `since` it
is the latest steps. The agent's own steps are left out
unless `agent = true`.

**Clocks.** Every step, ledger record (so every log and event), watch hit, screenshot
descriptor, `program_ui` and `program_act` answer carries the same block, and `program_state` and
`program_context` carry it as `now`:

```json
"clock": {"wall": "2026-11-26T09:49:34.492-06:00", "uptime": 23.544, "frame": 1404, "program": {"paused": false}}
```

`wall` is local time with milliseconds and the UTC offset, `uptime` seconds since the program
started (monotonic), `frame` the dev layer's frame count (the one pins and screenshots use), and
`program` the program's own clock: `host.dev { program_clock = function() return { tick =, time =, paused
= } end }`, or else the `tick` given to `dev:context` and whether the program is paused.
(`modules/core/dev/clocks.lua`.)

**Watches.** `program_watch { match, once?, note?, cooldown?, agent? }` listens for a step:
`match` has any of `id`, `id_prefix`, `role`, `label` (part of it, any case), `action` (`press`,
`change`, `focus`, `type`, `key`, `scroll`, `gesture`, `layer_open`, `layer_close`, `error`),
`value`, `gesture`. It answers `{ watch = { id, ... }, file }`. Each matching step is a hit:

```json
{"hit":2,"watch":"w2","note":"the human toggled sound","step":{"action":"click","target":"check","role":"checkbox",
 "label":"Checkbox with a label","source":"human","seq":47,"clock":{...}},"clock":{...}}
```

The agent's own `program_act` steps never hit a watch unless it set `agent = true`, so a reaction
cannot wake itself. A hit is delivered two ways:

- one JSON line appended to `.ai-wright/run/watch.jsonl` (a stable path; past 1 MB it moves to
  `watch.jsonl.1`). In Claude Code, the Monitor tool follows it and wakes the agent on every
  line:

  ```text
  Monitor  command: tail -n0 -F .ai-wright/run/watch.jsonl
  ```

  (from the program root; `-n0` skips old hits, `-F` survives the file being replaced).
- `program_wait { watch?, timeout? }` (default 60 s, at most 300) returns `{ hits, clock }` as soon
  as there is a hit it has not handed out yet, at once if one is waiting, or `{ hits = [],
  timed_out = true }`. Hits that arrive between two waits are kept for the next one. A wait the
  client cancels (or the bridge gives up on) is dropped in the program too, and a hit the program sent
  to a wait nobody was still on is sent again: the bridge tells the program the newest hit the agent
  really got. A program that draws on demand keeps its heartbeat fresh from `dev:wants_frame()`
  while it waits, so a long wait is not taken for a dead program.

`program_unwatch { id }` removes one; `program_watches` lists them with their hit counts.

**In the program.** The same matcher is the audit's, so a program can feed a person's action straight
into something that reacts, such as an in-program model (`modules/llm`, `docs/LLM.md`); core does not
depend on it:

```lua
local Agent = require("modules.llm.agent")
local agent = Agent.new({ client = client, system = "You are the ship's computer. Answer in one line." })
local audit = dev and dev.audit or require("modules.core.audit").new({ ui = ui }):install()

audit:watch({ id_prefix = "console:", action = "press" }, function(step)
  agent:observe({ pressed = step.label, at = step.clock and step.clock.wall })
  if not agent:busy() then agent:send("The captain pressed " .. tostring(step.label) .. ".") end
end, { cooldown = 2 })
-- each frame: client:update(dt); agent:update(dt)
```

`audit:watch(match, fn, { once, cooldown, agent })` returns an id for `audit:unwatch(id)`;
`fn(step, watch)` runs as the step is recorded, during the frame's input handling.

## Reload without a restart

The program watches the files in `reload.watch`. When one is saved, by the agent or anyone,
the program reloads it at the next frame and logs the result. Nothing has to tell the program
what changed. `program_reload` and the RELOAD button force it. A watched directory (a path
ending in `/`) includes every `.lua` under it, including files added later, so a new module
needs no edit to the watch list.

### What reloads, and what needs a restart

| You changed | Result |
|---|---|
| a screen, scene, system, rule or tuning module under the watched tree | reloads on save |
| a content data file under a watched tree | reloads when `rebuild` loads content again |
| a new `.lua` file under a watched directory | watched as new code; reloads; no watch-list edit |
| `main.lua` or `conf.lua` | restart |
| the host adapter (`modules/program/init.lua`: LÖVE callbacks, services, `host.dev`) | restart |
| the watch/ignore list, `host.dev` options, window settings, enabled LÖVE modules | restart |
| `tools/bridge` or its transport | restart |
| a state shape the `restore` step cannot reconcile | restart |
| shaders, audio, GPU resources | reload only with a rebuild/dispose path (`assets:release()`) |

Everything under the program layer reloads **except the one host adapter**. `main.lua` is a
bootstrap, `conf.lua` is window settings, and the host adapter is wiring. They are kept small
so that the answer for a feature is "write a module", never "edit the host".

### Writing code that reloads

1. **Keep the host thin.** `main.lua` requires the program and calls `install()`. The host
   adapter creates services, defines the LÖVE callbacks, calls `host.dev` and nothing else
   that has behaviour. If you are about to add a feature there, add a module and call it.
2. **Watch the layer, not a list of files.** `watch = { "modules/program/" }` plus
   `ignore = { "modules/program/init.lua" }` (the scaffold's setting). Adding a module then
   needs no change to the bootstrap, which is the change that would have needed a restart.
3. **Reload the layer together.** `all = true` when modules require one another, as program
   modules usually do: each keeps the copy it required at the top, so reloading one alone
   leaves the others talking to the old one.
4. **Rebuild every owner in `rebuild`.** Re-require the modules that own long-lived state,
   load content again, and invalidate the Ui/scene stack. A module the host captured at
   startup is not reloadable; a module `rebuild` re-requires is.
5. **No module-level mutable state and no long-lived closures** to functions in a module that
   will be replaced. Subscribe after the rebuild and drop the old subscriptions.
6. **After a reload**, call `jobs:reload()` so workers read the new code, `scenes:reload()` to
   rebuild the scene stack, and `assets:release()` if media changed.
7. **Prove it.** Save the file and read `program_logs` (kind `reload`) or call
   `program_reload`. A clean `love . --test` does not prove that the running program picked the
   change up.

The scaffold from `tools/new-project.sh` (and `programs/dev_console` in the toolkit) is
configured this way; copy its shape rather than writing a watch list from scratch.

## Reload contract

A reload is a transaction:

1. snapshot state (optional)
2. invalidate the changed modules in `package.loaded`
3. rebuild the owners (Program, scene, systems)
4. run a smoke frame (optional)
5. commit the new generation, or restore the old modules and rebuild them

The stable bootstrap must keep `main.lua` and `conf.lua` outside the reload set. Keep
`love.*` callbacks thin:

```lua
function love.update(dt) Program.update(dt) end
function love.draw() Program.draw() end
```

Reloadable modules must be factories. A long-lived object must not capture a function
from a module that will be replaced. Event subscriptions must be scoped to a generation
and removed on rebuild. GPU/audio resources need a rebuild or dispose path.

Restart instead of reloading when the change is to `main.lua`, `conf.lua` or the host
wiring in `init.lua`; the dev bridge or its transport; window settings or which LÖVE
modules are enabled; or a state shape the `restore` step cannot reconcile. Reload for
screens, layout and theme; scenes and systems built from factories; rules; content and
tuning.

After a reload, call `jobs:reload()` so worker threads read the new code, `scenes:reload()`
to rebuild the scene stack, and `assets:release()` if media changed.

## When the program breaks

In a development run (`host.dev` returned a dev object) the program's `update`, `draw`, input
callbacks, `step`, `pause` and `restart` all run through one guard (`modules/core/guard.lua`,
installed by `Dev:install`). A runtime error there does not end the process.

**What the AI gets.** Every error is a ledger record, kind `error`, event `runtime`, with the
message, the traceback, `where` (update, draw, keypressed, ...), `file`, `line`, `frame`, the
reload `generation`, and `artifact`: `artifacts/error-NNN.json` holds the failure and the
`state` at that moment. An error during `draw` also captures the partial frame (`screenshot`).
The program also writes it to the wire as an event, which the MCP server does not pass on: the
agent learns of it from the tools (`program_logs`, `program_context`). Then one of two things happens:

- **Rolled back.** If the error came within `rollback_seconds` (10) *and* within
  `rollback_frames` (120 drawn frames) of a reload that committed, that reload is undone (both
  must hold: a program that draws on demand can take hours over 120 frames, and rolling back then
  would throw away what the person did since): the modules it replaced are
  put back, rebuilt, and the state snapshot from just before it is restored
  (`Reload:revert`). The program keeps running on the old code; the ledger says `reload
  rolled_back` with the generation and the error. The file on disk is unchanged: fix it and
  save again.
- **Error state.** Otherwise the program is no longer called: no update, no draw, no input.
  Everything else keeps working: the bridge, every `program_*` tool (state, logs, events,
  context, screenshot, reload, test, time, control, pin), the file watcher and the `` ` ``
  panel. The heartbeat (`status.json`) carries `broken` with the one-line summary.

**What the human sees** in the error state: a plain screen, no traceback. "The program hit an
error. The AI has the details.", one line saying where ("It stopped while drawing in
modules/program/ui.lua line 42."), and "Tell the AI what you were doing; the program carries on
when it is fixed. Press R to try again, ` for the dev panel."

**How it resumes.** A reload that succeeds (a saved file, `program_reload`, the RELOAD button)
leaves the error state and the program carries on from the state it stopped in. `program_resume`
continues as is; `program_resume { restart = true }` first calls `opts.restart` (or the reload
adapter's `rebuild`). R on the error screen is the human's `program_resume`. If the code fails
again, it is the error state again; code reloaded out of the error state is never rolled
back into the code that broke.

**What still ends the process** (exit 70, the `--error-file` document, as before): an error
in `conf.lua`, `main.lua` or `love.load`; in the dev platform itself (the bridge, the panel,
the ledger); in a callback the program defined after `host.dev`; and every error in a release
build, which has no dev layer. `host.dev({ safe = false })` turns the guard off in a
development run too.

**Hangs.** The guard sets a count hook while program code runs: every 100k VM instructions it
reads the clock, and past `hang_seconds` (5) it raises "frame exceeded 5s (possible
infinite loop) at file:line", which is then an error like any other. **LuaJIT runs hooks only
in the interpreter**: a loop the JIT has compiled (most tight loops, and loops that call
LÖVE functions) and a blocking C call never see it. For those a watchdog thread
(`modules/core/dev/watchdog.lua`) watches each call into program code from outside: after
`hang_seconds` + 1 s it writes a `hang` record (`interruptible = false`, `where`) to the
ledger and the bridge, and after `exit_seconds` (30) it ends the process as `crash.lua`
does (stderr, error file, exit 70, ledger `hang_exit`), so a frozen window never waits
forever. Such a hang can be detected and ended, not interrupted. A call that is *meant* to block,
such as the native file dialog (`filedialog.open { native = true }`) waiting for the person, goes
through `Guard.blocking(fn, ...)`: the hook is off for it, the watchdog stands down
(`Watchdog:stand_down`), and both timers start again after it. Use it for any such call of your
own; nothing else may block the frame (`docs/THREADING.md`). A `thread = false` test suite
(`program_test`) runs contained the same way, and its hang timers and the heartbeat are renewed
before each case, so only a single stuck case fails. On the MCP side, a request
that has waited 5 s while `status.json` is older than 5 s fails with "program not responding
(last heartbeat Ns ago)" instead of waiting for its timeout. The bridge does not start the
program, so it cannot restart it: start `love .` again.

**Threads.** A job's error is already data (`job.ok == false`). A worker thread that dies
fails its job and the pool starts another; LÖVE's default `love.threaderror` would then
raise on the main thread and end the program. `host.start` replaces that default in every run,
release builds included, with one that logs `thread_error`; the dev layer adds the ledger
record and the bridge event. A program's own `love.threaderror` is kept and still called.

**Configuration**: `host.dev({ ..., safe = { hang_seconds = 5, check_every = 100000,
rollback_seconds = 10, rollback_frames = 120, exit_seconds = 30, watchdog = true } })`;
`hang_seconds = false` drops the hook, `rollback_seconds = false` or `rollback_frames = false`
drops that limit on a rollback, `exit_seconds = false` keeps the watchdog from ending the process,
`safe = false` turns the whole thing off.

**Cost**: a guarded call and a watchdog enter/leave pair each cost well under a microsecond;
compiled code runs at the same speed with the hook set, and interpreted code is a few percent
slower.

## Testing

`program_test` and the TEST button run every `*_suite.lua` the program has (or the list passed
as `tests = ...`) on worker threads while the program keeps drawing; `program_test { suite = "modules.program.tests.rules_suite" }`
runs one. With no program running, `love . --test` runs every suite with no window. How to
write suites and which level of test to use are in [`TESTING.md`](TESTING.md).

## Logging

The dev platform writes `.ai-wright/run/ledger.jsonl` with the common envelope:

```json
{"v":1,"seq":7,"ts":"...","mono_ms":184023,"run":"run-...","session":"...",
 "frame":120,"tick":80,"level":"info","kind":"command","event":"move",
 "data":{"unit":"u1","x":100,"y":50},"ok":true}
```

Every record is redacted before it is written: values under secret-named keys (`password`,
`token`, `api_key`, `authorization`, ...) become `"<redacted>"`, and `Bearer ...` inside a
string is masked (`Ledger.new{ redact = fn }` replaces the rule). Past 8 MB the file rotates
to `ledger.1.jsonl` and `ledger.2.jsonl`. A line on the bridge channel that is not JSON is
logged as `agent`/`malformed_record`, not dropped silently.

`program_context` builds a bounded packet from the ledger, state, events, logs, artifacts,
the last screenshot and the latest pin. If the program passes an `audit`, the packet and every
pin also carry the recent semantic user steps. High-frequency records should be sampled or aggregated; errors
should carry a traceback and artifact path.

Write a fact from program code with `dev:log(kind, name, data)`. Include `frame`, `tick`,
`scene` and a duration where they apply; never a secret; never one record per projectile.

## Prompting and guidance

`AGENTS.md` is loaded by the harness as project context and states the rules;
`START_HERE.md` is the orientation it points to.

The `ai-wright-program-dev` skill loads the detailed workflow on demand. Prompt templates:

- `/build-program [idea]`
- `/fix-visible-bug [problem]`
- `/review-architecture [scope]`

## Development mode checklist

- [ ] The program runs with `love .`.
- [ ] `host.dev` is called once, after the LÖVE callbacks are defined.
- [ ] `` ` `` pauses and opens the panel; PIN writes a pin and `program_pin` returns it.
- [ ] Saving a watched file reloads it; the log says so.
- [ ] `program_state` returns a useful, bounded snapshot.
- [ ] A logic suite runs on a worker thread.
- [ ] `.ai-wright/run` is in `.gitignore` (runtime artifacts and IPC files are not source).
- [ ] `.pi/mcp.json` / `.mcp.json` point at the bridge (`love tools/bridge --root .`).
- [ ] `tools/package.sh` output has no `modules/core/dev`.
