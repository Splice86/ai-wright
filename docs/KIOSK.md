# Kiosk: a program on an unattended touch panel

`modules/kiosk` turns an ai-wright program into a wall panel: an IoT dashboard, a door display, a
room booking screen. It fills a chosen display, hides the cursor for fingers, keeps the
screen awake while in use, dims and then blanks it when nobody is there, and makes sure the
touch that wakes it does not also press a button. It refuses to quit (Alt+F4, the close
button, an Escape-to-quit, a stray SIGTERM) unless an admin taps a corner five times and
types a PIN. A small supervisor script restarts the program when it crashes, hangs or is
killed, and a generator writes the systemd unit or autostart entry that starts it at login.

It is optional and separate from `modules/core`. A program that is a kiosk copies
`modules/kiosk` beside `modules/core`, and `tools/kiosk-run.sh`, `tools/kiosk-install.sh` and
`tools/kiosk-gen/` beside its own tools. One that is not carries nothing.

## The pieces

| Piece | What it decides | Kind |
|---|---|---|
| `idle.lua` | awake, dim, blank; which input wakes it and that the waking input is swallowed; the schedule | pure, time passed in |
| `cursor.lua` | whether the mouse cursor shows | pure |
| `window.lua` | which display to fill, as `setMode` arguments | pure (the window module is passed in) |
| `admin.lua` | the corner gesture, the PIN, the lockout | pure, time passed in |
| `pin.lua` | the PIN entry screen (a password field, OK, Cancel, the on-screen number pad) | presentation |
| `adapter.lua` | wraps the program's LÖVE callbacks and applies all of the above | LÖVE edge |
| `autostart.lua`, `cli.lua` | the systemd --user unit and the XDG autostart entry, as text | pure / file writer |
| `tools/kiosk-run.sh` | the supervisor: run, restart with backoff, give up, log, reason file | shell |
| `tools/kiosk-install.sh` | prints (default), writes or installs the autostart files | shell |

## Wiring it into a program

In `main.lua`, **after** the program's `love.*` callbacks are defined and **before** `host.dev`:

```lua
local Kiosk = require("modules.kiosk")
local kiosk = Kiosk.install({
  window = { display = 1 },                       -- or "HDMI-A-1", or a part of a name; false: leave the window
  idle = { dim_after = 120, blank_after = 600,    -- seconds without input; false turns a stage off
           schedule = { { from = "22:00", to = "07:00", dim_after = 20, blank_after = 120, dimmed = true } } },
  cursor = "auto",                                -- "auto" | "hide" | "show"
  admin = { corner = "top_left", taps = 5, within = 3, pin = "2468" },   -- or false: no way out at all
  backend = backend,                              -- the program's ai-wright backend, for the PIN entry
})

dev = host.dev({ ... })                           -- after: the dev panel still gets ` first in a dev run
```

If the program uses the on-demand loop (`modules/core/loop.lua`, as `programs/starter` does), add the
kiosk to `needs_frame`, so a panel that is drawing nothing still dims on time and writes its
heartbeat:

```lua
local function needs_frame(_, now)
  ...
  return kiosk:needs_frame(now) or desktop:needs_frame(now)
