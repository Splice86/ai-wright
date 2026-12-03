# demo3d

A small first-person game on the 3D modules. It shows them working together and is a
starting point for a game of your own.

```sh
love .              # the gallery: open the "3D" page, press PLAY
love . --play3d     # straight into it
love . --test       # every suite under modules/ (sim_suite and view_suite among them), no window
```

WASD moves, the mouse looks, click fires, space jumps, C ducks, E or the right mouse button
holds on to a rope or to rock (then W is up, S is down, space lets go), Esc opens the menu.

| File | Layer | What |
|---|---|---|
| `sim.lua` | rules (pure) | movement, shooting, monsters that see, chase and path-find, doors, lifts, ropes, win and lose |
| `content/levels/` | content | levels: text maps (`modules.3d.level3d`), open land, caves, what moves |
| `content/enemies/`, `content/weapons/` | content | one definition per file |
| `content.lua` | content | the schemas, and loading |
| `view.lua` | presentation (pure) | game state to a `scene3d` |
| `art.lua` | presentation (LÖVE) | placeholder textures and the weapon's shape, made in code |
| `init.lua` | host | input, the fixed time step, the renderer, snapshot and restore |
| `tests/` | tests | the rules played headlessly; the scene asserted as data |

The rules take one command per player (`Sim.step(state, runtime, { [1] = ..., [2] = ... }, dt)`),
so the same game runs alone or shared between machines (`game:connect(session, endpoint)`,
see "Multiplayer" in `docs/3D.md`).

There are three levels, switched on the gallery's 3D page.

**The outpost** (`content/levels/outpost.lua`, the default) is everything in one map: a
building on open land with a door that opens as you come to it, a lift to the roof, a store
room you duck into, a cave in the hillside to walk or rope down into and dig, rock to climb,
monsters that find their way, a torch and a circling lamp that cast moving shadows, and a
flag bent by bones. All of it is data in that one file; `docs/3D.md` ("The demo") lists
which module does what.

**The yard** is a walled text map. **The dark hill** is open land at night with the cave
and the torch alone.

What moves is part of the game's state: each door's and lift's progress
(`state.platforms`) and every point of the rope (`state.ropes`), so they are saved, hashed
and the same on every machine.

The yard has a mound of voxel ground (`terrain` in the level file): walk over it, shoot it
to carve it. The holes are edits in the game state, so they are saved, survive a reload and
match on every machine.

Adding a monster is a file in `content/enemies/` and a letter on a map. Nothing in
`sim.lua` names a particular one.

The game's whole state is plain data (`game:snapshot()`), so it survives a save and a code
reload: edit a file here while it runs from the gallery and it carries on from the same
moment.

Everything that is not this demo's own is a general module in `modules/core` or
`modules/3d`; see `docs/3D.md`.
