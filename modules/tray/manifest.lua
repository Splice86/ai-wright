-- Machine-readable index of modules.tray, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.tray.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no I/O), "adapter" (processes, threads), "service" (main-thread state)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "tray"

-- The helper processes this package starts, and where they have been run.
Manifest.helpers = {
  linux = { program = "python3 modules/tray/helpers/linux.py", needs = "python3-gi (PyGObject); a StatusNotifierWatcher on the session bus, or X11 for Gtk.StatusIcon",
    tested = { "Linux x64, KDE Plasma 6 (Wayland), StatusNotifierItem" } },
  macos = false, windows = false,     -- not written yet: docs/TRAY.md, "Adding a platform"
}

Manifest.modules = {
  {
    name = "tray", path = "modules/tray/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: Tray.new, Tray.platform, and lazy access to Protocol and Host.",
    entry = "Tray.new{id, title, tooltip, icon, menu, visible, helper, platform, grace, log}; Tray.Protocol; Tray.Host",
    dependencies = { "tray.tray" }, tests = "modules/tray/tests/tray_suite.lua",
  },
  {
    name = "tray.tray", path = "modules/tray/tray.lua", kind = "service", deterministic = false,
    summary = "A system-tray icon with a menu from the main thread: requests to the tray's own thread, helper events back as plain tables each frame, a dead helper reported and restartable.",
    entry = "Tray.new(opts) -> tray; tray:available() -> nil|bool; tray:start(); tray:set{icon, tooltip, title}; tray:set_menu(items); tray:show(); tray:hide(); tray:update() -> { {type='ready'|'activated'|'chosen'|'error'|'exited', ...} }; tray:status(); tray:stop(); tray:shutdown(timeout)",
    dependencies = { "love.thread", "tray.protocol", "tray.worker" }, tests = "modules/tray/tests/tray_suite.lua",
  },
  {
    name = "tray.protocol", path = "modules/tray/protocol.lua", kind = "pure", deterministic = true,
    summary = "The program-helper JSON-lines protocol as data: commands set/menu/show/hide/quit, events ready/activated/chosen/applied/error/probe and the launcher's spawned/exited; decode never raises.",
    entry = "Protocol.command(name, fields) -> line; Protocol.menu(items) -> items; Protocol.decode(line) -> event | nil, why; Protocol.VERSION",
    dependencies = { "core.json" }, tests = "modules/tray/tests/protocol_suite.lua",
  },
  {
    name = "tray.host", path = "modules/tray/host.lua", kind = "adapter", deterministic = false,
    summary = "The helper process on the tray's thread: a POSIX sh launcher that reports spawn and exit and keeps the pipe drained, stdout tailed from a private file, quit then TERM then KILL, the probe.",
    entry = "Host.spawn{argv, dir} -> proc{write(line), poll() -> lines, code, stderr(), stop(grace, {quit})}; Host.probe(argv); Host.launcher(argv, out, err); Host.default_argv(platform, dir)",
    dependencies = { "tray.protocol", "sh, mktemp, pkill" }, tests = "modules/tray/tests/tray_suite.lua",
  },
  {
    name = "tray.worker", path = "modules/tray/worker.lua", kind = "adapter", deterministic = false,
    summary = "The thread body: probes, starts and stops the helper, writes commands, decodes its lines.",
    entry = "started by tray:start / tray:available with (requests, replies, package.path)",
    dependencies = { "tray.host", "tray.protocol" }, tests = "modules/tray/tests/tray_suite.lua",
  },
}

return Manifest