end
```

That is all. The program's own code does not change: the kiosk sits in front of its callbacks.

### What each part does

- **Window.** `setMode` to the display's desktop size, `fullscreen = true`,
  `fullscreentype = "desktop"` (no mode switch), borderless. A display that is not found
  falls back to display 1 and logs why (`kiosk_window`). Display sleep (the screensaver and
  DPMS) is off while the panel is awake or dim and allowed again while it is blank, so the
  monitor can power down (`sleep_when_blank = false` keeps it on).
- **Idle.** After `dim_after` seconds without input a black overlay (`dim_alpha`, 0.65) is
  drawn over the program; after `blank_after` the program is not drawn at all, only black, and the
  cursor is hidden. The program's `update` keeps running (a dashboard keeps its data fresh). A
  panel with a backlight can also lower it: pass `brightness = Kiosk.Adapter.sysfs_backlight
  ("/sys/class/backlight/<name>")` (it is called with 1, `1 - dim_alpha` and 0).
- **The waking input does nothing else.** On a dim or blank screen, a touch, a click, a key,
  a wheel or a mouse move wakes it and is swallowed, together with the rest of that finger,
  button or key (its moves, its release, the character a key types). A press that begins
  within `wake_guard` (0.4 s) of the wake is swallowed too: a touch panel that reports itself
  as a mouse sends a move just before the press, and LÖVE sends a touch and an emulated mouse
  press for one finger.
- **Schedule.** A list of windows as data. Inside one (it may wrap midnight) its
  `dim_after`/`blank_after` replace the defaults, and `dimmed = true` draws even the awake
  screen at the dim level (a panel that is dim all night and still works). The first window
  that contains the time wins.
- **Cursor.** `auto` starts hidden, hides on a touch, and shows once a real mouse (not one
  LÖVE emulated from a touch) has travelled 8 px or clicked.
- **Lock.** Quit events are dropped at the event queue, so Alt+F4, the window's close button,
  a program's Escape-to-quit, `love.event.quit()` and SIGTERM/SIGINT (SDL turns those into a
  quit event) do nothing. A quit goes through when the admin PIN was right, when the
  supervisor is stopping (its stop file exists), or after `kiosk:allow_quit()`.
  `lock = "auto"` (the default) does not lock a development run (`modules/core/dev` present
  and neither `AI_WRIGHT_DEV=0` nor `--no-dev`), so the agent can stop and restart it; a
  packaged build, or a run started by the generated unit (it sets `AI_WRIGHT_DEV=0`), is
  locked. `lock = true` locks every run.
- **Admin exit.** `taps` (5) presses inside the `size` (96 px) square of `corner` within
  `within` (3) seconds open the PIN entry over the program; the press that completes the gesture
  does not reach the program. While the entry is open the program gets no input. The right PIN exits
  with code 0 (so the supervisor and systemd stop; `on_unlock = function(kiosk) ... end`
  replaces that). Three wrong PINs refuse every PIN for `lockout` (60) seconds; an entry
  nobody types in closes after `pin_timeout` (30) seconds. `pin = false`: the gesture alone
  exits (a panel behind a locked door). Keep the corner free of controls: the first four taps
  reach whatever is there.
- **Automated runs** (`--drive`, `--shot`, `--test`, `--spec`) are left completely alone,
  so plans and screenshots behave as before. `active = true` forces it on (a screenshot
  harness of the dimmed state).

The kiosk object: `kiosk:state()` ("awake" | "dim" | "blank"), `kiosk:snapshot()` (for
`program_state`), `kiosk:activity()` (keep it awake: an agent acting, a doorbell event),
`kiosk:allow_quit()`, `kiosk:needs_frame(now)`, `kiosk:tick(now)`.
`Kiosk.last_exit()` returns why the previous run ended (below), for the program to show or send.

### In a development run

Install the kiosk before `host.dev`: the dev layer then wraps the kiosk's callbacks, so `` ` ``
opens the panel, the bridge and every `program_*` tool work, and an error in the program is still
contained (`DEV_PLATFORM.md`, "When the program breaks"). Agent actions through the bridge do
not pass through LÖVE's callbacks, so they do not wake the screen; call `kiosk:activity()`
if they should. With the default `lock = "auto"` a dev run can be quit as usual.

## The supervisor: `tools/kiosk-run.sh`

```sh
tools/kiosk-run.sh /home/pi/hall-panel                 # runs: love /home/pi/hall-panel
tools/kiosk-run.sh --name hall --max-restarts 10 /home/pi/hall-panel --page 2
```

- **Exit 0** from the program (the admin exit, or the program deciding to end): the supervisor stops,
  exit 0.
- **Anything else** (a crash, 70; a timeout, 71; any other code; a signal; a hang it found)
  is logged and written to the reason file, and the program is started again after a backoff
  that doubles: `--backoff` (1 s), 2, 4 ... up to `--backoff-max` (60 s).
- **More than `--max-restarts` (5) restarts in `--window` (600 s)**: it gives up with exit 1.
- **Hangs**: the kiosk writes a heartbeat file every 5 s (from `update`, or `needs_frame` in
  the on-demand loop). When it is older than `--stale` (60 s), the program is sent TERM and,
  after `--grace` (5 s), KILL, and restarted (reason `hang`). A program that never wrote a
  heartbeat is not checked. The dev platform's own hang watchdog exists only in development
  runs; this one covers release builds.
- **Being stopped** (TERM, INT or HUP to the supervisor, as `systemctl --user stop` does): it
  creates the stop file, which lets the locked program quit, sends TERM, then KILL after the
  grace period, and exits 0.
