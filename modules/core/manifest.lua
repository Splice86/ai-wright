-- Machine-readable module manifest for LLM agents.
--
-- An agent should not have to read every README to discover the toolkit. This table is
-- the index: what each module is for, whether it is pure or host-facing, what it depends
-- on, and where its tests live. Keep it data-only.
--
--   local Manifest = require("modules.core.manifest")
--   local index = Manifest.describe()
--   local events = Manifest.get("events")
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "llm"

--- kind: "pure"    no love.*, no I/O, requires only other pure modules; runs on a worker thread
---       "adapter" the host edge: files, threads, LÖVE objects. Dependencies are injected.
---       "ui"      the widget toolkit and what drives it
---       "dev"     the development platform
--- deterministic: same inputs/seed/clock produce the same outputs
---
--- `spec/manifest_spec.lua` holds every "pure" entry to its word: the source may not
--- mention love.* and may not require a module that is not pure.
Manifest.modules = {
  {
    name = "events", path = "modules/core/events.lua", kind = "pure", deterministic = true,
    summary = "Instance-scoped facts: subscribe, priority ordering, once/scopes, error isolation, post/drain, trace and coverage.",
    entry = "Events.new(opts); on/once/off; emit/post/drain; clear(name, scope); trace/coverage",
    dependencies = { "none" }, tests = "modules/core/spec/events_spec.lua",
  },
  {
    name = "commands", path = "modules/core/commands.lua", kind = "pure", deterministic = true,
    summary = "Validated intents: define, dispatch (truthy result, or nil and a reason), queue/drain, history and replay.",
    entry = "Commands.new(opts); define; dispatch; enqueue/drain; replay",
    dependencies = { "optional: events" }, tests = "modules/core/spec/commands_spec.lua",
  },
  {
    name = "history", path = "modules/core/history.lua", kind = "pure", deterministic = true,
    summary = "Undo/redo on the command layer: commands say how to invert (or which store paths they touch); merge windows, groups, bounded depth; undo/redo are commands, so replays repeat them.",
    entry = "History.new({commands=, events=, depth=, merge_window=, clock=}); define/track; undo/redo; begin_group/end_group; clear; can_undo/can_redo; undo_label/redo_label; summary",
    dependencies = { "commands (passed in)", "optional: events, store" }, tests = "modules/core/spec/history_spec.lua",
  },
  {
    name = "rng", path = "modules/core/rng.lua", kind = "pure", deterministic = true,
    summary = "Seeded PRNG with named streams, int/range/normal, pick/weighted/sample/shuffle, save/restore.",
    entry = "RNG.new(seed); stream; float; int; range; normal; chance; pick; weighted; sample; shuffle; save/restore",
    dependencies = { "none" }, tests = "modules/core/spec/rng_spec.lua",
  },
  {
    name = "time", path = "modules/core/time.lua", kind = "pure", deterministic = true,
    summary = "Fixed-step program clock: pause/scale, max-frame clamp, timers and state round-trip.",
    entry = "Time.new(opts); advance; step_once; after/every; to_table/from_table",
    dependencies = { "none" }, tests = "modules/core/spec/time_spec.lua",
  },
  {
    name = "store", path = "modules/core/store.lua", kind = "pure", deterministic = true,
    summary = "Serializable root state with path get/set, defaults, validation, systems in ascending order, snapshots and transactions.",
    entry = "Store.new(opts); get/set/modify; add_system/update; snapshot/restore; transaction; errors",
    dependencies = { "none" }, tests = "modules/core/spec/store_spec.lua",
  },
  {
    name = "persist", path = "modules/core/persist.lua", kind = "adapter", deterministic = true,
    summary = "Versioned JSON save envelopes: atomic write, backup rotation, corrupt preservation, migrations and validation.",
    entry = "Persist.write(path, data, opts); Persist.read(path, opts); save_path(name); remove",
    dependencies = { "json", "fileio" }, tests = "modules/core/spec/persist_spec.lua",
  },
  {
    name = "ecs", path = "modules/core/ecs.lua", kind = "pure", deterministic = true,
    summary = "Optional entity/component store: stable IDs, queries in ascending ID order, safe spawn/despawn inside a loop, systems in ascending order, JSON-safe snapshots.",
    entry = "ECS.new(opts); define; spawn/despawn; add/set/get/remove; tag; query/each/ids; add_system/update; snapshot/restore",
    dependencies = { "events (optional)" }, tests = "modules/core/spec/ecs_spec.lua",
  },
  {
    name = "pool", path = "modules/core/pool.lua", kind = "pure", deterministic = true,
    summary = "Object pool: acquire/release/reset, max, active iteration and stats for short-lived objects.",
    entry = "Pool.new(opts); acquire; release; release_all; each_active; stats",
    dependencies = { "none" }, tests = "modules/core/spec/pool_spec.lua",
  },
  {
    name = "spatial", path = "modules/core/spatial.lua", kind = "pure", deterministic = true,
    summary = "Uniform-grid broad phase: insert/update/remove/query rectangles and radius queries.",
    entry = "Spatial.new(opts); insert/update/remove; query; query_radius; stats",
    dependencies = { "none" }, tests = "modules/core/spec/spatial_spec.lua",
  },
  {
    name = "dirty", path = "modules/core/dirty.lua", kind = "pure", deterministic = true,
    summary = "Lazy derived value with explicit invalidation, version and peek.",
    entry = "Dirty.new(compute, opts); get; peek; set; invalidate; is_dirty",
    dependencies = { "none" }, tests = "modules/core/spec/dirty_spec.lua",
  },
  {
    name = "fsm", path = "modules/core/fsm.lua", kind = "pure", deterministic = true,
    summary = "Finite state machine with named transitions, guards, enter/exit/update and a pushdown stack.",
    entry = "FSM.new(opts); fire; set; push/pop; update; to_table",
    dependencies = { "none" }, tests = "modules/core/spec/fsm_spec.lua",
  },
  {
    name = "double_buffer", path = "modules/core/double_buffer.lua", kind = "pure", deterministic = true,
    summary = "Two-buffer swap for grids/simulations where reads and writes must be separated.",
    entry = "DoubleBuffer.new(front, back|factory); read/write; swap; reset",
    dependencies = { "none" }, tests = "modules/core/spec/double_buffer_spec.lua",
  },
  {
    name = "mathx", path = "modules/core/mathx.lua", kind = "pure", deterministic = true,
    summary = "Scalar and 2D vector math with no allocation: clamp, lerp, remap, approach, damp, normalize, rotate, angles, move_toward.",
    entry = "mathx.clamp/lerp/remap/approach/damp/wrap; normalize/limit/rotate/distance; angle_diff/angle_approach; move_toward",
    dependencies = { "none" }, tests = "modules/core/spec/mathx_spec.lua",
  },
  {
    name = "tween", path = "modules/core/tween.lua", kind = "pure", deterministic = true,
    summary = "Tween numeric fields of a table over time with easing curves, delay, loop and callbacks. Presentation, not rules.",
    entry = "Tween.new(); to(target, seconds, fields, opts); after; cancel; update(dt); Tween.ease; Tween.value",
    dependencies = { "none" }, tests = "modules/core/spec/tween_spec.lua",
  },
  {
    name = "grid", path = "modules/core/grid.lua", kind = "pure", deterministic = true,
    summary = "2D grid of cells: get/set, world<->cell, line of sight, flood fill, text maps, JSON-safe; optional typed (FFI) storage where the JIT is on.",
    entry = "Grid.new(w, h, opts); get/set; to_cell/to_world; line; flood; from_rows; to_table/from_table; DIRS4/DIRS8",
    dependencies = { "none" }, tests = "modules/core/spec/grid_spec.lua",
  },
  {
    name = "heap", path = "modules/core/heap.lua", kind = "pure", deterministic = true,
    summary = "Binary min-heap; equal priorities pop in push order, so searches built on it are repeatable.",
    entry = "Heap.new(); push(item, priority); pop; peek; size",
    dependencies = { "none" }, tests = "modules/core/spec/grid_spec.lua",
  },
  {
    name = "pathfind", path = "modules/core/pathfind.lua", kind = "pure", deterministic = true,
    summary = "Grid path finding: A* with costs, diagonals without corner cutting and a node budget; distance fields for crowds.",
    entry = "Pathfind.find(opts) -> path | nil, reason; Pathfind.field(opts); distance; downhill",
    dependencies = { "heap" }, tests = "modules/core/spec/pathfind_spec.lua",
  },
  {
    name = "collide", path = "modules/core/collide.lua", kind = "pure", deterministic = true,
    summary = "Arcade collision: box/circle overlap, push_out, ray vs box, swept box, and move-and-slide through solids. Use love.physics for real physics.",
    entry = "collide.overlap; push_out; circles; circle_box; ray; sweep; move(x, y, w, h, dx, dy, solids)",
    dependencies = { "none" }, tests = "modules/core/spec/collide_spec.lua",
  },
  {
    name = "camera", path = "modules/core/camera.lua", kind = "pure", deterministic = true,
    summary = "2D camera arithmetic: world<->screen, follow with dead zone, bounds, zoom on a point, shake, visible rect. Never draws.",
    entry = "Camera.new(opts); follow; look_at; set_zoom; shake; update; to_screen/to_world; visible; transform",
    dependencies = { "none" }, tests = "modules/core/spec/camera_spec.lua",
  },
  {
    name = "anchors", path = "modules/core/anchors.lua", kind = "pure", deterministic = true,
    summary = "Screen-space UI for points in the world: a constant-size box at the projected point, or an edge indicator (point on the safe rect's border, direction, side) when off screen, behind the eye or under a HUD panel; boxes decluttered by priority. Never draws.",
    entry = "Anchors.new(); place(items, {camera= | project=, screen=, safe=, obstructions=, gap=, rows=}) -> placements; Anchors.project3d(camera, x, y, z)",
    dependencies = { "camera or camera3d (passed in)" }, tests = "modules/core/spec/anchors_spec.lua",
  },
  {
    name = "anim", path = "modules/core/anim.lua", kind = "pure", deterministic = true,
    summary = "Frame animation from clip data: current frame by time, one-shots, chained clips, frame events. Never draws.",
    entry = "Anim.new(clips, start); play; update(dt) -> events; frame; finished; Anim.check; to_table/from_table",
    dependencies = { "none" }, tests = "modules/core/spec/anim_spec.lua",
  },
  {
    name = "content", path = "modules/core/content.lua", kind = "pure", deterministic = true,
    summary = "Data-driven definitions by kind: schemas, defaults, validation with file and field, cross-references, one file per definition, data-only files.",
    entry = "Content.new(); kind(name, spec); load_dir(kind, dir, fs); add; validate; get/copy/ids/all; errors",
    dependencies = { "none (a filesystem is passed in)" }, tests = "modules/core/spec/content_spec.lua",
  },
  {
    name = "scenes", path = "modules/core/scenes.lua", kind = "pure", deterministic = true,
    summary = "Scene stack from factories: push/pop/replace lifecycle, transparent overlays, input to the top scene, rebuild after a reload.",
    entry = "Scenes.new({context=}); register(name, factory); push/pop/replace; update/draw/send; reload; names",
    dependencies = { "none" }, tests = "modules/core/spec/scenes_spec.lua",
  },
  {
    name = "fs", path = "modules/core/fs.lua", kind = "adapter", deterministic = true,
    summary = "The filesystem as a table to pass in: LÖVE's, or an in-memory one for tests.",
    entry = "Fs.love(); Fs.memory(files) -> { items, is_dir, exists, read, load }",
    dependencies = { "love.filesystem (Fs.love only)" }, tests = "modules/core/spec/content_spec.lua",
  },
  {
    name = "assets", path = "modules/core/assets.lua", kind = "adapter", deterministic = true,
    summary = "Images, sounds, music, fonts, shaders and models by id, for 2D and 3D alike: scan a folder by convention, or make an asset in code; lazy load, progress, release as a set; descriptors when headless.",
    entry = "Assets.new({loaders=}); scan(root); declare(manifest) (path, or make = function); get(kind, id); load_some(n); release; errors",
    dependencies = { "fs", "love.graphics / love.audio (injected loaders)" }, tests = "modules/core/spec/assets_spec.lua",
  },
  {
    name = "audio", path = "modules/core/audio.lua", kind = "adapter", deterministic = true,
    summary = "Sounds and music by id over love.audio, in 2D and 3D: play at a position, a listener that follows a camera, distance and panning; groups, volumes, voice limits, cooldowns, crossfade, and a record of every request; null backend when headless.",
    entry = "Audio.new({assets=, backend=, rng=}); define(name, {near=, far=}); play(name, {x=, y=, z=}); listen(camera) / set_listener; music; set_volume; update(dt); recent",
    dependencies = { "assets (optional)", "love.audio (injected backend)" }, tests = "modules/core/spec/assets_spec.lua",
  },
  {
    name = "jobs", path = "modules/core/jobs.lua", kind = "adapter", deterministic = true,
    summary = "Run a pure module function on a pooled worker thread with plain data in and out: progress, cancel, timeout; inline when there are no threads.",
    entry = "Jobs.new({threads=}); run(module, fn, args, {on_progress=}) -> job; update; cancel; wait; reload; shutdown; fn(args, ctx) with ctx.emit/ctx.cancelled",
    dependencies = { "love.thread" }, tests = "modules/core/spec/jobs_spec.lua",
  },
  {
    name = "notify", path = "modules/core/notify.lua", kind = "adapter", deterministic = false,
    summary = "A desktop notification through the platform's tool (notify-send, osascript, PowerShell) on a worker: send returns at once, a handle reports ok or error, a timeout; a cached probe says whether the tool exists so the program can fall back to a toast.",
    entry = "Notify.new({platform=, jobs=, timeout=, runner=}); send({title, body, urgency, icon}) -> handle {done, ok, error}; available() -> true|false|nil; update; shutdown; Notify.command(platform, message); Notify.probe(platform)",
    dependencies = { "jobs", "utf8x", "os.execute (on the worker)" }, tests = "modules/core/spec/notify_spec.lua",
  },
  {
    name = "replay", path = "modules/core/replay.lua", kind = "pure", deterministic = true,
    summary = "Record seed and commands with ticks; re-run headlessly and compare state hashes; stable hash and diff of plain data.",
    entry = "Replay.recorder({seed=}); watch(bus)/command; checkpoint; finish; Replay.run(recording, {setup=}); Replay.hash; Replay.diff",
    dependencies = { "json" }, tests = "modules/core/spec/replay_spec.lua",
  },
  {
    name = "profile", path = "modules/core/profile.lua", kind = "pure", deterministic = true,
    summary = "Frame-time percentiles and named scopes over a rolling window; ecs and store time each system when given one.",
    entry = "Profile.new({clock=}); begin/finish; measure; count; frame(dt); report; Profile.format",
    dependencies = { "none (a clock is passed in)" }, tests = "modules/core/spec/profile_spec.lua",
  },
  {
    name = "reactions", path = "modules/core/reactions.lua", kind = "pure", deterministic = true,
    summary = "A data table from facts to presentation effects (sound, shake, particles), with conditions, payload parameters and cooldowns.",
    entry = "Reactions.new(); effect(name, fn); load(table); check; bind(bus); fire; update(dt); recent",
    dependencies = { "none (a bus is passed in)" }, tests = "modules/core/spec/reactions_spec.lua",
  },
  {
    name = "drawlist", path = "modules/core/drawlist.lua", kind = "pure", deterministic = true,
    summary = "The world's frame as sorted data: sprites, shapes and text by layer and z; culling; assertable with no window.",
    entry = "DrawList.new({layers=}); clear; sprite/rect/circle/line/text; sorted; visible(x, y, w, h); stats",
    dependencies = { "none" }, tests = "modules/core/spec/drawlist_spec.lua",
  },
  {
    name = "i18n", path = "modules/core/i18n.lua", kind = "pure", deterministic = true,
    summary = "Player-facing text by key and language: placeholders, plurals, fallback, missing-key report, language files as data.",
    entry = "I18n.new({fallback=}); load(locale, table); load_dir(dir, fs); set_locale; t(key, values); check; missing",
    dependencies = { "none (a filesystem is passed in)" }, tests = "modules/core/spec/i18n_spec.lua",
  },
  {
    name = "settings", path = "modules/core/settings.lua", kind = "pure", deterministic = true,
    summary = "Player options from a schema: typed, ranged, validated, announced on change, saved through an injected store.",
    entry = "Settings.new({schema=, store=}); get/set/reset; on_change; apply; load/save; sections",
    dependencies = { "none (a store is passed in)" }, tests = "modules/core/spec/settings_spec.lua",
  },
  {
    name = "steer", path = "modules/core/steer.lua", kind = "pure", deterministic = true,
    summary = "Steering behaviours as arithmetic: seek, flee, arrive, pursue, evade, separation, cohesion, alignment, avoid, wander, apply.",
    entry = "steer.seek/arrive/flee/pursue/evade; separation/cohesion/alignment; avoid; wander(state, rng); apply",
    dependencies = { "none" }, tests = "modules/core/spec/steer_spec.lua",
  },
  {
    name = "behavior", path = "modules/core/behavior.lua", kind = "pure", deterministic = true,
    summary = "Behaviour trees defined as data: sequence, selector, parallel, decorators, wait; plain-data memory per entity; validated at load.",
    entry = "Behavior.new(); action(name, fn); condition(name, fn); check(tree); tick(tree, memory, ctx, dt)",
    dependencies = { "none" }, tests = "modules/core/spec/behavior_spec.lua",
  },
  {
    name = "gen", path = "modules/core/gen.lua", kind = "pure", deterministic = true,
    summary = "Seeded map generation on grids: cellular caves, rooms and corridors, largest-region cleanup, Poisson scatter, layered noise.",
    entry = "Gen.cave(w, h, rng); Gen.rooms(w, h, rng); Gen.keep_largest(grid, open, closed); Gen.scatter(w, h, spacing, rng); Gen.noise(w, h, fn)",
    dependencies = { "grid", "double_buffer" }, tests = "modules/core/spec/gen_spec.lua",
  },
  {
    name = "tilemap", path = "modules/core/tilemap.lua", kind = "pure", deterministic = true,
    summary = "Tiled editor maps (JSON or Lua export) into grids, objects, tileset frames, solid grids and merged collision boxes.",
    entry = "Tilemap.from_tiled(data); tile(map, gid); sheets(map); solid_grid; solids; objects_of",
    dependencies = { "grid" }, tests = "modules/core/spec/tilemap_spec.lua",
  },
  {
    name = "lockstep", path = "modules/core/lockstep.lua", kind = "pure", deterministic = true,
    summary = "Lockstep multiplayer: commands shared with an input delay, ticks advance only when every player's input is in, state hashes detect desync.",
    entry = "Lockstep.new({player=, players=, delay=, send=}); queue; receive(message); advance() -> commands | nil, waiting; hash; drop",
    dependencies = { "none (a send function is passed in)" }, tests = "modules/core/spec/lockstep_spec.lua",
  },
  {
    name = "net", path = "modules/core/net.lua", kind = "adapter", deterministic = false,
    summary = "Message endpoints for a few players: ENet host/join with relay and player numbering, and an in-memory loopback for tests.",
    entry = "Net.host({port=}); Net.join({address=}); Net.loopback({latency=}); endpoint:send/receive/players/close",
    dependencies = { "enet (bundled with LÖVE)", "json" }, tests = "modules/core/spec/lockstep_spec.lua",
  },
  {
    name = "render", path = "modules/core/render.lua", kind = "adapter", deterministic = true,
    summary = "Draws a drawlist with love.graphics: asset ids to images, sheet frames to cached Quads, camera transform, placeholders for missing art.",
    entry = "Render.new({assets=, sheets=}); draw(list, camera) -> stats; quad; release",
    dependencies = { "drawlist", "assets", "love.graphics" }, tests = "modules/core/spec/drawlist_spec.lua",
  },
  {
    name = "batch", path = "modules/core/batch.lua", kind = "pure", deterministic = true,
    summary = "Draw batching for the UI backend: record draws with screen bounds, then submit them grouped by texture and scissor, moving a draw only past draws it does not overlap. Used by the LÖVE backend when `backend.batching(true)`.",
    entry = "Batch.plan(commands) -> order, batches; Batch.planner(); add(key, clip, x1, y1, x2, y2); plan(); Batch.recorder(graphics); rect/line/circle/polygon/print/image; flush; discard",
    dependencies = { "a love.graphics-shaped table (passed in)" }, tests = "modules/core/spec/batch_spec.lua",
  },
  {
    name = "imagediff", path = "modules/core/imagediff.lua", kind = "adapter", deterministic = true,
    summary = "Compare two screenshots: changed pixel count, ratio and bounding box, with tolerance and ignored regions; runs as a job.",
    entry = "ImageDiff.files(a, b, opts); ImageDiff.images; ImageDiff.bytes(a, b, w, h, opts); ImageDiff.job (for jobs)",
    dependencies = { "love.image (files only)" }, tests = "modules/core/spec/imagediff_spec.lua",
  },
  {
    name = "saves", path = "modules/core/saves.lua", kind = "adapter", deterministic = true,
    summary = "Save slots from registered sources: snapshot on the main thread, encode and write on a worker; versions, migrations, slot index.",
    entry = "Saves.new({dir=, version=, jobs=, migrations=}); source(name, take, put); save(slot); load(slot); update; list; delete",
    dependencies = { "persist", "jobs (optional)" }, tests = "modules/core/spec/saves_spec.lua",
  },
  {
    name = "physics", path = "modules/core/physics.lua", kind = "adapter", deterministic = false,
    summary = "love.physics (Box2D) behind ids: bodies from specs, fixed step, contacts as facts after the step, raycast, query, snapshot of positions.",
    entry = "Physics.new({gravity_y=, events=}); add(id, spec); step(dt); position/velocity; impulse/force; sync; raycast; query; snapshot/restore; destroy",
    dependencies = { "love.physics", "events (optional)" }, tests = "modules/core/spec/physics_spec.lua",
  },
  {
    name = "settings_view", path = "modules/core/settings_view.lua", kind = "ui", deterministic = true,
    summary = "The settings screen drawn from a settings schema, with key rebinding rows for a GameInput.",
    entry = "SettingsView.new({settings=, input=, on_changed=}); draw(ui, rect); keypressed(key)",
    dependencies = { "settings", "widgets", "select" }, tests = "modules/core/spec/settings_spec.lua",
  },
  {
    name = "input", path = "modules/core/input.lua", kind = "pure", deterministic = true,
    summary = "Input event normalisation shared by the UI and program input: key names, modifier bindings, the event queue.",
    entry = "input.key_name; input.binding; input.normalize; input.queue",
    dependencies = { "none" }, tests = "modules/core/spec/core_spec.lua",
  },
  {
    name = "utf8x", path = "modules/core/utf8x.lua", kind = "pure", deterministic = true,
    summary = "UTF-8 for Lua 5.1: decode, encode, codepoint iteration, cluster-aware stepping.",
    entry = "utf8x.len; utf8x.sub; utf8x.codes; utf8x.char",
    dependencies = { "none" }, tests = "modules/core/spec/utf8_spec.lua",
  },
  {
    name = "audit", path = "modules/core/audit.lua", kind = "ui", deterministic = true,
    summary = "Records human UI steps as semantic JSONL (clicks, typing, keys, scroll, focus, value changes, gestures, layers opening; each with its source and a growing seq) and converts them to drive.lua plans; redaction hook; watches that call a function when a step matches.",
    entry = "Audit.new({ui=, program=, stamp=}); install; since(cursor, limit); watch(match, fn, {once=, cooldown=, agent=}); unwatch(id); Audit.matches; fact; plan; write; save_plan",
    dependencies = { "json", "fileio", "inspect" }, tests = "modules/core/spec/audit_spec.lua",
  },
  {
    name = "control", path = "modules/core/control.lua", kind = "ui", deterministic = true,
    summary = "AI-controlled window state: locked/warn/off, drops human input, draws a banner, optional GameInput lock.",
    entry = "Control.new({ui=, mode=}); install; set_mode/lock/warn/unlock",
    dependencies = { "rect", "text" }, tests = "modules/core/spec/control_spec.lua",
  },
  {
    name = "gameinput", path = "modules/core/gameinput.lua", kind = "pure", deterministic = true,
    summary = "Program actions from keyboard, mouse buttons and gamepads: held/pressed/released, axes, sticks, contexts, rebinding, save/load.",
    entry = "GameInput.new(opts); bind; keypressed/mousepressed/gamepadpressed/gamepadaxis; down/pressed; axis/stick; update",
    dependencies = { "input" }, tests = "modules/core/spec/gameinput_spec.lua",
  },
  {
    name = "marquee", path = "modules/core/marquee.lua", kind = "pure", deterministic = true,
    summary = "Drag-select box: press/drag/release to a normalised rect, click vs drag by a threshold; no drawing.",
    entry = "Marquee.new({threshold=, button=}); feed(event); press/move/release/cancel; rect; dragging; Marquee.normalise",
    dependencies = { "none" }, tests = "modules/core/spec/marquee_spec.lua",
  },
  {
    name = "gesture", path = "modules/core/gesture.lua", kind = "pure", deterministic = true,
    summary = "Touch gestures from finger events: tap, double tap, long press, pan, swipe/fling, pinch (scale, centre, two-finger pan, rotation), cancel; drive_camera.",
    entry = "Gesture.new({slop=, long_press=, double_tap=, fling_speed=, max_fingers=}); feed(event, now); update(now) -> events; cancel(); Gesture.drive_camera(camera, events)",
    dependencies = { "none" }, tests = "modules/core/spec/gesture_spec.lua",
  },
  {
    name = "osk", path = "modules/core/osk.lua", kind = "ui", deterministic = true,
    summary = "Built-in on-screen keyboard layer (qwerty with shift/caps and symbol pages, numeric pad, arrows, tab, repeat) typing through the normal text/key path.",
    entry = "osk.widget(ui, {when=\"touch\"|\"focus\"|\"always\", layout=}) -> rect|nil; osk.layouts; osk.key_id; osk.characters",
    dependencies = { "rect", "text", "icons" }, tests = "modules/core/spec/osk_spec.lua",
  },
  {
    name = "automation", path = "modules/core/automation.lua", kind = "ui", deterministic = true,
    summary = "Semantic UI bot: selectors, click/type/key/scroll/drag, check, shot, describe.",
    entry = "automation.new({ui=, build=}); click; type; key; check; describe; drop_files(selector, paths)",
    dependencies = { "inspect", "fileio" }, tests = "modules/core/spec/automation_spec.lua",
  },
  {
    name = "drive", path = "modules/core/drive.lua", kind = "ui", deterministic = true,
    summary = "JSON plan runner: steps, verdict, report, screenshots, windows.",
    entry = "drive.run(bot, plan, opts); drive.parse",
    dependencies = { "automation", "shots", "json", "log" }, tests = "modules/core/spec/drive_spec.lua",
  },
  {
    name = "gio", path = "modules/core/gio.lua", kind = "adapter", deterministic = false,
    summary = "GLib/GIO through FFI for helper processes (not a program's frame): GVariant, D-Bus calls, signals, exported objects, bus names, the main loop. Turns the JIT off in the process that loads it.",
    entry = "gio.load(); variant(sig, value); unpack; session_bus; connect_bus; call_sync/call; emit; interfaces(xml); register; watch_name/own_name; every/watch_fd/on_signal; iterate",
    dependencies = { "ffi", "libglib-2.0, libgobject-2.0, libgio-2.0" }, tests = "modules/core/spec/gio_spec.lua",
  },
  {
    name = "a11y", path = "modules/core/a11y.lua", kind = "ui", deterministic = true,
    summary = "JSON semantic snapshot out, JSON action lines in, acknowledgement.",
    entry = "a11y.install(ui, opts); a11y.paths",
    dependencies = { "json", "fileio", "remote" }, tests = "modules/core/spec/a11y_spec.lua",
  },
  {
    name = "init", path = "modules/core/init.lua", kind = "ui", deterministic = true,
    summary = "The Ui: frame lifecycle, zones, layers, focus, input, semantics and drawing contract.",
    entry = "Ui.new(opts); begin_frame/end_frame; zone; begin_layer; semantics; px(n); set_scale(s); scale_to{width=, height=, min=, max=, user=, dpi=}; files_dropped(id); unclaimed_files()",
    dependencies = { "router", "focus", "keys", "state", "theme", "backend" },
    tests = "modules/core/spec/core_spec.lua",
  },
  {
    name = "widgets", path = "modules/core/widgets.lua", kind = "ui", deterministic = true,
    summary = "Panel, label, heading, button, checkbox, toggle, radio, slider, progress (a progressbar zone given an id), tabs, splitter, empty.",
    entry = "widgets.panel/button/... (ui, spec) -> result",
    dependencies = { "rect", "text", "theme" }, tests = "modules/core/spec/widgets_spec.lua",
  },
  {
    name = "theme", path = "modules/core/theme.lua", kind = "ui", deterministic = true,
    summary = "Palette, type scale and spacing as one table (theme.build); themes are data files in modules/core/themes/ (six built in: dark, light, midnight, ember, paper, contrast), a program's own by register_dir; bg + ink + accent derive the rest, held to WCAG AA.",
    entry = "theme.build{backend=, palette=id, scale=}; theme.list() -> {{id,name,kind}}; theme.register_dir(dir, fs?); theme.register(id, spec); theme.define(spec) -> palette, notes; theme.check_contrast(id|palette, pairs?, need?)",
    dependencies = { "content", "fs" }, tests = "modules/core/spec/themes_spec.lua",
  },
  {
    name = "feed", path = "modules/core/feed.lua", kind = "ui", deterministic = true,
    summary = "A log widget: program-owned entries, newest at the bottom, follows it unless scrolled up, timestamps, fade/expire by a passed-in age, clickable entries.",
    entry = "feed.widget(ui, {id=, rect=, entries=, now=, timestamps=, fade_after=, fade_over=, fade_floor=, clickable=}) -> clicked_id, following; feed.alpha(age, o); feed.clock_stamp(seconds)",
    dependencies = { "scroll", "text", "rect" }, tests = "modules/core/spec/feed_spec.lua",
  },
  {
    name = "transition", path = "modules/core/transition.lua", kind = "ui", deterministic = true,
    summary = "Enter/exit transitions on dt: progress per slot, faded and slid painting, record/replay so an exit is a picture with no zones; off with ui.reduced_motion, theme.transition = 0 or transition = false.",
    entry = "transition.step(ui, slot, open, opts) -> 0..1; paint(ui, p, {slide=}, fn); record(ui, fn) -> ops; replay(ui, ops, p, opts); duration(ui, opts); ease(p)",
    dependencies = { "none" }, tests = "modules/core/spec/transition_spec.lua",
  },
  {
    name = "cache", path = "modules/core/cache.lua", kind = "ui", deterministic = true,
    summary = "ui:cached: a UI region drawn from a canvas while its key holds; fn is skipped and its zones re-registered from a copy. Redrawn on key, rect, window, scale, theme, DPI, reload, max_age, invalidate_cache, and while the pointer, a finger, focus or a key is in it or it animates.",
    entry = "ui:cached(id, {rect=, key=, max_age=, pad=, enabled=}, fn, ...); ui:invalidate_cache(id?); ui:cache_stats(); ui:forget(id); ui.cache_simulate (headless record/replay)",
    dependencies = { "backend canvas_* (optional)" }, tests = "modules/core/spec/cache_spec.lua",
  },
  {
    name = "field", path = "modules/core/field.lua", kind = "ui", deterministic = true,
    summary = "Single/multiline text field, selection, undo, wrapping, password/readonly, gutter, highlight.",
    entry = "field.widget(ui, spec) -> value, changed, submitted",
    dependencies = { "textedit", "textlayout", "text", "rect" }, tests = "modules/core/spec/field_spec.lua",
  },
  {
    name = "list", path = "modules/core/list.lua", kind = "ui", deterministic = true,
    summary = "Virtualised list and table with keyboard, multi-select and row rendering.",
    entry = "list.widget(ui, spec); list.table(ui, spec)",
    dependencies = { "scroll", "text", "rect" }, tests = "modules/core/spec/list_spec.lua",
  },
  {
    name = "desktop", path = "modules/core/desktop.lua", kind = "ui", deterministic = true,
    summary = "Application shell: menubar, toolbar, sidebar, status, dialogs, toasts and actions.",
    entry = "Desktop.new(opts); handlers(); update/draw",
    dependencies = { "ui", "menu", "dialog", "theme" }, tests = "modules/core/spec/desktop_spec.lua",
  },
  {
    name = "sheet", path = "modules/core/sheet.lua", kind = "pure", deterministic = true,
    summary = "Where a frame sits on a sprite sheet (a grid with margin and spacing), as a pixel rectangle or texture coordinates: the one rule both renderers use, so anim drives sprites alike in 2D and 3D.",
    entry = "Sheet.rect(sheet, frame, w, h) -> x, y, w, h; Sheet.uv(...) -> u0, v0, u1, v1; Sheet.count",
    dependencies = { "none" }, tests = "modules/core/spec/sheet_spec.lua",
  },
  {
    name = "dev", path = "modules/core/dev/init.lua", kind = "dev", deterministic = true,
    summary = "The development layer, in every program until it is packaged: the ` panel (pause, pin, log, step, reload, test), the bridge the agent's tools call, a file watcher that reloads saved modules, screenshots without the panel, worker tests, the ledger; and a contained frame: a runtime error rolls back a recent reload or stops the program in an error state while every tool keeps answering.",
    entry = "host.dev(opts) -> dev | nil (preferred); Dev.new(opts):install(); dev:context; dev:log; dev:pin(note); dev:screenshot; dev:wants_frame; opts.safe = {hang_seconds=, rollback_seconds=, rollback_frames=, exit_seconds=} | false; dev.broken; dev:resume(restart)",
    dependencies = { "overlay", "bridge", "ledger", "context", "reload", "testing", "guard", "dev.watchdog" },
    tests = "modules/core/spec/dev_platform_spec.lua",
  },
  {
    name = "dev.text", path = "modules/core/dev/text.lua", kind = "dev", deterministic = true,
    summary = "The agent's view of a text field and its edits: the focused field's text, caret (offset, line, col), selection, line and rect (a password gives only its length), and edits queued as agent input so the field's own typing path, limits and undo apply. Behind program_text and program_text_edit.",
    entry = "Text.describe(ui, id?) -> field | nil, why; Text.edit(ui, {op=, id=, ...}, {allow_secret=, audit=}) -> ticket | nil, why; Text.settle(ui, ticket) -> field | nil, why; Text.OPS",
    dependencies = { "utf8x" }, tests = "modules/core/spec/dev_text_spec.lua",
  },
  {
    name = "dev.uitree", path = "modules/core/dev/uitree.lua", kind = "dev", deterministic = true,
    summary = "The program's interface as data for the agent (program_ui): every control of the last drawn frame with id, role, label, value, rect, focus, hover, checked/selected, actions and children, layers bottom to top with the modal one; a password never shows its value. Also finds a control by id or selector with close matches, and diffs two frames' values.",
    entry = "UiTree.describe(ui, {id=, depth=, visible_only=, roles=, max_nodes=}) -> tree | nil, why; UiTree.find(ui, target) -> node | nil, why; UiTree.values(ui); UiTree.diff(before, after)",
    dependencies = { "automation", "inspect" }, tests = "modules/core/spec/dev_ui_spec.lua",
  },
  {
    name = "dev.act", path = "modules/core/dev/act.lua", kind = "dev", deterministic = true,
    summary = "One agent step on the interface (program_act) through automation's own gestures, across the program's real frames: press, set_value, focus, type, key, scroll, drag, hover, tap, touch_drag, swipe, long_press, pinch, rotate; events tagged source = agent; the answer says what changed.",
    entry = "Act.start(ui, {action=, target=, ...}, {audit=, allow_secret=}) -> ticket | nil, why; Act.advance(ui, ticket); Act.settle(ui, ticket, {tree=}) -> result | nil, why; Act.ACTIONS",
    dependencies = { "automation", "dev.uitree" }, tests = "modules/core/spec/dev_ui_spec.lua",
  },
  {
    name = "dev.clocks", path = "modules/core/dev/clocks.lua", kind = "dev", deterministic = true,
    summary = "One clock block for every record the agent reads: local ISO wall time with milliseconds and UTC offset, seconds since start, frame, and the program's own clock.",
    entry = "Clocks.new({mono=, time=, frame=, program=}); clocks:stamp() -> {wall, uptime, frame, program}; Clocks.offset(epoch)",
    dependencies = { "none" }, tests = "modules/core/spec/dev_watch_spec.lua",
  },
  {
    name = "dev.watches", path = "modules/core/dev/watches.lua", kind = "dev", deterministic = true,
    summary = "The agent's listeners on the human's steps (program_watch, program_wait): audit watches whose hits go to <run>/watch.jsonl (for a harness monitor) and to long-poll waiters, never missed between waits; the agent's own steps never hit by default.",
    entry = "Watches.new({audit=, path=, stamp=, mono=, on_hit=}); watches:add({match=, once=, note=, cooldown=, agent=}); watches:remove(id); watches:list(); watches:wait(key, watch, timeout, respond); watches:serve()",
    dependencies = { "audit", "json" }, tests = "modules/core/spec/dev_watch_spec.lua",
  },
  {
    name = "guard", path = "modules/core/guard.lua", kind = "adapter", deterministic = false,
    summary = "Run a function contained: an error comes back as data (message, traceback, where, file, line), and a call that runs past hang_seconds is interrupted by a count hook where LuaJIT runs one (interpreted code; not compiled loops or C calls). The dev layer runs the program's frame through it.",
    entry = "Guard.new({hang_seconds=, check_every=}); guard:call(where, fn, ...) -> ok, failure; Guard.locate(message, traceback) -> file, line",
    dependencies = { "none" }, tests = "modules/core/spec/safe_run_spec.lua",
  },
  {
    name = "dev.watchdog", path = "modules/core/dev/watchdog.lua", kind = "dev", deterministic = false,
    summary = "A thread that sees a call into program code run too long when nothing inside can interrupt it: writes a hang record to the ledger and the bridge, and after exit_seconds ends the process (exit 70, error file).",
    entry = "Watchdog.start({dir=, hang_seconds=, exit_seconds=, error_file=}) -> dog | nil; dog:enter(where); dog:leave(); dog:stop(); dog:error()",
    dependencies = { "love.thread", "json", "crash" }, tests = "modules/core/spec/safe_run_spec.lua",
  },
  {
    name = "dev.testing", path = "modules/core/dev/testing.lua", kind = "dev", deterministic = true,
    summary = "Worker-thread test runner and main-thread fallback: one thread and one fresh Lua state per suite.",
    entry = "Testing.new(); run/run_all; update; results",
    dependencies = { "testkit" }, tests = "modules/core/spec/testrun_spec.lua",
  },
  {
    name = "dev.testkit", path = "modules/core/dev/testkit.lua", kind = "dev", deterministic = true,
    summary = "The suite API (t.test/eq/near/ok/contains/skip); Testkit.screen: a screen on the headless backend with a bot, no window; Testkit.exercise: every action on every control (and every shortcut, context menu and drag), failing on the first that raises, and reporting controls that change nothing (opts.dead = \"fail\" fails them), controls Tab cannot reach, and layout faults (overlap, outside, small, truncated); Tab escaping an open dialog, or Escape not closing it, fails; Testkit.variants: the same exercise in a small window, at scale 2 and in every palette.",
    entry = "Testkit.run(suite); Testkit.screen(build, opts) -> { ui, bot, program, frame }; Testkit.exercise(screen, opts) -> { ok, message, actions, controls, unnamed, dead, unreachable, layout, shortcuts }; Testkit.variants(make, opts) -> { ok, message, variants }",
    dependencies = { "backend", "automation (screen only)" }, tests = "modules/core/spec/testrun_spec.lua",
  },
  {
    name = "dev.fuzz", path = "modules/core/dev/fuzz.lua", kind = "dev", deterministic = true,
    summary = "Random command testing: seeded random legal commands through a Commands registry, an invariant after each, a replay that must end in the same state; a failure is shrunk to the shortest sequence and printed as Lua to paste into a regression test.",
    entry = "Fuzz.run({ make, commands = { name = fn(rng, state) -> args|nil }, check, seed, runs, steps }) -> { ok, runs, steps } | { ok = false, kind, seed, step, reason, sequence, message }; Fuzz.play(opts, sequence); Fuzz.fingerprint(state); Fuzz.format(sequence)",
    dependencies = { "commands", "rng" }, tests = "modules/core/spec/fuzz_spec.lua",
  },
  {
    name = "dev.testrun", path = "modules/core/dev/testrun.lua", kind = "dev", deterministic = true,
    summary = "`love . --test`: every *_suite.lua on worker threads with no window; one line per suite; exit code is the verdict.",
    entry = "TestRun.conf(t); TestRun.requested(); TestRun.main(); discover; run; format",
    dependencies = { "dev.testing", "fs" }, tests = "modules/core/spec/testrun_spec.lua",
  },
  {
    name = "host", path = "modules/core/host.lua", kind = "adapter", deterministic = true,
    summary = "Process lifecycle: log, crash handler, flags, timeout, exit codes, plan and screenshot modes; and the dev layer, when the build has one.",
    entry = "host.start({argv=}); host.shooter; host.dev(opts) -> dev | nil",
    dependencies = { "log", "crash", "view" }, tests = "modules/core/spec/host_spec.lua",
  },
  {
    name = "crash", path = "modules/core/crash.lua", kind = "adapter", deterministic = true,
    summary = "Error handler that never waits: stderr, --error-file JSON, exit 70; files each crash in the save directory (newest 10, secrets in args redacted) for the program to list, show, send or clear on the next start. Requires nothing.",
    entry = "crash.install({argv=, reports=false|{keep,dir,program_version,fs,clock}}); crash.reports() -> {id,time,error} newest first; crash.read(id); crash.clear(id); crash.clear_all()",
    dependencies = { "none (log, json loaded lazily)" }, tests = "modules/core/spec/crash_spec.lua",
  },
  {
    name = "fileio", path = "modules/core/fileio.lua", kind = "adapter", deterministic = true,
    summary = "Atomic write, queued line reads and append; platform-aware replace.",
    entry = "fileio.write_atomic; read_all; take_lines; ensure_dir",
    dependencies = { "none" }, tests = "modules/core/spec/fileio_spec.lua",
  },
  {
    name = "json", path = "modules/core/json.lua", kind = "pure", deterministic = true,
    summary = "Dependency-free JSON encoder/decoder with sorted keys.",
    entry = "json.encode(value); json.decode(text)",
    dependencies = { "utf8x" }, tests = "modules/core/spec/json_spec.lua",
  },
}

