# Tray: a system-tray icon with a menu

`modules/tray` puts an icon in the desktop's tray (the notification area, the system tray,
the status icons) with a menu, and tells the program when the icon is clicked or an item is
chosen. SDL and LÖVE have no tray API, so a small **helper process** shows the icon and the
program talks to it over its stdin and stdout, one JSON object a line.

It is optional and separate from `modules/core`. A program that wants it copies `modules/tray`
beside `core`. **Linux only so far** (and the BSDs, which run the same desktops): the helper
is Lua, `modules/tray/helpers/`, run by a second LÖVE process with no window, which talks to the
desktop through the system's GLib/GIO libraries over LuaJIT's FFI. There is nothing to compile
and nothing to install beyond LÖVE and what a Linux desktop already has. The desktop needs a
StatusNotifierItem tray (see "The Linux helper"). macOS and Windows have no helper yet; on them
`available()` is false at once and the program does without (see "Adding a platform").

## The quickest start

```lua
local Tray = require("modules.tray")

local tray = Tray.new({
  id = "notes", title = "Notes", tooltip = "Notes", icon = "accessories-text-editor",
  menu = {
    { id = "open", label = "Open Notes" },
    { id = "mute", label = "Mute", checked = false },
    { separator = true },
    { id = "quit", label = "Quit" },
  },
})
tray:start()

-- every frame
for _, event in ipairs(tray:update()) do
  if event.type == "chosen" then commands:dispatch("tray_chosen", { id = event.id })
  elseif event.type == "activated" then commands:dispatch("show_window")
  elseif event.type == "exited" and not event.expected then shell:notify(event.reason, "warn")
  end
end

-- when the program's state changes
tray:set_menu({ { id = "open", label = "Open Notes" }, { id = "mute", label = "Mute", checked = true } })
tray:set({ tooltip = "3 unread" })

-- on quit
tray:shutdown()
```

`start` returns at once: the helper is started on the tray's own thread
(`modules/tray/worker.lua`), and nothing on the frame ever waits for it (`THREADING.md`).
`update()` returns what the helper said since the last frame, as plain tables:

| Event | Fields | Meaning |
|---|---|---|
| `ready` | `backend`, `pid` | the icon is in the tray |
| `activated` | | the icon was clicked (left click; the right click opens the menu) |
| `chosen` | `id` | a menu item was chosen |
| `error` | `message`, `fatal` | the helper reported a failure (a bad command, the tray host went away) |
| `exited` | `code`, `reason`, `expected` | the helper is gone. `expected` after `stop`/`shutdown`; otherwise it died, and `reason` has its exit code and last stderr line |

These are facts from outside the simulation: dispatch a command for each (`THREADING.md`,
rule 3), so a replay sees the same click on the same tick without a tray.

**A dead helper is reported, never raised.** The program keeps running; `status()` says what
happened; `start()` starts a new helper, which gets the current icon, tooltip, title, menu
and visibility (the tray keeps them, so calls made before `start` or while no helper runs
are not lost). Commands sent while no helper runs are not queued: the next helper gets the
current state instead.

## Can this machine show one?

```lua
tray:available()      -- nil the first time: a probe starts on the tray's thread
-- after an update or two:
tray:available()      -- true | false
tray:status().reason  -- why not: "no StatusNotifierWatcher on the session bus"
```

The probe runs the helper with `--probe`. A program that cannot show a tray decides the
fallback (keep the window open, a menu entry instead); the module draws nothing.

## API

