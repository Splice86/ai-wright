# Patterns: which, when, and when not

Use this as a routing table: start from the problem, then choose the smallest mechanism
that solves it. Do not generate a pattern because it is famous.

## Selection rules

1. If plain data and a direct call solve it, use them.
2. If the problem is a fact others must react to, use an event.
3. If the problem is an intent that must be validated/replayed, use a command.
4. If the problem is frame-independent simulation, use a fixed-timestep clock.
5. If the problem is many similar entities, consider component storage or ECS.
6. If the problem is measured allocation or search cost, use pooling/spatial structures.
7. If a pattern adds a layer without a test or measurement, remove it.

## Routing table

| Problem | Use | Module | Avoid when |
|---|---|---|---|
| Frame-rate-dependent simulation | fixed timestep | `time` | turn-based programs with no real-time sim |
| A large update function | ordered systems | `store`, `ecs` | one small state transition |
| Shared behavior across entities | composition / ECS | `ecs` | every entity is unique and hand-scripted |
| New kinds should be data | type object | `content` | there is one kind and it will stay one |
| AI/player mode changes | state machine | `fsm` | two boolean flags are genuinely enough |
| Which screen the program is on | scene stack | `scenes` | the program has one screen |
| One change must notify many consumers | events | `events` | a direct return value is enough |
| An action must be queued, logged, undone or replayed | commands | `commands` | a pure calculation with no persistence |
| Frequent spawn/destroy stutters | object pool | `pool` | objects are few or long-lived |
| Identical heavy data repeated per entity | flyweight | `content` definitions, shared | data is small or unique |
| O(n²) nearby checks | spatial partition | `spatial` | n is small and measured fine |
| Expensive derived value recomputed | dirty flag | `dirty` | recomputation is cheap |
| A step must read the old state while writing the new | double buffer | `double_buffer` | reads and writes never overlap in one pass |
| Slow work stalls the frame | background job | `jobs` | the work is cheaper than the round trip |
| Global service access | dependency injection | a context table | never a singleton |

The modules' APIs are in [`MODULES.md`](MODULES.md).

## Program loop

**Use when:** real-time simulation.

**Shape:**

- `clock:advance(real_dt)` → number of fixed steps.
- For each step, run systems in explicit order.
- Render once with interpolation.
- Pause/scale are clock state, not ad-hoc booleans in every system.

**Checks:**

- same seed + same command log + same fixed step → same state;
- long frame does not create an unbounded catch-up loop;
- pause does not stop rendering of the current state.

Implemented by `modules/core/time.lua`.

## Update Method

**Use when:** each object/system needs one simulated step per frame.

**Shape:**

- one `update(dt)` per object/system;
- a collection or ordered system list (`order` ascending: 10 runs before 20);
- spawning/despawning deferred until after iteration;
- no giant central function that knows every object type.

**Checks:** update order is explicit; an entity added during update is not silently
skipped or updated twice; a headless test advances exactly one step.

**Avoid:** per-object update when a single system can process a homogeneous batch more
cheaply. Update Method is a starting point, not a performance strategy.

## Component pattern vs inheritance

**Use composition** when entities share optional capabilities and combinations.

**Use inheritance** only for a small, stable taxonomy where every subtype truly is the
parent and no mix-and-match is needed. Deep hierarchies make behavior hard to locate and
change. Components/ECS are the default for varied entities; plain tables are still fine for
unique hand-authored objects.

## Component and ECS

**Use when:** many entities share a small set of data and systems operate on combinations.

**Avoid when:** hundreds of unique entities, UI, narrative objects, or a prototype whose
domain is still changing every hour.

**Critical boundary:** components are data. Systems are behavior. No `love.*` in either.
Use tags for simple sets; use a manager for relationships with lifecycle rules.

Implemented by `modules/core/ecs.lua`. See `docs/ECS.md`.

## Double buffer

**Use when:** one step must read the previous state while writing the next: cellular
automata, fluid/grid simulation, pathfinding fields, dirty map passes.

**Shape:**

- two buffers of the same shape;
- all reads from `front`, all writes to `back`;
- one atomic `swap()` after the whole step;
- never mix front/back inside one pass.

`modules/core/double_buffer.lua` supplies the swap; the grid belongs to the program. This is
also the mental model behind rendering back buffers.

## Type Object / data-driven kinds

**Use when:** new entity/item/enemy kinds should be data, not subclasses.

**Shape:**