- **Under systemd with `Type=notify`** (`NOTIFY_SOCKET` set and `systemd-notify` present):
  `READY=1` once, then `WATCHDOG=1` while the program is alive and its heartbeat fresh.

Files (the directories are created, mode 0700):

| Path | What |
|---|---|
| `$XDG_STATE_HOME/ai-wright-kiosk/NAME/kiosk.log` (`--state`) | one line per start, exit, restart, hang, stop; rotated at 1 MB |
| `.../last-exit.json` | `{"name","reason","exit","ran","restarts","time","error"}`; `error` is the crash handler's document (`crash.lua`) |
| `$XDG_RUNTIME_DIR/ai-wright-kiosk-NAME/` (`--runtime`, tmpfs; `/tmp/...` without `XDG_RUNTIME_DIR`) | `heartbeat`, `stop`, `error.json`: written often, kept off the SD card. Made 0700; a directory that is a link, someone else's, or writable by others is refused (exit 2) |

The program gets `AI_WRIGHT_ERROR_FILE`, `AI_WRIGHT_KIOSK_HEARTBEAT`, `AI_WRIGHT_KIOSK_STOP` and
`AI_WRIGHT_KIOSK_REASON` in its environment; the kiosk module reads them.

## Autostart

`tools/kiosk-install.sh` writes one of two things. Use **one**, never both (both would start
the panel twice):

- **systemd --user unit** (`~/.config/systemd/user/ai-wright-kiosk-NAME.service`), for a
  session that starts `graphical-session.target` (GNOME, KDE, most systemd desktops). Its
  logs are in the journal; systemd restarts the supervisor if it gives up.
