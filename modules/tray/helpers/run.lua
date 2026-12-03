-- tray.helpers.run: the tray helper's life: arguments, probe, then stdin commands and D-Bus until
-- told to quit. `modules/tray/helpers/linux/` is the LÖVE directory that runs it; the protocol is in
-- docs/TRAY.md.
--
--   love modules/tray/helpers/linux [--id PROGRAM_ID]    run
--   love modules/tray/helpers/linux --probe              print the probe event and exit 0 or 1
--
-- Exit codes: 0 quit or stdin closed; 1 the probe said no; 2 bad arguments; 3 no tray could be shown.
--
-- Boundaries: the helper process's edge: stdin, stdout and the main loop.
local json = require("modules.core.json")
local gio = require("modules.core.gio")
local Menu = require("modules.tray.helpers.menu")
local Sni = require("modules.tray.helpers.sni")

local Run = {}

local function emit(event)
  io.stdout:write(json.encode(event), "\n")
  io.stdout:flush()
end

--- Run the helper with `argv`. Returns the exit code.
function Run.main(argv)
  local options = Menu.parse_args(argv)
  if not options or not Menu.valid_text(options.id) then
    io.stderr:write(Menu.USAGE, "\n")
    return 2
  end

  local bus, why = Sni.available()
  if options.probe then
    if bus then
      emit({ event = "probe", ok = true, backend = "sni", protocol = Menu.PROTOCOL })
      return 0
    end
    emit({ event = "probe", ok = false, reason = why })
    return 1
  end
  if not bus then
    emit({ event = "error", message = why, fatal = true })
    return 3
  end

  local model = Menu.model(options.id)
  local made, tray = pcall(Sni.new, model, bus, emit)
  if not made then
    emit({ event = "error", message = "could not export the tray icon: " .. tostring(tray), fatal = true })
    return 3
  end

  local running, pending = true, ""
  local function handle(line)
    local result = Menu.command(model, line)
    if result.changed then
      local ok, problem = pcall(tray.changed, tray, result.changed)
      if not ok then
        emit({ event = "error", message = result.event.cmd .. " failed: " .. tostring(problem) })
        return
      end
    end
    if result.event then emit(result.event) end
    if result.quit then running = false end
  end

  gio.watch_fd(0, function()
    local chunk = gio.read(0)
    if chunk == "" then
      running = false                       -- stdin closed: the program is gone
      return false
    end
    pending = pending .. chunk
    local from = 1
    while true do
      local newline = pending:find("\n", from, true)
      if not newline then break end
      local line = pending:sub(from, newline - 1)
      from = newline + 1
      if line:find("%S") then handle(line) end
    end
    pending = pending:sub(from)
    return true
  end)

  tray:start()
  while running do gio.iterate(true) end
  gio.flush(bus)
  return 0
end

return Run
