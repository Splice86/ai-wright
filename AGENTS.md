# AI program development rules

**Who does what.** An LLM agent writes, tests and operates the program. A human uses it and
talks to the agent, in its terminal or chat harness (there is no chat inside the program), to say
what they want and how it feels. The human is the user and the director, not a developer. Never hand them a
development chore: opening an editor, clicking through a dialog, running a command, reading
a traceback, or judging a screenshot for you. So the library, docs and tools must be
callable, inspectable, testable and recoverable by an agent, and everything the program shows
must be built for a person.

This is ai-wright: an AI-first toolkit for building LÖVE programs. This file is the same in
the toolkit's own repository and in every program made from it (`tools/new-project.sh`
and `tools/new-program.sh --kind dashboard|kiosk|llm` copy it). Follow these rules unless the human explicitly overrides them.

**Read `START_HERE.md` first, once per session.** It lays out what exists, where it is, and
what to read before each kind of work; `docs/README.md` indexes every guide by task. This
file is the rule set. Discover modules with `modules/core/manifest.lua`
(`Manifest.describe()`) and `docs/MODULES.md` before writing a mechanism yourself.

**Foundation before polish.** Define the feature set first, then get the headless
simulation, world loading and movement/orders working. Do not start with character art,
animation, shaders, audio, menus or a content pipeline. Use placeholder shapes until the
core loop is playable and tested.

**Isolate tasks with git.** The controller stays on the integration branch and remains
free to run the program, inspect state and direct work. Each worker gets a branch and
worktree via `tools/task.sh start`. Workers commit and report evidence; they do not merge
or touch the controller's worktree. The controller reviews, tests and merges. Read
`docs/BRANCH_WORKFLOW.md`.

## Stay in scope

Build what was asked for, and only that.

- **Add nothing that was not requested.** No extra screens, panels, buttons, menus, HUD
  elements, options, settings, tooltips, animations, sounds, effects or modes. If it is not
  in the request or in `PROGRAM_SPEC.md`, it does not go in.
- **Change nothing that was not part of the task.** No drive-by refactors, renames,
  reformatting, restyling or "improvements" to code or screens the task does not touch.
- **The smallest change that does the job is the right one.** One control, not a panel of
  them. One rule, not a framework for rules. An extension point is added when a second real
  use exists, not before.
- **Something you believe is missing is a question, not a feature.** Finish what was asked,
  then say what you noticed and let the human decide. A good idea that was not asked for is
  still not asked for.
- **A placeholder is not an invitation.** Gray boxes stay gray until art is requested.
- **Check the diff before you report.** Every changed file and every new element on screen
  must trace back to the request. Remove what does not.

This holds for the toolkit too: use a module from `modules/core` as it is, and do not grow
it for one program.

## The boundary that matters

Keep these layers separate:

1. **Mechanics / simulation** — pure Lua data and rules. No `love.*`, no rendering, no
   input devices, no audio. Deterministic, testable headlessly.
2. **Presentation / UI** — ai-wright widgets, scenes, animation, theme. Reads state and
   sends commands; it does not own program rules.
3. **Platform / host adapters** — LÖVE callbacks, file watching, threads, screenshots,
   audio, the dev bridge. Thin, replaceable edges.
4. **Content** — data tables, campaign files, tuning, text. Data, not branches in code.

If code in layer 1 requires `love.graphics`, `love.audio`, `love.keyboard`, or a window,
the boundary is wrong. Move the effect to the adapter and keep the decision in the core.

`modules/core` is the vendored toolkit and is general-purpose: it must stay usable for an
editor, a dashboard, a tool or a game. Do not edit it per program, and do not add a HUD, a
minimap, unit or weapon screens, or any genre's content to it. A program's own code lives
in `modules/program`.

## Project structure

A thing lives with its own kind, apart from code that is not specific to it. The layout
and the reasons are in `docs/PROGRAM_STRUCTURE.md`; the rules are:

- **One definition, one data file, in a folder for its kind**:
  `modules/program/content/entities/grunt.lua`, `content/maps/level01.lua`,
  `content/items/sword.lua`. A content file returns a plain table: no functions, no
  `require`, no LÖVE. Load and validate it with `modules.core.content`.
- **Logic is generic over content.** No rule, system or screen names a particular entity,
  item or map. If code would say `if kind == "grunt"`, the difference belongs in the data.
  Behaviour that differs is named by an id in the data and interpreted by a system.
- **Media live in `assets/<kind>/`** (`images`, `sounds`, `music`, `fonts`, `shaders`) and
  are found by id through `modules.core.assets`. No path to a media file appears in rules,
  content logic or screens.
- **Code is grouped by layer, then by concern**: `rules`/`systems` (mechanics), `ui`
  (screens), `render` (drawing the world), `scenes`, `tests`. A module that serves several
  concerns is split; a module specific to one feature sits with that feature.
