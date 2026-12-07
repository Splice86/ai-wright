-- Multi-window by process: launch another LÖVE instance and give it a state file and an
-- action queue.
--
-- This is deliberately not a widget manager. A second LÖVE process has its own Lua heap,
-- GPU context, event loop and focus. That is exactly what an independent window wants and
-- exactly what shared document editing does not want. Use `windows.lua` when several windows
-- must share widget state; use this when a real OS window is worth an IPC boundary.
--
-- The host owns the executable and source path. The library never calls love.*.

local fileio = require("modules.core.fileio")
local json = require("modules.core.json")
local rect = require("modules.core.rect")
local text = require("modules.core.text")

local procwindow = {}

--- "posix" or "windows". Only POSIX is implemented and tested (README.md, "Platforms and limitations");
--- the Windows branch below is a placeholder.
local function default_platform()
  if jit and jit.os == "Windows" then return "windows" end
  return "posix"
end

--- Quote one word for the shell that will run the command.
---
--- POSIX: a word of safe characters stays bare; anything else is single-quoted, and inside single quotes
--- *nothing* is special, so `$(...)`, backticks and `;` in a path cannot run. (Double quotes would not do:
--- `$` and backticks still expand inside them.) A backslash is not a safe
--- character on POSIX: bare, it escapes the next one.
local function quote(value, platform)
  value = tostring(value)
  if platform == "windows" then
    if value:match("^[%w%._%-/\\:]+$") then return value end
    return '"' .. (value:gsub('"', '\\"')) .. '"'
  end
  if value:match("^[%w%._%-/:]+$") then return value end
  return "'" .. (value:gsub("'", "'\\''")) .. "'"
end

procwindow.quote = quote

