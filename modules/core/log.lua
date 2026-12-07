-- modules/core/log.lua -- a structured, crash-proof log for a window and the plan driving it.
--
-- A toolkit an agent drives is debugged from what it *wrote down*, not from what it looked like. So every
-- process records the moments that matter, one JSON object per line (JSONL), and the file is the same for a
-- person with `grep` and an agent with a parser:
--
--   {"t":"2026-11-02T16:55:14Z","ms":1840,"level":"info","event":"step","name":"notes","index":2,"ok":true}
--
-- Where it goes is the caller's to say: `--log-file PATH` (or `AI_WRIGHT_LOG_FILE`), `--log-level debug|info|warn|error`
-- (or `AI_WRIGHT_LOG_LEVEL`). With no file there is no file; `error` always also goes to stderr, so a failure is never
-- silent.
--
-- Three rules, so that a hung run can still be read:
--   * NEVER THROWS. A log line is not worth a crash, and a logger that raised inside the crash handler would
--     fall back to LÖVE's window that waits for a click.
--   * NEVER BUFFERED. Each line opens, appends and closes the file. A process that dies, is killed, or
--     `os.exit`s mid-frame has still written every line before it. (The cost is a few microseconds a line,
--     and the volume is a line per step or request, not per frame.)
--   * NO REQUIRES. Like `crash.lua` it is loadable from `conf.lua`, before `package.path` is arranged.
--
-- Events used across the toolkit (`name` is the window's id when it has one):
--   start      argv, cwd, platform, love, timeout        once, as the process begins
--   exit       code, reason                               once, as it ends (`host.exit`)
--   crash      error, traceback                           the error handler ran
--   timeout    seconds                                    the watchdog ended the process
--   step       index, action, window, ok, error           a plan step finished
--   request    seq, action, id, ok, error                 a window applied a request from a driver
--   remote     window, verb, ok, reason                   a driver's request was acknowledged
--   launch     window, command                            a plan started a process

local log = {}

log.LEVELS = { debug = 1, info = 2, warn = 3, error = 4 }

local state = {
  path = nil, level = "info", name = nil, write = nil, stderr = nil, started = nil, clock = nil,
}

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function quote(text)
  return '"' .. tostring(text):gsub('[%c"\\]', function(char)
    return ESCAPES[char] or string.format("\\u%04x", char:byte())
  end) .. '"'
end

-- Enough JSON for log fields: strings, numbers, booleans, and shallow tables. Anything else is its `tostring`.
local function encode(value, depth)
  local kind = type(value)
  if kind == "string" then return quote(value) end
  if kind == "boolean" then return tostring(value) end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return "null" end
    return string.format("%.14g", value)
  end
  if kind == "table" and (depth or 0) < 3 then
    local parts = {}
    if #value > 0 then
      for _, item in ipairs(value) do parts[#parts + 1] = encode(item, (depth or 0) + 1) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    for _, key in ipairs(keys) do
      parts[#parts + 1] = quote(key) .. ":" .. encode(value[key], (depth or 0) + 1)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return quote(tostring(value))
end

local function nonempty(value)
  if value == nil or value == "" then return nil end
  return value
end

local function option(argv, name)
  local found = nil
  for index, value in ipairs(argv or {}) do
    if value == name and argv[index + 1] ~= nil then found = argv[index + 1] end
  end
  return found
end

--- A wall clock in seconds: LÖVE's timer when there is one (sub-second), else `os.time`.
local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime end
  return os.time
end

--- Choose the sink. Safe to call again: the last call wins, so `conf.lua`'s early call is refined by `host.start`.
---   opts.argv, opts.getenv   where `--log-file` / `--log-level` and the environment variables are read
---   opts.path, opts.level    explicit values, which beat both
---   opts.name                the window's id, added to every line
---   opts.write(line)         replaces the file (a spec collects lines instead)
---   opts.stderr              where `error` is echoed (default `io.stderr`; `false` silences it)
---   opts.clock               a seconds clock, for a deterministic `ms`
--- Returns the file path, or nil.
function log.configure(opts)
  opts = opts or {}
  local getenv = opts.getenv or os.getenv
  state.path = opts.path or option(opts.argv, "--log-file") or nonempty(getenv("AI_WRIGHT_LOG_FILE"))
  local level = opts.level or option(opts.argv, "--log-level") or nonempty(getenv("AI_WRIGHT_LOG_LEVEL")) or "info"
  state.level = log.LEVELS[level] and level or "info"
  state.name = opts.name or state.name
  state.write = opts.write
  if opts.stderr == nil then state.stderr = io.stderr else state.stderr = opts.stderr or nil end
  state.clock = opts.clock or default_clock()
  state.started = state.clock()
  return state.path
end

--- Name this process's lines (a child learns its window id after `configure`).
function log.name(name)
  state.name = name
end

--- Where the log is going, for a report that points at it.
function log.path()
  return state.path
end

--- Record one event. Returns true when a line was written. Never raises.
--- `echo` forces (true) or suppresses (false) the stderr copy; by default only `error` is echoed.
function log.event(level, event, fields, echo)
  local ok, written = pcall(function()
    local rank = log.LEVELS[level] or log.LEVELS.info
    if rank < (log.LEVELS[state.level] or log.LEVELS.info) then return false end
    local clock = state.clock or default_clock()
    state.started = state.started or clock()
    local pieces = {
      '"t":' .. quote(os.date("!%Y-%m-%dT%H:%M:%SZ")),
      '"ms":' .. string.format("%d", math.floor((clock() - state.started) * 1000)),
      '"level":' .. quote(level),
      '"event":' .. quote(event),
    }
    if state.name then pieces[#pieces + 1] = '"name":' .. quote(state.name) end
    local keys = {}
    for key in pairs(fields or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
      pieces[#pieces + 1] = quote(key) .. ":" .. encode(fields[key], 0)
    end
    local line = "{" .. table.concat(pieces, ",") .. "}"
    if state.write then
      state.write(line)
    else
      if state.path then
        local handle = io.open(state.path, "ab")
        if handle then
          handle:write(line, "\n")
          handle:close()
        end
      end
      if (echo == nil and rank >= log.LEVELS.error or echo == true) and state.stderr then
        state.stderr:write("[ai-wright] " .. tostring(event) .. ": " .. tostring(fields and (fields.error or fields.reason) or "") .. "\n")
      end
    end
    return true
  end)
  return ok and written == true
end

function log.debug(event, fields) return log.event("debug", event, fields) end
function log.info(event, fields) return log.event("info", event, fields) end
function log.warn(event, fields) return log.event("warn", event, fields) end
function log.error(event, fields) return log.event("error", event, fields) end

--- The last `count` lines of a log file, for a report that should carry its own evidence. Missing file: `{}`.
function log.tail(path, count)
  local handle = path and io.open(path, "rb")
  if not handle then return {} end
  local text = handle:read("*a") or ""
  handle:close()
  local lines = {}
  for line in text:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
  local first = math.max(1, #lines - (count or 20) + 1)
  local out = {}
  for index = first, #lines do out[#out + 1] = lines[index] end
  return out
end

return log
