-- Thread body for modules/tray/tray.lua: owns the tray helper process for its whole life.
--
-- Started with (requests, replies, package.path). Takes requests from its own channel:
--   { op = "probe", helper, platform }       -> { kind = "probe", ok, backend, reason }
--   { op = "start", helper, platform, id }   -> { kind = "started" } or { kind = "failed", error }
--   { op = "send", line }         -> nothing, or { kind = "unsent", error } when it could not
--   { op = "stop", grace }        -> { kind = "stopped", stderr }
--   { op = "quit", grace }        -> stops the helper, then ends the thread
-- While a helper runs it reads its output every `POLL` seconds and answers
--   { kind = "event", event }      a line that decoded (modules/tray/protocol.lua)
--   { kind = "malformed", line, why }
-- `helper` is the helper's base argv; without one, the platform's own (`Host.default_argv`).
-- Probing adds `--probe`, starting adds `--id ID`. When the launcher reports the helper's
-- exit, the stderr tail is added to that `exited` event.
--
-- Boundaries: the only place the helper process lives. Plain tables cross back.
local requests, replies, search_path = ...

if type(search_path) == "string" and search_path ~= "" then package.path = search_path end
require("love.timer")

local Host = require("modules.tray.host")
local Protocol = require("modules.tray.protocol")

local POLL = 0.03

local proc = nil
local script_dir = nil       -- where a helper inside a .love archive is copied, made once

-- The helper's argv with `extra` words after it, or nil and why.
local function argv(request, extra)
  local base, why = request.helper, nil
  if not base then
    if not script_dir then script_dir = Host.private_dir() end
    base, why = Host.default_argv(request.platform, script_dir)
    if not base then return nil, why end
  end
  local out = {}
  for _, word in ipairs(base) do out[#out + 1] = word end
  for _, word in ipairs(extra) do out[#out + 1] = word end
  return out
end

local function deliver(lines, stderr)
  for _, line in ipairs(lines) do
    local event, why = Protocol.decode(line)
    if event then
      if event.event == "exited" then event.stderr = stderr or (proc and proc:stderr()) or "" end
      replies:push({ kind = "event", event = event })
    else
      replies:push({ kind = "malformed", line = line:sub(1, 300), why = why })
    end
  end
end

local function stop(grace)
  if not proc then return end
  local lines, stderr = proc:stop(grace)
  deliver(lines, stderr)
  proc = nil
  replies:push({ kind = "stopped", stderr = stderr })
end

while true do
  local request = requests:demand(proc and POLL or nil)
  if type(request) == "table" then
    if request.op == "probe" then
      local words, why = argv(request, { "--probe" })
      local ok, result = false, why
      if words then ok, result = pcall(Host.probe, words) end
      if ok then
        replies:push({ kind = "probe", ok = result.ok, backend = result.backend, reason = result.reason })
      elseif not words then
        replies:push({ kind = "probe", ok = false, reason = why })
      else
        replies:push({ kind = "probe", ok = false, reason = "tray probe: " .. tostring(result) })
      end
    elseif request.op == "start" then
      stop(request.grace)
      local words, why = argv(request, { "--id", request.id or "ai-wright" })
      local started = nil
      if words then started, why = Host.spawn({ argv = words }) end
      if started then
        proc = started
        replies:push({ kind = "started" })
      else
        replies:push({ kind = "failed", error = why })
      end
    elseif request.op == "send" then
      local ok, why = false, "not running"
      if proc then ok, why = proc:write(request.line) end
      if not ok then replies:push({ kind = "unsent", error = why }) end
    elseif request.op == "stop" then
      stop(request.grace)
    elseif request.op == "quit" then
      stop(request.grace)
      break
    end
  end
  if proc then
    local lines = proc:poll()
    local exited = proc.code ~= nil
    if exited then
      -- The helper is gone: collect what is left and close the launcher.
      local rest, stderr = proc:stop(0)
      for _, line in ipairs(rest) do lines[#lines + 1] = line end
      proc = nil
      deliver(lines, stderr)
    else
      deliver(lines)
    end
  end
end

Host.remove_dir(script_dir)
