# Performance

Optimization is an evidence-driven loop. Do not add complexity
because a pattern is famous or because a loop “looks slow.”

## Measure first

Before changing architecture, record:

- target frame budget (16.6 ms at 60 FPS, 33.3 ms at 30 FPS);
- measured frame time distribution, not one sample;
- CPU vs GPU bound;
- allocation/GC spikes;
- entity/object counts;
- per-system time;
- draw calls and overdraw.

Use `modules.core.profile`: it keeps a rolling window of frame times and named scopes and
reports averages, percentiles and each scope's share of the frame.

```lua
local profile = Profile.new({ clock = love.timer.getTime })
world.profiler = profile; program.profiler = profile      -- every ecs and store system, timed by name
profile:frame(dt)                                      -- once per frame
profile:count("entities", world:entity_count())
-- in Program.state(), while tuning:  profile = profile:report()
```

Read `frame.p95` and `frame.max`, not the average: a program that averages 8 ms and spikes to
60 stutters. Keep the "before" report. If you cannot show an improvement, revert the change.

## The UI benchmark

`love tools/uibench` draws fixed scenarios through the real LÖVE backend (1280x720, vsync
off) and prints, per scenario, the CPU time from `begin_frame` to `end_frame` (avg, p50,
p95, max; it includes draw submission), the KB allocated per frame (measured with the
collector stopped), LÖVE's draw calls per frame, and full GC cycles per 100 frames. It is a
tool, not a suite: `--spec` and `--test` never load it.

```sh
love tools/uibench                       # every scenario
love tools/uibench grid1000 text         # some of them
love tools/uibench --profile grid1000    # LuaJIT's sampling profiler (jit.p) over one
love tools/uibench --batch               # the same with draw batching on (below)
love tools/uibench --shots /abs/dir dashboard dash_cached   # also one PNG per scenario (frame 90)
```

| Scenario | What it draws |
|---|---|
| `grid100`, `grid1000`, `grid5000` | N widgets, half `widgets.button`, half `widgets.label`, pointer resting on one |
| `list10k` | one `list.widget` of 10,000 rows, scrolled to the middle |
| `text` | a panel of twelve wrapped paragraphs |
| `dashboard` | a side panel of 300 widgets beside a 64-bar chart that moves every frame, pointer on the chart |
| `dash_cached` | the same with the side panel drawn through `ui:cached` (below) |
| `dash_miss` | the same with a key that changes every frame: the cache's worst case |
| `idle` | the settled grid1000 screen: how many on-demand loop wakes want a frame |

Run it before and after a change, three times each, alternating; the machine is noisy
(other processes, thermal), so compare medians, not one run.

### Where the cost usually is

On a dense screen most of the frame is LÖVE's draw submission: `print`, `rectangle` and the
scissor a label sets. LÖVE breaks a batch whenever a shape follows text (the font texture) or the
scissor changes, so a screen that alternates the two costs one draw call per draw. See "Draw
batching (opt-in)" below.

The toolkit already caches the expensive text work: widths, ellipses, wrapped lines and font
heights are remembered per host font (userdata; a table font in a test is asked every time), each
cache keeping two generations, bounded at twice its limit. `bidi` answers a string with no byte
from 0xD6 up without scanning it.

## Draw batching (opt-in)

