# Foundation first

The default failure mode is starting with the most visible thing: character art, animation, shaders, detailed UI, or a content pipeline.
That produces a program that looks almost real and cannot be played, tested or extended.

Build in this order unless the user explicitly overrides it.

## 0. Define the feature set before code

Write a short `PROGRAM_SPEC.md` (copy `docs/FEATURE_SET_TEMPLATE.md`) with:

- the core loop in one paragraph;
- the smallest playable win/lose condition;
- the player's inputs and the actions they map to;
- the world representation (grid, cells, tiles, free space);
- what moves and what blocks movement;
- what the camera/selection model is;
- what is explicitly out of scope for v0;
- placeholder visuals allowed.

No feature is “in” until it has an acceptance test. If the human has not defined the
feature set, propose a small MVP and ask them to confirm it. Do not infer a huge scope from
a genre name: "a tower defence" is not a request for an upgrade tree, a shop and a level
select. What is not in `PROGRAM_SPEC.md` is not built (`AGENTS.md`, "Stay in scope").

**Foundation gate:** a named core loop, a win/lose condition, and a list of out-of-scope
features.

## 1. Headless simulation skeleton

Before any rendering:

- fixed timestep (`modules/core/time.lua`);
- deterministic RNG (`rng.lua`);
- state store (`store.lua`) and/or ECS (`ecs.lua`);
- commands (`commands.lua`) and facts (`events.lua`);
- headless tests for update, commands and replay.

**Foundation gate:**

```sh
love . --test          # every suite on worker threads, no window
```

A deterministic test can advance the world with no window, run commands, snapshot it and
restore it.

## 2. World loading

- Load the smallest real world representation: a grid, tile map, or cell field, from a
  data file under `modules/program/content/maps/` (`modules.core.grid`, `modules.core.content`).
- Validate it: bounds, blocked cells, spawn points, objectives.
- Spawn one or two placeholder entities.
- Render nothing yet, or draw debug rectangles only.
- Add a test that loads the map and asserts entity/spawn positions.

**Foundation gate:** the map loads, validates, and yields deterministic spawn positions.

## 3. Movement, selection and orders

- Implement movement for one entity type.
- Implement selection by ID/cell, not by art.
- Implement move/stop/attack or the equivalent core order.
- Add collision/passability from the world representation.
- Test: order → position changes → blockers block → arrival within tolerance.
- Test an invalid order returns a reason, not a crash.

**Foundation gate:** the player can select, order and move units on the loaded world
through keyboard/pointer events, with no character art.

## 4. Playable gray-box

Only now add:

- a camera and minimal input routing;
- debug shapes for units, paths and selected targets;
- a minimal HUD with objective, selection and time;
- the smallest win/lose loop;
- a screenshot plan for the gray-box state.

**Foundation gate:** the program can be played start-to-finish with rectangles and labels.
The screenshot is evidence, not the goal.

## 5. Content and rules expansion

- Add unit types, weapons, costs or abilities as data: one file each under
  `modules/program/content/<kind>/`.
- Add systems for combat, production, economy, AI or objectives.
- Keep each new rule behind a test.
- Add content validation; do not let one bad entry crash a mission.
- Use `program_state`/context to expose counts and key values.

**Foundation gate:** adding a unit is a new data file and nothing else; adding a rule is
one generic rule plus a test. Neither is a branch on a kind's name.

## 6. UI and interaction

- Build real ai-wright screens for the controls that exist.
- Add selection cards, commands, menus and dialogs.
- Every control needs `id`, `role`, `label`, value and an automation path.
- Audit real user steps and turn the critical path into a plan.

**Foundation gate:** the core loop can be driven entirely through semantic selectors.

## 7. Assets and presentation

Only after the simulation and interaction are stable:

- replace placeholder shapes with sprites/models;
- add animation, particles, shaders, lighting, audio;
- add LOD, pooling and batching if measured;
- capture before/after screenshots.

**Foundation gate:** visual changes do not change program behavior; tests still pass.

## 8. Polish and packaging

- Tune balance with seeded headless simulation runs.
- Add save/load, settings, accessibility.
- Profile and optimize.
- Package and run the release checklist.

**Foundation gate:** the release runs from a clean checkout with no dev-only files.

## What “flexible” means here

Flexible does **not** mean “build every extension point now.” It means:

- data in, data out;
- stable IDs;
- explicit systems and update order;
- adapters at the host edge;
- content separate from behavior;
- snapshots and replay;
- small modules with tests.

Do not build a plugin system, mod loader, visual scripting language or generic framework
before the core loop works. Add extension points when a second real use exists.

## What to refuse to do

- Start with character art before movement.
- Add a shader before the world loads.
- Build a content pipeline before content exists.
- Add a save system before there is state worth saving.
- Add a menu before the program has a loop.
- Create a “flexible” abstraction for one caller.
- Copy a large program’s architecture because it is large.
- Claim a feature works without a test or a deterministic plan.
- Add a screen, a control, an option or an effect that was not asked for.

## Prompt pattern

When the user asks for a feature, answer in this order:

1. restate the core loop and the feature’s role;
2. check whether the foundation gate is met;
3. if not, say what is missing and propose the smallest foundation task;
4. if yes, propose the smallest feature with its test and placeholder presentation;
5. only then discuss art/assets.

Example:

> The world loads and movement/orders work, but there is no win condition. Before adding
> character art, I’ll add the objective system and a headless test that ends a mission when
> the command post falls. Characters remain colored rectangles until that passes.

## Acceptance checklist

- [ ] `PROGRAM_SPEC.md` exists and names the MVP and out-of-scope features.
- [ ] The simulation runs headless and deterministically.
- [ ] The world loads and validates.
- [ ] Selection, movement and the core order work with placeholders.
- [ ] A gray-box playthrough reaches win/lose.
- [ ] Real UI uses semantic ai-wright controls.
- [ ] Assets are added only after the loop is stable.
- [ ] Every phase has a test, screenshot or plan.
- [ ] The agent reports the gate result, not just the code change.
