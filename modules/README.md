# modules

Modules for LÖVE projects. Keeping them under `modules/` gives each a stable dotted require
path and lets several coexist in one program.

```lua
local Ui = require("modules.core")
local Program = require("modules.program")
```

- `core/` — the ai-wright toolkit: the widget toolkit, the program modules (events, commands,
  rng, time, store, ecs, content, grid, pathfind, collide, camera, anim, scenes, assets,
  audio, jobs and the rest), the development platform and the headless specs. Vendored: do
  not edit it for a program. `core/manifest.lua` is its index as data; `docs/MODULES.md` is the
  guide.
- `3d/` — optional: 3D games. Math, camera, collision, a character controller, levels from
  text maps, generated geometry, voxels, terrain, navigation, triggers, platforms, ropes,
  particles, `.obj` and glTF models, and a renderer with shadows and lights. It is built on
  `core` (assets, jobs, json, heap, rng, sheet). A program that wants it copies `3d/` beside
  `core`. `docs/3D.md` is the guide.
- `demo3d/` — a small first-person program built on `3d/`, run from the gallery's 3D page.
- `web/` — optional: talk to web services. Non-blocking HTTP on a worker thread (get,
  post_json, streaming; LuaSocket, curl or the https module) and a WebSocket client (ws://,
  RFC 6455, reconnect). A program or tool that wants it copies it beside `core`. `docs/WEB.md`
  is the guide.
- `llm/` — optional: talk to a language model on the LAN or remotely, with providers,
  credentials, an agent loop, tools that dispatch program commands, and a settings screen. It
  is built on `web/` and keeps its keys with `secrets/`: a program that wants it copies `llm/`,
  `web/` and `secrets/` beside `core`.
  `docs/LLM.md` is the guide.
- `secrets/` — optional: one store for a program's passwords, tokens and keys (MQTT and camera
  logins, API tokens, LLM keys): the system keychain (`secret-tool`, `security`) or a 0600
  file in a 0700 directory, references (`"secret:camera/front-door"`) for configs,
  `resolve`, and credentials percent-encoded into a URL. `docs/SECRETS.md` is the guide.
- `iot/` — optional: connect a program to devices. An MQTT 3.1.1 client on a worker thread
  (subscribe, publish, QoS 0/1, keep-alive, reconnect) and an in-memory broker for tests.
  A program that wants it copies it beside `core`. `docs/IOT.md` is the guide.
- `charts/` — optional: line, area, bar, sparkline and gauge widgets over a rolling time series, for dashboards and tools; a 10 000-sample series draws at the cost of its pixel width. `docs/CHARTS.md` is the guide.
- `recorder/` — optional: keeps sensor and metric history on disk across restarts. Append-only binary segment files per series, minute and hour rollups, crash-safe, with retention; every disk operation runs on a worker, and `load_into` prefills a charts Series on start. `docs/RECORDER.md` is the guide.
- `db/` — optional: a local SQLite database through LuaJIT FFI (libsqlite3 on the system, or beside the program on Windows). Every statement runs on the database's own thread; queries, exec, all-or-none transactions and migrations by `PRAGMA user_version` return handles collected each frame; values are always bound; errors are results. `docs/DB.md` is the guide.
- `nodegraph/` — optional: node graphs (workflows, pipelines, designs) as JSON-safe data with
  node types as data files, validated undoable edit commands, layered auto layout, an editor
  widget with id'd zones for every node, port and wire, and `build`/`describe` for agents.
  No evaluator. `docs/NODEGRAPH.md` is the guide.
- `rules/` — optional: automations as data ("when the door opens after 22:00, show camera 3
  and turn on the hall light"). Triggers (facts such as MQTT messages, schedules, thresholds
  with hysteresis, changes), conditions (and/or/not, comparisons, time windows) and
  allow-listed actions dispatched as commands; cooldown, debounce, a trace and `explain`;
  rules to and from `nodegraph` graphs, and a short-text builder for agents. It needs
  `nodegraph/`. `docs/RULES.md` is the guide.
  It also runs **flows**: rules whose `then` is a pipeline of chained, asynchronous steps
  ("push a button: take a camera picture, ask a model about it, show the answer"). Steps are
  named actions from a registry the program fills (`rules/actions.lua`); `rules/library/` has
  the standard ones (camera, llm, an external agent over MQTT, http, ui, state), each an
  adapter over the optional package it needs; `rules/ui/flows.lua` is the button and the
  result widget. `docs/FLOWS.md` is the guide.
