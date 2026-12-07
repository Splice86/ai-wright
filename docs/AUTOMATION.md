# Driving a view: plans, verdicts, logs and screenshots

`modules/core/drive.lua` runs a **plan**: JSON in; a report, a log and PNGs out. An agent that cannot host Lua writes
a file, launches the application, reads the report. Every run **ends by itself** and **writes down what it did**;
that is the part to read first, because it is what makes a failed run debuggable instead of a hang.

```json
{
  "report": "/tmp/report.json",
  "steps": [
    {"action": "click", "target": "id=again"},
    {"action": "check", "target": "id=again", "expect": {"label": "Greet again"}},
    {"action": "shot",  "path": "/tmp/hello.png"}
  ]
}
```

```sh
cd /path/to/ai-wright
love programs/starter --drive /tmp/plan.json --log-file /tmp/run.log --error-file /tmp/run.error.json
echo $?          # 0 passed, 1 a step failed, 2 the plan could not run, 70 crashed, 71 timed out
```

(`lovec` instead of `love` on Windows prints to the console. A program is `love . --drive plan.json` from its own root,
once it calls `host.driver` (the `tools/new-project.sh` scaffold does).
In the toolkit repository, run from the root so `modules.core` is found; `tools/run-program.sh` stages the module tree and
works from anywhere on POSIX.)

## Two ways to drive

Both go through the same input path a person uses.

**In process**, from Lua, with `modules.core.automation`. This is what a headless suite
uses (`Testkit.screen` returns one of these bots; see [`TESTING.md`](TESTING.md)):

```lua
local bot = automation.new({ ui = ui, build = draw_frame })

bot:click("label=Save")                 -- or "#save", "role=button", "text=untitled"
bot:type("hello")
bot:key("ctrl+s")
bot:drag("#rows:1", "#rows:4")
bot:check("#name", { value = "hello" }) -- returns ok, message; never throws
bot:shot("/tmp/after.png")               -- a real backend screenshot
local map = bot:describe()               -- frame, focus, size, every semantic node
```

Selectors are semantic: `"#id"`, `"role=button"`, `"label=Save"`, `"text=Save"`, or a table
such as `{ role = "textbox", label = "Name" }`. A plain string tries the id, then an exact
label, then a label substring. Nothing in a plan depends on a pixel position, so a layout
change does not break an agent's script.

**Out of process**, with a JSON plan, when the real window, backend or host is what is
being tested. The rest of this document is about plans.

The toolkit's own plans, for the gallery: `plans/tour.json` (18 steps: a field, a reordered
list, the file dialog, pages), `plans/pickers.json` (15: calendar, colour, tabs, a rich-text
link), `plans/everything.json` (29: every control family, a dock drag, a dialog) and
`plans/actions.json` (13: a touch tap and the accessibility actions). Run one with
`tools/drive.sh plans/tour.json`.

If a control cannot be named, checked or clicked through this surface, it is not finished.

## Every run has an end, and a record

A run an agent starts must never wait for a click. Three things guarantee that.

**Errors end the process.** LÖVE's default error handler draws the traceback in a window and *waits*. Ours
(`modules/core/crash.lua`, installed from every `conf.lua` before anything can fail) prints the error and the stack to
stderr and exits **70**. That covers the failures a handler installed later never sees: a `require` that cannot find
its module, a syntax error, an error in `conf.lua`. With `--error-file PATH` (or `AI_WRIGHT_ERROR_FILE`) it also writes

```json
{"ok": false, "exit": 70, "error": "main.lua:12: attempt to ...", "traceback": "..."}
```

**Crashes are kept for the next start.** The same handler files each crash as one JSON file in the save
directory, `crash-reports/<id>.json` (`{version, id, time, error, traceback, program, platform, args}`, arguments
that look secret redacted), and keeps the newest 10. On someone else's machine that is the only record left, so
on the next start the program can list them (`crash.reports()`, newest first), read one (`crash.read(id)`), show or
send it (its own choice; nothing is ever sent by the toolkit), and delete them (`crash.clear(id)`,
`crash.clear_all()`). Filing never changes the printed error or the exit code. Turn it off with
`reports = false` in `crash.install` / `view.install` / `host.start`, or `AI_WRIGHT_CRASH_REPORTS=0`.

