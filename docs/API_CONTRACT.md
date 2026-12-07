# API contract

What a module in this toolkit, or in a program built with it, must promise, and how to
discover one. The agent must be able to call, inspect, test and recover from an API without
asking a person.

## Discovery

Start with `modules/core/manifest.lua`:

```lua
local Manifest = require("modules.core.manifest")
local index = Manifest.describe()
local module = Manifest.get("events")
```

The manifest is data only: name, path, kind, determinism, summary, entry points,
dependencies and test path. If a module is not in the manifest, it is not a stable public
entry point.

## Module shape

A public module should follow these conventions:

- a constructor `new(opts)` taking one options table;
- methods with verb names (`emit`, `dispatch`, `advance`, `snapshot`, `restore`);
- data in, data out; no hidden callbacks unless explicitly passed;
- one instance per session/world where state exists;
- no module-level mutable program state;
- no `love.*` in `pure` modules;
- no interactive prompts, dialogs or “ask the user” paths;
- no dependency on a global singleton.

## Determinism

For pure modules, these must hold:

- same seed and stream → same sequence;
- same clock input and step → same time;
- same command log and initial snapshot → same result;
- iteration order is documented; sort IDs/keys when results affect behavior.

Adapters may read the host, but they must be replaceable in tests.

## Errors

Expected failure returns a value and a reason, not an unexplainable crash:

```lua
local ok, err = thing:dispatch("move", payload)
local data, why = Persist.read(path, opts)
```

Use thrown errors only for programmer mistakes (invalid constructor arguments, missing
required dependencies). Error strings should name the operation and the bad value. Where a
structured error is practical, use `{ code, message, fix }`; existing modules that return
strings remain valid.

Never silently ignore a failure. Never return `nil` without a reason when the caller needs
to decide.

## Data shapes

- IDs, strings, numbers, booleans and plain tables cross module boundaries.
- Functions, userdata, GPU handles, widgets and live object graphs do not go into snapshots,
  events, commands, components or persistence.
- Reference other entities by ID, not by table identity.
- Use stable names for events, actions and component types.
- Keep payloads bounded; do not attach whole scenes when an ID will do.

## Lifecycle

A stateful module should expose:

```lua
new(opts)
step/update(dt)
snapshot()
restore(snapshot)
```

If it owns subscriptions, timers, threads or host resources, it must expose teardown:

```lua
destroy() / dispose() / clear()
```

A reload/restart must be able to drop the old generation without leaks.

## Testing contract

Every public module has at least one of:

- a headless spec under `modules/core/spec/` (`love . --spec`);
- a worker-thread suite under `modules/<name>/tests/` (`love . --test`);
- an end-to-end plan or screenshot check for presentation.

A test must not require a display unless it is explicitly a visual test. A pure module
must not require `love`.

## Working with a module

1. Discover it with `Manifest.describe()`; read the file's header and its tests.
2. Use the smallest module that does the job; do not invent a parallel API.
3. Write the test first when adding behavior (`TESTING.md`).
4. If a module's contract is unclear, fix the contract (manifest, header, test), not just
   the call site.

## Anti-patterns

- inventing an API instead of reading the manifest;
- returning bare `nil` with no reason;
- hiding state in a module global;
- adding a human-only setup step;
- requiring a screenshot for a logic test;
- putting program decisions in UI code;
- writing a new utility because an existing module is one import away;
- copying a large existing program as an architecture template;
- adding a pattern with no test or measurement.

## What belongs in `modules/core`

General-purpose infrastructure only: widgets and the UI model; the portable program modules
(`MODULES.md`); automation, audit, plans, screenshots; logging, context and tests; reload
and the development console.

What does not: a tactical HUD, a minimap, squad markers, unit rosters, weapon cards,
campaign screens, domain icon sets, or anything that assumes a camera, a world or a genre.
Those belong in `modules/program`. `core` must stay usable for an editor, a dashboard, a tool,
a visual novel, a strategy game or a launcher.

A new general-purpose module is a sibling under `modules/`, with its own manifest and tests.

## Deprecated names

The toolkit says *program* (or *application*), never the short word. These older names still work and are
deprecated: use the new name in new code. `modules/core/spec/deprecated_names_spec.lua` keeps them working, and
`modules/core/spec/wording_spec.lua` keeps the old word out of everything else.

| Deprecated | Use |
|---|---|
| `Testkit.screen(build, { app = ... })`, `screen.app` (deprecated) | `{ program = ... }`, `screen.program` |
| `Dev:run_app` (deprecated) | `Dev:run_program` |
| `crash` `reports.app_version` (deprecated) | `reports.program_version`; a filed report says `program`, not `app` (deprecated) |
| `Audit.new{ app = }` (deprecated); a watch on `source = "app"` (deprecated) | `Audit.new{ program = }`; `source = "program"` |
| `Autostart.files{ app = }` and the rest of `modules/kiosk/autostart.lua` (deprecated) | `{ program = }` |
| `mqtt` library option `app` (deprecated) | `program` |
| an add-on's default entry file `app.lua` (deprecated) | `program.lua` |
| `tools/new-gui-app.sh`, `tools/run-app.sh` (deprecated wrappers) | `tools/new-program.sh`, `tools/run-program.sh` |
| the agent tools `game_*` (deprecated) | `program_*` |
| `host.dev{ game_clock = }` (deprecated) | `{ program_clock = }` |
| the dev panel log filter `game` (deprecated) | `program` |
| `tools/package.sh --love-app` (deprecated) | `--love-bundle` |
| `love tools/a11y-atspi --probe --app` (deprecated) | `--program` |

Renamed outright, with no alias: the folders `apps/` (now `programs/`) and a template's `modules/app` (deprecated; now
`modules/program`), the starters' ids `app:chat` and `app:settings` (deprecated; now `program:chat`, `program:settings`), the
audit's default note kind and source value, the dev layer's frame counter `program_frames`, and the kiosk and
mqtt default slugs (`program`). Also renamed outright: a scaffold's `modules/game` (deprecated; now
`modules/program`), `GAME_SPEC.md` (deprecated; now `PROGRAM_SPEC.md`), the MCP server and skill names
`ai-wright-game` and `ai-wright-game-dev` (deprecated; now `ai-wright-program` and `ai-wright-program-dev`), the
`game` field of a `clock` block (deprecated; now `program`) and the bridge's `to_game.jsonl` (deprecated; now
`to_program.jsonl`). Modules for actual games keep their names (`modules/3d`, `modules/demo3d`, `gameinput`).

## Manifest coverage

`modules/core/manifest.lua` covers the supported entry points. `kind = "pure"` is checked:
`spec/manifest_spec.lua` reads the source of every pure module and fails if it mentions
`love.*`, opens a file, or requires a module that is not pure. Add a manifest entry when a
module becomes a supported entry point.

## Sources

The documentation strategy is informed by the Generalist Programmer pattern catalog and
Robert Nystrom's *Game Programming Patterns*, but this contract is specific to `ai-wright`.
