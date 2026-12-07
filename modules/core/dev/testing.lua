-- In-engine test runner.
--
-- Logic suites run on a worker thread so the program can keep rendering while they run.
-- Each suite gets its own thread and its own Lua state, so several suites run in parallel
-- and every run re-reads the suite and the modules under test from disk.
-- A suite that needs love.graphics, audio, input, or the main loop must set
-- `thread = false`; that mode runs on the main thread and is meant for short checks. In a dev run it
-- runs contained like the program's own code (`opts.contain`: the guard's hang check and the watchdog), and
-- between its cases `opts.pulse` restarts the hang timers and keeps the heartbeat alive.
-- `love . --test` (modules/core/dev/testrun.lua) drives this runner with no window at all.
--
--   local Testing = require("modules.core.dev.testing")
--   local runner = Testing.new()
--   local job = runner:run("tests.hud_suite")       -- thread by default
--   -- each update:
--   runner:update()
--   if job.done then print(job.report.failed) end
--
-- Or run several suites and collect them:
--   runner:run_all({ "tests.logic", "tests.rules" })
--   runner:results() -> { { report... }, ... }
local Testkit = require("modules.core.dev.testkit")

local Testing = {}
Testing.__index = Testing

-- Channel names are process-wide, so the counter that makes them unique is too.
local next_id = 0

local WORKER = "modules/core/dev/test_worker.lua"

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function failure(name, case, why, ms)
  return {
    name = name, ok = false, passed = 0, failed = 1, skipped = 0,
    cases = { { name = case, ok = false, error = tostring(why) } }, ms = ms or 0,
  }
end

--- Load a suite on the calling thread. The cached copy is dropped first: a suite that was
--- edited since the last run must be read again, or the run reports the old file.
local function load_suite(name, label)
  package.loaded[name] = nil
  local ok, suite = pcall(require, name)
  if not ok then return nil, failure(label or name, "load", suite) end
  if type(suite) ~= "function" then
    return nil, failure(label or name, "load", "suite module " .. tostring(name) .. " did not return a function")
  end
  return suite
end

--- The worker's source. It is normally a file inside the program (a LÖVE filesystem path). An
--- program run in place from the repository root finds `modules/core` through the working
--- directory instead, so the source is read from there and handed over as code.
local function worker_source()
  if love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(WORKER) then return WORKER end
  local file = io.open(WORKER, "rb")
  if not file then return nil end
  local code = file:read("*a")
  file:close()
  return code
end

--- opts.clock: a seconds clock (tests pass a fake one)
--- opts.contain(fn) -> ok, failure   runs a main-thread suite contained (the dev layer: guard and watchdog)
--- opts.pulse()   called before each case of a main-thread suite: it is still making progress
function Testing.new(opts)
  opts = opts or {}
  return setmetatable({ jobs = {}, clock = opts.clock or now, contain = opts.contain, pulse = opts.pulse }, Testing)
end

local function run_here(self, job, name)
  local suite, report
  local function body()
    suite, report = load_suite(name, job.suite)
    if suite then report = Testkit.run(suite, { name = job.suite, clock = self.clock, each = self.pulse }) end
  end
  if self.contain then
    local ok, why = self.contain(body)
    if not ok then
      report = failure(job.suite, "contained", type(why) == "table" and why.message or why,
        (self.clock() - job.started) * 1000)
    end
  else
    body()
  end
  report.thread = false
  job.report = report
  job.done = true
  job.seconds = self.clock() - job.started
  self.jobs[#self.jobs + 1] = job
  return job
end

local function start_job(self, name, opts)
  opts = opts or {}
  next_id = next_id + 1
  local id = "ai-wright_test_" .. tostring(next_id)
  local job = {
    id = id, name = name, suite = opts.name or name, started = self.clock(),
    timeout = opts.timeout or 120, done = false, report = nil,
  }
  if opts.thread == false or not (love and love.thread and love.thread.newThread) then
    return run_here(self, job, name)
  end
  local source = worker_source()
  local ok, thread = false, nil
  if source then ok, thread = pcall(love.thread.newThread, source) end
  if not ok or not thread then return run_here(self, job, name) end
  job.thread = thread
  job.channel_response = id .. "_res"
  -- The worker is a new Lua state: it gets this thread's package.path, so a module the program
  -- can require is one the suite can require.
  thread:start(job.channel_response, name, job.suite, package.path)
  self.jobs[#self.jobs + 1] = job
  return job
end

local function finish(self, job, report)
  report.thread = true
  job.report = report
  job.done = true
  job.seconds = self.clock() - job.started
  job.thread = nil
end

--- Start one suite. Returns a job table with `done` and `report`. `report.thread` says where
--- it really ran: a suite asked for a worker falls back to this thread when LÖVE has no thread
--- module or the worker cannot be created.
function Testing:run(name, opts)
  return start_job(self, name, opts)
end

--- Start several suites.
function Testing:run_all(names, opts)
  local out = {}
  for _, name in ipairs(names or {}) do out[#out + 1] = start_job(self, name, opts) end
  return out
end

--- Poll all jobs. Call once per frame. Returns the number of jobs finished this call.
function Testing:update()
  local finished = 0
  for _, job in ipairs(self.jobs) do
    if not job.done then
      if job.thread then
        local channel = love.thread.getChannel(job.channel_response)
        local report = channel:pop()
        -- A worker that died without reporting (a syntax error in the worker, a hard error
        -- outside its pcall) must fail now, not after the timeout. It may have pushed its
        -- report between the pop above and this check, so look once more before giving up.
        if not report and not job.thread:isRunning() then
          report = channel:pop()
            or failure(job.suite, "worker", "the worker thread ended without a report: "
              .. tostring(job.thread:getError() or "no error recorded"), (self.clock() - job.started) * 1000)
        end
        if not report and self.clock() - job.started > job.timeout then
          report = failure(job.suite, "timeout", "the suite did not finish in " .. job.timeout .. "s",
            (self.clock() - job.started) * 1000)
        end
        if report then
          finish(self, job, report)
          finished = finished + 1
        end
      end
    end
  end
  return finished
end

--- Drop finished jobs. A long session runs suites many times; without this the runner
--- would keep, and re-check, every job it ever started. Returns how many were dropped.
function Testing:forget_done()
  local kept = {}
  for _, job in ipairs(self.jobs) do if not job.done then kept[#kept + 1] = job end end
  local dropped = #self.jobs - #kept
  self.jobs = kept
  return dropped
end

--- Is every started job done?
function Testing:idle()
  for _, job in ipairs(self.jobs) do if not job.done then return false end end
  return true
end

--- Completed reports, in launch order.
function Testing:results()
  local out = {}
  for _, job in ipairs(self.jobs) do if job.report then out[#out + 1] = job.report end end
  return out
end

--- A small text summary for a log line or the overlay.
function Testing.summary(reports)
  local passed, failed, skipped = 0, 0, 0
  for _, report in ipairs(reports or {}) do
    passed = passed + (report.passed or 0)
    failed = failed + (report.failed or 0)
    skipped = skipped + (report.skipped or 0)
  end
  return string.format("%d passed, %d failed, %d skipped", passed, failed, skipped)
end

return Testing