- **XDG autostart entry** (`~/.config/autostart/ai-wright-kiosk-NAME.desktop`), for sessions
  that do not (Raspberry Pi OS's labwc and wayfire, LXDE). The supervisor's own restarts
  still apply; nothing restarts it after it gives up.

```sh
tools/kiosk-install.sh /home/pi/hall-panel                     # PRINT both files; changes nothing
tools/kiosk-install.sh --out /tmp/kiosk-files /home/pi/hall-panel   # write them under a directory
tools/kiosk-install.sh --install /home/pi/hall-panel           # write the unit under ~/.config
tools/kiosk-install.sh --install --enable /home/pi/hall-panel  # ... and systemctl --user enable it
tools/kiosk-install.sh --install --kind desktop /home/pi/hall-panel # the autostart entry instead
```

Options: `--name`, `--love PATH`, `--watchdog SECONDS` (Type=notify + WatchdogSec; use at
least 10), `--dev` (keep the dev panel), `--env NAME=VALUE`, `--run-opt WORD` (passed to
`kiosk-run.sh`, e.g. `--run-opt --stale --run-opt 30`). The Lua side is
`Kiosk.Autostart.files{ name, program, runner, ... }`.

The unit's defaults: `Restart=on-failure`, `RestartSec=5`, `StartLimitIntervalSec=600` with
`StartLimitBurst=5`, `KillMode=mixed` (TERM to the supervisor only, which lets the program quit),
`TimeoutStopSec=15`, `NoNewPrivileges=yes`, `UMask=0077`, `Environment=AI_WRIGHT_DEV=0` (no dev
panel or bridge on the panel), `WantedBy=graphical-session.target`.

**Who installs it.** Writing into `~/.config` and enabling a unit changes the machine: the
agent only does it when the human has said to, for this machine. Otherwise the agent prints
the files (`kiosk-install.sh PROGRAM`) and tells the human the one command to run.

## Setting up a Raspberry Pi (or any Linux panel), step by step

1. **System.** Raspberry Pi OS (Desktop) or any Linux desktop. Create a user for the panel
   without sudo (`sudo adduser panel`); everything below runs as that user.
2. **LÖVE.** `sudo apt install love` (11.4 or newer; `love --version`).
3. **The program.** Copy the program (with `modules/core` and `modules/kiosk`) and the toolkit's
   `tools/kiosk-run.sh`, `tools/kiosk-install.sh` and `tools/kiosk-gen/` to the panel, e.g.
   `/home/panel/hall-panel` and `/home/panel/ai-wright/tools`, with `modules/kiosk` also in
   `/home/panel/ai-wright/modules` (`kiosk-install.sh` loads it from beside its `tools/`). Make them readable only by the
   panel user (`chmod -R go-rwx /home/panel`): the PIN is in the program's source or config.
4. **Log in automatically** to the desktop as that user (`sudo raspi-config` → System
   Options → Boot / Auto Login → Desktop Autologin; or the display manager's autologin).
5. **Turn off the desktop's own screen blanking** (`raspi-config` → Display Options → Screen
   Blanking → No): the kiosk dims and blanks, and lets the display sleep when blank.
6. **Try it by hand** from a terminal on the panel:
   `~/ai-wright/tools/kiosk-run.sh ~/hall-panel`. Check the display, a tap, the admin exit
   (five taps top left, the PIN): the supervisor stops. `~/.local/state/ai-wright-kiosk/hall-panel/kiosk.log` shows what happened.
7. **Autostart.** On Raspberry Pi OS (labwc/wayfire):
   `~/ai-wright/tools/kiosk-install.sh --install --kind desktop ~/hall-panel`. On a systemd
   desktop: `~/ai-wright/tools/kiosk-install.sh --install --enable ~/hall-panel`. Reboot.
8. **Rotation and touch.** Rotate the display in the desktop's screen settings; the touch
   input follows on current Raspberry Pi OS. A touch panel that reports itself as a mouse
   works too (the wake guard covers it); give the program `Desktop.new{ keyboard = "focus" }` if it
   has text fields (`TOUCH.md`).
9. **Backlight (optional).** For a display with `/sys/class/backlight/<name>` (the official
   7" display: `10-0045` or `rpi_backlight`), let the panel user write it:
   `echo 'SUBSYSTEM=="backlight", RUN+="/bin/chmod 0666 /sys/class/backlight/%k/brightness"' | sudo tee /etc/udev/rules.d/90-backlight.rules`,
   reboot, and pass `brightness = Kiosk.Adapter.sysfs_backlight("/sys/class/backlight/10-0045")`.

To stop it for maintenance: the admin exit, or `systemctl --user stop ai-wright-kiosk-NAME`
over ssh. To remove it: `systemctl --user disable ai-wright-kiosk-NAME` and delete the file,
or delete the `.desktop` file.

## Security notes

- **The lock is a convenience, not a boundary.** It stops a passer-by from closing the program by
  touch or with a stray keyboard. It does not stop the compositor's own shortcuts (Alt+Tab,
  the Super key, Ctrl+Alt+F1 virtual terminals, Ctrl+Alt+Backspace), which a program cannot see:
  disable them in the compositor's configuration (labwc: `~/.config/labwc/rc.xml`), or do
  not attach a keyboard. Anyone with a USB port and time owns the machine: lock the case.
- **The PIN** is in the program's configuration as plain text: keep the program directory readable
  only by the panel user (step 3). Wrong PINs are rate limited (3, then 60 s). Pick a PIN that
  is not the building's door code.
- **No dev platform on the panel.** The generated files set `AI_WRIGHT_DEV=0`: no `` ` ``
  panel, no bridge, no file watcher. A packaged build has none at all. With `--dev` the
  panel and the agent's bridge are live on the wall: use it only while setting up.
- **The panel user** needs no sudo and no group beyond what the display needs. The unit runs
  with `NoNewPrivileges=yes` and `UMask=0077`; the supervisor's files are 0700/0600.
- **The reason file** contains the error message and traceback (source paths, no secrets
  unless the program put them in an error). Send it only where you would send a log.

## Testing

`love . --test modules.kiosk.tests.idle_suite` and the rest, all on worker threads:
`idle_suite` (dim, blank, wake, the swallowed waking touch, keys, the schedule),
`cursor_suite` (the cursor; display choice), `admin_suite` (the gesture, PIN, lockout; the
PIN entry screen pressed everywhere, by mouse and by finger), `autostart_suite` (golden unit
and desktop text; `kiosk-install.sh` in a temporary directory with a stub `systemctl`),
`supervisor_suite` (`kiosk-run.sh` with stub programs: restart on a crash, backoff, give up, a
signal, a hang, being stopped, the reason file, watchdog pings; under sh and bash), and
`adapter_suite` (the LÖVE edge with a fake `love`: what reaches the program, the overlay, the
quit lock, the admin exit end to end, the heartbeat).

## Limits

- Brightness is a black overlay unless a sysfs backlight is given; DDC/CI monitors and
  Wayland brightness protocols are not handled.
- A hang before the first heartbeat (5 s after start) is not detected by the supervisor.
- Display sleep uses SDL's screensaver inhibit; on Wayland it needs a compositor with the
  idle-inhibit protocol.
- The schedule has no days of the week.
