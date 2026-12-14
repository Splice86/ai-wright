# Documentation index

For the LLM agent that builds the program. Start with `START_HERE.md` in the repository root;
`AGENTS.md` beside it is the rule set. This page lists every guide by the task it serves.
Read what the task in front of you needs, not all of it.

Each topic has one home. Other documents link to it instead of repeating it.

## Building a program

| I need to | Read |
|---|---|
| know the build order and what must exist before what | [`FOUNDATION_FIRST.md`](FOUNDATION_FIRST.md) |
| write the feature set with the human (`PROGRAM_SPEC.md`) | [`FEATURE_SET_TEMPLATE.md`](FEATURE_SET_TEMPLATE.md) |
| know where a file goes; keep content, logic and media apart | [`PROGRAM_STRUCTURE.md`](PROGRAM_STRUCTURE.md) |
| decide how layers talk; time steps; events and commands | [`ARCHITECTURE.md`](ARCHITECTURE.md) |
| find a module for a mechanism, or the LÖVE built-in that does it | [`MODULES.md`](MODULES.md), then `Manifest.describe()` |
| pick a pattern for a problem, and know when not to | [`PATTERNS.md`](PATTERNS.md) |
| decide whether to use the ECS, and use it | [`ECS.md`](ECS.md) |
| know what a module must promise (errors, determinism, lifecycle) | [`API_CONTRACT.md`](API_CONTRACT.md) |
| handle movement keys, gamepads and rebinding | [`GAME_INPUT.md`](GAME_INPUT.md) |
| build a 3D game: levels, movement, collision, lights and shadows | [`3D.md`](3D.md) |
| put a language model in the program: a game master, a character to talk to, an agent with tools | [`LLM.md`](LLM.md) |
| connect the program to devices: sensors, lights, switches over MQTT | [`IOT.md`](IOT.md) |
| draw values over time for a dashboard or tool: line, area, bar, sparkline, gauge | [`CHARTS.md`](CHARTS.md) |
| keep sensor or metric history on disk across restarts: segments, rollups, retention | [`RECORDER.md`](RECORDER.md) |
| add ready-made animated effects (fire, starfield, rain, plasma, tunnel...) in any rectangle | [`VISUALS.md`](VISUALS.md) |
| screen effects over your own drawing, palettes, shake, image shapes | [`FX.md`](FX.md) |
| react to audio: kicks, tempo, bass, wobble | [`BEAT.md`](BEAT.md) |
| switch between scenes, per-scene settings, automatic choice by the music | [`SHOW.md`](SHOW.md) |
| render a video from a program: timeline, clips, text pages, MP4 export through ffmpeg | [`FILM.md`](FILM.md) |
| map and satellite imagery, and a camera that flies down to a place | [`MAPS.md`](MAPS.md) |
| a science-fiction overlay: target locks, readouts, a boot terminal, captions | [`HUD.md`](HUD.md) |
| beeps, whooshes, impacts and hum made in code, mixed to a soundtrack | [`SFX.md`](SFX.md) |
| keep records a program queries (inventory, logs, contacts) in a local SQLite database: SQL with bound parameters, transactions, migrations, all off the main thread | [`DB.md`](DB.md) |
| call a web API over HTTP, or follow a live feed over a WebSocket | [`WEB.md`](WEB.md) |
| keep a password, token or key (an MQTT login, a camera login, an API token) out of configs and logs | [`SECRETS.md`](SECRETS.md) |
| show or edit a workflow or design as boxes and wires, or let an agent build one | [`NODEGRAPH.md`](NODEGRAPH.md) |
| run automations ("when the door opens after 22:00, show camera 3"): rules as data, explained, edited as node graphs | [`RULES.md`](RULES.md) |
| chain slow steps behind a trigger ("push a button: take a camera picture, ask a model, show the answer"; "tell a joke"), with a local model or an external agent over MQTT | [`FLOWS.md`](FLOWS.md) |
| show live video: an IP camera (RTSP), an MJPEG feed, a webcam, a file | [`VIDEO.md`](VIDEO.md) |
| run another program (a command-line tool, a script, `git`) with an argument list, a time limit and captured output, and know exactly how it ended (Linux) | [`PROC.md`](PROC.md) |
| put an icon with a menu in the system tray, and hear when it is clicked (Linux so far) | [`TRAY.md`](TRAY.md) |
| run the program on an unattended touch panel: full screen, dim and blank when idle, admin exit, restart after a crash, start at login | [`KIOSK.md`](KIOSK.md) |
| run add-ons (labelled modules from a catalog) in a running program, switch and replace them without a restart, and survive one that fails or hangs | [`ADDONS.md`](ADDONS.md) |
| build a screen: widgets, layout, text, theme, the frame model | [`UI_REFERENCE.md`](UI_REFERENCE.md) |
| build a desktop-style application shell | [`DESKTOP.md`](DESKTOP.md) |
| make it work with fingers: touch, gestures, pinch-zoom, the on-screen keyboard | [`TOUCH.md`](TOUCH.md) |
| run slow work in the background without blocking the frame | [`THREADING.md`](THREADING.md) |
| make it faster | [`PERFORMANCE.md`](PERFORMANCE.md) |
| consider FFI, a native library or C | [`NATIVE.md`](NATIVE.md) |
| ship a build | [`PACKAGING.md`](PACKAGING.md) |

