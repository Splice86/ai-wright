# Architecture

How the parts of a program are kept apart and how they talk. The agent builds and operates
the program; the human uses it and directs. So the agent must be able to discover modules,
choose a structure, act, test, observe and recover without a person reading code, clicking
through an editor, or interpreting a screenshot for it.

This guide is an original summary of recurring architecture advice, adapted to this
toolkit. Sources are listed at the end. It is not a template to copy verbatim.

## The first rule: make the system observable

An LLM cannot reason about what it cannot inspect. Every subsystem you add must expose:

- a stable name and entry point;
- input and output data shapes;
- deterministic behavior given the same inputs;
- a headless test or a scripted check;
- structured errors, not prose-only failures;
- a state snapshot or observable summary;
- a way to run it without a window.

If a module fails that list, it is not finished, even if it works for a person.

## Structure

Where each kind of file lives, and why content, logic and media are kept apart, is in
[`PROGRAM_STRUCTURE.md`](PROGRAM_STRUCTURE.md). The rules in one breath:

- Mechanics never call `love.*`.
- UI reads state and sends commands; it does not own rules.
- Content is data files, one per definition, not `if kind == ...` branches.
- Inject the clock and RNG; do not read wall time or `math.random` in rules.
- Make update order explicit.
- Every state that matters has a snapshot and a test.

## Choose a mechanism by problem, not fashion

Start with the program loop, an ordered list of systems, and composition. Add events, pooling,
an ECS and heavier machinery only when the problem is real. [`MODULES.md`](MODULES.md) maps
needs to modules; [`PATTERNS.md`](PATTERNS.md) says when each pattern pays and when it does
not.

Do not add one unless you can name:

1. the problem,
2. the boundary it introduces,
3. the test that proves it,
4. the measurement that justifies it.

"Program design patterns" can also mean player-facing mechanics; these guides are about code
and architecture unless stated otherwise.

## MVC and clean architecture, adapted

- **Model**: mechanics and state.
- **View**: ai-wright presentation.
- **Controller**: input and command dispatch.
- **Use cases**: campaign/mission flows, save/load, purchases, scenario start.
- **Adapters**: LÖVE, files, audio, screenshots.

Dependencies point inward: mechanics must not import UI, LÖVE or storage. MVC fits
turn-based/strategy/UI-heavy programs; Clean Architecture’s layers fit multi-platform or
heavily tested projects. Do not add either as ceremony for a small program; the four-layer
boundary above is enough.

## Fixed timestep is the default for simulation

- Render at the host rate.
- Simulate in fixed steps.
- Clamp long frames to avoid the spiral of death.
- Keep interpolation separate from simulation.
- Record seed and command log; a fixed step makes replay meaningful.
- Frame-rate independence means time-based movement is multiplied by `dt`; fixed-step
  simulation means physics/logic does not depend on render rate. Do not mix the two
  accidentally.
- Interpolate rendering between simulation states; never mutate simulation from render.

Use `modules/core/time.lua`. Do not use `love.timer` inside rules. Work that does not
belong in the step at all (network, saving, generation) goes to a worker and comes back as
a command: [`THREADING.md`](THREADING.md).

## Events are facts; commands are intents

- Emit an event after a fact: `enemy_killed`, `wave_started`.
- Dispatch a command for an intent: `move`, `buy`, `withdraw`.
- Commands are validated, applied at a defined point, and recorded.
- An event handler must not secretly mutate authoritative state.
- Human input, scripts, tests and agents use the same command path.

This distinction is the foundation of replay, auditing, automated tests and LLM control.

## Keep layers genuinely separate

A rule is correct only if it can run in a headless test with no window.
A renderer is correct only if it can change without changing the rule.
A content file is correct only if it can change without editing code.

Useful boundaries:

- **Mechanics**: plain Lua, data in, data out.
- **Content**: data and schemas, no behavior branches.
- **Presentation**: ai-wright widgets, theme, input, animation.
- **Adapters**: LÖVE, files, audio, screenshots.
- **Dev platform**: logs, audit, reload, tests, MCP.

If a decision needs a pixel, the decision belongs in mechanics and the pixel belongs in
presentation.

## Agent-first constraints

Because an agent, not a person, develops and operates the program:

- **No interactive setup.** Everything must be callable from code or a tool.
- **No “open the editor and click X.”** Provide `capabilities()`/`describe()` data.
- **No hidden global state.** Pass a session/store; make tests own their state.
- **No silent failure.** Expected failures return a reason; errors carry enough context.
- **No wall-clock or RNG surprises.** Inject both.
- **No screenshot-only verification.** Pair screenshots with state, events and logs.
- **No reliance on visual intuition.** Use semantic IDs, snapshots and deterministic plans.
- **No giant surface.** Small modules with one purpose are easier to discover and compose.
- **No human-oriented README as the only contract.** Put the contract in code and tests.

Prefer machine-readable documentation: tables, JSON examples, API signatures, invariants,
acceptance tests. Prose is for reasoning; code and tests are the contract.

## Sources

- Generalist Programmer, [Game Programming Patterns: The Complete Catalog](https://generalistprogrammer.com/game-design-patterns)
- Generalist Programmer, [Game Engine Architecture](https://generalistprogrammer.com/game-engine-architecture)
- Generalist Programmer, [Game Design Patterns: Complete Guide](https://generalistprogrammer.com/tutorials/game-design-patterns-complete-guide)
- Robert Nystrom, [Game Programming Patterns](https://gameprogrammingpatterns.com/)
