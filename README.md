# ai-wright

**A toolkit for LLM agents that build LÖVE programs for the people they are talking to.** The
agent writes, tests and operates the program. The human uses it and says what they want to the
agent in its terminal or chat harness; there is no chat inside the program. Everything here is built so the agent never
has to hand the human a development chore, and never has to guess at pixels.

It is three things, all in `modules/core`, for LÖVE 11.x:

- **A widget toolkit.** An immediate-mode GUI in which every control has a stable id, a
  role, a label and a value. A screen can be inspected, clicked, typed into and asserted
  against without reading pixels, through the same input path a person uses.
- **Program modules.** Events, commands, seeded RNG, a fixed-step clock, a state store, an
  optional ECS, content as validated data files, grids, path finding, collision, steering,
  behaviour trees, scenes, a camera, a draw list, animation, saves, settings, text in
  several languages, map generation, Tiled maps, replay, and lockstep multiplayer; with
  thin adapters over LÖVE for assets, audio, physics, threads and the network. The rules
  stay pure Lua, need no window and replay exactly.
- **A development platform.** The person uses the program in the window; the agent works in a
  terminal beside it. A dev panel (the `` ` `` key) pauses, shows a log, and pins the moment the
  person is looking at, with an optional note (the agent reads a pin when told about it); an MCP bridge gives the agent that pin, clean screenshots, state
  and logs; saved modules reload without a restart, with rollback; tests run on worker
  threads. It is in every program until `tools/package.sh` strips it.

An optional package, `modules/3d`, has a 3D set: a camera, collision, a character
controller, levels from text maps, generated geometry and a renderer with real-time shadows
and lights ([`docs/3D.md`](docs/3D.md)). `love .` has a 3D page with a small first-person demo;
`love . --play3d` goes straight into it.

There is also an optional fourth, `modules/llm`: providers, credentials and an agent loop
for programs with a language model in them ([`docs/LLM.md`](docs/LLM.md)).

For screens that should look alive, there are four optional packages: `modules/visuals` (ten
animated effects for any rectangle, [`docs/VISUALS.md`](docs/VISUALS.md)), `modules/fx` (screen
effects and helpers, [`docs/FX.md`](docs/FX.md)), `modules/beat` (react to audio,
[`docs/BEAT.md`](docs/BEAT.md)) and `modules/show` (switching scenes,
[`docs/SHOW.md`](docs/SHOW.md)).

For making videos there are four more: `modules/film` (timeline and MP4 export, [`docs/FILM.md`](docs/FILM.md)),
`modules/maps` (satellite imagery and a camera that flies down to a place, [`docs/MAPS.md`](docs/MAPS.md)),
`modules/hud` (target locks, readouts, a boot terminal, [`docs/HUD.md`](docs/HUD.md)) and `modules/sfx` (sounds made
in code, [`docs/SFX.md`](docs/SFX.md)). Each works without the others.

## Requirements

- [LÖVE](https://love2d.org) 11.x, with `love` on your `PATH`; see
  [Platforms and limitations](#platforms-and-limitations).
- Git, and a POSIX shell for the scripts in `tools/`.
- Optional packages have their own needs; see their guides in [`docs/`](docs/README.md).

Check a fresh copy from its root with `love . --spec`, and open the widget gallery with `love .`.

## Agent setup: Claude Code and Pi

This repository includes general prompts and configuration for coding agents, in
[`agent/`](agent/README.md): MCP settings for Claude Code and Pi, three prompt templates and a
workflow skill. New programs get them installed automatically. To use them in this repository, run
`agent/install.sh .`; the installed copies are ignored by git. [`AGENTS.md`](AGENTS.md) has the rules
an agent follows.

## Start a program

```sh
tools/new-project.sh "My Program" ~/Projects/my-program   # a self-contained program with the platform
cd ~/Projects/my-program
love .                 # run it; ` pauses and opens the dev panel
love . --test          # every suite on worker threads, no window; exit code is the verdict
pi                     # the agent, in a terminal beside the program (.mcp.json or .pi/mcp.json wires the tools)
```

`new-project.sh NAME [DIR]` copies the toolkit, the dev platform, the docs and the agent wiring into a new
directory (default `./NAME`) and makes it a git repository. It refuses a directory that already exists, and a
name containing `" \ | & ` $ /` or control characters. The new program's own code is in `modules/program/`.
Besides `love .` and `love . --test`, it takes `--shot FILE` (one frame, then exit) and `--drive plan.json`
(see [`docs/AUTOMATION.md`](docs/AUTOMATION.md)). The old name, `new-game.sh`, still works and says it is
deprecated.

An agent starts from [`AGENTS.md`](AGENTS.md), the rules, and
[`docs/README.md`](docs/README.md), the index of every guide.

To use only the toolkit, copy `modules/core` into a LÖVE project's `modules/` directory and
`require("modules.core")`. `tools/new-program.sh myprogram` starts a desktop application from
`programs/starter` instead. `tools/new-program.sh --kind dashboard|kiosk|llm myprogram` starts a
self-contained program of that kind, with the toolkit and the optional packages it needs: a chart fed by a
placeholder series and kept by the recorder (`charts`, `recorder`, `web`, `iot`); a full-screen touch panel
with one big button and the admin exit (`kiosk`); a chat with a provider chosen in the settings screen
(`llm`, `web`, `secrets`). Each passes its own `love . --test` from the start.

## A frame is a function of your state

```lua
local Ui = require("modules.core")
local backend = require("modules.core.backend.love")
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")

local ui = Ui.new({ backend = backend })

function love.draw()
  ui:begin_frame(love.timer.getDelta())

  local t = ui.theme
  local body = widgets.panel(ui, { rect = ui:root(), title = "Account" })
  program.name = field.widget(ui, {
    id = "name", value = program.name,
    rect = rect.new(body.x, body.y, body.w, t.control),
  })
  if widgets.button(ui, {
    id = "save", label = "Save", kind = "primary",
    rect = rect.new(body.x, body.y + 40, 120, t.control),
  }) then
    save(program.name)
  end

  ui:end_frame()
end
```

A widget returns its value; the program owns the value and the toolkit owns only interaction
state (caret, scroll, hover). The model, the API and the widget list are in
[`docs/UI_REFERENCE.md`](docs/UI_REFERENCE.md).

## Prove it without a window

Testing is where an agent's time goes, so the cheapest proof comes first:

1. **Rules and simulation**: suites on worker threads, about a millisecond a case.
2. **Screens and input**: the same suites, drawing on a headless backend and asserting ids,
   values, focus and rects.
3. **The real window**: a JSON plan, when the host or the real backend is the question.
4. **Appearance**: a screenshot, when the look is the question.

```sh
love . --test          # in a program: levels 1 and 2
love . --spec          # in this repository: the toolkit's own headless specs
```

[`docs/TESTING.md`](docs/TESTING.md) has the ladder, the commands and how to write each kind
of suite.

## In this repository

```sh
love .                          # the gallery: every widget, eight pages
love . --spec                   # the headless specs: no window, no GPU
love . --page 3                 # open on a page
love . --demo menu              # open one overlay, for review
love . --shot /tmp/out.png      # one frame, written, exit
love . --drive plans/tour.json  # drive the gallery with a JSON plan
tools/run-program.sh programs/notepad   # one program, staged with modules beside it
tools/visual.sh /tmp/ai-wright-visual   # 16 stress screenshots
```

Every run an agent starts ends by itself and records what it did: an error exits 70 with
its message instead of opening a window that waits for a click, and `--drive` and `--shot`
runs have a deadline. The flags, exit codes and log format are in
[`docs/AUTOMATION.md`](docs/AUTOMATION.md).

| path | what |
|---|---|
| `modules/core/` | the toolkit, the portable modules and `manifest.lua`, the machine-readable index |
| `modules/core/dev/` | the development platform: console, bridge, reload, worker tests, ledger, context |
| `modules/core/spec/` | the toolkit's headless specs |
| `modules/llm/` | optional: language-model providers, credentials, client, tools, agent loop and settings screen |
| `modules/demo3d/` | a small first-person program on the 3D modules: the gallery's 3D page, and a starting point |
| `tools/bridge/` | the MCP server, run by LÖVE with no window: the agent's tools into the running program |
| `tools/` | `new-project.sh`, `new-program.sh`, `task.sh`, `run-program.sh`, `drive.sh`, `visual.sh`, `package-{linux,macos,windows}.sh` |
| `programs/dev_console/` | the program scaffold `tools/new-project.sh` copies: rules, a reloadable screen, suites |
| `programs/notepad/` | the application to read first: one editor, real files, real editing |
| `programs/starter/` | the fuller desktop shell demo; `tools/new-program.sh` copies it |
| `programs/dashboard_starter/`, `programs/kiosk_starter/`, `programs/llm_starter/` | the starters `tools/new-program.sh --kind dashboard\|kiosk\|llm` copies: one screen each, a press-everything suite, a plan |
| `programs/visual/` | the visual stress pages (`--page N --shot out.png`) |
| `programs/llm_demo/` | the LLM provider settings screen and a one-field chat |
| `plans/` | automation plans for the gallery |
| `agent/` | general prompts, a workflow skill and MCP settings for Claude Code and Pi |
| `AGENTS.md` | the rules an agent follows |
| `docs/` | every guide; start at `docs/README.md` |

## Platforms and limitations

- **Windows** (LÖVE 11.5): the specs, the plan runner, screenshots and a window driving another process work.
  `start ""` launches a program; `fileio.write_atomic` replaces through `MoveFileExW` (atomic; it fails rather than
  deleting while a reader holds the file open); there is no PID, kill or wait.
- **Linux / POSIX** (LÖVE 11.5): the specs, the plan runner and screenshots work. A window driving another process
  is written for it but untested. The shell tooling (`tools/*.sh`), `session.lua` (UNIX sockets over FFI) and
  `... &` launching assume it. On Linux the optional `modules/proc` runs another program with an argument list,
  a time limit, captured output and its exit status, and ends it with everything it started
  ([`docs/PROC.md`](docs/PROC.md); tested on x86-64 only).
- **macOS:** untested: the specs, the plan runner, screenshots and driving another process. There is no
  platform adapter, and the packaging script is untried.

Linux has a screen-reader adapter over AT-SPI2 ([`docs/ACCESSIBILITY.md`](docs/ACCESSIBILITY.md); untested with
Orca speaking). Not implemented on any platform: UIA and NSAccessibility adapters (the tree and inbound actions
exist), a full Unicode bidi algorithm and Indic/SE-Asian shaping, native menu bars, raising or focusing another
window, and process control (PID, kill, wait) beyond launching anywhere but Linux. Separate OS windows are separate processes driven
over files ([`docs/MULTIWINDOW.md`](docs/MULTIWINDOW.md)). `session.lua` is Linux-only and expects an external
socket server; it is optional and not needed for a normal LÖVE program.

## License

MIT; see [`LICENSE`](LICENSE).

Third-party terms, none of which this repository bundles:

- **LÖVE** runs the program and is not included; the engine is under the zlib license.
- [`docs/LOVE_API_INDEX.md`](docs/LOVE_API_INDEX.md) is generated from
  [`love2d-community/love-api`](https://github.com/love2d-community/love-api), whose repository
  declares no license file. Only names, signatures, types and enum constants are copied; no prose
  or descriptions.
- The LÖVE wiki text is under the GNU Free Documentation License 1.3 and is not in this repository:
  [`tools/fetch-love-wiki.sh`](tools/fetch-love-wiki.sh) downloads it locally and it is gitignored.
