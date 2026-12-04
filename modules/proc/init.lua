-- modules.proc: run another program and know exactly how it went. Arguments are a list (no shell),
-- every run has a time limit, ending one ends everything it started, and output is captured up to a
-- limit. Linux only so far; `available()` says. docs/PROC.md is the guide.
--
--   local proc = require("modules.proc")
--
--   -- Wait for it (on a worker: jobs:run("modules.proc", "run", options)):
--   local result = proc.run({ argv = { "git", "status", "--short" }, cwd = dir, timeout = 20 })
--   if result.ok then use(result.out) else report(result.status, result.message, result.err) end
--
--   -- Or start it and look in every frame, without waiting:
--   local handle, failed = proc.start({ argv = { "rsync", "-a", from, to }, timeout = 600 })
--   local result = handle and handle:poll() or failed      -- nil while it runs
--   handle:kill()                                          -- ask it to end; poll() until it has
--
-- A RESULT is plain data:
--   status     "exited" | "signalled" | "timed_out" | "cancelled" | "not_started" | "lost"
--   ok         true only for "exited" with code 0
--   code       the exit code ("exited")
--   signal     the signal number that ended it (when a signal did)
--   out, err   what it wrote to stdout and stderr, each up to `max_output` bytes
--   out_truncated, err_truncated    true when there was more
--   unread_input    true when it ended, or closed its stdin, before taking all of `input`
--   still_running   true when it had not ended KILL_WAIT_MS after SIGKILL (stuck in the kernel):
--              nothing more is known; it is collected later if it ever ends
--   ms         how long it ran
--   message    one line saying what happened
--
-- OPTIONS
--   argv        required: { program, argument, ... }. A program without a slash is looked up on PATH.
--   timeout     seconds before it is ended; default 30; false for no limit
--   grace       seconds between asking it to end (SIGTERM) and forcing it (SIGKILL); default 2
--   cwd         its working directory
--   env         { NAME = "value", OTHER = false }: set or remove, on top of this process's environment
--   clear_env   true: start from an empty environment instead
--   input       a string for its stdin; without it stdin is empty
--   max_output  bytes kept of each of stdout and stderr (a whole number); default 1048576
--   on_output   function(stream, text), "out" or "err", called from poll as output arrives, all of
--               it, past max_output too. It may call handle:kill(); wait and close raise there
--
-- Options that cannot be right (no argv, a NUL byte, an unknown name) raise: they are a mistake in the
-- program. Everything that can happen at run time comes back as a result.
--
-- Boundaries: an adapter. It starts processes and moves bytes; it decides nothing about what a
-- program's output means. It never logs: arguments, environment and input may hold secrets.
local posix = require("modules.proc.posix")

local proc = {}
local Handle = {}
Handle.__index = Handle

local DEFAULT_TIMEOUT, DEFAULT_GRACE, DEFAULT_OUTPUT = 30, 2, 1024 * 1024
-- After the program itself has ended, how long to keep reading from something it left running that
-- still holds its stdout or stderr.
local LINGER_MS = 200
-- One poll reads at most this much from each stream, so a program that never stops writing cannot
-- keep a frame, or the check of its own time limit, waiting.
local READS_PER_POLL = 16
local SLICE_MS = 20
-- How long to wait for a program to end after SIGKILL. Only a process stuck in the kernel (in a
-- driver, on a dead network mount) outlives SIGKILL; it is not waited for forever.
local KILL_WAIT_MS = 5000

local KNOWN = { argv = true, timeout = true, grace = true, cwd = true, env = true, clear_env = true,
  input = true, max_output = true, on_output = true }

--- Whether programs can be run here: true, or false and why.
function proc.available()
  return posix.load()
end

local function text(value, what)
  if type(value) ~= "string" then error("proc: " .. what .. " must be a string, got " .. type(value), 0) end
  if value:find("\0", 1, true) then error("proc: " .. what .. " holds a NUL byte", 0) end
  return value
end

local function seconds(value, default, what)
  if value == nil then return default end
  if type(value) ~= "number" or not (value >= 0) or value == math.huge then
    error("proc: " .. what .. " must be a number of seconds, zero or more", 0)
  end
  return value
end

