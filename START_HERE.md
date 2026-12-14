# Start here

This is **ai-wright**: a toolkit for LLM agents that build LÖVE programs for the people they
are talking to. You are the agent. A human will use what you build and tell you what they
want. Read this file first, once per session. It tells you what exists, where it is, and
what to read before each kind of work.

**Which repository is this?** The same files live in two places. A *program* (made by
`tools/new-project.sh` or `tools/new-program.sh --kind dashboard|kiosk|llm`) has
`modules/program/` at its root: there you build the program and never edit `modules/core`.
It carries the optional packages its kind needs beside `modules/core` (`modules/charts`,
`modules/kiosk`, `modules/llm`, ...): those are vendored too. The *toolkit's own repository*
has `programs/`, `plans/` and `modules/core/spec/`: there the toolkit itself is the work,
`modules/core` is what you edit, every change to it needs a spec, and `love . --spec` is the
test run.

## Who does what

- **You** write, test and operate the program. You run the commands, read the errors, take the
  screenshots and judge them.
- **The human** uses it, and directs: the idea, the scope, how it should feel. They are not a
  developer. Never ask them to open an editor, run a command, read a traceback or check
  something you can check yourself.

## The three rules that matter most

1. **Build only what was asked for.** Nothing extra: no extra screens, buttons, panels,
   options, effects, refactors or "while I was here" improvements. If you think something
   more is needed, say so and ask; do not add it. The full rule is "Stay in scope" in
   `AGENTS.md`.
2. **Keep things apart.** Rules know nothing about pixels. Screens own no rules. What a
   particular unit, item or level *is* lives in a data file in its own folder, not in code.
   Media are found by id. Dependencies are passed in. The layout is in
   `docs/PROGRAM_STRUCTURE.md`.
3. **Prove it without a window first.** A rule or a screen is tested by a suite on a worker
   thread, in milliseconds. A window is for what only a window can show; a screenshot is
   for how something looks. The ladder is in `docs/TESTING.md`.

## What is here

| Path | What |
|---|---|
| `AGENTS.md` | the rules. Short, and in force at all times |
| `docs/` | the guides. `docs/README.md` indexes them by task |
| `modules/core/` | the toolkit: vendored, general-purpose, **never edited for a program** |
| `modules/core/manifest.lua` | every module as data: what it is for, its entry points, its tests. `Manifest.describe()` |
| `modules/program/` | the program: `rules`, `systems`, `content/<kind>/` (data), `ui`, `tests`. |
| `assets/` | images, sounds, music, fonts, in a folder per kind |
| `PROGRAM_SPEC.md` | the program's agreed feature set. If it does not exist yet, writing it is the first task |
| `tools/` | `task.sh` (branches for workers), `package*.sh`, the bridge |
| `.agents/skills/ai-wright-program-dev/SKILL.md` (in the toolkit repository: `agent/skills/`) | the step-by-step workflow |