- `video/` — optional: show live video (RTSP cameras, MJPEG, webcams, files) through ffmpeg on
  a worker thread, newest frame only, in a widget. `docs/VIDEO.md` is the guide.
- `proc/` — optional: run another program from Lua and know exactly how it ended (Linux, through
  LuaJIT FFI: `posix_spawn`, `poll`, `waitpid`). Arguments are a list no shell reads; every run has a
  time limit, after which the program and everything it started are ended (SIGTERM, then SIGKILL);
  stdout and stderr are captured up to a limit; input goes to stdin; the result says `exited`,
  `signalled`, `timed_out`, `cancelled`, `not_started` or `lost`, and only exit code 0 is `ok`.
  `run` waits (on a worker, as a job); `start` and `poll` never wait. `docs/PROC.md` is the guide.
- `tray/` — optional: a system-tray icon with a menu through a small helper process (Linux so
  far: a second LÖVE process with no window, no other install). Clicks and chosen items come back as events each frame; a
  dead helper is reported, not raised. `docs/TRAY.md` is the guide.
- `kiosk/` — optional: run a program on an unattended touch panel. Full screen on a chosen
  display, cursor hidden for fingers, dim and blank when idle (the waking touch presses
  nothing), quit locked behind a corner gesture and a PIN, a heartbeat; with
  `tools/kiosk-run.sh` (restart after a crash or hang, backoff, reason file) and
  `tools/kiosk-install.sh` (systemd --user unit or XDG autostart entry, printed by default).
  `docs/KIOSK.md` is the guide.
- `addons/` — optional: add-on modules a running host switches between without restarting.
  A manifest format (name, version, labels, entry, required API and modules, permissions),
  defined once in `format.lua` and mirrored in `format.json` for non-Lua catalogs; a loader
  that finds add-ons in folders, lists them by label and compiles them fresh; and a slot
  that runs one at a time (load, enter, leave, unload), hands state to a newer version, and
  contains errors and hangs by falling back to what it showed before. `docs/ADDONS.md` is
  the guide.
- `visuals/` — optional: ten animated, music-reactive effects (pipes, starfield, mystify,
  landscape, digital rain, fire, plasma, tunnel, fractal, scope) that draw into any rectangle;
  several form the shape of any image or text. Needs `fx/` and `beat/` (`pipes` also `3d/`).
  `docs/VISUALS.md` is the guide.
- `fx/` — optional: full-screen effects (glow, mirror, glitch, scanlines, trails, lens and more)
  over anything you draw, morphing looks, palettes, shake, pulses, and image shapes as points,
  grids or outlines. `docs/FX.md` is the guide.
- `beat/` — optional: kicks, tempo, bass level and wobble from audio; recording devices, a fake
  source, and a hand-played hit. `docs/BEAT.md` is the guide.
- `show/` — optional: drop-a-file scenes, settings remembered per scene, a director that picks
  a scene to suit the music, and settings that drift. `docs/SHOW.md` is the guide.
- `film/` — optional: render a video from LÖVE: a timeline with transitions, framing for stills, video clips, typeset
  text pages and an MP4 export through ffmpeg. `docs/FILM.md` is the guide.
- `maps/` — optional: web map tiles and a camera that flies down to a place, loading finer tiles as it goes.
  Downloads with `proc/`. `docs/MAPS.md` is the guide.
- `hud/` — optional: target locks, tick rings, spinning readouts, a boot terminal, captions. `docs/HUD.md` is the
  guide.
- `sfx/` — optional: beeps, whooshes, impacts and ambient hum synthesised in code, mixed to a WAV.
  `docs/SFX.md` is the guide.
- `program/` — a program's own module, created by `tools/new-project.sh`: rules, systems, content as
  data files, screens, tests.

Another general-purpose module is a sibling here (`modules/<name>/`), with the same
conventions: one concern, pure Lua where possible, nothing program-specific, dependencies
passed in, its own `manifest.lua`, and suites in `modules/<name>/tests/` that
`love . --test` runs on worker threads.