**Runs with an end in mind have a deadline.** `--drive` defaults to `--timeout 120` and `--shot` to `--timeout 30`.
At the deadline the process logs, writes the error file (exit 71) and quits. `--timeout N` sets it anywhere,
`--timeout 0` turns the default off, and an interactive window (no `--drive`, no `--shot`) has none.

**Every exit is recorded.** One funnel, `run.quit(code, reason)`, logs `exit {code, reason}` before it ends the
process, so the last line of a log says how the run ended.

| exit | meaning |
|---|---|
| `0` | the plan passed, the screenshot was written, or a person closed the window |
| `1` | a plan step failed, or a screenshot was not written |
| `2` | the plan could not be read or set up, or the runner itself raised |
| `70` | an error reached the error handler (crashed) |
| `71` | the watchdog ended it (`--timeout`) |

### The log

`--log-file PATH` (or `AI_WRIGHT_LOG_FILE`) writes **JSON Lines**, flushed per line so a killed process has still
written everything before it; `--log-level debug|info|warn|error` (default `info`). `error` is also echoed to
stderr. Logging never raises.

```json
{"t":"2026-11-02T18:13:48Z","ms":3654,"level":"info","event":"remote","name":"notes","verb":"press","ok":true}
```

| event | fields | when |
|---|---|---|
| `start` | argv, cwd, platform, love, timeout, drive, shot | the process began |
| `exit` | code, reason | it ended |
| `crash` | error, traceback | the error handler ran |
| `timeout` | seconds, error | the watchdog fired |
| `step` | index, action, window, target, ok, error | a plan step finished |
| `launch` | window, command | a plan started a process |
| `request` | seq, action, id, ok, error | a window applied a driver's request |
| `remote` | window, verb, target, seq, ok, reason | a driver's request was acknowledged |
| `shot` | index, phase, window, path, error | an automatic screenshot was taken or failed |
| `redraw` | state, reason, fps | something started or stopped asking for continuous redraw (debug) |

## The plan

```text
{ "report":      "/abs/report.json",              optional: also written here
  "windows":     { "<name>": { prefix, launch?, timeout?, lifetime?, keep? } },    other processes, below
  "screenshots": { "dir": "/abs/dir", "on": ..., "when": ... },                    automatic pictures, below
  "steps":       [ step, ... ] }
```

A bare array of steps is also a plan. A step is an object, or (this window only) a string `"action:arguments"`:
`"click:id=again"`, `"type:hello"`, `"key:ctrl+s"`, `"menu:File>Save"`, `"wait:0.5"`, `"shot:/tmp/a.png"`.

Every step reports its own verdict **and the frame it happened on**. A failing step stops the plan unless it says
`"continue": true`. A step that *raises* (no such element, a window that never answers) is a failed step with its
message in the report, not a crashed host with no report; a missing element's message lists what **is** there.

### Selectors

`"save"` (an id, then an exact label, then a label substring), `"#save"` (id only), `"id=save"`, `"role=button"`,
`"label=Save"`, `"text=Save"` (any field: `key=value`), or an object `{"role": "button", "label": "Save"}`.
An element with no id is invisible to a plan, which is the same sentence as "you cannot test what you did not name".

### Actions

