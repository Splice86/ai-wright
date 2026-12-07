-- Machine-readable index of modules.kiosk, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.kiosk.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "presentation" (draws with ai-wright widgets), "adapter" (LÖVE, files,
--- processes)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "kiosk"

Manifest.modules = {
  {
    name = "kiosk", path = "modules/kiosk/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: Kiosk.install(opts) and lazy access to the pieces (Kiosk.Idle, Kiosk.Admin, ...).",
    entry = "Kiosk.install(opts) -> kiosk; Kiosk.last_exit(); Kiosk.Idle / Cursor / Window / Admin / Autostart / Pin / Adapter / Cli",
    dependencies = { "none" }, tests = "modules/kiosk/tests/adapter_suite.lua",
  },
  {
    name = "kiosk.idle", path = "modules/kiosk/idle.lua", kind = "pure", deterministic = true,
    summary = "Awake, dim, blank as a state machine over time passed in; the waking input (and the rest of its press) is swallowed; a schedule as data.",
    entry = "Idle.new{dim_after, blank_after, dim_alpha, wake_guard, schedule}; update(now, clock) -> state, changed; input(kind, source, now, clock) -> pass; overlay(); next_change(now, clock); activity(now); parse_time; clock_of",
    dependencies = { "none" }, tests = "modules/kiosk/tests/idle_suite.lua",
  },
  {
    name = "kiosk.cursor", path = "modules/kiosk/cursor.lua", kind = "pure", deterministic = true,
    summary = "Whether the mouse cursor shows: hidden for fingers, shown once a real mouse travels a few pixels.",
    entry = "Cursor.new{mode = auto|hide|show, show_after, start}; touch(); mouse(dx, dy); click(); visible()",
    dependencies = { "none" }, tests = "modules/kiosk/tests/cursor_suite.lua",
  },
  {
    name = "kiosk.window", path = "modules/kiosk/window.lua", kind = "pure", deterministic = true,
    summary = "Which display to fill (by index or name, falling back to 1) as setMode arguments; applying them through a window module passed in.",
    entry = "Window.plan(opts, displays) -> {width, height, flags, display, fallback, why}; displays(love.window); apply(plan, love.window); open(opts, love.window)",
    dependencies = { "none" }, tests = "modules/kiosk/tests/cursor_suite.lua",
  },
  {
    name = "kiosk.admin", path = "modules/kiosk/admin.lua", kind = "pure", deterministic = true,
    summary = "The way out of a locked kiosk: N taps in a corner within T seconds, then a PIN, with a lockout after wrong PINs.",
    entry = "Admin.new{corner, size, taps, within, pin, attempts, lockout, pin_timeout}; tap(x, y, w, h, now); submit(pin, now); cancel(); update(now); may_quit(); state()",
    dependencies = { "none" }, tests = "modules/kiosk/tests/admin_suite.lua",
  },
  {
    name = "kiosk.pin", path = "modules/kiosk/pin.lua", kind = "presentation", deterministic = true,
    summary = "The PIN entry: a password field, OK and Cancel over the program, with the on-screen number pad.",
    entry = "Pin.draw(ui, {value, message, first}) -> action ('submit' | 'cancel' | nil), value",
    dependencies = { "core.field", "core.osk", "core.widgets" }, tests = "modules/kiosk/tests/admin_suite.lua",
  },
  {
    name = "kiosk.autostart", path = "modules/kiosk/autostart.lua", kind = "pure", deterministic = true,
    summary = "The systemd --user unit and the XDG autostart entry that run the supervisor for a program, as text.",
    entry = "Autostart.files{name, program, runner, love, args, runner_args, kind, watchdog, dev, env}; unit(opts); desktop(opts); command(opts); slug(name)",
    dependencies = { "none" }, tests = "modules/kiosk/tests/autostart_suite.lua",
  },
  {
    name = "kiosk.cli", path = "modules/kiosk/cli.lua", kind = "adapter", deterministic = true,
    summary = "The generator behind tools/kiosk-install.sh: arguments in, the files printed or written under a directory.",
    entry = "Cli.main(argv, out, err) -> exit code; Cli.parse(argv)",
    dependencies = { "kiosk.autostart" }, tests = "modules/kiosk/tests/autostart_suite.lua",
  },
  {
    name = "kiosk.adapter", path = "modules/kiosk/adapter.lua", kind = "adapter", deterministic = false,
    summary = "The LÖVE edge: wraps the program's callbacks for idle, cursor, admin exit and the quit lock; full screen, display sleep, heartbeat.",
    entry = "Adapter.install{window, idle, cursor, admin, lock, on_unlock, brightness, backend, active} -> kiosk; kiosk:needs_frame(now); tick(now); activity(); allow_quit(); state(); snapshot(); last_exit(); sysfs_backlight(dir)",
    dependencies = { "kiosk.idle", "kiosk.cursor", "kiosk.window", "kiosk.admin", "kiosk.pin", "core (Ui, for the PIN entry)" },
    tests = "modules/kiosk/tests/adapter_suite.lua",
  },
  {
    name = "tools/kiosk-run.sh", path = "tools/kiosk-run.sh", kind = "adapter", deterministic = false,
    summary = "The supervisor: runs love PROGRAM, restarts it after a crash, a signal or a stale heartbeat with doubling backoff, gives up after N restarts in a window, logs, writes last-exit.json, stops on exit 0.",
    entry = "tools/kiosk-run.sh [--name --love --state --runtime --max-restarts --window --backoff --backoff-max --stale --poll --grace] PROGRAM [ARGS] | --cmd COMMAND [ARGS]",
    dependencies = { "POSIX sh", "awk", "stat", "systemd-notify (optional)" }, tests = "modules/kiosk/tests/supervisor_suite.lua",
  },
}

return Manifest