--- Build the child command. `source` is the directory or .love passed to the love binary.
function procwindow.command(opts)
  assert(opts.source, "procwindow needs a source path")
  assert(opts.id, "procwindow needs a window id")
  local platform = opts.platform or default_platform()
  local function q(value) return quote(value, platform) end
  local parts = {
    q(opts.binary or "love"),
    q(opts.source),
    "--window", q(opts.id),
    "--state", q(opts.state or (opts.id .. ".state.json")),
    "--actions", q(opts.actions or (opts.id .. ".actions.jsonl")),
  }
  if opts.lease then
    parts[#parts + 1] = "--lease"
    parts[#parts + 1] = q(opts.lease)
  end
  for _, arg in ipairs(opts.args or {}) do
    parts[#parts + 1] = q(arg)
  end
  return table.concat(parts, " ")
end

--- Launch detached. `opts.run(command)` lets a test or a host replace the shell call.
--- Returns true and the command, or nil and an error string.
function procwindow.spawn(opts)
  local command = procwindow.command(opts)
  if opts.run then
    local ok, err = opts.run(command)
    if ok == false then return nil, err or "spawn failed" end
    return true, command
  end
  local platform = opts.platform or default_platform()
  local shell
  if platform == "windows" then
    shell = 'start "" ' .. command
  else
    shell = command .. " >/dev/null 2>&1 &"
  end
  local ok = os.execute(shell)
  if ok == nil or ok == false then return nil, "could not launch " .. command end
  return true, command
end

--- Parse `--window`, `--state`, `--actions` in a child process. Safe to call with nil.
function procwindow.parse_args(argv)
  local parsed = {}
  argv = argv or {}
  for index, value in ipairs(argv) do
    local key = tostring(value)
    if key == "--window" then parsed.id = argv[index + 1]
    elseif key == "--state" then parsed.state = argv[index + 1]
    elseif key == "--actions" then parsed.actions = argv[index + 1]
    elseif key == "--lease" then parsed.lease = argv[index + 1]
    end
  end
  return parsed
end

function procwindow.write_state(path, state)
  return fileio.write_atomic(path, json.encode(state) .. "\n")
end

function procwindow.read_state(path)
  local payload = fileio.read_all(path)
  if not payload then return nil end
  local ok, state = pcall(json.decode, payload)
  if not ok then return nil end
  return state
end

function procwindow.append_action(path, id, action, value)
  return fileio.append_line(path, json.encode({ id = id, action = action, value = value }))
end

--- Take all queued actions, once each. A child can call this each frame; an action appended while it
--- runs is delivered by the next call (`fileio.take_lines`).
function procwindow.read_actions(path)
  local out = {}
  for _, line in ipairs(fileio.take_lines(path)) do
    local ok, event = pcall(json.decode, line)
    if ok and type(event) == "table" then out[#out + 1] = event end
  end
  return out
end

--- Soft modal across processes: a lease file plus a heartbeat.
---
--- The child writes `{owner, label, heartbeat}`; the parent treats a fresh lease as a modal
--- overlay and sends no input to its own widgets. A release removes the lease; a crashed child
--- stops refreshing it, so the parent unlocks after `timeout` seconds. This is a **soft** lock:
--- the window manager can still move or close either window, and the child is a separate focus
--- tree. It is the right tool for an independent setup/log/preview window, never for a dialog
--- that must be truly modal in one window (`ai-wright.dialog` / an in-process layer owns that).
function procwindow.read_lease(path)
  local lease = procwindow.read_state(path)
  if type(lease) ~= "table" or type(lease.heartbeat) ~= "number" then return nil end
  return lease
end

function procwindow.locked(path, now, timeout)
  local lease = procwindow.read_lease(path)
  if not lease then return nil end
  if (now or os.time()) - lease.heartbeat > (timeout or 8) then return nil end
  return lease
end

function procwindow.lease(path, opts)
  opts = opts or {}
  local owner = opts.owner or ("window-" .. tostring(os.time()) .. "-" .. tostring(math.random(1, 1000000)))
  local lease = { version = 1, owner = owner, label = opts.label or "another window",
    heartbeat = os.time() }
  local self = { path = path, owner = owner }

  function self:touch()
    lease.heartbeat = os.time()
    return procwindow.write_state(path, lease)
  end

  function self:release()
    local current = procwindow.read_lease(path)
    if current and current.owner == owner then os.remove(path) end
  end

  self:touch()
  return self
end

--- Draw the parent side of a lease. Returns true while another process owns the foreground.
--- Call it after the shell has painted and before `ui:end_frame`, the same place an in-process
--- modal is drawn; `dismiss` is deliberately inert and there is no outside-click close.
function procwindow.parent_gate(ui, path, opts)
  opts = opts or {}
  local lease = procwindow.locked(path, os.time(), opts.timeout or 8)
  if not lease then return false end
  local t = ui.theme
  local gate_id = "procwindow:gate:" .. tostring(path)
  local title = opts.title or tostring(lease.label)
  local message = opts.message or "This window is locked until that process closes or releases its lease."
  local panel = rect.align(ui:root(), math.min(440, ui.width - t.space.xl * 2), 132, 0.5, 0.5)
  ui.backend.set_color(t.color.overlay)
  ui.backend.rect("fill", 0, 0, ui.width, ui.height)
  ui:begin_layer({
    id = gate_id, rect = ui:root(),
    capture = true, modal = true, keyboard = true,
    dismiss = function() end,
  })
  ui:zone({ id = gate_id, rect = ui:root(), role = "dialog", label = title,
    cursor = opts.on_click and "hand" or nil })
  if opts.on_click and ui:clicked(gate_id) then opts.on_click() end
  ui.backend.set_color(t.color.panel)
  ui.backend.rect("fill", panel.x, panel.y, panel.w, panel.h, t.radius)
  ui.backend.set_color(t.color.line_strong)
  ui.backend.rect("line", panel.x + 0.5, panel.y + 0.5, panel.w - 1, panel.h - 1, t.radius)
  text.draw(ui.backend, title, panel.x + t.space.lg,
    panel.y + t.space.lg, { font = t.font.title, color = t.color.ink })
  text.paragraph(ui.backend, message,
    panel.x + t.space.lg, panel.y + t.space.lg + text.line_height(t.font.title) + t.space.sm,
    panel.w - t.space.lg * 2, { font = t.font.small, color = t.color.mute })
  ui:end_layer()
  return true
end

return procwindow
