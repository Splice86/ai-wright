# Controller, workers and task branches

Use git isolation for every non-trivial task. The integration
worktree belongs to the **controller**; workers get their own branch and worktree, finish
in isolation, and hand back a commit. The controller reviews, tests, integrates and keeps
the main worktree playable and available for interaction.

## Roles

### Controller

- Owns the integration branch (`main` unless the project says otherwise).
- Defines the feature set and splits it into small tasks.
- Keeps the integration worktree clean and runnable.
- Runs the program, captures screenshots, reads state/logs, and directs work.
- Does not spend a long turn deep in a worker's files; that is what workers are for.
- Reviews the diff, runs tests and the program, merges, verifies, and cleans up.

### Worker

- Works only in its own worktree/branch.
- Implements one task, with one acceptance test and a placeholder presentation if needed.
- Runs the task's tests in that worktree.
- Commits its work; reports branch, commit, changed files, tests and artifacts.
- Does **not** merge, rebase onto main, switch branches, or edit the controller's worktree.
- Does **not** mark the task done because it compiled. It reports evidence.

## Start a task

```sh
TASK_TIER=mid tools/task.sh start "selection-box" "Click-drag selection for units"
```

This creates:

- branch `task/selection-box`
- worktree `../<repo>-worktrees/selection-box`
- a clean copy of the project where the worker can run the program and its own `.ai-wright/run`

The controller stays in the original worktree. The two agents do not share files, running
processes, `.ai-wright` state or build outputs.

## Task packet

Every task given to a worker should include:

- **Goal**: one concrete behavior.
- **Scope**: files/modules allowed to change.
- **Out of scope**: art, audio, unrelated UI, refactors.
- **Acceptance**: a headless test, a plan, or a screenshot+state assertion.
- **Fixture**: seed, scenario, scene, or map to use.
- **Model tier**: large for design/ambiguity, mid for implementation, small for known checks.
- **Report**: branch, commit, test output, artifact paths.

Example:

```text
Task: selection-box
Worktree: ../ai-wright-worktrees/selection-box
Branch: task/selection-box
Tier: mid
Scope: modules/program/ui/selection.lua, modules/program/input/selection.lua,
       modules/program/tests/selection_suite.lua
Goal: pointer drag selects the units inside the rect; shift adds.
Acceptance: selection_suite passes; a gray-box screenshot shows the rect and selected IDs.
Out of scope: unit art, animation, audio, menu changes.
Report: branch, commit, test output, screenshot path.
```

## Worker loop

1. Read `AGENTS.md`, the task packet and the relevant module manifest entries.
2. Confirm the foundation gate: simulation/world/orders exist before presentation polish.
3. Write or extend the test first.
4. Implement the smallest change in scope.
5. Run the task test in the worktree.
6. Run the relevant program check (in-engine test, plan, or screenshot + state).
7. Commit with a message naming the task.
8. Report evidence. Do not merge.

## Controller loop

1. Keep `main` clean and the program runnable.
2. Inspect the branch:
   ```sh
   tools/task.sh status selection-box
   tools/task.sh check selection-box love . --test
   ```
3. Review the diff, not just the summary:
   ```sh
   git diff main...task/selection-box
   ```
4. Run the program in the integration worktree and verify behavior, state and screenshot.
5. Merge only when the gate passes:
   ```sh
   tools/task.sh finish selection-box --no-ff
   ```
6. Re-run tests and a smoke playthrough on `main`.
7. Remove the worktree:
   ```sh
   tools/task.sh remove selection-box
   ```
8. Keep the task branch until the release/audit is done, or delete it explicitly.

## Merge gates

A task is not mergeable unless:

- [ ] the worker worktree is clean and committed;
- [ ] the task test passes in the worker worktree;
- [ ] the diff stays inside the task scope, and adds nothing that was not asked for;
- [ ] the controller can run the program on `main`;
- [ ] the core loop still works (world loads, movement/orders, win/lose);
- [ ] no generated artifacts, `.ai-wright`, secrets or env files are committed;
- [ ] the reload/restart result is understood;
- [ ] a screenshot and state verify the visible behavior;
- [ ] conflicts are resolved by the controller, not hidden by a worker.

## Conflict policy

- Prefer small tasks with non-overlapping file ownership.
- If two tasks touch the same file, serialize them: land one, rebase the other task onto
  the new `main`, re-run tests.
- Never let a worker “fix” a conflict by discarding the other side.
- If a task spans more than one subsystem and conflicts grow, split it.
- The controller owns the integration decision; a worker can rebase its own branch only
  when the controller asks.

## Interaction while workers run

The controller must remain free to interact:

- run the program on the integration worktree;
- capture screenshots and `program_state`/`program_context`;
- ask and answer questions, adjust task order, or abort a task;
- start a new independent task in another worktree;
- delay merging until the current program is playable.

Do not run two workers in the same worktree. Do not let a worker take over the controller's
program process or `.ai-wright/run` directory.

## Feature-set sequencing

The controller splits the feature set into tasks in the order `FOUNDATION_FIRST.md` gives:
world loading, movement and orders, the core loop, gray-box UI, one content slice, real UI,
then assets and polish. Do not open a worker task for character art while world loading and
movement are unproven. A task may be one thin vertical slice, but it still respects the
foundation gate, and it contains only what `PROGRAM_SPEC.md` asks for.

## Tooling

```sh
tools/task.sh start SLUG [DESCRIPTION]
tools/task.sh list
tools/task.sh status SLUG
tools/task.sh check SLUG [command...]
tools/task.sh finish SLUG [--no-ff]
tools/task.sh remove SLUG [--force]
```

Environment:

- `TASK_BASE` — integration branch (default: current branch)
- `TASK_WORKTREES` — parent directory (default: sibling `<repo>-worktrees`)

The script requires git. `tools/new-project.sh` initializes a git repo for a new program and
copies `task.sh`. Set `TASK_TIER=large|mid|small` to record the intended model tier; see
`docs/MODEL_ROUTING.md`.

## What not to do

- Do not commit directly to `main` for a feature task.
- Do not let two agents edit one worktree.
- Do not merge uncommitted or untested work.
- Do not use `git reset --hard` or `git clean -fd` to resolve a worker conflict.
- Do not delete `.ai-wright` artifacts until the task report is complete.
- Do not let a worker expand scope to make its test pass.
