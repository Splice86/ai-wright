# Desktop applications on LÖVE

`modules.core.desktop` is the application shell. It owns the parts every desktop program has and every
demo page otherwise reinvents: menubar, optional toolbar, sidebar, content, status bar,
dialogs, toasts, shortcuts, theme switching and an optional accessibility bridge.

The starter in `programs/starter` is the executable example. Run it without copying the
library into the program:

```sh
tools/run-program.sh programs/starter
```

## The smallest useful program

```lua
local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend.love")
local widgets = require("modules.core.widgets")

local shell
local function build(ui, content, program)
  widgets.heading(ui, { rect = content, text = "Hello" })
end

function love.load()
  shell = Desktop.new({
    backend = backend,
    title = "Hello",
    width = 1100,
    height = 720,
    sidebar = { { label = "Home", hint = "the only page" } },
    build = build,
    status = function() return { left = "Ready", right = "F1 about" } end,
  })
  shell:load()
end

function love.update(dt) shell:update(dt) end
function love.draw() shell:draw() end
```

Or splice the provided callbacks:

```lua
local handlers

function love.load()
  shell = Desktop.new({ ... })       -- as above
  handlers = shell:handlers()
  handlers.load()
end
function love.update(dt) handlers.update(dt) end
function love.draw() handlers.draw() end
function love.resize(w, h) handlers.resize(w, h) end
function love.mousemoved(x, y) handlers.mousemoved(x, y) end
function love.mousepressed(x, y, b) handlers.mousepressed(x, y, b) end
function love.mousereleased(x, y, b) handlers.mousereleased(x, y, b) end
function love.wheelmoved(dx, dy) handlers.wheelmoved(dx, dy) end
function love.keypressed(k, s, r) handlers.keypressed(k, s, r) end
function love.textinput(t) handlers.textinput(t) end
```

## Why LÖVE

LÖVE is the right runtime for this toolkit because it gives a desktop-class surface with an
unusually small dependency:

- **One runtime, three desktop platforms.** The same Lua program ships on Windows, macOS and Linux
  (and can target Android/iOS with host work) through SDL and OpenGL.
- **LuaJIT.** Fast enough for a full UI at 60 fps, with a small language and no compile step.
- **Everything is a table.** The backend seam is a plain table of drawing calls; porting to
  raylib, SDL or a framebuffer does not change a widget.
- **Text and images are already solved.** FreeType-backed fonts (`setFallbacks`, `hasGlyphs`,
  metrics), image decoding, clipping, scissor and DPI scale come from SDL/FreeType.
- **A small distributable.** A `.love` is a ZIP; a Windows build is `love.exe` plus that ZIP;
  a macOS build is a copied `love.app`. No Electron runtime, no browser, no JVM.
- **Deterministic testing.** `conf.lua` can disable window and graphics, so the specs run
  over SSH with no GPU. Screenshots and semantic plans exercise the same input path.
- **No native widget mismatch.** Every pixel is the toolkit's, so themes, dark mode, focus
  rings, RTL and DPI look the same on every OS.
- **Escape hatch.** A host can add a native dialog, a platform menu or a HarfBuzz shaper behind
  the backend contract without abandoning the program code.

The trade-offs are real: LÖVE has no native accessibility, no native menu bar and one OS
window. `ai-wright` addresses them with a semantic tree and `a11y.lua`, an in-window menubar,
`windows.lua` for composition, and `procwindow.lua` for real child processes, which a plan can
drive over files (`MULTIWINDOW.md`).

## What the shell gives you

- `menus` — a table or `function(shell)` returning `menu.bar` items. Accelerators and Alt
  mnemonics come from the menu. The menus start at the left edge; the `title` is drawn on the
  right, after the width they actually used.
- `toolbar(ui, rect, shell)` — an optional row under the menubar.
- `sidebar` — `{ label, hint, icon }` rows; `page` and `page_changed`.
- `build(ui, content, shell)` — the program's page.
- `status` — string or `{ left, right }`.
- `actions` — named program actions; menus, toolbar and shortcuts call `shell:perform(name)`.
- `on_quit` — LÖVE owns quitting; the shell does not call `love.event.quit` itself. Call
  `run.quit(0, "window closed")` (from `host.start`) so the exit is logged with its reason.
- `accessibility = { path, actions }` — installs `a11y.lua`; leave false if no adapter. A program takes it from
  the command line with `host.accessibility(arg)` (`--a11y PREFIX`), which is what lets a plan drive the window.
- `continuous = false | true | fps` — redraw every wake for the whole program. Off by default: an idle window draws
  nothing. Prefer `ui:continuous(reason)` in the one element that animates.
- `chrome = false` — no chrome: no menubar, title, status bar or default sidebar, and none of the shell's own
  shortcuts (mod+q, F1, mod+b). `build` gets the whole window, edge to edge. For a kiosk, a program view or any
  full-screen program; the program's own shortcuts (`ui:shortcut`), `toolbar`, dialogs and toasts still work.
  The kiosk starter (`programs/kiosk_starter`) uses it.
- `set_palette("dark"|"light")`, `notify(text, tone, seconds)`, `show_about()`, `handlers()`.

State is the program's, not the shell's: keep `program.name`, `program.page`, your document and your
undo stack in your module. The shell stores chrome state (`sidebar_open`, `palette`, dialogs).

