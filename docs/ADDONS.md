# Add-ons: modules a running program switches between

`modules/addons` lets a host program (a wall panel, a dashboard, a tool) load, start, stop and
replace add-on modules while the LÖVE process keeps running. An add-on is a folder with a
`manifest.json` and a Lua file; the host keeps one **slot** and asks it to switch. A new
version of the add-on in front takes over its state. An add-on that errors or hangs is
stopped and reported, and the slot goes back to what it showed before.

It is optional and separate from `modules/core`: a host that runs add-ons copies
`modules/addons` beside `core`. It needs `core` (`guard`, `json`).

| Piece | What it decides | Kind |
|---|---|---|
| `format.lua` (+ `format.json`) | what a manifest may say; defaults; whether a host can run it; label filters | pure |
| `loader.lua` | where an add-on is (folders in order), its manifest, its code compiled fresh | adapter (files passed in) |
| `slot.lua` | which add-on is in front; the lifecycle; the handoff; containment and fallback | adapter |

## The manifest

`<folder>/<name>/manifest.json`, one per add-on:

```json
{
  "name": "room1",
  "version": "1.2.0",
  "description": "The room1 lights, one button each",
  "kind": "launcher",
  "labels": ["room1", "lights"],
  "entry": "program.lua",
  "files": ["program.lua", "icons/bulb.png"],
  "requires": { "ai_wright": ">=1.0", "modules": ["modules.core.widgets"] },
  "permissions": ["emit", "network"],
  "needs": { "services": ["mqtt"] }
}
```

| Field | | |
|---|---|---|
| `name` | required | letters, digits, `_`, `-`, a letter first; the folder's name |
| `version` | required | `major.minor.patch`, optionally `-pre` or `+build` |
| `description` | required | one line, at most 300 characters |
| `kind` | `"module"` | what sort of add-on; a host names the kinds it runs |
| `labels` | `[]` | lower-case tags (`a-z 0-9 _ . : -`) to list and filter by |
| `entry` | `"program.lua"` | the Lua file that returns the add-on, inside the folder |
| `files` | `[entry]` | what an installer copies, inside the folder |
| `requires.ai_wright` | | the add-on API it was written for, checked against `Addons.VERSION`: `">=1.0"`, `"^1.0"` or `"1.0"` (same major, at least 1.0), `"=1.0.0"` |
| `requires.modules` | | modules that must load (`require` succeeds) |
| `permissions` | `[]` | what it will do; a host that passes `grants` refuses an add-on asking for more |
| `needs` | | free-form object for people: services, screen features |