- `Tray.new(opts)`: `id` (the program's id for the tray host, default `"ai-wright"`), `title`,
  `tooltip`, `icon` (an icon-theme name such as `"mail-unread"`, or an absolute path to a PNG
  or SVG), `menu`, `visible` (default true), `helper` (an argv list to run instead of the
  platform's helper), `platform`, `grace` (seconds a helper gets to quit before it is killed,
  default 1), `log` (`function(event, fields)`, default `modules.core.log.warn`). Starts
  nothing.
- `tray:available()` -> `nil | true | false`.
- `tray:start()` -> `true`, or `false, why`.
- `tray:set({ icon, tooltip, title })`: any of the three.
- `tray:set_menu(items)`: `{ id, label, enabled, checked }` or `{ separator = true }`. `label`
  defaults to the id, `enabled` to true; `checked` is nil (no check mark) or a boolean. The
  helper does not toggle a check item: the program owns the value and sends the menu again. No
  submenus. A missing or repeated id raises.
- `tray:show()`, `tray:hide()`: hide takes the icon out of the tray; the helper keeps running.
- `tray:update()` -> a list of events. Once per frame.
- `tray:status()` -> `{ state, available, reason, backend, pid, error, code, applied, sent,
  unsent, malformed, visible, menu }`. `state` is `idle`, `starting`, `ready`, `dead` or
  `stopped`; `applied` counts the commands the helper confirmed, per command.
- `tray:stop()`: stop the helper, keep the thread for a later `start`.
- `tray:shutdown(timeout)` -> `events, ended`: stop the helper and the thread, waiting at most
  `timeout` seconds (default grace + 2). Call it on quit.

## The protocol

One JSON object per line, UTF-8, in both directions. `modules/tray/protocol.lua` is the
reference: `Protocol.command` builds a line, `Protocol.decode` reads one and never raises.

Program to helper (stdin):

```
{"cmd":"set","icon":"mail-unread","tooltip":"3 unread","title":"Notes"}     any of the three
{"cmd":"menu","items":[{"id":"open","label":"Open","enabled":true},{"separator":true},
                       {"id":"mute","label":"Mute","enabled":true,"checked":true}]}
{"cmd":"show"}   {"cmd":"hide"}   {"cmd":"quit"}
```

Helper to program (stdout):

```
{"event":"ready","backend":"sni","pid":1234,"protocol":1}    the icon is shown
{"event":"activated"}                                        the icon was clicked
{"event":"chosen","id":"open"}                               an enabled item was chosen
{"event":"applied","cmd":"menu"}                             a command took effect
{"event":"error","message":"...","fatal":false}              fatal: it exits next
{"event":"probe","ok":true,"backend":"sni"}                  only with --probe; or
{"event":"probe","ok":false,"reason":"..."}                  ... exit 1
```

The launcher around the helper (`modules/tray/host.lua`) adds two lines of its own to the
same stream: `{"event":"spawned","pid":N}` (its shell) and `{"event":"exited","code":N}` when
the helper ends, however it ends.

A helper must:

- take `--id PROGRAM_ID` and `--probe`;
- accept commands at any time, before it is ready too, and apply the latest state;
- write one line per event and flush it;
- exit 0 on `quit` **and when stdin reaches end-of-file**: that is how it learns the program has
  quit or died, so it never outlives the program;
- answer a line it cannot parse with an `error` event and carry on;
- exit 3 (after a fatal `error`) when no tray can be shown.

The program drops and logs any line that is not one of these (`status().malformed` counts them).

## How it runs

The tray's thread starts the helper under a small `sh` launcher with `io.popen(launcher, "w")`,
so the program holds the write end of the helper's stdin. The helper's stdout and stderr go to two
files in a fresh private directory (`mktemp -d`, mode 0700), and the thread reads what was
appended every 30 ms: a read never blocks on the helper, and no thread holds a stdio lock
while it waits (the stall described at the top of `modules/video/process.lua`).

When the helper ends, the launcher writes the `exited` line and then runs `cat >/dev/null`
until the program closes the pipe, so a command written to a helper that has just died is drained
rather than raising SIGPIPE, which would kill the program. `shutdown` sends `quit`, waits `grace`
seconds, then sends TERM and at last KILL, and closes the pipe; if the program dies instead, the
pipe closes by itself, the helper reads end-of-file and exits, and so does the launcher.
Nothing is left running either way.

## The Linux helper

`love modules/tray/helpers/linux` is the helper: a LÖVE directory whose `conf.lua` switches off
the window and every module it does not use. It shows a StatusNotifierItem with a
`com.canonical.dbusmenu` menu, written directly over D-Bus with GIO
(`modules/core/gio.lua`). This is what libappindicator does underneath. KDE Plasma, GNOME with
the AppIndicator extension, XFCE, Cinnamon, MATE, LXQt, waybar and most panels host it.

It needs:

- a session bus with a `StatusNotifierWatcher` on it. Without one, `available()` is false and
  says so. A desktop that only offers the older XEmbed tray (a bare X11 window manager with a
  stand-alone tray, GNOME without the extension) shows no icon;
- `libglib-2.0`, `libgobject-2.0` and `libgio-2.0`;
- for an icon given as an image path, `libgdk_pixbuf-2.0`. The pixels (at most 64x64) are sent
  to the host along with the file's directory as a theme path; without the library only the name
  and theme path are sent. An icon name is looked up in the icon theme by the host.

**Which LÖVE runs it.** The one running the program. A fused program (the program appended to the
LÖVE executable) can only run itself, so for one the helper is started with `$LOVE_BIN`, or
else `love` from the `PATH`; without either, `available()` is false with the reason.

**Packaging.** `tools/package.sh` keeps `modules/tray` and adds `modules/core`, which is all
the helper needs. In a `.love` archive another process cannot read the files, so the helper is
copied to a private temporary directory first (`Host.HELPERS.linux.files` lists what is copied)
and removed when the tray shuts down.

## Tests

- `modules/tray/tests/protocol_suite.lua`: commands, menus, decoding and malformed lines.
- `modules/tray/tests/menu_suite.lua`: the helper's commands, menu properties, clicks and icon
  setting as data, and the copy of the helper out of a `.love` archive.
- `modules/tray/tests/tray_suite.lua`: the whole path with a fake helper
  (`fake_helper.sh`, a shell script speaking the protocol): ready, menu updates, an item
  chosen, an icon click, a helper that dies (reported, the program carries on, it restarts), a
  helper that cannot be run, quit on shutdown, a helper that ignores quit and is killed,
  stdin closed alone, a write to a dead helper, malformed lines logged and dropped, the probe
  saying no.
- `modules/tray/tests/live_suite.lua`: the real helper and the desktop's tray, only with
  `AI_WRIGHT_TRAY_LIVE=1` (it shows an icon for half a second). With `busctl` it reads the menu
  back over D-Bus and calls `Activate` and a menu `Event` as the panel would, and checks that
  they arrive as `activated` and `chosen`.

```sh
love . --test modules.tray.tests.tray_suite
AI_WRIGHT_TRAY_LIVE=1 love . --test modules.tray.tests.live_suite
```

## Adding a platform

A helper for macOS or Windows is a program that speaks the protocol above. Add it under
`modules/tray/helpers/`, add it to `Host.HELPERS` in `modules/tray/host.lua`, and let
`Tray.new` stop refusing the platform. An entry is either a LÖVE directory
(`{ script = "modules/tray/helpers/NAME", files = { ... } }`, `files` being everything it
requires) or one script for another interpreter (`{ interpreter = "...", script = "..." }`).
On Windows the launcher also needs a non-`sh` version (`host.lua` is POSIX). Do not ship one
that has not been run on its platform; the fake-helper suite shows what it must do.

Possible shapes: a LÖVE helper that calls the platform's own API through LuaJIT's FFI
(`Shell_NotifyIcon` on Windows, `NSStatusItem` through the Objective-C runtime on macOS), or on
Windows a PowerShell script with `System.Windows.Forms.NotifyIcon`.

## Limits

- Linux and the BSDs only. macOS and Windows: no helper yet.
- StatusNotifierItem only: no XEmbed (X11 status icon) fallback.
- The helper is a LÖVE process: it takes a LÖVE's memory, and a fraction of a second to start.
- One level of menu: no submenus, no icons on items.
- A check item is not toggled by the helper; the program sends the new menu.
- `hide` on the `sni` backend releases the item's bus name, which removes it from the host;
  `show` registers it again.
- Hosts differ in what a left click does: most send `Activate`; some (GNOME's extension, in
  some settings) open the menu instead, and no `activated` arrives.
- If the launcher's shell itself is killed from outside while the program writes, SIGPIPE can still
  end the program; the launcher is never killed by this module except on `shutdown`, after `quit`.