- one runtime object/entity with a reference to a shared type definition;
- type definitions are immutable data (stats, tags, IDs);
- per-instance data holds only what varies;
- validation at load, not first use.

This is the data-driven design foundation. Do not put behavior functions in a type table;
put behavior in systems or in a validated behavior ID that systems interpret.

`modules/core/content.lua` is the implementation: one data file per definition in a folder
per kind, checked against a schema when it loads. The layout is in `PROGRAM_STRUCTURE.md`.

## State machine

**Use when:** behavior depends on a mode with legal transitions.

**Shape:**

- a current state;
- transitions with event names and optional guards;
- `enter`/`exit`/`update`;
- a stack for pause, menus or dialog return.

**Hierarchical machines** share parent behavior across child states (for example combat
with attack/block/dodge). **Pushdown automata** use a stack for pause/settings/dialog
return. Keep both as program-level composition; `modules/core/fsm.lua` provides the basic
machine and stack, not program-specific states.

**Avoid when:** the “states” are orthogonal booleans (alive, visible, moving). Use flags or
a component instead. Do not create a state machine per object if a shared table of states
and transitions is enough.

**Checks:**

- illegal transition returns a reason, not a silent no-op;
- entering/leaving runs exactly once;
- state is serializable (a string/enum, not a closure);
- push/pop restores the previous state and payload;
- a test covers transition order.

Implemented by `modules/core/fsm.lua`. Keep program-specific states in `modules/program`. For
the stack of screens a program is on (title, play, pause), use `modules/core/scenes.lua`.

## Observer / events

**Use when:** a fact must reach an open-ended set of consumers, or the producer must not
know its consumers. The classic Observer and an event bus are the same idea at different
coupling levels: direct subject→observer references versus a mediator that producers and
consumers do not know. `events.lua` is the mediated form.

**Shape:**

- stable event names;
- payloads of primitive data and IDs;
- explicit priority/order;
- scoped subscriptions and removal;
- error isolation;
- a trace for tests and agents.

**Push vs pull:** push sends the payload with the notification; pull sends a handle and
lets the consumer read what it needs. Prefer push for small uniform facts; pull for rich
state. `events.lua` is push-oriented.

**Observer caveats:** notification order can be surprising, cascading updates are hard to
trace, and a forgotten unsubscribe leaks. `events.lua` makes order explicit (priority then
registration), isolates errors, returns handles, and scopes subscriptions.

**Avoid when:** a function return value or direct dependency is enough. Events make control
flow harder to follow; do not use them for request/response or for secret mutation.

Implemented by `modules/core/events.lua`.

## Command

**Use when:** actions need undo, redo, queuing, logging, replay, remappable input, or an AI
and a person must use the same pipeline.

**Shape:**

- definition with validate/apply;
- params as plain data;
- result and structured error;
- recorded source (`human`/`agent`/`system`) and tick;
- queue with drain point;
- history and replay.

**Classic command roles:** invoker (input/menu/AI), command (the request data),
receiver (the state/system that applies it), client (wiring). `commands.lua` combines the
invoker/queue/history; the program supplies the receiver through `apply`.

**Beyond undo:** queuing, logging, replay, remappable input and macro commands. A macro is
a command that runs child commands; implement it in the program module when needed. Undo
requires each command to capture enough state to reverse itself; `commands.lua` records
history but does not assume every action is reversible; `history.lua` adds undo/redo for
the commands that say how to reverse themselves.

**Avoid when:** a pure calculation has no action semantics. The Command pattern adds
indirection; use it where storing/reversing/deferring the request matters.

Implemented by `modules/core/commands.lua`.

## Object pool

**Use when:** profiling shows allocation/GC or creation cost in frequent short-lived
objects. A common threshold is spawning more than ~10–20 objects
per second or holding hundreds/thousands of short-lived objects; treat it as a heuristic,
not a law.

**Shape:**

- fixed or growable free list;
- `acquire`/`release` or `spawn`/`recycle`;
- explicit reset of every mutable field;
- no references to dead objects;
- pool stats in debug output.

**Avoid:** pooling everything “for performance.” Long-lived objects do not benefit.
Never leak an object that still has callbacks, timers or event subscriptions.

Implemented by `modules/core/pool.lua`.

## Flyweight

**Use when:** many instances repeat the same heavy immutable data.

**Shape:**

- shared definition table (mesh, texture ID, stats);
- per-instance unique data (position, HP, owner);
- read-only shared data; never mutate a flyweight per instance.

