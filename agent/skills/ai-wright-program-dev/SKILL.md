---
name: ai-wright-program-dev
description: Build and modify LÖVE programs through the ai-wright AI development platform. Use when adding program, GUI, live-reloadable systems, tests, logging, or debugging the running program.
---

# AI-first LÖVE development

You write, test and operate the program. A human plays it and tells you what they want.
`START_HERE.md` is the orientation and `AGENTS.md` is the rule set: read both before this.
This file is the working procedure. It does not repeat the rules; it says what to do, in
order.

## Before the first change

1. Read `PROGRAM_SPEC.md`. If there is none, the first task is to write it with the human from
   `docs/FEATURE_SET_TEMPLATE.md`, following `docs/FOUNDATION_FIRST.md`.
2. Read the state: `program_state` and `program_context` if the program is running; `git status`
   and `git log` either way. Run `love . --test` so you know what passes before you start.
3. For non-trivial work, use a task branch and worktree (`tools/task.sh start`,
   `docs/BRANCH_WORKFLOW.md`) and pick the model tier (`docs/MODEL_ROUTING.md`).

## For every task

1. **Restate it.** One or two sentences: what will be different in the program when this is
   done. If it is unclear or larger than it sounds, ask before building. If the human
   pinned something (the `` ` `` panel) or says "look at this", call `program_pin` first.
2. **Fix the scope.** List what you will change. Anything not on that list is out. If you
   think something else is needed, it is a question for the human, not a change.
3. **Find the home.** Which layer (mechanics, content, presentation, adapter) and which
   folder (`docs/PROGRAM_STRUCTURE.md`, "Where things go"). A new *kind of thing* is usually
   a data file and a generic rule, not special-case code.
4. **Look for what exists.** `docs/MODULES.md` and `Manifest.describe()` for a module; the
   LÖVE built-ins table for the engine; `docs/LOVE_API_INDEX.md` for any `love.*` signature.
5. **Write the test.** The cheapest level that can fail for your reason (`docs/TESTING.md`):
   a rules suite, a `Testkit.screen` suite, and only then a plan or a screenshot.
6. **Make the change.** Small. In the layer you chose. Slow work goes on a worker
   (`docs/THREADING.md`).
7. **Run the suite that covers it**: `program_test { suite = ... }` in the running program, or
   `love . --test <suite>`.
8. **Reload; do not restart.** Save the file: a watched module reloads and the result is in
   `program_logs` (kind `reload`); `program_reload` forces it. The only files that need a
   restart are `main.lua`, `conf.lua`, the host adapter (`modules/program/init.lua`), the
   bridge and window settings. If you are editing one of those to add behaviour, the code is
   in the wrong place: move it into a module under `modules/program/` and call it from the
   host. The reload/restart table is in `docs/DEV_PLATFORM.md`.
9. **Verify.** Every suite (`love . --test`). If the change is visible: one screenshot,
   looked at, paired with `program_state`.
10. **Check the diff against the request.** Every changed file and every new thing on
    screen must trace back to what was asked. Remove what does not.
11. **Report.** In the human's terms first: what is different, what to try. Then the
    evidence: files changed, test result, reload result, screenshot path. Then anything you
    noticed and did not touch, as questions.

## Checklist before you say "done"

- [ ] Only what was asked for was added or changed.
- [ ] Mechanics have no `love.*` and need no window.
- [ ] Nothing in code names a particular unit, item or level; that is in `content/`.
- [ ] No path to a media file outside `assets`; nothing slow on the main thread.
- [ ] Dependencies are passed in; ids are stable; values are plain data.
- [ ] The owner can be rebuilt after a reload without a stale closure.
- [ ] New code lives in a module under the watched tree; adding it needed no edit to the
      bootstrap or the watch list.
- [ ] No behaviour was added to `main.lua`, `conf.lua` or the host adapter; only wiring was.
- [ ] Every new rule has a headless test; every new control has an id and a headless test.
- [ ] Every new screen has a `Testkit.exercise` case, and it passes.
- [ ] The screen was looked at if it changed, and not otherwise.
- [ ] The player's save directory is untouched by tests.
- [ ] The window is unlocked and the previous generation still runs if something failed.

## When something goes wrong

- **A reload fails:** read the rollback error in the report and fix it. The previous
  generation is still running; do not report success.
- **A change seems to need a restart:** check the file. `main.lua`, `conf.lua` and the host
  adapter are wiring; if the change is behaviour, move it into a module and call it from
  there. Restart only for the actual host, window, bridge or watch configuration, and say so
  in the report.
- **A test fails:** fix the cause. Do not weaken the test, widen the scope or move the check
  to a screenshot.
- **The frame looks wrong but the state is right:** it is a presentation bug. Capture one
  frame, find the control by id in `ui:semantics()`, and turn the finding into a
  `Testkit.screen` assertion.
- **The same approach has failed twice:** stop, say what you tried and what you saw, and
  either escalate the model tier or ask the human.