--- What LÖVE already provides. Use these instead of writing or vendoring a module; they are
--- compiled, maintained and present on every platform LÖVE runs on. Each belongs behind the
--- layer named: the simulation still holds only numbers and ids.
Manifest.builtins = {
  { need = "rigid-body physics: rotation, joints, friction, stacks", use = "love.physics (Box2D), through physics.lua", layer = "adapter",
    note = "collide.lua is for boxes that slide; do not mix both for the same bodies. Box2D is not bit-identical across platforms, so do not replay it." },
  { need = "send messages between machines on a LAN", use = "enet (bundled with LÖVE), through net.lua", layer = "adapter",
    note = "Reliable, ordered UDP. lockstep.lua decides what to send." },
  { need = "coherent noise for terrain, clouds, wobble", use = "love.math.noise (Simplex)", layer = "pure-safe",
    note = "A deterministic function of its arguments; available on worker threads after require('love.math')." },
  { need = "triangulate or test a polygon, Bezier curves", use = "love.math.triangulate / isConvex / newBezierCurve", layer = "pure-safe" },
  { need = "particles", use = "love.graphics.newParticleSystem", layer = "presentation",
    note = "Driven by facts from the simulation; never read back by it." },
  { need = "many sprites of one texture", use = "love.graphics.newSpriteBatch, Quads on one sheet", layer = "presentation" },
  { need = "draw the world scaled and scrolled", use = "love.graphics.push/translate/scale with camera:transform()", layer = "presentation" },
  { need = "render to a texture, post-process, per-pixel effects", use = "love.graphics.newCanvas, newShader", layer = "presentation" },
  { need = "text that does not change every frame", use = "love.graphics.newText", layer = "presentation" },
  { need = "positional sound, filters, reverb", use = "love.audio Source:setPosition / setFilter / setEffect", layer = "adapter",
    note = "Reach the Source through audio.lua's on_voice." },
  { need = "decode audio and images", use = "love.sound, love.image (through assets.lua)", layer = "adapter" },
  { need = "compress, hash, base64, pack binary data", use = "love.data.compress / hash / encode / pack", layer = "adapter" },
  { need = "the player's save directory", use = "love.filesystem (Persist.save_path)", layer = "adapter" },
  { need = "work off the main thread", use = "love.thread (through jobs.lua)", layer = "adapter" },
  { need = "share a large array between threads without copying", use = "love.data.newByteData + ffi.cast on getFFIPointer()", layer = "adapter" },
  { need = "gamepads with one button layout for every controller", use = "love.joystick gamepad callbacks (fed to gameinput.lua)", layer = "adapter" },
  { need = "random numbers for program", use = "modules.core.rng, not love.math.random or math.random", layer = "pure",
    note = "rng.lua has named streams and saves with the program; LÖVE's generator is fine for presentation jitter only." },
}

Manifest.by_name = {}
for _, module in ipairs(Manifest.modules) do Manifest.by_name[module.name] = module end

function Manifest.get(name)
  return Manifest.by_name[name]
end

function Manifest.list()
  local out = {}
  for index, module in ipairs(Manifest.modules) do out[index] = module.name end
  return out
end

function Manifest.describe()
  local modules = {}
  for index, module in ipairs(Manifest.modules) do modules[index] = module end
  return {
    version = Manifest.version,
    audience = Manifest.audience,
    modules = modules,
    builtins = Manifest.builtins,
  }
end

function Manifest.pure()
  local out = {}
  for _, module in ipairs(Manifest.modules) do
    if module.kind == "pure" then out[#out + 1] = module.name end
  end
  return out
end

return Manifest
