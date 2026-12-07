-- The hang watchdog: a thread that notices when the program's code has been running one call for too long.
--
-- The guard (`modules/core/guard.lua`) interrupts a long call from inside, with a count hook. Under LuaJIT
-- that hook never runs in compiled code or in a C call, so a tight loop the JIT compiled, or a blocking
-- call, freezes the window with nothing reported. This thread is the outside view: the main thread tells
-- it when it enters and leaves the program's code (`enter`, `leave`: one channel push each, ~0.1 us), and if
-- a call is still running after `hang_seconds` (+1 s for the hook to act first) the thread writes the fact
-- to the ledger and to the bridge. It cannot stop the main thread. After `exit_seconds` it ends the
-- process the way `crash.lua` does: the report on stderr, the error file (`--error-file`), exit code 70.
-- A frozen window that never reports is the one outcome this layer exists to prevent.
--
--   local dog = Watchdog.start({ dir = run_dir, run = id, hang_seconds = 5, exit_seconds = 30, error_file = path })
--   dog:enter("update"); program.update(dt); dog:leave()
--   dog:stop()                -- before LÖVE quits: a thread still running then is a crash on exit
--
-- A call known to block (a native file dialog) stands the watchdog down for its duration: `stand_down`,
-- reached through `Guard.blocking` (modules/core/guard.lua).
--
-- `Watchdog.start` returns nil where LÖVE has no thread module.
local Watchdog = {}
Watchdog.__index = Watchdog

-- The thread. It requires only what is safe off the main thread: json and crash (which requires nothing).
local THREAD = [==[
local control, beats, config = ...
if type(config.path) == "string" and config.path ~= "" then package.path = config.path end
require("love.timer")
local okjson, json = pcall(require, "modules.core.json")
local okcrash, crash = pcall(require, "modules.core.crash")

local function encode(value)
  if okjson then
    local ok, text = pcall(json.encode, value)
    if ok then return text end
  end
  return '{"kind":"error","event":"hang","level":"error"}'
end

local function append(path, record)
  local handle = io.open(path, "ab")
  if not handle then return end
  handle:write(encode(record), "\n")
  handle:close()
end

local seq = 0
local function report(event, data)
  seq = seq + 1
  local ts = os.date("!%Y-%m-%dT%H:%M:%SZ")
  local mono = math.floor(love.timer.getTime() * 1000)
  append(config.dir .. "/ledger.jsonl", { v = 1, seq = -seq, ts = ts, mono_ms = mono, run = config.run,
    name = config.name, level = "error", kind = "error", event = event, data = data, from = "watchdog" })
  append(config.dir .. "/to_bridge.jsonl", { v = 1, type = "event", kind = "error", name = event, data = data,
    ts = ts, mono_ms = mono, from = "watchdog" })
end

local inside, where, since, reported = false, nil, love.timer.getTime(), false
while true do
  local command = control:demand(config.poll)
  if command == "quit" then break end
  local changed = false
  local value = beats:pop()
  while value ~= nil do
    changed = true
    if value == false then inside = false else inside, where = true, value end
    value = beats:pop()
  end
  local now = love.timer.getTime()
  if changed then since, reported = now, false end
  local stuck = now - since
  if inside and not reported and stuck > config.hang + config.grace then
    reported = true
    report("hang", { where = where, seconds = math.floor(stuck * 10) / 10, interruptible = false,
      error = string.format("frame exceeded %gs in %s and could not be interrupted "
        .. "(a loop the JIT compiled, or a blocking C call)", config.hang, tostring(where)) })
  end
  if inside and config.exit and stuck > config.exit then
    local message = string.format("the program did not respond for %gs (stuck in %s: a loop the JIT compiled, "
      .. "or a blocking C call); the watchdog ended the process", config.exit, tostring(where))
    report("hang_exit", { where = where, seconds = math.floor(stuck * 10) / 10, error = message, exit = 70 })
    pcall(function()
      io.stderr:write((okcrash and crash.report(message) or message) .. "\n")
      io.stderr:flush()
    end)
    if config.error_file and okcrash then crash.write_file(config.error_file, message, message, 70) end
    -- `_exit`, not `os.exit`: the main thread is still running, and exit() would run LÖVE's teardown
    -- under it. FFI for one call, because nothing else in Lua can end a process from a second thread.
    pcall(function()
      local ffi = require("ffi")
      ffi.cdef("void _exit(int status);")
      ffi.C._exit(70)
    end)
    os.exit(70)
  end
end
]==]

--- opts.dir           the run directory (ledger.jsonl and to_bridge.jsonl are appended to)
--- opts.run, opts.name  the run id and process name written in its records
--- opts.hang_seconds  seconds in one call before the hang is reported (default 5)
--- opts.grace         seconds the guard's own hook gets first (default 1)
--- opts.exit_seconds  seconds in one call before the process is ended, or false (default 30)
--- opts.error_file    where the error document goes on that exit (`crash.error_file`)
--- opts.poll          seconds between the thread's looks (default 0.25)
function Watchdog.start(opts)
  opts = opts or {}
  if not (love and love.thread and love.thread.newThread and love.timer) then return nil end
  local control, beats = love.thread.newChannel(), love.thread.newChannel()
  local ok, thread = pcall(love.thread.newThread, THREAD)
  if not ok or not thread then return nil end
  local exit = opts.exit_seconds
  if exit == nil then exit = 30 end
  thread:start(control, beats, {
    dir = opts.dir or ".ai-wright/run", run = opts.run, name = opts.name or "program", path = package.path,
    hang = opts.hang_seconds or 5, grace = opts.grace or 1, exit = exit or nil,
    error_file = opts.error_file, poll = opts.poll or 0.25,
  })
  return setmetatable({ thread = thread, control = control, beats = beats, running = true }, Watchdog)
end

--- The main thread is about to run program code (`where`: "update", "draw", "keypressed", ...).
function Watchdog:enter(where)
  self.where, self.inside = where or "program", true
  if self.running then self.beats:push(self.where) end
end

--- The main thread is back from program code.
function Watchdog:leave()
  self.inside = false
  if self.running then self.beats:push(false) end
end

--- The call in progress is still making progress (between the cases of a long main-thread test, or back
--- from a call that was known to block): its timer starts again. Does nothing outside a call.
function Watchdog:pulse()
  if self.inside and self.running then self.beats:push(self.where) end
end

--- Stand down around a call known to block (a native file dialog): `stand_down(true)` before it, as if
--- the program had returned, and `stand_down(false)` after, which starts the call's timer again.
--- `Guard.blocking` does this through `guard.on_block`.
function Watchdog:stand_down(on)
  if not self.running then return end
  if on then
    if self.inside then self.beats:push(false) end
  elseif self.inside then
    self.beats:push(self.where)
  end
end

--- Has the thread died? Returns its error, or nil while it runs.
function Watchdog:error()
  if self.thread:isRunning() then return nil end
  return self.thread:getError() or (self.running and "the watchdog thread stopped") or nil
end

--- Stop the thread and wait (up to `wait` seconds, default 1) for it to end.
function Watchdog:stop(wait)
  if not self.running then return end
  self.running = false
  self.control:push("quit")
  local deadline = love.timer.getTime() + (wait or 1)
  while self.thread:isRunning() and love.timer.getTime() < deadline do love.timer.sleep(0.005) end
end

return Watchdog