**Flyweight vs pool:** flyweight reduces how much memory *each* object needs; a pool
reduces how often whole objects are allocated/reclaimed. Use both when appropriate. This is
usually content/data architecture, not a new class hierarchy.

## Spatial partition

**Use when:** proximity/collision queries are O(n²) at measured scale.

**Shape:**

- uniform grid for roughly uniform sizes;
- quadtree/BVH for varied sizes;
- insert/update/remove/query;
- deterministic iteration order (sort IDs where needed);
- broad phase first, exact test second.

Do not add a spatial structure before measuring. Keep query results as IDs, not live
object graphs, so snapshots and agents can read them. A uniform grid is the portable first
step (`modules/core/spatial.lua`); quadtree/BVH are program- or scale-specific.

## Dirty flag

**Use when:** an expensive derived value changes rarely.

**Shape:**

- `dirty` set on mutation;
- recompute only when read while dirty;
- mark clean after recompute;
- a forced recompute path for tests;
- invalidate dependents explicitly.

Do not let dirty flags become hidden second state that nobody can explain. Expose the
invalidation rule in code and test it. `modules/core/dirty.lua` provides the cache,
invalidation, version and peek; the program owns every invalidation path.

## Singleton and service locator

Default: **do not use them** for program managers.

- Pass services into the session/store/module constructor.
- Use an adapter table for platform services (audio, save, render).
- If a service is truly one-per-process (window, GPU), keep it at the host edge.
- A service locator centralises lookup and can be swappable, but it hides dependencies; use
  it only at a host boundary or when dependency injection is genuinely impossible.
- A test must be able to replace every service.

## Classic GoF companions

These are useful alongside the program patterns:

- **Factory**: construct entities/items from data; keep creation rules in one place.
- **Strategy**: swap AI/selection/camera behavior behind one interface; do not branch on
  type in every system.
- **Decorator**: compose ability/upgrade effects around a base behavior; keep state data
  separate from wrapper code.
- **Builder**: construct complex configs/scenarios step by step, useful for tests and
  content tools.

Use them where they remove duplication or branching, not as extra layers by default.

## Anti-patterns to reject

| Anti-pattern | Symptom | Fix |
|---|---|---|
| God object | one manager handles input, audio, UI, physics, save. A module past roughly 300 to 500 lines or 10 public functions is worth inspecting | split by responsibility |
| Singleton abuse | hidden globals; tests cannot isolate | pass services in; one instance per run |
| Update-loop spaghetti | one huge update with nested mode branches | ordered systems and state machines |
| Magic numbers | tuning values scattered in code | content and tuning data |
| Content in code | `if kind == "grunt"`; a new unit needs a code change | a definition file per thing, generic rules |
| Deep inheritance | subclasses override half the parent | composition / ECS |
| Rules in UI | a screen decides program | move the decision to mechanics, send a command |
| Hard-coded dependencies | tests cannot replace audio, save or render | adapters, injected |
| Allocation in hot loops | GC spikes and stutter | reuse; no per-frame tables, closures, strings or `require` |
| Blocking the frame | the program freezes on a save, a load or a request | a job on a worker (`THREADING.md`) |
| Unbounded event chains | a change is impossible to trace | scoped events, explicit command/event flow |
| Premature ECS, pooling or patterns | complexity with no measured gain | start simple; profile first |
| Unasked-for features | screens, buttons and options nobody requested | build what was asked (`AGENTS.md`, "Stay in scope") |

## What to state when you use one

When you propose or implement a pattern, include:

- problem statement;
- chosen boundary and module path;
- data shapes and invariants;
- update/transition order;
- errors and recovery;
- test names and expected results;
- measured or observable benefit.

If any of those is missing, the pattern is not ready.

## Sources

- Generalist Programmer, [Game Programming Patterns](https://generalistprogrammer.com/game-design-patterns)
- Generalist Programmer, [Observer Pattern](https://generalistprogrammer.com/tutorials/observer-pattern-design-pattern-guide)
- Generalist Programmer, [Command Pattern](https://generalistprogrammer.com/tutorials/command-pattern-design-pattern-guide)
- Generalist Programmer, [Game Design Patterns: Complete Guide](https://generalistprogrammer.com/tutorials/game-design-patterns-complete-guide)
- Robert Nystrom, [Game Programming Patterns](https://gameprogrammingpatterns.com/)