## Driving a program

The shell is driven by the same plan runner as the gallery: an agent that cannot host Lua writes a
JSON plan, runs the program with `--drive plan.json`, and reads the report. No pixels, no model in the
loop.

```sh
tools/run-program.sh programs/starter --drive programs/starter/plan.json
# or, in place, with a log and a screenshot of every step that triggers something:
(love programs/starter --drive programs/starter/plan.json --log-file /tmp/run.log --shots /tmp/shots)
```

Every run ends by itself (a deadline, and an error exits 70 with its message) and writes a log; the
flags, exit codes and report are in `AUTOMATION.md`.

That plan clicks a sidebar row, types into a field, presses a toolbar button and asserts that the
page really changed: every control is operable without pixels. `tap` is the *touch* action; a desktop program's controls are
`click`ed.

**Anything you draw in the toolbar must be a widget with an `id`.** The shell hands your callback a
rect (`toolbar(ui, area, shell)`); a raw `backend.rect` there is a button no plan can find, no bridge
can name and no keyboard can reach. The starter's toolbar is the example: three `icons.button`s with
ids and labels.

**If you write your own host loop**, call `update(dt)` to begin a frame and `draw()` to paint and end
it. A host that owns the begin/end pair itself -- like the plan runner -- calls `paint()` instead,
which draws into the frame it has already begun and does not end it. Ending the same frame twice
loses the input it just resolved, and the symptom is a click that lands and does nothing.

The shell's own zones are audited with every widget's: `spec/zone_audit_spec.lua` builds the
composed screen and requires an id, a role, and a label on anything focusable.

## Only draw when dirty

The shell is immediate mode; the host loop decides the frame rate. Use `modules.core.loop`
rather than LÖVE's default `love.run`, or an idle window draws at vsync forever. The loop
and its contract are in [`UI_REFERENCE.md`](UI_REFERENCE.md) ("Only update on change"); with
the shell, `needs_frame` is `function(_, now) return shell:needs_frame(now) end`.

`shell:invalidate()` is for a change from outside the input path (a socket message, a finished
job). `shell:needs_frame(now)` already covers the caret, toasts and animations.

## System notifications

`shell:notify` is a toast inside the window. When the person may be looking at another window
("the export finished"), send a desktop notification with `modules.core.notify`:

```lua
local Notify = require("modules.core.notify")
local notify = Notify.new()                        -- its own worker; opts.jobs to share a pool

local sent = notify:send({ title = "Export finished", body = "map.png", urgency = "normal" })
-- each frame:
notify:update()
if sent.done and not sent.ok then shell:notify("Export finished", "ok") end   -- the fallback
```

`send` returns at once; the tool runs on a worker with a timeout (15 s by default) and the
handle gets `done`, `ok` and `error`. `notify:available()` is nil until a probe on the worker
answers, then true or false; once false, `send` fails at once. Choosing the fallback is the
program's decision: the module draws nothing. With a shared pool (`opts.jobs`) the program updates the
pool itself, before `notify:update()`. Call `notify:shutdown()` on quit.

| Platform | Tool | Notes |
|---|---|---|
| Linux, BSD | `notify-send` (libnotify) | urgency and icon (a theme name or a path) |
| macOS | `osascript`, `display notification` | no urgency or icon; shown under Script Editor's name |
| Windows | PowerShell, a `NotifyIcon` balloon | needs no module; `critical` shows a warning icon; untested on Windows |

Title and body are passed so that no shell or script parses them (`Notify.command(platform,
message)` returns the exact line for a test). A tool cannot be killed from a job: a hung one
fails its handle at the timeout and its worker is replaced. A spec points `opts.runner` at a
fixture so nothing is shown (`modules/core/spec/notify_spec.lua`).

## Tray icon

LÖVE has no system-tray API. The optional `modules/tray` shows an icon with a menu through a
small helper process and reports clicks as events each frame:

```lua
local Tray = require("modules.tray")
local tray = Tray.new({ id = "notes", title = "Notes", icon = "accessories-text-editor",
  menu = { { id = "open", label = "Open" }, { separator = true }, { id = "quit", label = "Quit" } } })
tray:start()
-- each frame:
for _, event in ipairs(tray:update()) do
  if event.type == "chosen" and event.id == "quit" then run.quit(0, "tray: quit") end
end
-- on quit:
tray:shutdown()
```

The helper runs on the tray's own thread; a helper that dies is reported (`exited`), never
raised, and the program keeps running. Linux only so far (a StatusNotifierItem tray; the helper
is a second LÖVE process with no window, so nothing else needs installing); on macOS and Windows `tray:available()` is false. The
protocol, the API and how to add a platform are in [`TRAY.md`](TRAY.md).

## Packaging

See `PACKAGING.md`. The scripts build the `.love` and then:

- Linux: tarball with `run.sh`, `.desktop` and an optional LÖVE binary.
- Windows: the official win64 LÖVE zip, a fused `Name.exe` and a ZIP.
- macOS: a copied `love.app`, `game.love` in `Contents/Resources`, renamed bundle and ZIP.

The scripts do not download runtimes. Point them at the official LÖVE 11.5 archives; a release
pipeline should pin the version and hash.