Any other key is kept as it is (a host's own notes). The definition is the data in
`format.lua`; `format.json` is the same table for hosts that are not Lua (a catalog's shell
script checks manifests with it), and `tests/format_suite.lua` fails when they differ.

```lua
local Format = require("modules.addons.format")
local manifest, problems = Format.validate(json.decode(text))   -- defaults filled in, or nil + sentences
local ok, reasons = Format.compatible(manifest, { version = Addons.VERSION, kinds = { "launcher" },
                                                  has = Addons.Loader.has_module, grants = { "emit" } })
Format.matches(manifest, { labels = { "room1" }, kind = "launcher" })
```

## The add-on

```lua
return {
  title = "Room1 lights",
  new = function(ctx)                       -- load: build the object
    local self = { on = ctx.handoff and ctx.handoff.on or {} }
    function self:enter() end               -- now in front
    function self:update(dt) end
    function self:draw(w, h) end
    function self:input(event) end
    function self:status() return { lights = #self.on } end
    function self:snapshot() return { on = self.on } end     -- plain data for the next version
    function self:leave() end               -- no longer in front
    function self:unload() end              -- release what it holds (`release` works too)
    return self
  end,
}
```

Every method is optional, except those the host lists in `methods`. `ctx` is what the host's
`context(info)` returns, plus `params` (what the switch was asked with), `addon` (`name`,
`version`, `manifest`) and, when the add-on replaces itself, `handoff` (the old object's
`snapshot()`) and `handoff_from` (its version). A snapshot may hold only tables, text,
numbers and booleans, nested at most 16 deep; anything else is not handed over (the swap
still happens, and the problem is in `faults()`).

## The host

```lua
local Addons = require("modules.addons")
local loader = Addons.Loader.new({
  roots = { "programs", "examples" },                 -- the first folder with the name wins
  read = love.filesystem.read, list = love.filesystem.getDirectoryItems,
  host = { version = Addons.VERSION, kinds = { "launcher", "module" }, has = Addons.Loader.has_module },
})
local slot = Addons.Slot.new({
  load = loader,                                  -- or function(name) -> { name, version, module = table }
  context = function(info) return { ui = ui, emit = emit, width = w, height = h } end,
  methods = { "draw" },
  hang = { load = 5, frame = 2 },                 -- seconds; false: no hang check
  on_fault = function(failure, slot) report(failure) end,
})

slot:switch("room1", { room = "room1" })      -- true, or false and the failure
slot:reload()                                     -- the same add-on, fresh from disk, state handed over
slot:stop()                                       -- empty: the host shows its own screen

function love.update(dt) slot:update(dt) end
function love.draw() if not slot:draw(w, h) then love.graphics.origin() end end
loader:list({ labels = { "room1" } })           -- { { name, version, kind, labels, description, ok, problems } }
slot:current(); slot:ctx()                        -- what is in front; the ctx it was built with (its Ui)
slot:faults(); slot:snapshot()                    -- the last 20 failures; plain data for program_state
```

**The switch** builds the new add-on while the old one is still in front. Only when that
worked is the old one left, the new one entered and the old one unloaded. A new add-on that
fails to load, build or enter is unloaded, the old one is entered again, and `switch`
returns false and the failure: the screen keeps what it had.

**Loading fresh.** The loader reads and compiles the entry file on every load, without
`require` and its cache, so the next switch or reload runs what is on disk now. Code the
add-on itself `require`s is cached as usual.

**Containment.** Every call into an add-on runs through a `modules.core.guard`. An error
becomes a failure, `{ name, version, phase, message, traceback, file, line, hang, time,
fallback }`, with `phase` one of `load`, `new`, `enter`, `update`, `draw`, `input`,
`status`, `snapshot`, `leave`, `unload` (or `context`, when the host's own `context(info)` raised). A call that runs longer than `hang.load` (loading
and `new`) or `hang.frame` (everything else) is interrupted by a count hook. Under LuaJIT a
hook does not run in compiled code, so the loader keeps add-on code out of the JIT
(`jit.off(chunk, true)`; `jit = true` in the loader keeps it). When the add-on in front
fails, it is unloaded and the slot falls back one step: to the add-on in front before it,
built again from the code it ran then (not the file on disk, so a broken new version falls
back to the version it replaced) with the snapshot it left; or to nothing, when there was
none or that fails too. Then `on_fault` is called. A failed `draw` may leave the graphics
state changed (a transform, a canvas): the host resets it.

In a development run the dev layer's own guard is already running around the frame. Its
hang check (`hang_seconds`) is then the one that interrupts, and the slot still contains
the error.

## How this relates to the kiosk

They are two layers, and neither does the other's job:

- **`modules/addons`** contains failures *inside* the process: the add-on is stopped, the
  host keeps running and shows what it had.
- **`modules/kiosk`** and `tools/kiosk-run.sh` look after the *process*: full screen, idle,
  the quit lock, and a restart when the whole program crashes or stops writing its heartbeat. A
  hang the hook cannot interrupt (a compiled loop, a C call) is the supervisor's.

A kiosk program that runs add-ons uses both: the slot inside, the supervisor outside.

## Testing

`love . --test modules.addons.tests.format_suite` (and `loader_suite`, `slot_suite`), on
worker threads: the manifest's rules and its JSON mirror; finding, listing by label and
loading fresh; the switch order, the handoff, refused switches, the fallback after a
runtime error, a broken new version falling back to the old one, and real hangs in `draw`,
in a file's top level and in `new`, alone and inside a development run's guard.

## Limits

- One slot runs one add-on at a time; a host with two places makes two slots.
- An add-on is trusted code with the host's globals: containment is for mistakes, not a
  sandbox. Untrusted code needs a restricted environment (a host's own sandbox).
- The fallback goes back one step only.
- Memory an add-on leaks is not reclaimed until the process restarts.