-- Check the options and give back a plain, complete copy.
local function prepare(options)
  if type(options) ~= "table" then error("proc: options must be a table", 0) end
  for name in pairs(options) do
    if not KNOWN[name] then error("proc: unknown option " .. tostring(name), 0) end
  end
  if type(options.argv) ~= "table" or #options.argv == 0 then error("proc: argv must be a non-empty list", 0) end
  local argv, count = {}, 0
  for _ in pairs(options.argv) do count = count + 1 end
  if count ~= #options.argv then error("proc: argv must be a list with no holes or names", 0) end
  for index, value in ipairs(options.argv) do argv[index] = text(value, "argv[" .. index .. "]") end
  if argv[1] == "" then error("proc: argv[1] names no program", 0) end

  local timeout
  if options.timeout ~= false then timeout = seconds(options.timeout, DEFAULT_TIMEOUT, "timeout") end
  local out = {
    argv = argv, timeout = timeout, grace = seconds(options.grace, DEFAULT_GRACE, "grace"),
    cwd = options.cwd ~= nil and text(options.cwd, "cwd") or nil,
    clear_env = options.clear_env == true, env = {},
  }
  if options.input ~= nil then
    if type(options.input) ~= "string" then error("proc: input must be a string", 0) end
    out.input = options.input
  end
  local limit = options.max_output
  if limit == nil then limit = DEFAULT_OUTPUT end
  if type(limit) ~= "number" or not (limit >= 0) or (limit ~= math.huge and limit % 1 ~= 0) then
    error("proc: max_output must be a whole number of bytes, zero or more", 0)
  end
  out.max_output = limit
  if options.on_output ~= nil and type(options.on_output) ~= "function" then
    error("proc: on_output must be a function", 0)
  end
  out.on_output = options.on_output
  if options.clear_env ~= nil and type(options.clear_env) ~= "boolean" then
    error("proc: clear_env must be true or false", 0)
  end
  if options.env ~= nil and type(options.env) ~= "table" then error("proc: env must be a table", 0) end
  for name, value in pairs(options.env or {}) do
    text(name, "an environment name")
    if name == "" or name:find("=", 1, true) then error("proc: not an environment name: " .. name, 0) end
    if value ~= false then text(value, "env." .. name) end
    out.env[name] = value
  end
  return out
end

