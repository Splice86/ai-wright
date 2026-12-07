# ECS

`modules.core.ecs` is a small, optional entity/component store. It is a tool for one kind
of problem, not the house style.

## When to use it

Use it when at least two of these are true:

- many entities share a small set of components;
- the same logic runs over many entities of the same shape;
- what an entity is made of changes at run time;
- a profile shows entity iteration is a bottleneck;
- deterministic bulk snapshot and replay matter.

As a rough guide, an ECS is compelling around 10,000 active
entities and often unnecessary below 1,000 to 5,000. Your profile decides, not the number.

Do not use it for UI, menus and dialogs; campaign, quest and save metadata; a handful of
unique hand-scripted things; or a prototype whose model changes hourly. Plain tables and a
`store` are the right default. A hybrid is normal: an ECS for units and projectiles, plain
tables for the player, the world and the story.

## Components are data

Allowed: numbers, strings, booleans, IDs, plain tables, arrays of those.

Forbidden: functions, closures, userdata, GPU handles, widgets, and references to other
entities (store the ID).

That is what lets a world be snapshotted, saved, compared in a test and handed to an agent.
What a *kind* of entity is (a grunt has 20 hp and this sprite) is content: a data file
under `modules/program/content/entities/`, copied into components at spawn. Component names
and systems belong to the program module, never to `modules/core`.

```lua
local def = content:get("entity", "grunt")
local id = world:spawn({
  kind = { id = def.id },                       -- which definition it came from
  position = { x = spawn.x, y = spawn.y },
  health = { hp = def.hp },
})
```

## Example

```lua
local ECS = require("modules.core.ecs")
local world = ECS.new({ events = bus })

world:define("position", { default = { x = 0, y = 0 } })
world:define("velocity", { default = { x = 0, y = 0 } })
world:define("health", { default = { hp = 10 }, validate = function(v) return v.hp >= 0, "hp below zero" end })

local unit = world:spawn({ position = { x = 100, y = 50 }, velocity = { x = 10, y = 0 }, health = { hp = 20 } })
world:tag(unit, "friendly")

world:add_system({
  name = "movement", order = 10,
  requires = { "position", "velocity" },
  each = function(id, position, velocity, dt)
    position.x = position.x + velocity.x * dt
    position.y = position.y + velocity.y * dt
  end,
})
world:add_system({ name = "cleanup", order = 20, update = function(w, dt) ... end })

world:update(1 / 60)
```

## API

```lua
local world = ECS.new({ events = bus, on_error = fn, name = "world" })
world:define(name, { default = table_or_fn, validate = function(value) ... end })

local id, why = world:spawn({ component = value, ... })   -- nil, why if a value is refused
world:despawn(id); world:alive(id); world:entity_count(); world:entities()

world:add(id, name[, value]); world:set(id, name, value); world:patch(id, name, { field = value })
world:get(id, name); world:has(id, name); world:remove(id, name)

world:tag(id, "enemy"); world:untag(id, "enemy"); world:has_tag(id, "enemy"); world:tags_of(id)

for id, a, b in world:query({ "position", "velocity" }, { without = { "dead" }, tag = "enemy" }) do ... end
world:each({ "position" }, function(id, position) ... end)
world:ids({ "position" }); world:first({ "position" }, { tag = "enemy" }); world:count_with({ "position" })

world:add_system({ name =, order =, requires =, without =, tag =, each = fn })
world:add_system({ name =, order =, update = function(world, dt) ... end })
world:remove_system(name); world:set_system(name, enabled); world:system_order()
world:update(dt); world.errors; world:clear_errors()

local snapshot = world:snapshot(); world:restore(snapshot)
```

## What is promised

- **IDs are integers, ascending, never reused**, including after a restore.
- **Every query visits entities in ascending ID order.** It does not depend on what was
  spawned, despawned or restored before, so a replay and a loaded save behave the same.