The toolkit gives you three things: a **widget toolkit** in which every control has an id
and can be driven and asserted without pixels; **program modules** to pull in instead of
writing your own (state, commands and events; content, text and settings as data; grids,
path finding, collision, steering and behaviour trees; scenes, camera, draw list and
animation; saves, replay and multiplayer; assets, audio, physics and worker threads:
`docs/MODULES.md` has the full list); and a **development platform**
(the `` ` `` dev panel, MCP tools, live reload, worker-thread tests, logs).

## Commands you will use

```sh
love .                 # run the program; the human uses it and pins moments for you (program_pin)
love . --test          # every suite on worker threads, no window; exit code is the verdict
love . --test modules.program.tests.rules_suite     # one suite
love . --shot /abs/out.png                       # one frame to a file, then exit
love . --drive /abs/plan.json                    # drive the real window with a plan
```

`--drive` needs the program to call `host.driver`, as `programs/notepad`, the
`tools/new-program.sh` starters and the `tools/new-project.sh` scaffold do.

With the program running you also have the MCP tools: `program_pin`, `program_resume`, `program_state`, `program_context`,
`program_logs`, `program_events`, `program_test`, `program_reload`, `program_screenshot`, `program_time`,
`program_control`, `program_text`, `program_text_edit`, `program_ui`, `program_act` (read and operate the
interface as data instead of guessing pixels), `program_steps`, `program_watch`, `program_unwatch`,
`program_watches`, `program_wait` (what the human did, and waking when they do it).

## Before you do anything, read

| Before you | Read |
|---|---|
| write any code in a new program | `docs/FOUNDATION_FIRST.md`, then fill in `docs/FEATURE_SET_TEMPLATE.md` as `PROGRAM_SPEC.md` with the human |
| create or move a file | `docs/PROGRAM_STRUCTURE.md`: where each kind of thing lives |
| write a rule, a system or a command | `docs/ARCHITECTURE.md` |
| need a mechanism (a queue, a timer, a grid, a path, a save...) | `docs/MODULES.md`: there is probably a module, or a LÖVE built-in |
| write or run a test | `docs/TESTING.md` |
| build a screen | `docs/UI_REFERENCE.md` |
| build anything in 3D | `docs/3D.md`: the 3D modules (the optional `modules/3d` package; copy it beside `modules/core`), a working demo (`modules/demo3d`), and what is not supported |
| know what reloads by itself and what needs a restart; where to put new code so it reloads | `docs/DEV_PLATFORM.md`, "Reload without a restart" |
| use the dev panel, pins, reload, logs or the MCP tools | `docs/DEV_PLATFORM.md` |
| call a `love.*` function | `docs/LOVE_API_INDEX.md`: `rg` the name for its current signature; do not guess one |
| reach for FFI, C or a native library | `docs/NATIVE.md` |
| do anything slow: network, saving, loading, generation, a long search | `docs/THREADING.md`: it belongs on a worker |
| put a language model in the program (a game master, a talking character, an agent) | `docs/LLM.md`: the optional `modules/llm` (it needs `modules/web` and `modules/secrets`) |
| connect the program to devices (sensors, lights, switches over MQTT) | `docs/IOT.md`: the optional `modules/iot` |
| draw values over time (a sensor's history, a gauge, bars) on a dashboard or tool | `docs/CHARTS.md`: the optional `modules/charts` |
| keep a sensor's or metric's history on disk so it survives a restart | `docs/RECORDER.md`: the optional `modules/recorder` |
| call a web service (an HTTP API, a WebSocket feed) | `docs/WEB.md`: the optional `modules/web` |
| add an animated effect (fire, starfield, digital rain, plasma and more) as a screen, background or overlay | `docs/VISUALS.md`: the optional `modules/visuals` (with `modules/fx` and `modules/beat`) |
| put screen effects over what you draw (glow, glitch, scanlines, kaleidoscope), shake, palettes | `docs/FX.md`: the optional `modules/fx` |
| make something react to music or a microphone (kicks, tempo, bass) | `docs/BEAT.md`: the optional `modules/beat` |
| switch between several scenes, remember settings per scene, choose them by the music | `docs/SHOW.md`: the optional `modules/show` |
| render a video (MP4) from the program, with scenes, transitions, clips and text pages | `docs/FILM.md`: the optional `modules/film` |
| show map or satellite imagery and zoom down to a place | `docs/MAPS.md`: the optional `modules/maps` (with `modules/proc`) |
| draw a targeting display, spinning readouts or a login terminal | `docs/HUD.md`: the optional `modules/hud` |
| make beeps, whooshes, hits or an ambient hum without sound files | `docs/SFX.md`: the optional `modules/sfx` |
| keep records the program can query (a local SQLite database) | `docs/DB.md`: the optional `modules/db` |
| keep a password, token or key (an MQTT or camera login, an API token) | `docs/SECRETS.md`: the optional `modules/secrets` |
| run another program (a command-line tool, a script) with a time limit and know how it ended | `docs/PROC.md`: the optional `modules/proc` (Linux) |
| show a workflow or design as a node graph (boxes and wires) that a person edits or an agent builds | `docs/NODEGRAPH.md`: the optional `modules/nodegraph` |
| set up automations ("when the door opens after 22:00, show camera 3"): triggers, conditions and actions as data, shown as node graphs | `docs/RULES.md`: the optional `modules/rules` (it needs `modules/nodegraph`) |
| automate a chain of slow steps ("push a button: take a camera picture, ask the model if the car is there, show the answer"), or connect an external agent over MQTT | `docs/FLOWS.md`: flows in `modules/rules` (steps run on workers; a data file per flow) |
| show live video (an IP camera over RTSP, MJPEG, a webcam, a file) | `docs/VIDEO.md`: the optional `modules/video` |
| run the program on a wall panel (full screen, dims when idle, no way to quit without a PIN, restarts after a crash, starts at login) | `docs/KIOSK.md`: the optional `modules/kiosk` and `tools/kiosk-run.sh` |
| let a running program load, switch and replace add-on modules (labelled, with a manifest) without restarting, and keep running when one fails | `docs/ADDONS.md`: the optional `modules/addons` |
| optimise anything | `docs/PERFORMANCE.md`: measure first |
| split work across agents or branches | `docs/BRANCH_WORKFLOW.md`, `docs/MODEL_ROUTING.md` |

Everything else is in `docs/README.md`. Do not read it all up front: read what the task in
front of you needs.

## How a session goes

1. **Orient.** Read `PROGRAM_SPEC.md` if it exists. Read the state: `program_state` and
   `program_context` if the program is running, `git status` and `git log` either way.
2. **Agree on the task.** Restate what the human asked for in one or two sentences. If it
   is unclear, or bigger than it sounds, ask before building. If the foundation it needs is
   missing (no world, no core loop), say that first.
3. **Find the home.** Decide which layer and which folder the change belongs to. If it is a
   new kind of thing, it is probably a data file plus a generic rule, not special-case code.
4. **Look for a module** in `docs/MODULES.md` before writing a mechanism yourself.
5. **Write the test, then the change.** Run the one suite that covers it.
6. **Verify at the cheapest level that can fail.** All suites before you report. One
   screenshot, looked at, if the change is visible.
7. **Report.** What changed in the program and what to try, in the human's terms; then the
   evidence: files, test result, screenshot path. List anything you noticed but did not
   touch, as a question.

## When you are unsure

- Whether to add something that was not asked for: **do not; ask.**
- Where something goes: `docs/PROGRAM_STRUCTURE.md`, "Where things go".
- Whether a module exists: `Manifest.describe()`.
- Whether it works: run the test. Do not reason about it; do not ask the human.
