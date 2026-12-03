-- Jobs: run a pure function on a worker thread and collect the result later.
--
-- For work that is too slow for one frame and needs no window: generating a level, a long
-- path search, building a flow field, validating content, compressing a save, a network
-- request.
--
--   local Jobs = require("modules.core.jobs")
--   local jobs = Jobs.new()
--   local job = jobs:run("modules.program.gen.cave", "generate", { seed = 7, width = 128, height = 96 })
--   -- each frame:
--   jobs:update()
--   if job.done then
--     if job.ok then use(job.result) else log(job.error) end
--   end
--
-- `jobs:run(module, fn, args)` calls `require(module)[fn](args, ctx)` on another thread.
-- A thread is a separate Lua state: it cannot see the program's variables. `args` and the
-- result are plain data (numbers, strings, booleans, nested tables of those), which LÖVE
-- copies across; LÖVE objects (a ByteData, an ImageData, a Channel) are shared by
-- reference instead of copied. Nothing else crosses. That is why the code a job runs must
-- be a pure module: no window, no globals from the program, no state that was not passed in.
--
-- A long job reports as it goes and can be stopped:
--
--   function M.download(args, ctx)
--     for chunk in stream(args.url) do
--       if ctx.cancelled() then return nil end
--       ctx.emit(chunk)                         -- arrives in job.progress / opts.on_progress
--     end
--   end
--   local job = jobs:run(module, "download", args, { on_progress = function(chunk) ... end })
--   jobs:cancel(job)
--
-- Workers are a pool: started on first use, kept, and reused, so a job costs a message, not
-- a thread start. Each worker has `love.thread`, `love.data`, `love.filesystem`,
-- `love.timer` and `love.math`. `love.graphics`, `love.window`, `love.keyboard`,
-- `love.mouse`, `love.joystick` and `love.touch` work only on the main thread: decode on a
-- worker (`love.image.newImageData`), create the Image on the main thread.
--
-- A worker keeps the modules it has required. After a live reload call `jobs:reload()` so
-- the next job reads the new code; call `jobs:shutdown()` before quitting or restarting
-- LÖVE, which must not happen while threads are still running.
--
-- Where LÖVE has no thread module (a plain Lua test), a job runs inline when it is started
-- and `job.thread` is false, so the same code works everywhere. `args` is checked the same
-- way in both: a function, a coroutine, a cdata, a non-LÖVE userdata or a cycle anywhere in
-- it fails the job at once ("job args are not plain data: args.cb is a function"), so a
-- suite running inline catches what a worker could not have been sent.
--
-- Boundaries: an adapter over `love.thread`. It moves data and runs functions; it knows
-- nothing about what the work is.
local Jobs = {}
Jobs.__index = Jobs

local WORKER = "modules/core/job_worker.lua"

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function worker_source()
  if love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(WORKER) then return WORKER end
  local file = io.open(WORKER, "rb")
  if not file then return nil end
  local code = file:read("*a")
  file:close()
  return code
end

local function default_threads()
  local ok, count = pcall(function() return love.system.getProcessorCount() end)
  return math.max(1, (ok and tonumber(count) or 2) - 1)
end

--- opts.threads (workers in the pool; false or 0 runs every job inline; default: one per
--- processor, less one for the program), opts.timeout (seconds a job may run, default 60),
--- opts.clock
function Jobs.new(opts)
  opts = opts or {}
  local can_thread = love and love.thread and love.thread.newThread and opts.threads ~= false and opts.threads ~= 0
  local self = setmetatable({
    limit = can_thread and (tonumber(opts.threads) or default_threads()) or 0,
    timeout = opts.timeout or 60, clock = opts.clock or now,
    workers = {}, active = {}, active_count = 0, busy = 0,
    started = 0, finished = 0, generation = 1,
  }, Jobs)
  if self.limit > 0 then
    self.requests = love.thread.newChannel()
    self.replies = love.thread.newChannel()
  end
  return self
end

