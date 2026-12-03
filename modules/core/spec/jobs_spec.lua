local Jobs = require("modules.core.jobs")

local MODULE = "modules.core.spec.fixtures.job_module"

local function has_threads()
  return love and love.thread and love.thread.newThread and love.timer and love.timer.sleep
end

return function(t)
  t.test("with no threads a job runs inline and reports the same way", function()
    local jobs = Jobs.new({ threads = false })
    local job = jobs:run(MODULE, "sum", { values = { 1, 2, 3 } })
    t.eq(job.done, true); t.eq(job.ok, true); t.eq(job.thread, false)
    t.eq(job.result.total, 6)
    local bad = jobs:run(MODULE, "boom")
    t.eq(bad.ok, false); t.contains(bad.error, "on purpose")
    local missing = jobs:run(MODULE, "nope")
    t.contains(missing.error, "no function nope")
    t.eq(jobs:idle(), true)
  end)

  t.test("a job runs on a worker thread with plain data in and out", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local jobs = Jobs.new({ threads = 2 })
    local job = jobs:run(MODULE, "sum", { values = { 10, 20, 12 } })
    t.eq(job.done, false, "it does not block the caller")
    t.eq(jobs:wait(job, 10), true)
    t.eq(job.ok, true, job.error)
    t.eq(job.thread, true)
    t.eq(job.result.total, 42)
    t.ok(type(job.result.noise) == "number", "love.math is available to a worker")
    jobs:shutdown()
  end)

  t.test("errors and bad results are reported, and one worker serves many jobs", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local jobs = Jobs.new({ threads = 1 })
    local a = jobs:run(MODULE, "boom")
    local b = jobs:run(MODULE, "not_data")
    local c = jobs:run(MODULE, "sum", { values = { 1 } })
    t.eq(jobs:wait(nil, 10), true)
    t.eq(a.ok, false); t.contains(a.error, "on purpose")
    t.eq(b.ok, false); t.contains(b.error, "not plain data")
    t.eq(c.result.total, 1)
    t.eq(jobs:stats().finished, 3)
    t.eq(jobs:stats().workers, 1, "the pool reuses its worker instead of starting a thread per job")
    jobs:shutdown()
    t.eq(jobs:stats().workers, 0)
  end)

  t.test("a job emits progress in order, inline and on a worker", function()
    local inline = Jobs.new({ threads = false })
    local seen = {}
    local job = inline:run(MODULE, "count", { count = 3 }, { on_progress = function(value) seen[#seen + 1] = value.n end })
    t.eq(table.concat(seen, ","), "1,2,3")
    t.eq(job.result, 3)
    if not has_threads() then return end
    local jobs = Jobs.new({ threads = 2 })
    seen = {}
    job = jobs:run(MODULE, "count", { count = 50 }, { on_progress = function(value) seen[#seen + 1] = value.n end })
    t.eq(jobs:wait(job, 10), true)
    t.eq(#seen, 50); t.eq(seen[1], 1); t.eq(seen[50], 50)
    t.eq(#job.progress, 50)
    jobs:shutdown()
  end)

  t.test("a running job can be cancelled, and a waiting one never starts", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local jobs = Jobs.new({ threads = 1 })
    local long = jobs:run(MODULE, "count", { count = 100000, pause = 0.001 })
    local queued = jobs:run(MODULE, "sum", { values = { 1 } })
    local started = love.timer.getTime()
    while #long.progress == 0 and love.timer.getTime() - started < 5 do jobs:update(); love.timer.sleep(0.001) end
    t.ok(#long.progress > 0, "it was running")
    t.eq(jobs:cancel(long), true)
    t.eq(jobs:cancel(queued), true)
    t.eq(long.done, true); t.eq(long.ok, false); t.eq(long.error, "cancelled")
    t.eq(jobs:idle(), true)
    local after = jobs:run(MODULE, "sum", { values = { 2, 3 } })
    t.eq(jobs:wait(after, 10), true, "the worker noticed the cancel and is free again")
    t.eq(after.result.total, 5)
    jobs:shutdown()
  end)

  t.test("a job that runs too long fails at its timeout and the pool keeps working", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local jobs = Jobs.new({ threads = 1 })
    local slow = jobs:run(MODULE, "count", { count = 100000, pause = 0.001 }, { timeout = 0.05 })
    t.eq(jobs:wait(slow, 5), true)
    t.eq(slow.ok, false); t.contains(slow.error, "did not finish")
    local next_job = jobs:run(MODULE, "sum", { values = { 4 } })
    t.eq(jobs:wait(next_job, 10), true)
    t.eq(next_job.result.total, 4)
    jobs:shutdown()
  end)

  t.test("a worker thread that dies fails its job, and the pool starts another", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local jobs = Jobs.new({ threads = 1 })
    local dying = jobs:run(MODULE, "kill_worker", {})
    t.eq(jobs:wait(dying, 10), true)
    t.eq(dying.ok, false); t.contains(dying.error, "a worker thread died")
    local next_job = jobs:run(MODULE, "sum", { values = { 2, 3 } })
    t.eq(jobs:wait(next_job, 10), true)
    t.eq(next_job.result.total, 5)
    jobs:shutdown()
    -- LÖVE also queued a threaderror event, and its default handler raises (the dev layer records it
    -- instead; this spec run has no dev layer). Take it out of the queue; put back anything else.
    if love.event and love.event.pump then
      love.event.pump()
      local others = {}
      for name, a, b, c, d in love.event.poll() do
        if name ~= "threaderror" then others[#others + 1] = { name, a, b, c, d } end
      end
      for _, event in ipairs(others) do love.event.push(unpack(event, 1, 5)) end
    end
  end)

  -- Args with a function make `requests:push` raise; the job must not stay registered and active
  -- forever (wait timing out, idle() never true), as it would not inline.
  t.test("args that are not plain data fail the job at once, inline and threaded alike", function()
    local cyclic = { n = 1 }; cyclic.self = cyclic
    local shared = { 1 }
    for _, threads in ipairs({ false, 1 }) do
      if threads and not has_threads() then break end
      local jobs = Jobs.new({ threads = threads })
      local job = jobs:run(MODULE, "sum", { values = { 1 }, cb = function() end })
      t.eq(job.done, true); t.eq(job.ok, false)
      t.contains(tostring(job.error), "args.cb is a function")
      t.contains(tostring(jobs:run(MODULE, "sum", cyclic).error), "cycle")
      t.eq(jobs:idle(), true, "nothing is left running")
      local fine = jobs:run(MODULE, "sum", { values = shared, again = shared })
      t.eq(jobs:wait(fine, 10), true)
      t.eq(fine.ok, true, "a table used twice is not a cycle: " .. tostring(fine.error))
      jobs:shutdown()
    end
  end)

  -- One dead worker must not fail every started job on every worker.
  t.test("a dying worker fails only its own job", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local jobs = Jobs.new({ threads = 2 })
    local long = jobs:run(MODULE, "count", { count = 100000, pause = 0.001 })
    local started = love.timer.getTime()
    while #long.progress == 0 and love.timer.getTime() - started < 5 do jobs:update(); love.timer.sleep(0.001) end
    t.ok(#long.progress > 0, "the long job is running")
    local dying = jobs:run(MODULE, "kill_worker", {})
    t.eq(jobs:wait(dying, 10), true)
    t.contains(tostring(dying.error), "a worker thread died")
    jobs:update()
    t.eq(long.done, false, "the job on the other worker is still running: " .. tostring(long.error))
    jobs:cancel(long)
    jobs:shutdown()
    if love.event and love.event.pump then
      love.event.pump()
      local others = {}
      for name, a, b, c, d in love.event.poll() do
        if name ~= "threaderror" then others[#others + 1] = { name, a, b, c, d } end
      end
      for _, event in ipairs(others) do love.event.push(unpack(event, 1, 5)) end
    end
  end)
end
