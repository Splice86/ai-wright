# Program modules

The modules a program pulls in instead of writing its own. Each is small, does one thing, and
is used through an instance you create and pass around. `modules/core/manifest.lua` lists
them as data (`Manifest.describe()`); each file's header is its full reference.

Look here before writing a mechanism. If a module fits, use it as it is. If LÖVE already
does the job, use LÖVE (see "What LÖVE already provides"). Write something new only when
neither does, and put it in `modules/program`.

## Which one?

| I need | Use |
|---|---|
| to tell other code that something happened | `events` |
| an action that is validated, recorded, replayable, and shared by player, test and agent | `commands` |
| undo and redo in an editor or a tool | `history` (on top of `commands`) |
| randomness that replays | `rng` |
| a fixed simulation step, pause, slow motion, timers | `time` |
| the session's state as one saveable table, with ordered systems | `store` |
| many similar things with mix-and-match data | `ecs` |
| definitions (units, items, maps) as validated data files | `content` |
| a save file with versions and migrations | `persist` |
| clamp, lerp, angles, vectors | `mathx` |
| a tile map, a heat map, a cellular automaton | `grid` (+ `double_buffer` for a step that reads old, writes new) |
| a route across a grid; a crowd converging on a point | `pathfind` |
| "what is near this point / in this box" | `spatial` |
| boxes that stop at walls and slide; a shot hitting a box | `collide` |
| rotating bodies, joints, friction, stacks | `love.physics`, not a module |
| modes with legal transitions (AI, player state) | `fsm` |
| title, play, pause, inventory screens | `scenes` |
| a message log, comms feed or chat: newest at the bottom, fading with age | `feed` (see `UI_REFERENCE.md`) |
| a panel or overlay that fades and slides in and out | `transition` (dialogs, toasts and tooltips already do) |
| a view that scrolls, zooms, follows and shakes | `camera` |
| names, bars and markers that follow units; arrows at the edge for what is off screen | `anchors` |
| which sprite frame is showing | `anim` |
| a value easing from here to there | `tween` |
| images, sounds and fonts by id | `assets` |
| play a sound or music | `audio` |
| movement keys, gamepad, rebinding | `gameinput` (see `GAME_INPUT.md`) |
| clicks on the world that the UI did not take; a drag-select box | `ui:unclaimed_pointer()` + `marquee` (see `GAME_INPUT.md`) |
| drag to look around a world view, node graph or map, with fling and pinch zoom | `ui:zone{ pannable = true, zoomable = true }` + `ui:pan(id)`, `ui:zoom(id)` (see `TOUCH.md`) |
| pinch-zoom, two-finger pan, swipe, long press on a map or canvas | `ui:unclaimed_touches()` or `ui:zone_touches(id)` + `gesture` (see `TOUCH.md`) |
| typing on a touch screen with no keyboard (a kiosk) | `osk` (see `TOUCH.md`) |
| slow work off the main thread (see `THREADING.md`) | `jobs` |
| records to query (an inventory, a log, contacts): SQL, transactions, migrations, off the main thread | the optional `modules/db` (SQLite; see `DB.md`) |
| a desktop notification while the window may be in the background ("the export finished") | `notify` (see `DESKTOP.md`) |
| run another program (a tool, a script) with a time limit, captured output and its exit status; end it and everything it started | the optional `modules/proc` (Linux; see `PROC.md`) |
| an icon in the system tray with a menu ("Open", "Mute", "Quit") | the optional `modules/tray` (Linux so far; see `TRAY.md`) |
| to re-run a session headlessly and prove it came out the same | `replay` |
| a save with slots that does not hitch the frame | `saves` |
| AI that decides, as data | `behavior` |
| units that move like they mean it: arrive, keep apart, avoid | `steer` |
| to draw the world: sprites, layers, depth | `drawlist` + `render` |
| sound, shake and particles when something happens | `reactions` |
| an animated effect as a screen, background or overlay (fire, stars, rain, plasma...) | the optional `modules/visuals` (see `VISUALS.md`) |
| glow, glitch, scanlines, mirror and other full-screen effects; palettes; an image's shape as points or outline | the optional `modules/fx` (see `FX.md`) |
| kicks, tempo and bass from a microphone or the speakers | the optional `modules/beat` (see `BEAT.md`) |
| several scenes to switch between, with settings per scene | the optional `modules/show` (see `SHOW.md`) |
| to render a video (MP4) frame by frame, with a timeline, transitions and clips | the optional `modules/film` (see `FILM.md`) |
| map or satellite imagery, and a zoom down to a place | the optional `modules/maps` (see `MAPS.md`) |
| a targeting display, spinning readouts, a login terminal | the optional `modules/hud` (see `HUD.md`) |
| beeps, whooshes, hits and hum without sound files | the optional `modules/sfx` (see `SFX.md`) |
| text in more than one language | `i18n` |
| an options screen: volume, fullscreen, key rebinding | `settings` + `settings_view` |
| a level made in the Tiled editor | `tilemap` |
| generated caves, dungeons, scattered objects, noise maps | `gen` |
| bodies that rotate, stack and bounce | `physics` (LÖVE's Box2D) |
| two or more players on a LAN | `lockstep` + `net` |
| to know where the frame's time goes | `profile` |
| fewer draw calls for a dense UI (opt-in) | `batch`, via `backend.batching(true)` (see `PERFORMANCE.md`) |
| to know whether a screenshot changed, without looking at it | `imagediff` |
| reuse of short-lived objects, after measuring | `pool` |
| an expensive value that changes rarely | `dirty` |
| a priority queue | `heap` |
| to read a folder without depending on LÖVE | `fs` |
| 3D: vectors, matrices, quaternions | `math3d` |
| 3D: a camera, culling, picking | `camera3d` |
| 3D: walls and floors to bump into; bullets; line of sight | `collide3d` |
| 3D: a character that walks, jumps and climbs steps | `mover3d` |
| 3D: shapes without a modelling tool; generated geometry | `meshgen` |
| 3D: a level from a text map | `level3d` |
| 3D: what is in view this frame, testable with no window | `scene3d` |
| 3D: to draw it, with shadows and lights | `render3d` (and `mesh3d`, `shaders3d`) |
| 3D: ground that can be dug and built, smooth, walkable | `voxel` and `voxelmesh` |
| 3D: large open land, kilometres across | `terrain3d` |
| 3D: the way from here to there on any ground, caves included | `nav3d` |
| 3D: a trigger area (a door's approach, a trap, a checkpoint) | `zones3d` |
| 3D: a door that slides, a lift, a moving platform | `platforms3d` |
| 3D: crouching, climbing a wall, hanging from a rope | `mover3d` (`crouch`, `climb`, `hang`) |
| 3D: a rope, a chain, a rope bridge | `verlet` (and `MeshGen:tube` to draw it) |
| 3D: dust, sparks, smoke and other particle effects | `particles3d` (2D: LÖVE's `ParticleSystem`) |
| a model file (`.obj`) as geometry | `obj`, through `assets` with `modules.3d.models` |
| a glTF model with moving parts, skins and animations | `gltf`, through `assets`; `Gltf.pose` each frame |
| 3D: terrain and voxel meshes built off the main thread | `meshjobs`, through `jobs` |
| 3D: a building standing in open land, with a doorway out and a roof to stand on | `level3d` with `origin` and `edge = false`, on `terrain3d` |
| 3D: a low gap to duck through | `level3d` (`height`, `lintel = true`), the mover's `crouch` |
| a frame of a sprite sheet, in 2D or 3D | `sheet` (and `anim` for which frame) |
| a sound at a place, in 2D or 3D | `audio`: `play(name, { x, y, z })`, `listen(camera)` |
| to know whether a newer version of the program is out | `modules/web`'s `update` (see `WEB.md`, "Update check") |
| to sign a person in to a web service (GitHub, Google, Microsoft, self-hosted) | `modules/web`'s `oauth` (see `WEB.md`, "OAuth sign-in") |

If a plain table and a function solve it, use those. A module earns its place when the
problem is real and the test is written.

One more module is optional and lives beside `core`, not in it: `modules/llm`, for programs
with a language model in them (a game master, a character to talk to, an agent that acts
through the program's commands). See [`LLM.md`](LLM.md).

## What every module promises

- **One instance per owner.** `X.new(opts)` returns an object; nothing is a module-level
  singleton. Two programs, or a program and a test, never share state.
- **Dependencies come in through `opts`.** A clock, an RNG, a filesystem, a backend, an
  event bus. A module never reaches out for one.
- **Pure modules are pure.** No `love.*`, no files, and they require only other pure
  modules. `spec/manifest_spec.lua` reads the source and fails otherwise. So they run in a
  test, on a worker thread and in a replay exactly as they run in the program.
- **Adapters have a null form.** `assets`, `audio` and `jobs` work with no window, no
  speaker and no threads, so code that uses them is still testable headlessly.
- **Order is repeatable.** Systems run in ascending `order`. ECS queries visit ascending
  IDs. Spatial queries are sorted. A heap breaks ties by insertion. Nothing depends on a
  hash table's history.
- **Failure is never silent, and never looks like success.** Expected failures return
  `nil, reason` (or `false, reason`). Callbacks that raise are caught, recorded and exposed
  by `:errors()`; one bad system does not stop the others.
- **State is data.** `snapshot`/`to_table` give arrays and string keys only, so they
  survive JSON and `persist`. Functions, images and live references never go in.
- **Nothing is program-specific.** No module knows what a unit, a weapon or a level is.

## Simulation

### events

Facts, after they happen. One bus per session.

```lua
local Events = require("modules.core.events")
local bus = Events.new({ name = "run", trace = 256 })

local handle = bus:on("enemy_killed", fn, { priority = 10, scope = "mission" })
bus:once("run_started", fn)
bus:emit("enemy_killed", { id = 12, by = 3 })       -- now
bus:post("wave_cleared", { wave = 3 }); bus:drain() -- at the next safe point
bus:off(handle)
bus:clear(nil, "mission")                           -- everything one owner subscribed
bus:trace(); bus:coverage(); bus:errors()
```

Higher `priority` first, then registration order. A handler may subscribe or unsubscribe
during delivery. Payloads are plain data and IDs.

### commands

Intents, before they happen. The one path player input, tests and agents share.

```lua
local Commands = require("modules.core.commands")
local commands = Commands.new({ state = program, events = bus })

commands:define("buy", {
  validate = function(state, p) return type(p.item) == "string", "item must be an id" end,
  apply = function(state, p)
    if state:get("gold") < p.cost then return nil, "not enough gold" end
    state:set("gold", state:get("gold") - p.cost)
  end,
})

local ok, why = commands:dispatch("buy", { item = "sword", cost = 30 }, { source = "agent", tick = clock.ticks })
commands:enqueue("buy", payload); commands:drain()
commands:history(); commands:replay(records); commands:names()
```

`dispatch` returns a truthy result (what `apply` returned, or `true`), or `nil, reason`.

### history

Undo and redo, on the command layer. A command says how to reverse itself; undo, redo and
groups are commands too, so a replay repeats them.

```lua
local History = require("modules.core.history")
local history = History.new({ commands = commands, events = bus, depth = 200, merge_window = 1 })

history:define("spawn", {                       -- invert: the command that reverses it
  label = "Add unit",
  apply = function(s, p) return world:spawn(p.kind, p.x, p.y) end,
  invert = function(s, p, id) return "despawn", { id = id } end,
})
history:define("set_hp", {                      -- touches: history keeps before/after values
  label = "Set HP", merge = function(p) return "hp:" .. p.unit end,   -- a slider drag is one step
  touches = function(s, p) return { "units." .. p.unit .. ".hp" } end,
  apply = function(s, p) s:set("units." .. p.unit .. ".hp", p.value) end,
})
history:begin_group("Paste"); ...; history:end_group()       -- many changes, one step
history:undo(); history:redo(); history:clear()               -- dispatch "history.undo" etc.
history:can_undo(); history:undo_label()                      -- "Undo Add unit" in a menu
bus:on("history_changed", function(s) ... end)                -- s = history:summary()
```

A new change after an undo discards the redo branch. For a replay to merge as the session
did, pass `clock` as simulation time. `textedit` keeps its own undo for the text in a field.

### rng

```lua
local RNG = require("modules.core.rng")
local rng = RNG.new(seed)
local loot = rng:stream("loot")          -- its own sequence: more loot rolls do not shift AI rolls

loot:float(); loot:int(1, 6); loot:range(0.9, 1.1); loot:normal(mean, deviation)
loot:chance(0.25); loot:pick(list); loot:weighted(list, "weight"); loot:sample(list, 3); loot:shuffle(list)
local saved = rng:save(); rng:restore(saved)
```

Use it for everything the simulation decides. `math.random` and `love.math.random` are for
presentation jitter only.

### time

```lua
local Time = require("modules.core.time")
local clock = Time.new({ step = 1 / 60, max_frame = 0.25 })

for _ = 1, clock:advance(real_dt) do world:update(clock.step) end   -- host loop
clock:step_once()                                                   -- a test: one exact step
local timer = clock:every(1.0, fn); clock:after(2.5, fn); timer:cancel()
clock:pause(); clock:resume(); clock:set_scale(0.5); clock:alpha()  -- alpha: render interpolation
clock:to_table(); clock:from_table(data)
```

Timers hold functions, so they are not saved: whoever owns a timer schedules it again
after a restore.

### store

The session's root state: plain data with path access and ordered systems.

```lua
local Store = require("modules.core.store")
local program = Store.new({
  version = 1,
  defaults = { player = { hp = 100, x = 0, y = 0 }, wave = 0 },
  schema = { ["player.hp"] = "number", wave = "number" },
})

program:get("player.hp"); program:set("player.hp", 80); program:modify("wave", function(n) return n + 1 end)
program:add_system({ name = "regen", order = 10, update = function(s, dt) ... end })   -- 10 runs before 20
program:update(dt)
program:snapshot(); program:restore(snapshot); program:transaction(function(s) ... end)
program:validate(); program:subscribe(fn); program:errors()
```

### ecs

Optional. See [`ECS.md`](ECS.md) for when to use it and the full API.

```lua
local ECS = require("modules.core.ecs")
local world = ECS.new({ events = bus })
world:define("position", { default = { x = 0, y = 0 } })
local id = world:spawn({ position = { x = 10, y = 20 } })
world:add_system({ name = "move", order = 10, requires = { "position", "velocity" },
  each = function(id, position, velocity, dt) position.x = position.x + velocity.x * dt end })
world:update(dt)
world:snapshot(); world:restore(snapshot)
```

### fsm

```lua
local FSM = require("modules.core.fsm")
local fsm = FSM.new({
  initial = "idle",
  states = { idle = { enter = fn, update = fn, exit = fn }, chase = {}, dead = {} },
  transitions = {
    { from = "idle", on = "seen", to = "chase", guard = fn },
    { from = "*", on = "killed", to = "dead" },
  },
})
local ok, why = fsm:fire("seen", payload)
fsm:update(dt); fsm:push("stunned"); fsm:pop()
fsm:to_table(); fsm:from_table(data)
```

States for one kind of thing are shared: keep one table of states and one `current` name
per entity, not a machine object per entity, when there are many.

### behavior

Behaviour trees whose trees are content. Actions and conditions are small functions a
system registers once; a creature's mind is a data file.

```lua
-- modules/program/content/behaviors/guard.lua
return { type = "selector", children = {
  { type = "sequence", children = {
    { type = "condition", name = "sees_player" },
    { type = "action", name = "chase", params = { speed = 90 } } } },
  { type = "sequence", children = { { type = "action", name = "walk_to_post" }, { type = "wait", seconds = 2 } } },
} }
```

```lua
local Behavior = require("modules.core.behavior")
local ai = Behavior.new()
ai:condition("sees_player", function(ctx) return ctx.sees end)
ai:action("chase", function(ctx, params, dt, memory) ... return "running" end)   -- "success" | "failure" | "running"
local ok, errors = ai:check(tree)                         -- when content loads
local status = ai:tick(tree, entity.ai_memory, ctx, dt)   -- memory: a plain table per entity
```

Nodes: `sequence`, `selector`, `parallel`, `invert`, `succeed`, `repeat`, `cooldown`, `wait`,
`condition`, `action`. The memory is plain data, so an AI in mid-thought saves with the program.
Use `fsm` for a handful of modes with strict transitions; use this when the decision has
priorities and fallbacks.

### steer

```lua
local steer = require("modules.core.steer")
local wx, wy = steer.arrive(unit.x, unit.y, goal.x, goal.y, unit.speed, 48)
local sx, sy = steer.separation(unit.x, unit.y, neighbours, 24)          -- neighbours: { { x, y } } from spatial
unit.vx, unit.vy = steer.apply(unit.vx, unit.vy, wx + sx * 60, wy + sy * 60, unit.accel, unit.speed, dt)
```

Also `seek`, `flee`, `pursue`, `evade`, `cohesion`, `alignment`, `avoid` (round obstacles
ahead) and `wander(state, rng, ...)`. Each returns two numbers; add them with weights.
`pathfind` gets a unit across the map; these make the last steps and the crowd look right.

### replay

```lua
local Replay = require("modules.core.replay")
local recorder = Replay.recorder({ seed = seed, step = 1 / 60, content = "v12" })
recorder:watch(bus)                                   -- every command Commands emits, with its tick
recorder:checkpoint(clock.ticks, Replay.hash(program:snapshot()))
local recording = recorder:finish(clock.ticks, Replay.hash(program:snapshot()))     -- JSON-safe: persist it

local result = Replay.run(recording, { setup = function(seed) return Sim.new(seed) end })
-- { ok, ticks, hash, mismatches = { { tick, expected, actual } }, refused = { { tick, name, reason } } }
Replay.hash(value); Replay.diff(before, after)        -- a fingerprint; the paths that changed
```

`setup` returns `{ dispatch, step, snapshot }`. Dispatch every command with
`{ tick = clock.ticks }` so it can be recorded. Uses: reproduce what the human just did
with no window; keep an old playthrough as a regression test; ask "what changed?" between
two snapshots. See `TESTING.md`.

### lockstep and net

Multiplayer for a few players on a LAN, by sharing commands instead of state.

```lua
local Net = require("modules.core.net")
local Lockstep = require("modules.core.lockstep")
local endpoint = Net.host({ port = 22122 })           -- or Net.join({ address = "192.168.1.20:22122" })
local session = Lockstep.new({ player = endpoint.player, players = { 1, 2 }, delay = 3,
  send = function(message) endpoint:send(message) end })

session:queue("move", { unit = 7, x = 120, y = 40 })  -- input: never dispatch directly
for _, message in ipairs(endpoint:receive()) do session:receive(message) end      -- each frame
local commands, waiting = session:advance()            -- each fixed step
if commands then
  for _, c in ipairs(commands) do program:dispatch(c.name, c.payload, { source = "player:" .. c.player, tick = c.tick }) end
  sim:step(dt)
  if session.tick % 60 == 0 then session:hash(session.tick, Replay.hash(sim:snapshot())) end
end
```

A queued command applies `delay` ticks later on every machine. A tick advances only when
every player's commands for it have arrived, so a slow link slows everyone instead of
splitting the program. `session.desync` is set when two machines' state hashes differ: the
rules are not deterministic somewhere. `Net.loopback()` is an in-memory network for tests
and for trying a networked program alone. `net` trusts its peers and does no NAT traversal:
it is for a LAN, not the open internet. A program that uses `physics` cannot use lockstep.

## Content and saves

### content

Definitions as data files, validated when they load. See `PROGRAM_STRUCTURE.md` for the
folder layout.

```lua
local Content = require("modules.core.content")
local Fs = require("modules.core.fs")

local content = Content.new()
content:kind("entity", { fields = {
  name    = "string",
  hp      = { type = "integer", min = 1, default = 10 },
  faction = { type = "string", one_of = { "player", "enemy" } },
  drops   = { type = "list", of = "string", ref = "item", default = {} },
  sprite  = { type = "string", optional = true },          -- an asset id
} })
content:load_dir("entity", "modules/program/content/entities", Fs.love())   -- one file per definition
local ok, errors = content:validate()                                    -- every `ref` resolves
print(Content.format(content:errors()))

content:get("entity", "grunt"); content:copy("entity", "grunt"); content:ids("entity"); content:all("entity")
```

A content file is run with no globals and must return plain data; a function anywhere in
it is refused. Unknown fields are errors (they are usually typos).

### persist

```lua
local Persist = require("modules.core.persist")
local path = Persist.save_path("slot1.json")              -- inside the player's save directory

Persist.write(path, { store = program:to_table(), world = world:snapshot(), rng = rng:save() }, { version = 2 })
local data, info = Persist.read(path, {
  version = 2,
  validate = function(d) return type(d.store) == "table", "store missing" end,
  migrations = { [1] = function(old) old.rng = old.rng or {}; return old end },
})
```

Atomic write, `.bak` rotation, a `.corrupt` copy of an unreadable file, and a newer
version is never loaded. A test passes a scratch path, never `save_path`.

### saves

Save slots that do not stall the frame: the snapshot is taken on the main thread, the
encoding and the write happen on a worker.

```lua
local Saves = require("modules.core.saves")
local saves = Saves.new({ dir = Persist.save_path("saves"), version = 2, jobs = jobs,
  migrations = { [1] = function(data) data.store.root.wave = 0; return data end } })
saves:source("store", function() return program:to_table() end, function(data) return program:from_table(data) end)
saves:source("world", function() return world:snapshot() end, function(data) return world:restore(data) end)

local handle = saves:save("slot1", { label = "The crypt, floor 2" })
local loading = saves:load("slot1")
saves:update()                         -- each frame; then handle.done, handle.ok or handle.error
saves:list(); saves:exists("slot1"); saves:delete("slot1")
```

Each part of the program registers how to take its state and how to put it back. `persist`
is the single file underneath; use `saves` when there is more than one thing to save.

### i18n

```lua
-- modules/program/content/text/en.lua
return { menu = { start = "Start" }, greeting = "Welcome back, {name}.",
         coins = { one = "{count} coin", other = "{count} coins" } }
```

```lua
local I18n = require("modules.core.i18n")
local text = I18n.new({ fallback = "en" })
text:load_dir("modules/program/content/text", Fs.love())
text:set_locale("de")
text:t("menu.start"); text:t("greeting", { name = "Ada" }); text:t("coins", { count = 3 })
local ok, problems = text:check()      -- keys one language has and another lacks: a suite
```

No screen holds a literal string the player reads. A missing key shows itself on screen
and is listed by `text:missing()`.

### settings

```lua
local Settings = require("modules.core.settings")
local settings = Settings.new({ store = store, schema = {
  { id = "audio.master", label = "Master volume", type = "number", min = 0, max = 1, step = 0.05, default = 1 },
  { id = "video.fullscreen", label = "Fullscreen", type = "boolean", default = false },
  { id = "program.difficulty", label = "Difficulty", type = "choice", options = { "easy", "normal", "hard" }, default = "normal" },
} })
settings:on_change(function(id, value) if id == "audio.master" then audio:set_volume("master", value) end end)
settings:load(); settings:apply()
settings:set("audio.master", 0.4); settings:save()

local SettingsView = require("modules.core.settings_view")
local view = SettingsView.new({ settings = settings, input = keys, on_changed = function() settings:save() end })
view:draw(ui, rect)                    -- sliders, switches, combo boxes, and key rebinding rows
if view:keypressed(key) then return end   -- in love.keypressed: a rebind is waiting for a key
```

Settings belong to the player and the machine, not to a save: they are stored apart and
never replayed.

### tilemap

```lua
local Tilemap = require("modules.core.tilemap")
local map, why = Tilemap.from_tiled(json.decode(fs.read("modules/program/content/maps/level01.json")))
map.layers.ground:get(3, 4)                               -- a grid of tile ids per layer
local boxes = Tilemap.solids(map, "walls")                -- merged boxes for collide.move
local solid = Tilemap.solid_grid(map, "walls")            -- 0 / 1 for pathfind
local sheet, frame = Tilemap.tile(map, gid)               -- for drawlist: image id and frame
for _, spawn in ipairs(Tilemap.objects_of(map, "spawn")) do ... end
```

Orthogonal maps exported from Tiled with CSV layer data and embedded tilesets. Anything
else is refused with what to change in the export.

### gen

```lua
local Gen = require("modules.core.gen")
local rng = RNG.new(seed):stream("map")
local cave = Gen.cave(80, 50, rng, { fill = 0.45, steps = 4 }); Gen.keep_largest(cave, 0, 1)
local dungeon, rooms = Gen.rooms(80, 50, rng, { count = 12, min = 4, max = 10 })
local trees = Gen.scatter(800, 600, 40, rng)
local height = Gen.noise(128, 128, love.math.noise, { scale = 0.05, octaves = 4 })
```

A generated level is its seed: save the seed and regenerate. Run generation as a job.

### fs

```lua
local Fs = require("modules.core.fs")
Fs.love()                                   -- LÖVE's filesystem, as { items, is_dir, exists, read, load }
Fs.memory({ ["content/items/sword.lua"] = 'return { name = "Sword" }' })   -- for tests
```

## Space

### mathx

Numbers in, numbers out, no allocation. Vectors are two numbers.

```lua
local mathx = require("modules.core.mathx")
mathx.clamp(v, lo, hi); mathx.lerp(a, b, t); mathx.remap(v, a, b, c, d, true); mathx.round(v, step)
mathx.approach(current, target, max_delta); mathx.damp(current, target, rate, dt); mathx.wrap(v, lo, hi)
local nx, ny, length = mathx.normalize(dx, dy)
local x, y, arrived = mathx.move_toward(x, y, tx, ty, speed * dt)
mathx.distance(x1, y1, x2, y2); mathx.limit(x, y, max); mathx.rotate(x, y, angle)
mathx.angle(dx, dy); mathx.angle_diff(a, b); mathx.angle_approach(current, target, max_turn)
```

### grid

```lua
local Grid = require("modules.core.grid")
local map = Grid.new(64, 48, { default = 0, cell = 32 })       -- cells are (1, 1)..(w, h)
map:set(x, y, value); map:get(x, y); map:in_bounds(x, y)
local cx, cy = map:to_cell(world_x, world_y); local wx, wy = map:to_world(cx, cy)
for _, d in ipairs(Grid.DIRS4) do local neighbour = map:get(x + d[1], y + d[2]) end
map:line(x0, y0, x1, y1, function(x, y, v) return v ~= WALL end)   -- line of sight
map:flood(x, y, function(v) return v == FLOOR end)
Grid.from_rows({ "####", "#..#", "####" }, { ["#"] = 1, ["."] = 0 })   -- a map in a content file
map:to_table(); Grid.from_table(data)
```

`{ storage = "u8" }` asks for a typed array for a large numeric grid; see `NATIVE.md`.

### pathfind

```lua
local Pathfind = require("modules.core.pathfind")
local function cost(x, y) return map:get(x, y) == WALL and nil or 1 end

local path, why = Pathfind.find({ width = map.width, height = map.height,
  from = { x = 2, y = 2 }, to = { x = 40, y = 30 }, cost = cost, diagonal = true, max_nodes = 20000 })
-- path = { { x, y }... } or nil and "blocked" | "unreachable" | "budget"

local field = Pathfind.field({ width = w, height = h, goals = { { x = 40, y = 30 } }, cost = cost })
local nx, ny = Pathfind.downhill(field, unit_x, unit_y)        -- many units, one computation
```

### spatial

A broad-phase index of IDs and boxes. Derived data: rebuild it after a restore.

```lua
local Spatial = require("modules.core.spatial")
local index = Spatial.new({ cell = 64 })
index:insert(id, x, y, w, h); index:update(id, x, y, w, h); index:remove(id)
index:query(x, y, w, h)          -- candidates by cell, sorted
index:query_rect(x, y, w, h)     -- boxes that really overlap
index:query_radius(x, y, r); index:nearest(x, y, r, function(id) return id ~= me end)
```

### collide

```lua
local collide = require("modules.core.collide")
collide.overlap(ax, ay, aw, ah, bx, by, bw, bh)
local dx, dy = collide.push_out(ax, ay, aw, ah, bx, by, bw, bh)
local t, nx, ny = collide.ray(x1, y1, x2, y2, bx, by, bw, bh)

local x, y, hits = collide.move(body.x, body.y, body.w, body.h, vx * dt, vy * dt, solids)
for _, hit in ipairs(hits) do if hit.ny == -1 then on_ground = true end end
```

`solids` is a list of `{ x, y, w, h }`; get it from `spatial` for a large world. For
anything that rotates, stacks or needs joints, use `love.physics`.

### double_buffer

```lua
local DoubleBuffer = require("modules.core.double_buffer")
local cells = DoubleBuffer.new(function() return Grid.new(w, h) end)
local read, write = cells:buffers()
-- read every cell from `read`, write every cell to `write`, then:
cells:swap()
```

## Presentation helpers

These hold no rules. They are pure arithmetic so they can be tested without a window, and
the presentation layer is what calls LÖVE with their results.

### drawlist and render

The world's frame as data, then one adapter that draws it.

```lua
local DrawList = require("modules.core.drawlist")
local list = DrawList.new({ layers = { "ground", "units", "effects", "overlay" } })
list:clear()
list:sprite({ image = "grunt", frame = anim:frame(), x = unit.x, y = unit.y, layer = "units", z = unit.y,
              origin_x = 16, origin_y = 30, flip_x = unit.facing < 0 })
list:rect({ x = 10, y = 10, w = 40, h = 4, layer = "overlay", color = { 0.4, 1, 0.5 } })
list:sorted(); list:visible(camera:visible()); list:stats()

local Render = require("modules.core.render")
local renderer = Render.new({ assets = assets, sheets = { grunt = { frame_w = 32, frame_h = 32 } } })
renderer:draw(list, camera)            -- in love.draw
```

Layer order, then `z`, then insertion order. Shapes and text need no art, so gray-box play
uses the same path as the finished program, and a missing image is drawn as its box. A suite
asserts on `list:sorted()`: what would be drawn, with no window.

### marquee

A drag-select box as points: press, drag past a threshold (8px by default), release. It
returns the normalised rect while dragging and `{ kind = "box", rect, mods }` or
`{ kind = "click", x, y, mods }` on release. What is inside the rect is the program's question.
Feed it `ui:unclaimed_pointer()` so a drag that starts on the HUD never becomes a box; see
`GAME_INPUT.md`.

### gesture

Fingers in, gestures out: tap (with a count), double tap, long press, one-finger pan with a
release velocity, swipe (a fast release, with a direction), and two-finger pinch reporting
scale, centre, centre movement (a two-finger pan) and rotation every frame. A third finger
or a host cancel abandons the gesture. Time is passed in, so it replays. Feed it
`ui:unclaimed_touches()` (the world) or `ui:zone_touches(id)` (a zone registered with
`gestures = true`); `Gesture.drive_camera(camera, events)` pans and zooms a `camera` about
the fingers. See `TOUCH.md`.

### osk

The on-screen keyboard for screens without one: `osk.widget(ui)` last in the frame. Letters
with shift and caps lock, two symbol pages (all of printable ASCII), a numeric pad layout,
arrows, tab, enter, backspace with repeat, hide. It queues the same `text` and `key` events a
hardware keyboard does. See `TOUCH.md`.

### reactions

What the player sees and hears when a fact is emitted, as a content table.

```lua
-- modules/program/content/reactions.lua
return {
  enemy_killed = { { effect = "sound", id = "pop" }, { effect = "particles", id = "puff", x = "$x", y = "$y" },
                   { effect = "shake", amount = 6, seconds = 0.2, when = { field = "boss", equals = true } } },
  coin_taken = { { effect = "sound", id = "coin", cooldown = 0.05 } },
}
```

```lua
local Reactions = require("modules.core.reactions")
local reactions = Reactions.new()
reactions:effect("sound", function(p) audio:play(p.id) end)
reactions:effect("shake", function(p) camera:shake(p.amount, p.seconds) end)
reactions:load(table_from_content); reactions:check(); reactions:bind(bus)
reactions:update(dt)
```

`"$x"` reads the fact's payload. Changing how the program feels is editing data; no screen
subscribes to program facts by hand.

### scenes

```lua
local Scenes = require("modules.core.scenes")
local scenes = Scenes.new({ context = { program = program, commands = commands, ui = ui } })
scenes:register("play", require("modules.program.scenes.play"))     -- function(context) return { ... } end
scenes:push("play", args); scenes:pop(result); scenes:replace("title")
scenes:update(dt); scenes:draw(); scenes:send("keypressed", key)
scenes:reload()                                                   -- after a live reload
```

A scene has optional `enter`, `exit`, `pause`, `resume`, `update`, `draw`, `snapshot`,
`restore`, and the flags `transparent` and `update_below`.

### camera

```lua
local Camera = require("modules.core.camera")
local cam = Camera.new({ width = 960, height = 600, bounds = { x = 0, y = 0, w = 4096, h = 4096 } })
cam:follow(player.x, player.y, dt, { damping = 8, deadzone_w = 80, deadzone_h = 50 })
cam:shake(8, 0.3); cam:update(dt); cam:set_zoom(2, mouse_x, mouse_y)
local wx, wy = cam:to_world(mouse_x, mouse_y); local sx, sy = cam:to_screen(unit.x, unit.y)
local vx, vy, vw, vh = cam:visible()
local tx, ty, scale = cam:transform()      -- love.graphics.translate(tx, ty); love.graphics.scale(scale)
```

### anchors

Screen-space UI for points in the world: a name over a unit, an objective marker. Each
frame, items in, plain placements out; it never draws. Works with `camera` and `camera3d`.

```lua
local Anchors = require("modules.core.anchors")
local anchors = Anchors.new()
local placed = anchors:place(items, { camera = cam, screen = screen_rect, safe = safe_rect,
                                      obstructions = { minimap_rect } })
-- item: { id, x, y, z | sx, sy, w, h, priority }; placement: state, edge, x, y, bx, by, side, angle, crowded
```

On screen, the box keeps its pixel size at the projected point and moves a row down or up
to clear boxes already placed. Off screen, behind the eye or under a panel, it becomes an
edge indicator on the safe rect's border that slides along the edge to stay clear. Drawing
is in [`UI_REFERENCE.md`](UI_REFERENCE.md), "UI that follows the world".

### anim

```lua
local Anim = require("modules.core.anim")
local anim = Anim.new(def.clips, "idle")             -- clips come from the entity's content file
anim:play("attack"); local fired = anim:update(dt)   -- { "hit" } when that frame is entered
anim:frame(); anim:finished(); anim:to_table()
```

### tween

```lua
local Tween = require("modules.core.tween")
local tweens = Tween.new()
tweens:to(panel, 0.25, { x = 0, alpha = 1 }, { ease = "quad_out", delay = 0.1, on_complete = fn })
tweens:update(dt); tweens:cancel_target(panel); tweens:clear()
Tween.ease.cubic_in_out(t); Tween.value(from, to, t, "back_out")
```

## 3D

Modules for 3D games, in the optional package `modules/3d` (required as `modules.3d.<name>`,
indexed by `modules/3d/manifest.lua`). They have their own guide,
[`3D.md`](3D.md): how they fit together, the shortest 3D game, testing, reload,
performance advice, and what is not supported.

- `math3d`: the conventions (Y up, -Z forward, metres, quaternion orientation) and the
  arithmetic. Vectors are numbers in and out; matrices are flat tables written in place.
- `camera3d`: position and orientation in, matrices, frustum tests, `to_screen` and `ray` out.
- `collide3d`: convex solids behind a grid; `world:trace(...)` is the one query.
- `mover3d`: `Mover.step(body, input, dt, world)`. The body is plain data; `world` is
  anything with a `trace`.
- `meshgen`: `MeshGen.new():box(...):cylinder(...)` gives flat vertex and index arrays.
- `level3d`: `Level3D.build(data, { world = world })` gives geometry per material,
  collision, spawns and lights from rows of text.
- `scene3d`: `scene:mesh / billboard / light / viewmodel`, then assert it or draw it.
- `render3d`: `renderer:draw(scene, x, y, w, h)`: sun shadows, point lights, fog, sky,
  sprites; placeholders for missing art; a retro low-resolution mode.

`modules/demo3d` is a small program built on them, run from the gallery's 3D page.

## The host edge

Adapters. They are the only program modules that touch LÖVE objects, and each takes its
backend as an option so it also runs with none.

### assets

```lua
local Assets = require("modules.core.assets")
local assets = Assets.new()
assets:scan("assets")                          -- assets/images/hero.png -> image "hero", and so on
assets:declare({ font = { ui = { path = "assets/fonts/ui.ttf", size = 16 } } })
local image, why = assets:get("image", "hero") -- loaded once; nil and why if it is missing
local done, total = assets:load_some(4)        -- a few per frame behind a progress bar
assets:release()                               -- before a reload, or on quit
assets:errors(); assets:describe()
```

### audio

```lua
local Audio = require("modules.core.audio")
local audio = Audio.new({ assets = assets, rng = rng:stream("audio") })
audio:define("shot", { group = "sfx", volume = 0.8, pitch = { 0.95, 1.05 }, voices = 4, cooldown = 0.04 })
audio:define("theme", { kind = "music" })
local ok, why = audio:play("shot"); audio:music("theme", { fade = 1.5 })
audio:set_volume("sfx", 0.5); audio:update(dt); audio:recent()
```

Rules never play sounds. A system emits a fact; the presentation layer hears it and calls
`audio:play`.

### jobs

```lua
local Jobs = require("modules.core.jobs")
local jobs = Jobs.new()
local job = jobs:run("modules.program.gen.cave", "generate", { seed = 7, width = 128, height = 96 },
  { on_progress = function(value) ... end })
jobs:update()                                   -- once per frame
if job.done then if job.ok then use(job.result) else log(job.error) end end
jobs:cancel(job); jobs:reload(); jobs:shutdown(); jobs:stats()
```

The function is `fn(args, ctx)`: it must live in a pure module and take and return plain
data; `ctx.emit(value)` reports progress and `ctx.cancelled()` says when to stop. Workers
are a pool, so a job costs a message, not a thread start. When to use it, and the rules for
doing so, are in [`THREADING.md`](THREADING.md).

### physics

LÖVE's Box2D, addressed by id so no physics object reaches the program's state.

```lua
local Physics = require("modules.core.physics")
local physics = Physics.new({ gravity_y = 900, events = bus })
physics:add(id, { type = "dynamic", shape = "box", x = 100, y = 50, w = 24, h = 32, friction = 0.4, fixed_rotation = true })
physics:add("floor", { type = "static", shape = "box", x = 400, y = 590, w = 800, h = 20 })
physics:step(clock.step)                               -- the bus hears contact_began / contact_ended { a, b, sensor }
local x, y, angle = physics:position(id)
physics:impulse(id, 0, -300); physics:set_velocity(id, vx, vy); physics:sync(function(id, x, y, angle) ... end)
physics:raycast(x1, y1, x2, y2); physics:query(x, y, w, h); physics:snapshot(); physics:destroy()
```

Bodies are boxes and circles; joints and polygons are not wrapped. Box2D does not give
the same result on every machine or run, so it cannot be replayed or used with `lockstep`.
If the program must replay exactly, use `collide`.

### profile and imagediff

Two tools for the agent's own loop.

```lua
local Profile = require("modules.core.profile")
local profile = Profile.new({ clock = love.timer.getTime })
world.profiler = profile                               -- ecs and store time each system by name
profile:frame(dt)                                      -- once per frame
profile:begin("draw"); ...; profile:finish("draw")
local report = profile:report()                        -- frame avg/p50/p95/p99/max in ms, scopes by cost, counters
```

```lua
local ImageDiff = require("modules.core.imagediff")
local result = ImageDiff.files("/abs/baseline.png", "/abs/now.png", { tolerance = 8, ignore = { { x = 0, y = 0, w = 80, h = 20 } } })
-- { same, changed, ratio, box = { x, y, w, h } }; or as a job: jobs:run("modules.core.imagediff", "job", { a =, b = })
```

`PERFORMANCE.md` says how to use the first; `TESTING.md` the second.

### pool, dirty, heap

```lua
local Pool = require("modules.core.pool")
local bullets = Pool.new({ create = function() return {} end, reset = function(b) b.x, b.y = 0, 0 end, max = 512 })
local b = bullets:acquire(); bullets:release(b); bullets:each_active(fn); bullets:stats()

local Dirty = require("modules.core.dirty")
local total = Dirty.new(function() return expensive() end)
total:get(); total:invalidate()

local Heap = require("modules.core.heap")
local queue = Heap.new(); queue:push(item, priority); local item = queue:pop()
```

Use `pool` and `dirty` after measuring, not before (`PERFORMANCE.md`).

## What LÖVE already provides

LÖVE is a compiled engine with these built in. Use them instead of writing or vendoring
an equivalent. The same list is data in `Manifest.builtins`. Before calling any of them,
look up the current signature: `rg -n "love.physics.newBody" docs/LOVE_API_INDEX.md`
([`LOVE_API.md`](LOVE_API.md) explains the index).

| Need | Use | Where it belongs |
|---|---|---|
| rigid-body physics: rotation, joints, friction, stacks | `love.physics` (Box2D) | behind an adapter; the simulation holds body ids |
| coherent noise: terrain, clouds, wobble | `love.math.noise` | callable from rules and workers: it is a pure function |
| triangulation, convexity, Bezier curves | `love.math.triangulate`, `isConvex`, `newBezierCurve` | rules or presentation |
| particles | `love.graphics.newParticleSystem` | presentation, driven by facts |
| many sprites of one texture | `love.graphics.newSpriteBatch`, Quads on one sheet | presentation |
| scrolling and zooming the world | `love.graphics.push/translate/scale` with `camera:transform()` | presentation |
| off-screen rendering, post-processing, per-pixel effects | `love.graphics.newCanvas`, `newShader` | presentation |
| static text | `love.graphics.newText` | presentation |
| positional sound, filters, reverb | `Source:setPosition`, `setFilter`, `setEffect` | through `audio`'s `on_voice` |
| decoding images and audio | `love.image`, `love.sound` | through `assets` |
| compression, hashing, base64, binary packing | `love.data.compress`, `hash`, `encode`, `pack` | adapters (saves, networking) |
| the save directory | `love.filesystem` | through `Persist.save_path` |
| threads and channels | `love.thread` | through `jobs` |
| gamepads with one layout for every controller | `love.joystick` gamepad callbacks | fed to `gameinput` |

Two cautions. `love.physics` is not bit-identical across platforms, so do not rely on it
for a replay; programs that must replay exactly use `collide` and a fixed step. And a LÖVE
object (an Image, a Source, a Body) is never stored in the simulation's state: store its
id and let the adapter hold the object.

## Sources

- Robert Nystrom, [Game Programming Patterns](https://gameprogrammingpatterns.com/)
- Generalist Programmer, [Game Programming Patterns](https://generalistprogrammer.com/game-design-patterns)