local function finish(self, job, ok, value)
  if job.done then return end
  job.done, job.ok = true, ok
  if ok then job.result = value else job.error = tostring(value) end
  job.seconds = self.clock() - (job.started_at or job.queued_at)
  if self.active[job.id] then
    self.active[job.id] = nil
    self.active_count = self.active_count - 1
  end
  self.finished = self.finished + 1
end

local function progress(job, value)
  job.progress[#job.progress + 1] = value
  if job.on_progress then job.on_progress(value, job) end
end

--- The first thing in `value` a channel cannot carry, as a path, or nil. A LÖVE object (a
--- userdata with `typeOf`) is shared by reference, so it is fine.
local function not_plain(value, path, open)
  local kind = type(value)
  if kind == "function" or kind == "thread" or kind == "cdata" then return path .. " is a " .. kind end
  if kind == "userdata" then
    local ok, love_object = pcall(function() return type(value.typeOf) == "function" end)
    if ok and love_object then return nil end
    return path .. " is a userdata that is not a LÖVE object"
  end
  if kind ~= "table" then return nil end
  open = open or {}
  if open[value] then return path .. " refers back to itself (a cycle)" end
  open[value] = true
  for key, item in pairs(value) do
    local key_kind = type(key)
    if key_kind ~= "string" and key_kind ~= "number" and key_kind ~= "boolean" then
      return path .. " has a " .. key_kind .. " key"
    end
    local found = not_plain(item, path .. "." .. tostring(key), open)
    if found then return found end
  end
  open[value] = nil
  return nil
end

local function run_inline(self, job)
  job.thread = false
  job.started_at = self.clock()
  local ctx = { emit = function(value) progress(job, value) end, cancelled = function() return job.cancelled == true end }
  local ok, value = pcall(function()
    local module = require(job.module)
    local fn = type(module) == "table" and module[job.fn]
    if type(fn) ~= "function" then error(job.module .. " has no function " .. tostring(job.fn), 0) end
    return fn(job.args, ctx)
  end)
  finish(self, job, ok, value)
end

--- Start one more worker, if the pool is not full. Returns true when one was started.
local function spawn(self)
  if #self.workers >= self.limit then return false end
  local source = worker_source()
  local ok, handle = false, nil
  if source then ok, handle = pcall(love.thread.newThread, source) end
  if not ok or not handle then return false end
  self.spawned = (self.spawned or 0) + 1
  handle:start(self.requests, self.replies, package.path, self.spawned)
  self.workers[#self.workers + 1] = { thread = handle, id = self.spawned }
  return true
end

--- Start `require(module)[fn](args, ctx)`. Returns the job: `job.done`, then `job.ok`
--- with `job.result`, or `job.error`; `job.progress` is the list of values it emitted and
--- `job.seconds` how long it ran.
--- opts.on_progress(value, job): called from `update` for each emitted value.
--- opts.timeout: seconds this job may run.
function Jobs:run(module, fn, args, opts)
  assert(type(module) == "string" and type(fn) == "string", "Jobs:run needs a module name and a function name")
  opts = opts or {}
  self.started = self.started + 1
  local job = {
    id = self.started, module = module, fn = fn, args = args, done = false, progress = {},
    on_progress = opts.on_progress, timeout = opts.timeout or self.timeout, queued_at = self.clock(),
  }
  local bad = not_plain(args, "args")
  if bad then
    finish(self, job, false, "job args are not plain data: " .. bad)
    return job
  end
  if self.limit == 0 then
    run_inline(self, job)
    return job
  end
  -- A worker for every job in flight, up to the limit; beyond it, jobs wait in the channel.
  if self.active_count >= #self.workers and not spawn(self) and #self.workers == 0 then
    run_inline(self, job)                          -- the worker could not be created at all
    return job
  end
  job.thread = true
  job.cancel_flag = love.thread.newChannel()
  -- Push before registering: a request the channel refuses must not leave a job active forever.
  local pushed, why = pcall(self.requests.push, self.requests, {
    id = job.id, module = module, fn = fn, args = args,
    generation = self.generation, cancel = job.cancel_flag,
  })
  if not pushed then
    finish(self, job, false, "job args could not be sent to a worker: " .. tostring(why))
    return job
  end
  self.active[job.id] = job
  self.active_count = self.active_count + 1
  return job
end

--- Ask a job to stop. A waiting job never starts; a running one stops when its function
--- next checks `ctx.cancelled()`. Either way the job finishes with the error "cancelled".
function Jobs:cancel(job)
  if not job or job.done then return false end
  job.cancelled = true
  if job.cancel_flag then job.cancel_flag:push(true) end
  finish(self, job, false, "cancelled")
  return true
end

--- Collect progress and results. Call once per frame. Returns how many jobs finished.
function Jobs:update()
  if self.limit == 0 then return 0 end
  local finished = 0
  while true do
    local reply = self.replies:pop()
    if not reply then break end
    local job = self.active[reply.id]
    if job then
      if reply.started then
        job.started_at = self.clock()
        job.worker = reply.worker            -- which worker runs it: its death fails this job only
      elseif reply.done then
        finish(self, job, reply.ok == true, reply.ok and reply.result or reply.error)
        finished = finished + 1
      else
        progress(job, reply.value)
      end
    end
  end
  local clock = self.clock()
  for _, job in pairs(self.active) do
    if job.started_at and clock - job.started_at > job.timeout then
      -- A thread cannot be killed. Ask it to stop, fail the job, and add a worker so the
      -- pool keeps its size while that one is stuck.
      job.cancel_flag:push(true)
      finish(self, job, false, "the job did not finish in " .. job.timeout .. "s")
      self.limit = self.limit + 1
      spawn(self)
      finished = finished + 1
    end
  end
  -- A worker that died takes its job with it; nothing would ever answer. Only that worker's
  -- job: the others are still running on their own threads.
  for index = #self.workers, 1, -1 do
    local worker = self.workers[index]
    if not worker.thread:isRunning() then
      local why = worker.thread:getError()
      table.remove(self.workers, index)
      if why then
        for _, job in pairs(self.active) do
          if job.started_at and job.worker == worker.id then
            finish(self, job, false, "a worker thread died: " .. tostring(why))
            finished = finished + 1
          end
        end
      end
    end
  end
  return finished
end

--- Block until `job` is done (or every job, with no argument), or `timeout` seconds pass.
--- For loading screens and tests, never for the middle of a frame. Returns true when done.
function Jobs:wait(job, timeout)
  local deadline = self.clock() + (timeout or self.timeout)
  while true do
    if (job and job.done) or (not job and self:idle()) then return true end
    if self.clock() > deadline then return false end
    self:update()
    if love and love.timer and love.timer.sleep then love.timer.sleep(0.0005) end
  end
end

--- True when nothing is running or waiting.
function Jobs:idle()
  return self.active_count == 0
end

--- Make workers forget the modules they have loaded, so the next job reads them from
--- disk again. Call it from the live-reload rebuild step.
function Jobs:reload()
  self.generation = self.generation + 1
  return self
end

--- Stop every worker once it finishes what it is doing. Jobs still running are cancelled.
--- Call before quitting or restarting LÖVE. `wait` (seconds, default 2) is how long to
--- give the threads to end.
function Jobs:shutdown(wait)
  if self.limit == 0 then return self end
  for _, job in pairs(self.active) do
    job.cancelled = true
    job.cancel_flag:push(true)
    job.done, job.ok, job.error = true, false, "cancelled"
  end
  self.active, self.active_count = {}, 0
  for _ = 1, #self.workers do self.requests:push({ quit = true }) end
  local deadline = self.clock() + (wait or 2)
  for _, worker in ipairs(self.workers) do
    while worker.thread:isRunning() and self.clock() < deadline do
      if love.timer and love.timer.sleep then love.timer.sleep(0.001) end
    end
  end
  self.workers = {}
  return self
end

--- Counters, for a debug view: { running, workers, started, finished, threads }.
function Jobs:stats()
  return { running = self.active_count, workers = #self.workers, started = self.started,
    finished = self.finished, threads = self.limit }
end

return Jobs
