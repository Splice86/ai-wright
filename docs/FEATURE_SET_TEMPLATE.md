# Program feature set

## One-sentence pitch

...

## Core loop

What does the player do repeatedly, and what changes in the world?

## Player actions

| Input | Action | Target | Result |
|---|---|---|---|
|  |  |  |  |

## World

- representation: grid / cells / tiles / free space
- dimensions and coordinate system
- passability and blockers
- spawn points and objectives
- what is loaded from data vs generated

## Entities

| Entity | Data | Behavior | Presentation placeholder |
|---|---|---|---|
|  |  |  | rectangle / circle / label |

## Win and lose

- win:
- lose:
- timeout/withdraw:
- what the test asserts:

## MVP scope

- [ ] world loads
- [ ] one movable entity
- [ ] selection and one order
- [ ] one objective
- [ ] win/lose
- [ ] semantic UI path
- [ ] deterministic headless test

## Explicitly out of scope for v0

- character art
- animation
- shaders
- audio
- campaign
- multiplayer
- save/load
- mod support
- accessibility adapters
- production pipeline

## Foundation gates

| Phase | Evidence |
|---|---|
| headless simulation | spec/test output |
| world loading | map validation + spawn test |
| movement/orders | command test + position assertion |
| gray-box | screenshot + plan |
| content | data change + test |
| UI | semantic plan |
| assets | before/after screenshot, unchanged logic tests |
| release | clean checkout run |

## Task decomposition

Use one branch/worktree per task (`tools/task.sh start`). Each task gets:

| Task | Tier | Scope | Acceptance | Out of scope |
|---|---|---|---|---|
| world-load |  |  |  |  |
| movement |  |  |  |  |
| core-loop |  |  |  |  |

## Extension points (only after the loop works)

- data definitions:
- system order:
- host adapters:
- save version:
- command set:

## Open questions

- ...