- **A loop works on the set that matched when it started.** An entity spawned inside the
  loop waits for the next query. One that stops matching before its turn (despawned, a
  component removed) is skipped. Spawning and despawning inside a system is safe; no
  deferred command buffer is needed.
- **Systems run in ascending `order`** (10 before 20), then in the order they were added.
  `world:system_order()` returns the order as data.
- **A system that raises is recorded** in `world.errors` and the rest still run.
- **A snapshot is JSON-safe**: arrays and string keys only. It goes through `persist`
  unchanged.

## Systems

- One system, one transformation. Name what it requires and what it excludes.
- Give it an `order`. Do not hide ordering inside one large system.
- A system reads and writes components and emits facts. It does not call `love.*`, play a
  sound or touch a widget.
- No system is written for one kind of entity. If two kinds behave differently, the
  difference is a component value or a tag, set from content.

## Relationships

- Simple set membership: a tag.
- Parent/child or ownership: store an ID, and check it is alive when you use it.
- Groups with rules for forming, joining and leaving: a manager module that owns
  membership and emits facts. Do not let a component and a manager both own the same
  relationship.

## Data-oriented design, pragmatically

The principle is broader than ECS: process similar data in batches, keep hot data compact,
avoid chasing references in hot loops, keep simulation data apart from presentation data.
In Lua that means fewer nested tables, fewer allocations and no per-frame closures, not a
C++ ECS rebuilt in Lua. Archetypes, chunks, system groups and parallel scheduling are
deliberate optimisations: do not build them until this simple store is measured as the
bottleneck. Layout options and their costs are in [`NATIVE.md`](NATIVE.md).

Component-based objects (Unity style) attach behaviour to objects. ECS separates data from
behaviour and processes sets. You can compose without an ECS; choose it when the query and
batch model is the point.

## Snapshot and replay

- Combine the world snapshot with the seed (`rng:save()`), the clock and the command log.
- Test snapshot, restore, same observable state.
- Test same seed and commands, same state.

## Moving a program onto it

Do not rewrite a program into ECS because it sounds better. Profile; pick one system with a
measured cost; build the ECS form beside the old one; check they agree; switch that one
system; repeat. UI, story and unique things stay outside.

## Common mistakes

| Mistake | Consequence | Fix |
|---|---|---|
| ECS for UI or menus | hierarchy and events become awkward | keep UI in ai-wright |
| Behaviour in components | nothing can be snapshotted or replayed | data in components, behaviour in systems |
| Unique things forced into components | flag soup, special cases | plain tables or a manager |
| References to entities in components | stale references after a despawn | store IDs |
| A system per kind of entity | every new kind needs new code | one system, data decides |
| Definitions written in spawn code | content cannot change without code | content files, copied in at spawn |
| No snapshot test | replay diverges silently | assert snapshot/restore equality |
| ECS everywhere | complexity with no gain | hybrid, with clear boundaries |

## Checklist

- [ ] ECS is used for a measured or structural reason, not for the whole program by default.
- [ ] Components hold only data that saves.
- [ ] Each system has a name, an order and one job, and names no particular kind.
- [ ] Entity kinds come from content files.
- [ ] Snapshot/restore is tested.
- [ ] `program_state` reports entity counts and the key components.
- [ ] A headless suite reproduces each system's result.

## Tests

`modules/core/spec/ecs_spec.lua` covers spawn and despawn, defaults and validation, queries
with exclusions and tags, ascending order after churn and after a JSON round trip, mutation
inside loops, system order, and snapshot/restore.

## Sources

- Generalist Programmer, [Entity Component System: Complete Architecture Tutorial](https://generalistprogrammer.com/tutorials/entity-component-system-complete-ecs-architecture-tutorial)
- Generalist Programmer, [Data-Oriented Design for Games](https://generalistprogrammer.com/tutorials/data-oriented-design-games-complete-architecture-guide)
- Robert Nystrom, [Game Programming Patterns](https://gameprogrammingpatterns.com/)