## Testing and seeing

| I need to | Read |
|---|---|
| write and run tests without a window; know when a screenshot is the right tool | [`TESTING.md`](TESTING.md) |
| drive a real window with a plan; read its report, log and exit code | [`AUTOMATION.md`](AUTOMATION.md) |
| record what the human did and replay it | [`AUDIT_AND_CONTROL.md`](AUDIT_AND_CONTROL.md) |
| watch a window without being able to change it | [`DEBUGHOOK.md`](DEBUGHOOK.md) |
| open or drive a second OS window | [`MULTIWINDOW.md`](MULTIWINDOW.md) |
| let a screen reader (Orca, AT-SPI on Linux) read and operate a window | [`ACCESSIBILITY.md`](ACCESSIBILITY.md) |

## Working with the human and other agents

| I need to | Read |
|---|---|
| know what reloads by itself, what needs a restart, and where to put new code so it reloads | [`DEV_PLATFORM.md`](DEV_PLATFORM.md), "Reload without a restart" |
| use the dev panel, the MCP tools, live reload and logs | [`DEV_PLATFORM.md`](DEV_PLATFORM.md) |
| lock the window while I act, or share it with the human | [`AI_CONTROL.md`](AI_CONTROL.md) |
| split work across branches and worker agents | [`BRANCH_WORKFLOW.md`](BRANCH_WORKFLOW.md) |
| choose a model size for a task | [`MODEL_ROUTING.md`](MODEL_ROUTING.md) |

## LÖVE itself

| I need | Read |
|---|---|
| the current signature of a `love.*` function, method, enum or callback | [`LOVE_API_INDEX.md`](LOVE_API_INDEX.md): search it, e.g. `rg -n "love.graphics.newMesh" docs/LOVE_API_INDEX.md` |
| how that index is made and refreshed | [`LOVE_API.md`](LOVE_API.md) |
| prose, tutorials and library pages | run `tools/fetch-love-wiki.sh`, then search `docs/love2d-wiki/pages/`: an older text snapshot. Where it disagrees with the index, the index is right |

## Where things live

| Kind | Home |
|---|---|
| Orientation and what to read first | `START_HERE.md` |
| Rules an agent must follow | `AGENTS.md` |
| The step-by-step workflow | `agent/skills/ai-wright-program-dev/SKILL.md` (in a program: `.agents/skills/`) |
| Machine-readable module index | `modules/core/manifest.lua` |
| Prompt templates | `agent/prompts/` (in a program: `.pi/prompts/`) |
| A program's own feature contract | `PROGRAM_SPEC.md` in the program's root |
