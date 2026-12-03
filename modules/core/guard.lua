-- modules/core/guard.lua -- run a function contained: an error comes back as data, and a call that runs
-- too long is interrupted where it can be.
--
--   local guard = Guard.new({ hang_seconds = 5 })
--   local ok, failure = guard:call("update", program.update, dt)
--   if not ok then report(failure) end     -- { message, traceback, where, file, line, hang, seconds }
--
-- This is what lets a development run survive a runtime error in new code: the dev layer
-- (`modules/core/dev`) calls the program's update, draw and input through one guard, and turns a
-- failure into a ledger record, a rollback or an error screen instead of a dead process. A
-- release build does not use it unless the program does (then an error still reaches `crash.lua`).
--
-- The hang check is a count hook (`debug.sethook`), installed only for the duration of a call: every
-- `check_every` VM instructions it reads the clock, and past `hang_seconds` it raises
-- "frame exceeded 5s (possible infinite loop) at file:line". **Under LuaJIT a hook only runs in the
-- interpreter**: a loop the JIT has compiled never checks it, and neither does a C call. The guard
-- interrupts what it can (interpreted code, which includes code the JIT refuses: closures created in a
-- loop, some library calls); the rest is the job of a watchdog outside the Lua state
-- (`modules/core/dev/watchdog.lua`), which can detect and report but not interrupt. The hook costs
-- nothing measurable in compiled code and a few percent in interpreted code (see docs/DEV_PLATFORM.md).
--
-- A hook already set by someone else (a debugger) is left alone: that call runs without the hang check.
-- A call made while another is running (nested) is not contained again: the outer call owns the failure.
local Guard = {}
Guard.__index = Guard

local unpack = table.unpack or unpack
local function pack(...) return { n = select("#", ...), ... } end

Guard.HANG_SECONDS = 5
Guard.CHECK_EVERY = 100000

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- The file and line an error points at: from the message (`file.lua:12: ...`), else the first frame of the
--- traceback that is not this module or C. Returns file, line (a number), or nil.
function Guard.locate(message, traceback)
  local file, line = tostring(message or ""):match("^([^:\n]+%.lua):(%d+):")
  if file then return file, tonumber(line) end
  for candidate, number in tostring(traceback or ""):gmatch("\n%s*([^:\n]+):(%d+):") do
    if not candidate:find("guard.lua", 1, true) and candidate ~= "[C]" then return candidate, tonumber(number) end
  end
  return nil
end

--- opts.hang_seconds   seconds one call may run before the hook interrupts it (default 5; false: no hook)
--- opts.check_every    VM instructions between clock reads (default 100000)
--- opts.clock          a seconds clock (default LÖVE's timer, else os.clock)
--- opts.debug          the `debug` library (a spec passes its own `sethook`/`gethook`)
function Guard.new(opts)
  opts = opts or {}
  local hang = opts.hang_seconds
  if hang == nil then hang = Guard.HANG_SECONDS end
  local self = setmetatable({
    hang = hang or nil,
    check_every = opts.check_every or Guard.CHECK_EVERY,
    clock = opts.clock or default_clock,
    debug = opts.debug or debug,
    depth = 0,
    started = 0,
    hung = nil,
    calls = 0,
    failures = 0,
  }, Guard)
  local clock, dbg = self.clock, self.debug
  self.hook_fn = function()
    local elapsed = clock() - self.started
    if self.hang and elapsed > self.hang then
      -- Once: the handler and what follows run unhooked. (A program's own pcall around the loop can swallow
      -- this error, as it can any error; then only the watchdog thread sees the hang.)
      dbg.sethook()
      local info = dbg.getinfo(2, "Sl")
      local at = info and (tostring(info.short_src) .. ":" .. tostring(info.currentline)) or "?"
      self.hung = { seconds = elapsed, at = at, file = info and info.short_src, line = info and info.currentline }
      error(string.format("frame exceeded %gs (possible infinite loop) at %s", self.hang, at), 0)
    end
  end
  self.handler = function(e)
    local message = tostring(e)
    return { message = message, traceback = debug.traceback(message, 2) }
  end
  return self
end

--- The call running now is still making progress (a long main-thread test between its cases): its hang
--- timer starts again. Does nothing outside a call.
function Guard:pulse()
  if self.depth > 0 then self.started = self.clock() end
end

--- The guard whose call is running now, if any (one call at a time: the main thread's frame).
Guard.current = nil

--- Run `fn(...)`, which is known to block (a native file dialog waiting for the person), with the hang
--- check stood down: the count hook is off for its duration, the running guard's timer starts again after
--- it, and `Guard.on_block(true|false)` (the dev layer points it at the watchdog) is told before and after.
--- Outside a guarded call it is a plain call. Returns what `fn` returns; an error in it is raised as usual.
function Guard.blocking(fn, ...)
  local guard = Guard.current
  if not guard then return fn(...) end
  local hook, mask, count = guard.debug.gethook()
  local ours = hook == guard.hook_fn
  if ours then guard.debug.sethook() end
  if guard.on_block then pcall(guard.on_block, true) end
  local results = pack(pcall(fn, ...))
  if guard.on_block then pcall(guard.on_block, false) end
  guard.started = guard.clock()
  if ours then guard.debug.sethook(hook, mask, count) end
  if not results[1] then error(results[2], 0) end
  return unpack(results, 2, results.n)
end

--- Call `fn(...)` contained. Returns true, or false and the failure:
--- `{ message, traceback, where, file, line, hang = true|nil, seconds }`.
function Guard:call(where, fn, ...)
  if self.depth > 0 then
    fn(...)                         -- nested: an error goes to the outer call
    return true
  end
  self.depth = 1
  Guard.current = self
  self.calls = self.calls + 1
  self.hung = nil
  self.started = self.clock()
  local hooked = false
  if self.hang then
    if self.debug.gethook() == nil then
      self.debug.sethook(self.hook_fn, "", self.check_every)
      hooked = true
    end
  end
  local ok, failure = xpcall(fn, self.handler, ...)
  if hooked then self.debug.sethook() end
  self.depth = 0
  if Guard.current == self then Guard.current = nil end
  if ok then return true end
  self.failures = self.failures + 1
  -- An error inside the handler itself (out of memory, a stack overflow) arrives as a plain value.
  if type(failure) ~= "table" then failure = { message = tostring(failure), traceback = tostring(failure) } end
  failure.where = where
  failure.seconds = self.clock() - self.started
  if self.hung then
    failure.hang = true
    failure.file, failure.line = self.hung.file, self.hung.line
  else
    failure.file, failure.line = Guard.locate(failure.message, failure.traceback)
  end
  return false, failure
end

return Guard