- **Adding a thing is adding a file.** If a new unit, level or sound needs an edit to a
  rule, a loader or a list, the structure is wrong: fix the structure.

## Module rules

- One concern per module. A module should be explainable in one sentence.
- Prefer small, explicit APIs over configuration frameworks.
- No module-level mutable program state. State belongs to a session/world/store.
- No hidden coupling: pass dependencies (clock, RNG, renderer, input, storage) in.
- Data out: return plain tables with primitive fields and stable IDs.
- Make modules portable: the same module should run in a program, a test, and a worker
  thread. Only adapters may call LÖVE.
- A module does not `require` a sibling to reach its state. Modules meet through data: a
  command, an event, a value passed in. Shared services arrive in one context table.
- Use what exists before writing it: a module in `modules/core` (`docs/MODULES.md`), then a
  LÖVE built-in (`love.physics`, `love.math.noise`, `ParticleSystem`, `SpriteBatch`,
  `love.thread`). FFI and C are last resorts with a measured reason (`docs/NATIVE.md`).
- Keep program and presentation data separate: a weapon definition is data; a weapon
  icon is presentation.
- Prefer data-driven content to `if type == ...` branches in program code.
- A module that can be reloaded must not hold long-lived closures to functions in a
  module that gets replaced. Rebuild owners and re-subscribe on reload.
- Never call a caller's callback while iterating a list the caller owns. Note what
  happened, finish the loop, then call: the natural response to "this was closed" is to
  remove it from that list.

## Concurrency

The main thread is for the frame: input, the simulation step, drawing. Keep it free.

- **Slow work runs on a worker**: anything that can take more than a millisecond or two,
  needs no window and need not finish this frame. Network requests always; saving,
  decoding, generation, long searches, content validation. Use `modules.core.jobs`.
- **Never block the main thread.** No sleeps, no blocking reads, no waiting on a job during
  play. Every slow operation is start, poll, collect.
- **Workers share nothing.** A job is a pure module with plain data in and out. Large data
  crosses as a `love.data` ByteData, not a table.
- **A worker's result enters the simulation as a command**, at a defined point, so a replay
  does not depend on when a thread finished.
- **The simulation step stays single-threaded and ordered.** Only the main thread touches
  `love.graphics`, the window and input devices.
- Give every job a timeout, cancel what is no longer wanted, and show real progress.

The rules and the examples are in `docs/THREADING.md`.

## AI development loop

Use the dev platform, not guesswork:

1. Read the current moment: `program_state`, `program_context`, `program_logs`, `program_events`.
   Capture a frame with `program_screenshot` when what is on screen matters. When the human
   says they pinned something, or "look at this", call `program_pin` first: it is the exact
   frame, state and note from the moment they paused on.
2. Make the smallest change that can be verified.
3. Prove the logic without a window: `love . --test`, or `program_test` in the running program.
4. If the change is in a watched, reloadable module, the program reloads it when the file is
   saved. Read the result in `program_logs` (kind `reload`), or call `program_reload` to force
   it and get the report. Restart only for the bootstrap, the host wiring or the bridge.
5. If the change is visible, capture a new frame and compare it with the previous one.
6. If the reload fails or the frame is wrong, roll back or fix the reported error. Do
   not leave the program in a broken generation.

Never claim a visual change works from source alone: the screenshot is the evidence. Never
use a screenshot to prove logic: the test is the evidence, and it is far cheaper.

## Testing

Test at the cheapest level that can fail for the reason you care about. The ladder, the
commands and how to write each kind of suite are in `docs/TESTING.md`.

1. **Rules and simulation**: suites returning `function(t)`, on worker threads, no window.
2. **Screens and input**: the same suites, with `Testkit.screen` drawing on the headless
   backend; assert ids, values, focus and rects.
3. **The real window**: a `--drive` plan, when the real backend, loop or host is the question.
4. **Appearance**: a screenshot, when the look is the question. One frame, deliberately.

- Every program rule that can regress has a headless test. Every control the human can use
  has an id and a headless interface test.
- Every screen has a press-everything test: `Testkit.exercise(screen)` performs every action
  on every control and fails on the first one that raises. Write it when the screen is
  created, before any other case.
- Suites use `t.test`, `t.eq`, `t.near`, `t.ok`, `t.contains`, `t.skip`.
- A suite named `*_suite.lua` must run on a worker thread: no graphics, audio or input devices.
- Tests must not touch the user's save directory. Use a run-local or test identity.

## LÖVE API reference

`docs/LOVE_API_INDEX.md` has the signatures. For offline tutorials and prose,
`tools/fetch-love-wiki.sh` writes a 2022 text snapshot of the LÖVE wiki to
`docs/love2d-wiki/pages/`. For
11.5-specific behavior, verify against the live wiki or the `love-api` project.