local function environment(options)
  local out = {}
  if not options.clear_env then
    for _, entry in ipairs(posix.environment()) do
      local name = entry:match("^([^=]*)=")
      if name and options.env[name] == nil then out[#out + 1] = entry end
    end
  end
  local names = {}
  for name, value in pairs(options.env) do
    if value ~= false then names[#names + 1] = name end
  end
  table.sort(names)
  for _, name in ipairs(names) do out[#out + 1] = name .. "=" .. options.env[name] end
  return out
end

local function not_started(why)
  return { status = "not_started", ok = false, out = "", err = "", out_truncated = false, err_truncated = false,
    unread_input = false, still_running = false, ms = 0, message = why }
end

--- Start a program and return its handle at once. When it cannot be started: nil and a result with
--- status "not_started".
function proc.start(options)
  local wanted = prepare(options)
  local ok, why = posix.load()
  if not ok then return nil, not_started(why) end
  posix.sweep()
  local child, failed = posix.spawn(wanted.argv, environment(wanted), wanted.cwd)
  if not child then return nil, not_started(failed) end

  local handle = setmetatable({
    pid = child.pid,
    program = wanted.argv[1],
    started = posix.now(),
    timeout = wanted.timeout,
    grace_ms = wanted.grace * 1000,
    limit = wanted.max_output,
    on_output = wanted.on_output,
    input = wanted.input,
    sent = 0,
    unread_input = false,
    state = { reaped = false },
    fds = { stdin = child.stdin, out = child.stdout, err = child.stderr },
    chunks = { out = {}, err = {} },
    size = { out = 0, err = 0 },
    truncated = { out = false, err = false },
  }, Handle)
  -- A handle that is dropped while its program runs ends the program, so nothing is left behind.
  local ffi = require("ffi")
  local pid, fds, state = child.pid, handle.fds, handle.state
  handle.guard = ffi.gc(ffi.new("char[1]"), function()
    for name, fd in pairs(fds) do posix.close(fd); fds[name] = nil end
    -- Once collected, the number may belong to another process: leave it alone.
    if not state.reaped then posix.destroy(pid) end
  end)
  if not handle.input or handle.input == "" then handle:shut("stdin") end
  return handle
end

-- Close one of our descriptors, once.
function Handle:shut(name)
  local fd = self.fds[name]
  if fd then
    posix.close(fd)
    self.fds[name] = nil
  end
end

-- Keep what fits under the limit, mark the rest as dropped, and pass all of it to on_output.
function Handle:keep(stream, data)
  local room = self.limit - self.size[stream]
  if #data > room then
    self.truncated[stream] = true
    if room > 0 then
      self.chunks[stream][#self.chunks[stream] + 1] = data:sub(1, room)
      self.size[stream] = self.size[stream] + room
    end
  else
    self.chunks[stream][#self.chunks[stream] + 1] = data
    self.size[stream] = self.size[stream] + #data
  end
  if self.on_output then
    local ok, why = pcall(self.on_output, stream, data)
    if not ok then
      -- The caller's mistake must not leave the program running unwatched.
      self.on_output, self.callback_error = nil, tostring(why)
    end
  end
end

-- Read what is waiting on one output stream, a bounded amount per call.
function Handle:drain(stream)
  for _ = 1, READS_PER_POLL do
    local fd = self.fds[stream]
    if not fd then return end
    local data = posix.read(fd)
    if data == nil then return self:shut(stream) end
    if data == "" then return end
    self:keep(stream, data)
  end
end

-- Write as much of `input` as the child will take now; close its stdin when all is in, or it refuses more.
function Handle:feed()
  while self.fds.stdin do
    local taken = posix.send(self.fds.stdin, self.input, self.sent)
    if not taken then
      self.unread_input = true
      return self:shut("stdin")
    end
    self.sent = self.sent + taken
    if self.sent >= #self.input then return self:shut("stdin") end
    if taken == 0 then return end
  end
end

-- Collect the program's exit if it has ended. Until this has seen the exit, the number is still
-- the program's (a zombie keeps it), so signalling the group cannot reach another process.
function Handle:notice(now)
  if self.exit then return end
  self.exit = posix.reap(self.pid)
  if self.exit then
    self.ended, self.state.reaped = now, true
    -- Whatever the program left in its group goes with it when we are the ones ending it. At
    -- once: the group's number stays ours only while something is still in the group. Not when
    -- something else collected the program: then the number may already be another's.
    if self.reason and not self.exit.lost then posix.signal_group(self.pid, posix.SIGKILL) end
  end
end

-- Begin ending the program: SIGTERM now (and SIGCONT, so a stopped program can act on it),
-- SIGKILL after the grace. Not when it has already ended: that exit is the result.
function Handle:terminate(reason)
  self:notice(posix.now())
  if self.reason or self.exit then return end
  self.reason = reason
  self.force_at = posix.now() + self.grace_ms
  posix.signal_group(self.pid, posix.SIGTERM)
  posix.signal_group(self.pid, posix.SIGCONT)
end

local function seconds_text(value)
  return (string.format("%.3f", value):gsub("%.?0+$", ""))
end

-- Close everything, drop the finalizer, and build the result once the end is known.
function Handle:finish()
  if self.fds.stdin then self.unread_input = true end
  for _, name in ipairs({ "stdin", "out", "err" }) do self:shut(name) end
  require("ffi").gc(self.guard, nil)

  local exit = self.exit
  local result = {
    out = table.concat(self.chunks.out), err = table.concat(self.chunks.err),
    out_truncated = self.truncated.out, err_truncated = self.truncated.err,
    unread_input = self.unread_input, ms = math.floor(self.ended - self.started + 0.5),
    code = exit.code, signal = exit.signal, ok = false, still_running = exit.stuck == true,
  }
  if exit.stuck then
    result.status = self.reason
    result.message = self.program .. (self.reason == "timed_out" and " passed its time limit" or " was asked to end")
      .. " but had not ended " .. seconds_text(KILL_WAIT_MS / 1000) .. " s after SIGKILL; it may still be running"
  elseif self.reason == "timed_out" then
    result.status = "timed_out"
    result.message = self.program .. " was ended after its time limit of " .. seconds_text(self.timeout) .. " s"
  elseif self.reason == "cancelled" then
    result.status = "cancelled"
    result.message = self.program .. " was ended on request"
  elseif exit.lost then
    result.status = "lost"
    result.message = self.program .. " ended, but " .. exit.lost
  elseif exit.signal then
    result.status = "signalled"
    result.message = self.program .. " was ended by signal " .. exit.signal
  else
    result.status = "exited"
    result.ok = exit.code == 0
    result.message = self.program .. " exited with code " .. exit.code
  end
  if self.callback_error then
    result.ok = false
    result.message = result.message .. "; on_output failed: " .. self.callback_error
  end
  -- A program that was ended on request, or for time, may still have exited with a code of its own;
  -- the status says why it ended, and `ok` stays false.
  self.result, self.chunks = result, nil
  return result
end

-- One round: move bytes, enforce the limits, notice the end. Waits at most `wait_ms` for something.
function Handle:step(wait_ms)
  local watch = {}
  if self.fds.out then watch[#watch + 1] = { self.fds.out, "read" } end
  if self.fds.err then watch[#watch + 1] = { self.fds.err, "read" } end
  if self.fds.stdin then watch[#watch + 1] = { self.fds.stdin, "write" } end
  posix.wait(watch, wait_ms)

  if self.fds.stdin then self:feed() end
  self:drain("out")
  self:drain("err")

  local now = posix.now()
  self:notice(now)
  if not self.exit then
    if not self.reason and self.timeout and now - self.started >= self.timeout * 1000 then
      self:terminate("timed_out")
    elseif self.force_at and now >= self.force_at then
      self.killed_at = self.killed_at or now
      if now - self.killed_at >= KILL_WAIT_MS then
        -- Give up waiting, but not on collecting it: it is adopted, and its number stays taken.
        posix.adopt(self.pid)
        self.exit, self.ended, self.state.reaped = { stuck = true }, now, true
        return self:finish()
      end
      posix.signal_group(self.pid, posix.SIGKILL)
      self.force_at = now + 100
    end
    return nil
  end
  if (self.fds.out or self.fds.err) and now - self.ended < LINGER_MS then return nil end
  self:drain("out")
  self:drain("err")
  return self:finish()
end

--- Look in on the program, waiting at most `wait` seconds (default 0: not at all). Returns the
--- result once it has ended (and the same result from then on), or nil while it runs. Time limits and
--- input only advance while this is called.
function Handle:poll(wait)
  if wait ~= nil and (type(wait) ~= "number" or not (wait >= 0)) then
    error("proc: poll waits a number of seconds, zero or more", 2)
  end
  if self.result then return self.result end
  if self.polling then return nil end          -- called from inside its own on_output
  self.polling = true
  local deadline = posix.now() + (wait or 0) * 1000
  local result
  repeat
    local left = deadline - posix.now()
    result = self:step(math.max(0, math.min(left, SLICE_MS)))
  until result or left <= 0
  self.polling = false
  return result
end

--- Wait for the program to end and return its result. With `timeout = false` this waits as long
--- as the program does.
function Handle:wait()
  if self.polling and not self.result then
    error("proc: wait and close cannot be called from inside on_output; call kill there", 2)
  end
  while true do
    local result = self:poll(1)
    if result then return result end
  end
end

--- Ask the program, and everything it started, to end: SIGTERM now and SIGKILL after the grace. It
--- has ended when `poll` or `wait` returns the result. Does nothing once it has ended.
function Handle:kill()
  if not self.result then self:terminate("cancelled") end
end

--- Whether the result is not in yet.
function Handle:running()
  return self.result == nil
end

--- End the program if it is still running, wait for that, and return the result. Safe to call twice.
function Handle:close()
  if self.result then return self.result end
  self:kill()
  return self:wait()
end

--- Run a program to its end and return the result. It waits, so call it on a worker in a program
--- with a window. `context` is what `modules.core.jobs` passes: cancelling the job then ends the
--- program. An error from `on_output` is reported in the result.
function proc.run(options, context)
  local handle, failed = proc.start(options)
  if not handle then return failed end
  while true do
    local result = handle:poll(0.05)
    if result then return result end
    if context and context.cancelled() then handle:kill() end
  end
end

return proc