| step | fields | does |
|---|---|---|
| `click` | `target`, `mods?`, `button?` | click the element |
| `click_at` | `x`, `y`, `mods?`, `button?` | click a point (in the target window's coordinates) |
| `move` | `x`, `y` | move the pointer |
| `type` | `text` | type into the focused element |
| `key` | `key`, `mods?` | press a key: `esc`, `enter`, `ctrl+s` |
| `scroll` | `dy`, `target?` | wheel over the element, or the pointer |
| `drag` | `from`, `to`, `mods?`, `button?` | press on `from`, release on `to` (selectors or `{x, y}`) |
| `focus` | `target` | give the element keyboard focus |
| `tap` | `target` | tap with a finger, not a mouse |
| `touch_drag` | `target`, `to`, `steps?`, `hold?` | a finger pressed on `target`, slid to `to` (selectors or `{x, y}`), lifted: drags a slider, pans a list |
| `swipe` | `target`, `dx`, `dy`, `frames?` | a flick, lifted while moving: a scroll view coasts, a recogniser sees `swipe` |
| `long_press` | `target`, `seconds?` | a finger held still (default 0.8 s): a context click, or `ui:held(id)` |
| `pinch` | `target`, `from`, `to`, `steps?` | two fingers about `target`, `from` px apart to `to` px apart |
| `rotate` | `target`, `radians`, `distance?`, `steps?` | two fingers about `target`, turned (clockwise positive) |
| `press` | `target` | accessibility press |
| `set_value` | `target`, `value` | accessibility set value |
| `increment` | `target` | accessibility increment |
| `decrement` | `target` | accessibility decrement |
| `wait` | `seconds` | let frames pass |
| `shot` | `path` (absolute) | write a PNG of the window. `screenshot` is the same step |
| `check` | `target`, `expect?`, `exists?` | assert on an element; never throws. `expect` is the same step. A field may be `{"contains": "text"}` (below) |
| `note` | `text` | put a sentence in the trace |
| `menu` | `path` | open menus by label and press the last: `["File","Save"]` or `"File>Theme>Dark"` |
| `menus` | | open every menubar entry, submenus included, record the tree of labels, press nothing |
| `launch` | `window` | start the window's process and wait for it (see below) |
| `wait_window` | `window`, `seconds?` | wait for the window's first snapshot |
| `quit_window` | `window`, `code?` | ask the window's process to exit |

`drive.docs()` is this table, and `spec/drive_spec.lua` fails if a step is missing from this file.

**Menus are discovered, not guessed.** A dropdown's items exist only while it is open, so a plan cannot name them
in advance. `menus` opens each menubar entry in turn (and each submenu: an item with `haspopup`), records
`{label, id, disabled, haspopup, items}` in the report's trace, and closes everything with Escape. It never presses a
leaf, so listing the menus cannot run a command. Then `menu` presses one by its labels.

## Several windows: separate processes

A second OS window is a second LÖVE process (LÖVE allows one window per process). `windows` declares them; a step
with a `window` runs there instead of in the window running the plan. The same actions work, including `menu`.

```json
{
  "windows": {
    "notes": {
      "prefix": "/tmp/notes",
      "launch": {"source": "programs/notepad", "binary": "love", "args": ["--page", "2"]}
    }
  },
  "steps": [
    {"action": "launch", "window": "notes"},
    {"action": "menus",  "window": "notes"},
    {"action": "menu",   "window": "notes", "path": "File>New"},
    {"action": "shot",   "window": "notes", "path": "/tmp/notes.png"}
  ]
}
```

| window field | meaning |
|---|---|
| `prefix` | required. The child's `--a11y` path prefix; the files below are derived from it |
| `launch` | `source` (a directory), `binary` (default `love`), `args` |
| `timeout` | seconds to wait for any one reply from it (default 10) |
| `lifetime` | seconds before the child ends itself (default 300), passed as its `--timeout` |
| `keep` | `true` leaves the window open when the plan ends (default: it is closed, pass or fail) |

`launch` gives the child `--a11y PREFIX --log-file PREFIX.log --error-file PREFIX.error.json --timeout N`. At the
end of the report, `windows.<name>` has the child's last tree, **the tail of its own log**, and its error document if
it wrote one, so a window that misbehaved explains itself in the same file as the plan. The protocol, the limits and
the platform status are in `MULTIWINDOW.md`.

## Screenshots

Two ways, and they combine.

**A step you write**, `shot`, takes one picture where you put it. Its `path` must be absolute.

**An automatic hook**, optional and **off by default**, takes pictures at activations you select.

| you want | write |
|---|---|
| none | nothing. This is the default |
| **one** step | `{"action": "click", "target": "#save", "shot": true}` (needs `screenshots.dir`) |
| a **set** | `"screenshots": {"dir": "/abs", "on": ["menu", "click", 7]}`: names are actions, numbers are step numbers |
| **all** | `"screenshots": {"dir": "/abs", "on": "all"}` |
| only the failure | `"screenshots": {"dir": "/abs", "on": "failed"}`, or add `"failed"` to a set |

- **`all` means the steps that trigger something**: `click click_at move type key scroll drag focus tap touch_drag swipe long_press pinch rotate press
  set_value increment decrement menu menus launch`. It leaves out `check`, `note`, `wait` and `shot`, which change
  nothing on screen; name one to include it: `"on": ["all", "check"]`.
- **`when`**: `after` (default: what the step did), `before` (what it acted on) or `both`.
- **Per step**: `"shot": true` or a label (`"shot": "after-login"` names the file) photographs it whatever `on`
  says; `"shot": false` skips it.
- **From the command line**, for a plan that does not mention screenshots, or to silence one that does:
  `--shots DIR [--shots-on all|failed|none|click,menu,7] [--shots-when after|before|both]`. The command line wins
  field by field.
- **Files** are `DIR/007-click-save.png` and `DIR/007-before-click-save.png`: the step number first, so they sort in
  the order things happened. A step in a window is photographed in that window.
- **A typo is a refusal**, not a plan that photographs nothing: an unknown action in `on`, a missing `dir`, a
  relative `dir` all stop the plan before it starts, with the reason.
- **A picture that cannot be taken does not fail the plan.** It is diagnostics; the step's entry gets `shot_error`
  and the log a `shot` warning. The report's `screenshots` lists the ones taken, in order.

A PNG is not an observation: the report names the file, the caller decides whether to look. An agent that never
loads the image has confirmed that *something* was drawn, not that it was right. A GL context is required, so a
headless box needs a virtual display (`xvfb-run -a love ...`).

## The report

```text
{ ok, error?, failed_at?, frames, focus, width, height, report_path,
  steps: [ { index, action, target?, window?, ok, frame, error?, shots?: [{phase, path}], shot_error? } ],
  shots:       [ ... ]            the `shot` steps' files
  screenshots: [ { index, phase, window?, path } ]       the automatic ones
  trace:       [ ... ]            every low-level action, including `menus` trees and `remote` acknowledgements
  windows:     { <name>: { focus, nodes, ack, log_path, log: [last lines], error? } }
  closed:      [ names of windows the plan closed at the end ]
  nodes:       [ ... ] }          this window's final semantic tree
```

## What a `check` compares

`expect` names fields of the element's node (`value`, `label`, `role`, `focused`, `disabled`, `exists`). A plain
value is an exact match. A field whose value or label changes (a reading, a count, a time) can instead name an
operator, a one-key table:

```json
{"action": "check", "target": "#dashboard:chart", "expect": {"value": {"contains": "reading: last "}}}
```

| operator | passes when | fails with |
|---|---|---|
| `contains` | the field is text that contains the operand (plain text, not a Lua pattern) | `value expected text containing "21.", got "reading: last 19.4, …"`; a field that is not text names its type |

An operator not in this table, or an empty table, fails the step and names the known operators, so a typo
(`"contain"`) is a failure and never a check that passes without comparing anything. The same applies in Lua
(`bot:check("#chart", { value = { contains = "19." } })`) and to a step with a `window`.

## Gotchas

**`expect {"label": …}`, not `text`.** A button's accessibility node carries `label`, so
`{"action":"check","target":"id=again","expect":{"label":"Greet again"}}` passes while `{"expect":{"text":…}}`
fails with `text expected …, got nil`.

**`shot` needs an absolute path.** A relative path lands in the process's working directory, which under the
staging harness is removed when the view exits. The step refuses it with the reason.

**Programs need `modules.core` on the path.** Run from the repository root (the programs add `./?/init.lua`), or use `tools/run-program.sh`.

**Paths in a plan are literal.** The plans shipped in this repo write to `/tmp/...`. On Windows that only works if
`C:\tmp` exists; create it or edit the plan. A report or screenshot that cannot be written fails the plan with the
path in the message rather than passing quietly.

## Platform status

Platforms and limitations are listed in the repository's `README.md`. In short: the specs, the
plan runner and screenshots work on Windows and Linux with LÖVE 11.5; macOS is untested;
`session.lua` is Linux-only; the one OS accessibility adapter is for Linux (`tools/a11y-atspi`,
AT-SPI2; `ACCESSIBILITY.md`).

## What each proof covers

| artefact | asserts | catches |
|---|---|---|
| the headless specs (`love . --spec`) | the **snapshot**: a value, typed, exact | a wrong decision, a missing element |
| a plan | the **pixels and events** | a layout that hides the button, a click that does nothing, a focus trap |
| the log and report | **what happened, in order** | the run that "passed" and did the wrong thing, and the one that hung |