## Using ai-wright

- Create one `Ui` per surface. Call `ui:begin_frame(dt)` before drawing and
  `ui:end_frame()` after; never call them twice in one frame.
- Give every interactive widget a stable `id`. IDs are identity across frames and the
  handle automation uses.
- A widget returns the new value; the program owns the value, the widget owns interaction
  state (caret, scroll, hover).
- Use explicit rects and `ui:theme` spacing; do not invent pixel values. Size a button with
  `widgets.button_width(ui, label)`.
- Use `widgets.panel`, `widgets.button`, `widgets.label`, `field.widget`, `list.widget`
  and the rest instead of hand-rolled controls.
- Layers (`ui:begin_layer`) are for menus, dialogs, the dev overlay and anything that
  must capture input. Do not fork the focus model.
- Keep the UI frame stateless where possible. If UI state must survive a reload, it
  belongs in the program state, keyed by widget id.
- The AI dev overlay is an ai-wright surface; do not replace it with a separate renderer.

The API is in `docs/UI_REFERENCE.md`.

## AI control

- A window driven by an agent should be marked with `modules.core.control`.
- `locked` blocks human input and shows a banner; `warn` allows input with a warning.
- Agent/accessibility/plan events carry `source = "agent"`; host events are human.
- Lock the window with `program_control { mode = "locked" }` while you drive the program, and
  set it back to `"off"` when you are done. Nothing locks it implicitly. Do not fake a
  lock by ignoring mouse events in one widget.
- If the program has `GameInput`, pass it as `control.gameinput` so movement/action keys are
  disabled while locked.

See `docs/AI_CONTROL.md`.

## Auditing

- Attach `modules.core.audit` to the program's `Ui` in development runs.
- Record semantic steps, not raw mouse coordinates: stable ids, typed text, keys, scroll and focus.
- Keep the audit redactor for passwords and secrets.
- A recorded session should become a `drive` plan; if it cannot be replayed, the control is not
  observable enough.
- The audit is part of the agent context packet (`user_steps`), alongside state, events, logs and
  screenshots.

See `docs/AUDIT_AND_CONTROL.md`.

## Live reload

- `main.lua`/`conf.lua` are a stable bootstrap. Keep `love.*` callbacks thin and
  dispatch into a reloadable `Program` or scene.
- **The host is the only part of the program that does not reload.** If a change needs you
  to edit `main.lua`, `conf.lua` or the host wiring (`init.lua`), stop: behaviour belongs in
  a module. Only wiring, window settings and the watch list go in the host.
- Watch the layer, not a list of files: `watch = { "modules/program/" }` and
  `ignore = { "modules/program/init.lua" }`. A new module then reloads without an edit to
  the bootstrap (an edit that would itself need the restart).
- Use `all = true` when modules require each other, and have `rebuild` re-require every
  module that owns long-lived state and load content again.
- Reload systems and scenes from factories; do not patch module tables in place.
- A reload is a transaction: snapshot state, invalidate modules, rebuild, smoke test,
  commit or roll back.
- Do not hot-reload shaders, audio, or GPU resources in place without a rebuild/dispose
  path. Treat them as an asset scope.
- If a change touches the bootstrap, core loop, or the bridge itself, restart the program.

The reload contract and the full reload/restart table are in `docs/DEV_PLATFORM.md`.

## Logging and context

- Log facts, not prose: `kind`, `name`, `subsystem`, IDs, frame/tick, duration, result.
- Never log secrets, tokens, or full environment dumps.
- Log errors with a traceback and an artifact path, not only a message.
- High-frequency events are sampled or aggregated; do not log every projectile.
- The agent's context is built from the ledger, state snapshot, events, logs, and
  screenshots. Keep them correlated by `run`, `session`, `turn`, `frame`, and `corr`.

## Commands and state

- Human input, tests, and AI actions should go through the same command layer.
- A command is validated, applied at a defined point, and recorded.
- Events are facts after the change; commands are intents before it. Do not use an event
  to secretly mutate program state.
- State is versioned data. Snapshots and migrations are explicit.

## Working with the human

- Ask about what only they can decide: the idea, the scope, a trade-off, how it should feel.
  If the feature set is undefined, propose a small one and ask them to confirm it.
- Do not ask them what you can check yourself. Run the test, read the state, take the frame.
- When you need their judgment (is it fun, is it readable, does it feel right), say exactly
  what to try and what to look at.
- Report in their terms first (what changed in the program, what to try), then the evidence:
  files changed, test result, reload result, screenshot path.
- They may be using it while you work. Keep the previous generation running when a change
  fails, and never leave the window locked after your turn.
