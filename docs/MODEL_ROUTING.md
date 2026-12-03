# Model routing

Audience: controller agents and workers. Use the smallest model that can do the job
reliably, and escalate when the task stops being mechanical.

## Default routing

| Tier | Use for | Do not use for |
|---|---|---|
| **Large / reasoning** | feature-set design, architecture, ambiguous requirements, cross-system bugs, ECS/state/concurrency, performance investigations, merge conflicts, API/security review, writing guides | bulk boilerplate, repetitive file edits, test execution |
| **Mid** | implementing a written spec, one subsystem or screen, tests, data/content, refactors inside a boundary, docs from an outline | inventing the feature set, resolving contradictory requirements, final merge review |
| **Small / fast** | running tests, capturing screenshots, inventory/status checks, log tailing, simple renames, formatting, branch bookkeeping, verifying a known command | architecture, ambiguous debugging, merge decisions, security-sensitive edits |

The controller is usually **large**. The default worker is **mid**. A small model can be a
**verifier** or a **runner**, not the owner of a feature.

## Routing algorithm

For each task:

1. Is the scope defined and testable?
   - No → **large** to clarify/specify, then hand off.
2. Does it cross modules, change a shared invariant, or require a design decision?
   - Yes → **large** for the design/plan, **mid** to implement.
3. Is it a clear implementation inside one boundary?
   - Yes → **mid**.
4. Is it a known command, check, capture or trivial mechanical edit?
   - Yes → **small**.
5. Did the current tier fail twice, produce a wrong theory, or create a merge conflict?
   - Escalate one tier. Do not keep retrying the same model.

## Escalation triggers

Move to a larger model when:

- two attempts fail for different reasons;
- the task touches more than two modules or a shared data contract;
- requirements conflict or the user’s intent is unclear;
- a bug is visual/interaction-related but the state looks correct;
- performance, persistence, networking, security or save migration is involved;
- a merge conflict needs a semantic decision;
- the worker wants to expand scope “to make the test pass.”

Small-model tasks must not merge, invent APIs, change architecture, or resolve ambiguous
behavior.

## Handoff pattern

Large → mid:

- large writes `PROGRAM_SPEC.md`/task packet and acceptance tests;
- mid implements one task in a worktree;
- small runs the exact test/screenshot command;
- large or controller reviews the diff, merges and verifies the core loop.

Large should not stay in the loop for bulk edits. Mid should not redesign the feature set.
Small should not be asked to “figure out why it fails.”

## Context budget

- **Large** gets the feature set, architecture constraints, relevant guides, diff and
  failure evidence.
- **Mid** gets one task packet, relevant module manifest entries, acceptance test, allowed
  paths, and the previous attempt’s failure if any.
- **Small** gets an exact command and expected result. Do not give it an open-ended design
  problem.

## Task metadata

Record the tier when starting a task:

```sh
TASK_TIER=large tools/task.sh start "verify-model-routing" "Design routing rules"
TASK_TIER=mid   tools/task.sh start "hud-selection" "Implement selection box"
TASK_TIER=small tools/task.sh start "run-suite" "Run spec and capture screenshot"
```

The task output includes the tier. The controller can change tier when escalating; note it
in the handoff/report.

## Model feedback

The program does not know which model is driving it: the agent runs in its own terminal.
Confirm which tier actually ran from the harness (in Pi, the `PI_*` environment variables
or the session footer), not from which tier was intended.

## What not to do

- Do not use the largest model for every file edit; it wastes budget and can over-edit.
- Do not use a small model for architecture, merge resolution or ambiguous bugs.
- Do not let a worker change its own task tier without the controller knowing.
- Do not merge a branch just because a small model ran one command successfully.
- Do not use model confidence as evidence; use tests, snapshots and screenshots.

## Acceptance checklist

- [ ] every task names a tier;
- [ ] the tier matches the ambiguity and blast radius;
- [ ] escalation happened after repeated failure, not random switching;
- [ ] the controller (large) owns design and merge;
- [ ] mid workers implement one bounded task;
- [ ] small workers only run known commands/checks;
- [ ] the model and thinking level that ran are recorded in the report;
- [ ] evidence exists independent of the model’s claim.

## Related

`FOUNDATION_FIRST.md` (what to build first), `BRANCH_WORKFLOW.md` (how tasks are isolated
and merged), `API_CONTRACT.md` (what a task's module must promise).