**What LÖVE does by itself.** LÖVE 11 *autobatches*: consecutive draws go into one GPU draw
call for as long as nothing but the colour changes. A batch ends when the texture changes
(shapes have none, text uses its font's glyph texture, an image its own), when the scissor is
set (even to the same rect), and when the shader, blend mode, transform stack or canvas
changes. Line width does not end one; colour does not.

**Why a UI costs draw calls.** Widgets draw in the order a person reads them: a button's box,
then its label, then the next box. Box, text, box, text alternates textures, so every draw is
its own draw call: 1,000 buttons, 2,000 calls. A label also clips its text to its rect, and
each scissor ends a batch.

**What batching does.** Turned on, the LÖVE backend records the draws of a Ui frame instead of
submitting them, then submits them grouped by texture and scissor. A draw may move earlier
only past draws whose pixels it cannot touch, so the frame looks exactly the same:

```
recorded:   [box A] [text A] [box B] [text B]      A and B side by side; each text on its box
                       ^ on box A    ^ on box B
submitted:  [box A] [box B] | [text A] [text B]    2 draw calls instead of 4

recorded:   [box A] [text A] [box C]               box C overlaps text A
submitted:  [box A] | [text A] | [box C]           C stays after A's text: 3 calls, same picture
```

Each draw gets a screen-space box: its rect, grown by half an outline's width plus the
miter at a corner (an outline polygon with a hairpin turn gets an unbounded box), text by a
margin for glyphs that reach past their advance (an eighth of the line height plus a pixel),
all carried through the current transform. A draw entirely inside its clip needs no scissor,
so it batches with unclipped draws; one entirely outside the clip is dropped. The planner
(`modules/core/batch.lua`, pure and specced) puts each draw in the latest batch with the same
texture and scissor that comes at or after every batch holding a draw it overlaps, or starts
a new batch; a uniform grid of 32 px cells (and a short list for panel-sized draws) makes
that lookup cheap. Batches are submitted in order, each in recorded order.

**What is never reordered (a barrier: the backend flushes first).** `set_blend`,
`set_shader`, `push_transform`/`pop_transform`, `clear`, `capture`, the start and end of a
layer (`ui:begin_layer`/`end_layer`), the end of a Ui frame, and `backend.flush()`. A clip is
*not* a barrier: each draw carries its own scissor, set at the flush only when it changes.

**The rule for direct drawing.** Recorded draws reach the screen at the next flush. Anything
drawn with `love.graphics` directly in the middle of a Ui frame (a program view, a canvas, a
3D panel, a camera transform) must flush first, or it lands *under* widgets drawn before it
(for example, a 3D view drawn into a panel without a flush disappears behind the panel's
background). One call does it:

```lua
ui:raw(function()                        -- flush, then draw with LÖVE directly
  love.graphics.draw(minimap_canvas, x, y)
end)
```

Inside `ui:raw` nothing is held back: backend draws and `love.graphics` draws keep the order
they are made in, and recording resumes after it. `render.lua` (`Render:draw`) and
`render3d.lua` (`Render3D:draw`) flush on their own. With batching off, `ui:raw` just calls the
function, so code written for it runs either way.

**Turning it on.** Once, at load: `require("modules.core.backend.love").batching(true)`.
`backend.batch_stats()` says what it did ({ flushes, draws, batches, dropped }). The gallery
takes `--batch`, the benchmark `--batch`. Draws outside a Ui frame (between `end_frame` and
the next `begin_frame`) are never held. A host that recovers from a frame that raised before
`end_frame` calls `backend.batch_reset()` so the broken frame's draws are not drawn later.

**What it is worth.** On a dense screen of shapes and text, draw calls fall by something like
two to three times. Recording and planning cost CPU of the same order as the saved draw calls (more
when many draws are stacked deep), so the CPU time of a frame may barely move. On a driver or GPU
where a draw call is dearer (mobile, older GPUs, software GL, a busy compositor) the same reduction
is worth more. A label that clips its text to its rect usually keeps its scissor, because the text
starts on the clip's edge and a glyph may overhang it. Small screens (under a few hundred draws)
see no difference.

Turn it on for dense UIs that alternate shapes and text: dashboards, inspectors, tables of
tiles, tool panels; and on hardware where `love.graphics.getStats().drawcalls` is what the
profile points at. Leave it off for screens mostly drawn by the program itself (the UI is a few
dozen draws over a world that `render.lua` or the program draws), and when you have not
measured: it is a trade of CPU for draw calls, not a free win.

## Canvases for static content

Batching makes many draws cheaper; a canvas makes them not happen. Content that rarely
changes (a minimap's terrain, a chart's axes and history, a big static panel, a tile layer)
can be drawn once into a `love.graphics.newCanvas(w, h)` and the canvas drawn each frame:
one textured quad, one draw call, whatever was in it.

```lua
local cache = { canvas = nil, w = 0, h = 0, scale = 0, version = -1 }
local function minimap(ui, rect, world)
  local s = ui.scale
  if not cache.canvas or cache.w ~= rect.w or cache.h ~= rect.h or cache.scale ~= s
     or cache.version ~= world.terrain_version then
    ui:raw(function()
      if not cache.canvas or cache.w ~= rect.w or cache.h ~= rect.h then
        cache.canvas = love.graphics.newCanvas(rect.w, rect.h)
      end
      love.graphics.push("all")                    -- the UI's clip and transform do not apply inside
      love.graphics.setCanvas(cache.canvas); love.graphics.setScissor(); love.graphics.origin()
      love.graphics.clear(0, 0, 0, 0)
      draw_terrain(world, rect.w, rect.h)          -- the expensive part, once
      love.graphics.pop()                          -- canvas, scissor, transform back
    end)
    cache.w, cache.h, cache.scale, cache.version = rect.w, rect.h, s, world.terrain_version
  end
  -- A cleared canvas holds premultiplied colour: drawn with the normal alpha blend its
  -- antialiased edges come out dark. canvas_draw switches to premultiplied for the draw.
  ui.backend.canvas_draw(cache.canvas, rect.x, rect.y)
end
```

- **When it beats batching:** the content is the same for many frames, or costs far more to
  draw than to show (thousands of draws, text layout, a shader pass). Batching still pays the
  CPU for every draw every frame; a canvas pays once.
- **Invalidation is the whole job.** Redraw it when what it shows changes (a version number or
  `dirty` flag on the data), when its size changes, and when the UI scale or DPI changes. A
  canvas that is never invalidated shows yesterday's data; that bug is the price of the tool.
- **Memory:** width x height x 4 bytes of GPU memory (a 1024x1024 canvas is 4 MB; more with
  MSAA or a float format). Release ones you no longer show.
- **It is a barrier.** Rendering into a canvas switches the render target, so it happens in
  `ui:raw` (a flush first). *Showing* one needs the premultiplied blend mode
  (`love.graphics.setBlendMode("alpha", "premultiplied")`, colour white), which is what
  `backend.canvas_draw` does; drawn with `backend.draw_image` and the normal alpha blend, the
  edges of everything in it come out dark. A blend switch is a barrier too.
- Text into a canvas loses subpixel positioning if the canvas is drawn at a fractional
  position or scale; draw it at whole pixels.

### `ui:cached`: the same, for a region of widgets

The pattern above is right for a picture you draw yourself. For a region of *widgets* (a side
panel, an inspector, a legend, a toolbar) the toolkit does it, including the part a hand-made
canvas gets wrong: the controls must still be there for the pointer, focus, automation and
accessibility on the frames that are not drawn.

```lua
ui:cached("inventory", { rect = panel_rect, key = inventory.version }, function()
  draw_inventory(ui, panel_rect, inventory)       -- 300 widgets; not called on a cached frame
end)
```

While `key` is unchanged and nothing below invalidates it, the region is one canvas draw and the
function is not called: no Lua, no draws, no garbage. The zones it registered when the picture was
made are registered again from a copy (id, rect, role, label, value, flags), so a click, a Tab, a
`program_ui` query or an automation `click("#item:7")` on a cached frame finds every control. What it
returns: what `fn` returned when it ran, nothing on a cached frame (an event like "clicked" cannot
happen there: a click puts the pointer inside, which redraws).

**The key rule.** Everything the region shows must be a function of `key`, the rect, and the
toolkit state the cache watches (below). Put a version number, a dirty counter or a string in it;
`==` decides, so `"v" .. 1` equals `"v1"`, but a table is compared by identity (a table you mutate
in place never changes the key). A region that reads `ui.time`, a clock or any model value not in
its key shows that value as it was when the picture was made. The gallery's controls page is the
example: its progress bar and activity mark move with `ui.time` without asking for frames, so
cached they stand still. Keep such a part outside the cached region, or put the value in the key.

**What redraws it, automatically:**

| Trigger | `cache_stats().regions[id].last` |
|---|---|
| first use; `ui:invalidate_cache(id)` (or `()` for every region) | `new`, `invalidated` |
| the key changed (`~=`) | `key` |
| the rect moved or resized; the window size; `ui.scale`; `ui.theme` or its palette table; the DPI | `rect`, `window`, `scale`, `theme`, `dpi` |
| drawn at another layer depth | `layer` |
| drawn inside a fading `transition.paint` | `transition` |
| a live reload replaced any module in `package.loaded` | `reload` |
| `max_age` seconds (on `ui.time`) passed | `age` |
| the pointer or a finger is inside; a zone in it is focused, pressed or dragged; a key or text arrived this frame | `pointer`, `touch`, `focus`, `press`, `drag`, `keyboard` |
| the last run asked for a frame (`ui:animate` still moving, `transition`, `ui:continuous`, `request_frame`, `invalidate`), deferred a draw (`ui:defer`) or opened a layer | `busy:frame`, `busy:defer`, `busy:layer` |

The last two rows are drawn *straight to the screen*, not into the canvas, so hover, press and
focus states (and a focus ring outside the rect) are never cached; the first quiet frame after
them makes a new picture. That is what prevents stale hover: the button the pointer just left
fades out (an animation: drawn straight through) and the picture is made once it has settled. A
control that keeps focus after a click (a button does) keeps its region live until focus moves
elsewhere. `ui:forget(id)` releases a region's canvas; one not drawn for 600 frames is released
by itself, like `ui:state` slots. Widget state slots the region touched are kept alive on cached
frames.

**Cost.**

- GPU memory: width x height x 4 bytes at the window's DPI, for the rect plus `pad` (2 px a
  side by default, so an outline centred on the rect's edge is kept). The dashboard's 420x712
  panel is 424x716 px, 1,186 KB; at DPI 2 it would be four times that.
  `ui:cache_stats().regions[id]` says `pixel_w`, `pixel_h` and `bytes`.
- A frame that makes the picture costs what drawing it costs, plus the canvas switch, the copy of
  its zones and one extra draw, in both CPU and garbage (`love tools/uibench dash_miss` shows it). A
  region whose key changes every frame should not be cached.
- A cached frame costs one draw call, a loop re-registering the zones, and a pass over
  `package.loaded` (about 150 entries, once a frame) to notice a reload.

A large static region cached this way costs a small fraction of the CPU and draw calls of drawing
it plainly; compare with `love tools/uibench dashboard dash_cached dash_miss`. A cached picture
can differ from plain drawing by rounding through the 8-bit canvas (at most 1 per channel), so
compare screenshots at tolerance 1 (`modules/core/imagediff`).

**With batching.** Making the picture flushes what is pending and is drawn into the canvas with
batching (its own flushes); drawing the picture is a barrier (it needs premultiplied blending).
Neither needs anything from the caller.

**Limits.** `fn` must draw inside its rect (plus `pad`): what falls outside is cut from the
picture. Blend modes other than alpha inside `fn` composite differently through a canvas. A
cached region under a scaling `push_transform` is rendered at its logical size and scaled, so it
blurs. Nested `ui:cached` calls are refused with an error naming both ids. A zone's callbacks
(`on_set`, `accepts`) on a cached frame are the ones from the frame the picture was made.
Without a canvas (the headless stub, a port without `canvas_new`) `ui:cached` calls `fn` every
frame; a spec sets `ui.cache_simulate = true` to record the backend calls and replay them on
cached frames instead (`modules/core/spec/cache_spec.lua`).

## The tools, in the order to reach for them

Apply one only where a measurement points, and hold the rule that keeps it correct. What
each pattern is, and its shape, is in [`PATTERNS.md`](PATTERNS.md); the modules are in
[`MODULES.md`](MODULES.md).

| Tool | Reach for it when | The rule that keeps it safe | Module |
|---|---|---|---|
| Move it off the main thread | the frame stalls on work that need not finish this frame | plain data in and out; the result returns as a command | `jobs` ([`THREADING.md`](THREADING.md)) |
| A LÖVE built-in | you are about to write physics, particles, noise, batching or compression | it stays behind an adapter; state holds ids | [`MODULES.md`](MODULES.md), "What LÖVE already provides" |
| Fixed timestep | simulation speed follows the frame rate | interpolate for drawing; never mutate the simulation from render | `time` |
| Spatial partition | proximity or collision checks are measured as O(n²) | query returns ids; remove and update leave no stale entries | `spatial` |
| Shared definitions (flyweight) | the same heavy data is repeated per entity | shared data is read-only; per-instance data is a copy | `content` |
| Dirty flag | an expensive derived value is recomputed when nothing changed | every mutation path invalidates; a no-op must not recompute | `dirty` |
| Object pool | a profile shows allocation or GC from short-lived objects (roughly more than 10 to 20 spawns a second, or hundreds alive) | reset every field; no stale subscriptions or timers; never pool long-lived objects | `pool` |
| Double buffer | a grid step reads cells it has already rewritten | read only from front, write only to back, one swap | `double_buffer`, `grid` |
| Flat arrays, then typed arrays | a hot loop over dense numeric data | keep the plain-table path; check the JIT is on | `grid` ([`NATIVE.md`](NATIVE.md)) |
| Batching, LOD, culling | the GPU is the bottleneck | cull drawing, not simulation | LÖVE (`SpriteBatch`), `camera:visible()` |

A pool reduces how often objects are allocated; shared definitions reduce how much each
one holds. They solve different problems. In LÖVE every table, closure and string adds GC
pressure, and a pool that never releases references is a leak: measure allocation and GC,
not just FPS.

## Observer/event cost

Events are decoupling, not a free performance win. Many observers on high-frequency events
can cost more than a direct call. Batch facts, use priorities/scopes, and keep per-frame
fan-out bounded. A direct call is correct when there is exactly one known consumer.

## Lookup and component access

Do not repeatedly search lists/tables in hot loops, cache IDs/records locally, and avoid
rebuilding lookup tables per frame. In ECS, query once per system; do not call a selector per entity.

## Program loop and frame budget

- fixed simulation step; clamp long frames;
- avoid catch-up spirals;
- render interpolation separate from simulation;
- profile the update and draw paths separately;
- do not poll expensive state every frame if an event/dirty flag can drive it;
- sleep/skip drawing when nothing changed if the host supports it.

`modules/core/time.lua` handles fixed steps and timers. The ai-wright `loop.lua` can skip
redraws when nothing changed.

## LÖVE-specific rules

- Avoid `require`, `love.filesystem` reads, font/image/shader creation and string
  formatting inside hot loops.
- Cache fonts, images, shaders, wrapped text and measured strings.
- Reuse tables and vectors where safe; avoid one table per projectile per frame.
- Avoid `table.remove(list, 1)` in hot paths; swap-remove or mark dead.
- Batch draw calls; batch by texture/shader; avoid state changes per object.
- Do not allocate closures in `love.update`/`love.draw` unless measured as insignificant.
- Avoid repeated deep table lookups and string formatting in hot loops; cache locally.
- Use a dirty flag for expensive caches (wrapped text, layout, derived stats).
- Use a double buffer for grids that must not read partially updated state.
- Use a uniform grid for broad-phase proximity before reaching for a quadtree.
- Watch canvas/render-target switches; they are expensive.
- Measure with the same display/GPU; visual and timing behavior can differ across drivers.
- Prefer data-only snapshots over serializing live LÖVE objects.
- Use the `dev` context/ledger to correlate a frame-time spike with events and state.

## CPU vs GPU

- CPU-bound: update loops, pathfinding, AI decisions, allocations, collision broad phase.
- GPU-bound: overdraw, shader cost, texture bandwidth, draw calls, large canvases.
- Do not “optimize ECS” when the bottleneck is fill rate.
- Do not reduce entities when the bottleneck is one expensive shader.
- Measure both; a change that improves one may hurt the other.

## Level of detail, culling and batching

- Distance/importance LOD for meshes, textures, update rates and AI.
- Frustum/occlusion culling for rendering, not for simulation unless program requires it.
- Batch sprites/meshes and avoid per-object shader changes.
- Keep simulation LOD separate from render LOD; agents need deterministic simulation.

## Loading and streaming

- Load assets on a worker or a few per frame (`assets:load_some`, `jobs`): decode off the
  main thread, create GPU objects on it.
- Show progress from job stages, not a fake timer.
- Validate content at load, not at first use in a mission.
- Keep a manifest of assets and versions for agents.
- Avoid blocking the main thread on file/network I/O where a worker is available.

## Memory and garbage collection

- Reuse temporaries in hot loops.
- Avoid deep copying state every frame.
- Snapshot only at defined points.
- Do not retain dead entities through events, caches or closures.
- Clear subscriptions/scopes on despawn/teardown.
- Watch GC pacing; a GC spike is a frame spike.
- Test long runs for leaks (entity counts, pool sizes, listener counts).

## Performance acceptance checklist

- [ ] baseline measured and recorded;
- [ ] bottleneck identified as CPU, GPU, memory/GC, or I/O;
- [ ] one change at a time;
- [ ] benchmark before/after;
- [ ] behavior tests still pass;
- [ ] replay/snapshot still deterministic;
- [ ] no new unbounded allocations or listener leaks;
- [ ] agent context/log shows the relevant counters;
- [ ] if no measurable gain, revert.

## Sources

- Generalist Programmer, [Game Optimization: Performance Guide for 60+ FPS](https://generalistprogrammer.com/tutorials/game-optimization-complete-performance-guide-2025)
- Generalist Programmer, [Game Performance Optimization: Complete Technical Guide](https://generalistprogrammer.com/tutorials/game-performance-optimization-complete-technical-guide-2025)
- Generalist Programmer, [Data-Oriented Design for Games](https://generalistprogrammer.com/tutorials/data-oriented-design-games-complete-architecture-guide)
- Generalist Programmer, [Game Programming Patterns](https://generalistprogrammer.com/game-design-patterns)
- Robert Nystrom, [Game Programming Patterns](https://gameprogrammingpatterns.com/)
