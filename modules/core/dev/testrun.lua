-- Headless test run: `love . --test`.
--
-- The cheapest proof is the one with no window. This runs every `*_suite.lua` a program has,
-- each on its own worker thread, with LÖVE's window and graphics modules switched off, then
-- prints one line per suite and exits with the verdict. It needs no display, no GPU and no
-- running program, so it is what an agent runs after every change, and what CI runs.
--
--   love . --test                                   every suite under modules/*/tests and tests/
--   love . --test modules.program.tests.rules_suite    one suite (a module name or a file path)
--   love . --test --report /tmp/tests.json          also write the reports as JSON
--   love . --test --jobs 2 --timeout 30             worker limit; seconds allowed per suite
--   love . --test --main-thread                     no workers: one suite after another, here
--
-- Exit code: 0 every suite passed, 1 a case failed or a suite proved nothing, 2 no suite
-- was found or the report could not be written.
--
-- Two lines wire it into a program. The flag must be read in conf.lua, because LÖVE creates
-- the window before main.lua runs:
--
--   -- conf.lua
--   function love.conf(t)
--     if require("modules.core.dev.testrun").conf(t) then return end
--     ...window settings...
--   end
--
--   -- main.lua
--   local TestRun = require("modules.core.dev.testrun")
--   if TestRun.requested() then return TestRun.main() end
local Testing = require("modules.core.dev.testing")

local TestRun = {}

TestRun.FLAG = "--test"
TestRun.DEFAULT_TIMEOUT = 60

local VALUE_FLAGS = { ["--report"] = "report", ["--timeout"] = "timeout", ["--jobs"] = "jobs" }

--- Was `--test` given? `argv` defaults to the process arguments.
function TestRun.requested(argv)
  for _, value in ipairs(argv or arg or {}) do
    if value == TestRun.FLAG then return true end
  end
  return false
end

--- Call from `love.conf(t)`. Under `--test` it switches off every module a logic suite must
--- not need and returns true; otherwise it changes nothing and returns false.
function TestRun.conf(t, argv)
  if not TestRun.requested(argv) then return false end
  t.modules.window = false
  t.modules.graphics = false
  t.modules.audio = false
  t.modules.sound = false
  t.modules.joystick = false
  t.modules.physics = false
  t.modules.touch = false
  t.modules.video = false
  return true
end

--- `modules/program/tests/rules_suite.lua` -> `modules.program.tests.rules_suite`. A module name
--- passes through unchanged.
function TestRun.module_name(path)
  local name = tostring(path):gsub("\\", "/"):gsub("^%./", ""):gsub("%.lua$", ""):gsub("/", ".")
  return name
end

--- Read the arguments. Suite names are the bare words that follow `--test`, up to the next
--- flag. Returns { suites, report, timeout, jobs, thread }.
function TestRun.parse(argv)
  argv = argv or arg or {}
  local parsed = { suites = {}, thread = true }
  local collecting = false
  local index = 1
  while index <= #argv do
    local value = tostring(argv[index])
    if value == TestRun.FLAG then
      collecting = true
    elseif VALUE_FLAGS[value] then
      collecting = false
      parsed[VALUE_FLAGS[value]] = argv[index + 1]
      index = index + 1
    elseif value == "--main-thread" then
      collecting = false
      parsed.thread = false
    elseif value:sub(1, 2) == "--" then
      collecting = false
    elseif collecting then
      parsed.suites[#parsed.suites + 1] = TestRun.module_name(value)
    end
    index = index + 1
  end
  parsed.timeout = tonumber(parsed.timeout)
  parsed.jobs = tonumber(parsed.jobs)
  return parsed
end

--- Every suite the program carries, as module names in a stable order: `*_suite.lua` under
--- `modules/<name>/tests/` (subdirectories included) and under a top-level `tests/`.
--- `fs` is { items(path) -> names, is_dir(path) -> boolean }; it defaults to LÖVE's (`modules.core.fs`).
function TestRun.discover(fs)
  fs = fs or require("modules.core.fs").love()
  local found = {}
  local function sorted(path)
    local names = {}
    for index, name in ipairs(fs.items(path)) do names[index] = name end
    table.sort(names)
    return names
  end
  local function walk(dir)
    for _, name in ipairs(sorted(dir)) do
      local path = dir .. "/" .. name
      if fs.is_dir(path) then
        walk(path)
      elseif name:match("_suite%.lua$") then
        found[#found + 1] = TestRun.module_name(path)
      end
    end
  end
  for _, module in ipairs(sorted("modules")) do
    local tests = "modules/" .. module .. "/tests"
    if fs.is_dir(tests) then walk(tests) end
  end
  if fs.is_dir("tests") then walk("tests") end
  return found
end

local function default_jobs()
  local ok, count = pcall(function() return love.system.getProcessorCount() end)
  return ok and tonumber(count) or 4
end

--- Run `names` and wait for all of them. At most `opts.jobs` suites run at once (default:
--- one per processor). Returns a summary:
---   { ok, passed, failed, skipped, ms, on_threads, suites = { report... } }
--- A report is testkit's, plus `module` (what was required) and `thread` (where it ran).
--- A suite that ran no case and took no skip proved nothing and counts as a failure.
---
--- opts: thread (false = main thread), timeout (seconds per suite), jobs, testing, clock, sleep
function TestRun.run(names, opts)
  opts = opts or {}
  local testing = opts.testing or Testing.new({ clock = opts.clock })
  local clock = testing.clock
  local sleep = opts.sleep or (love and love.timer and love.timer.sleep) or function() end
  local limit = math.max(1, math.floor(opts.jobs or default_jobs()))
  local started = clock()

  local jobs, running, next_index = {}, 0, 1
  while true do
    while next_index <= #names and running < limit do
      local job = testing:run(names[next_index], {
        thread = opts.thread, timeout = opts.timeout or TestRun.DEFAULT_TIMEOUT,
      })
      jobs[next_index] = job
      next_index = next_index + 1
      if not job.done then running = running + 1 end
    end
    if running == 0 and next_index > #names then break end
    sleep(0.001)
    running = running - testing:update()
  end

  local summary = { passed = 0, failed = 0, skipped = 0, on_threads = 0, suites = {} }
  for index, job in ipairs(jobs) do
    local report = job.report
    report.module = names[index]
    if report.thread then summary.on_threads = summary.on_threads + 1 end
    if (report.failed or 0) == 0 and #(report.cases or {}) == 0 then
      report.ok = false
      report.failed = 1
      report.cases = { { name = "suite", ok = false, error = "ran no case and took no t.skip" } }
    end
    summary.passed = summary.passed + (report.passed or 0)
    summary.failed = summary.failed + (report.failed or 0)
    summary.skipped = summary.skipped + (report.skipped or 0)
    summary.suites[index] = report
  end
  summary.ms = (clock() - started) * 1000
  summary.ok = summary.failed == 0 and #summary.suites > 0
  return summary
end

local function counts(report)
  local parts = { tostring(report.passed or 0) .. " passed" }
  if (report.failed or 0) > 0 then parts[#parts + 1] = report.failed .. " failed" end
  if (report.skipped or 0) > 0 then parts[#parts + 1] = report.skipped .. " skipped" end
  return table.concat(parts, ", ")
end

--- The summary as lines of text: one per suite, each failure and skip under its suite,
--- and a total. The last line is the one to read first.
function TestRun.format(summary)
  local lines = {}
  local width = 0
  for _, report in ipairs(summary.suites) do width = math.max(width, #tostring(report.module)) end
  for _, report in ipairs(summary.suites) do
    -- Padded by hand: a format width is two digits at most, and a suite named by its absolute
    -- path can be longer than that.
    local name = tostring(report.module)
    lines[#lines + 1] = string.format("%-4s  %s  %s  (%.1f ms%s)",
      (report.failed or 0) == 0 and "ok" or "FAIL", name .. string.rep(" ", width - #name), counts(report),
      report.ms or 0, report.thread and "" or ", main thread")
    for _, case in ipairs(report.cases or {}) do
      if not case.ok then
        lines[#lines + 1] = "        " .. tostring(case.name) .. ": " .. tostring(case.error):gsub("\n", "\n          ")
      elseif case.skipped then
        lines[#lines + 1] = "        skipped: " .. tostring(case.name) .. ": " .. tostring(case.error)
      end
    end
  end
  lines[#lines + 1] = string.format("%d suite%s: %d passed, %d failed, %d skipped in %.0f ms (%d on worker threads)",
    #summary.suites, #summary.suites == 1 and "" or "s", summary.passed, summary.failed, summary.skipped,
    summary.ms or 0, summary.on_threads or 0)
  return lines
end

--- The whole run: read the arguments, find the suites, run them, print, write the report,
--- and ask LÖVE to quit with the exit code. Returns the code and the summary.
---
--- opts: argv, suites (instead of discovery), fs, print, quit, write, and `TestRun.run`'s opts
function TestRun.main(opts)
  opts = opts or {}
  local out = opts.print or print
  local quit = opts.quit or function(code) love.event.quit(code) end
  local parsed = TestRun.parse(opts.argv)

  local names = parsed.suites
  if #names == 0 then names = opts.suites or TestRun.discover(opts.fs) end
  if #names == 0 then
    out("no suites found: expected *_suite.lua under modules/<name>/tests/ or tests/")
    quit(2)
    return 2
  end

  local summary = TestRun.run(names, {
    thread = parsed.thread, timeout = parsed.timeout, jobs = parsed.jobs,
    testing = opts.testing, clock = opts.clock, sleep = opts.sleep,
  })
  for _, line in ipairs(TestRun.format(summary)) do out(line) end

  local code = summary.ok and 0 or 1
  if parsed.report then
    local write = opts.write or function(path, payload)
      return require("modules.core.fileio").write_atomic(path, payload)
    end
    local ok, err = write(parsed.report, require("modules.core.json").encode(summary))
    if not ok then
      out("could not write the report to " .. tostring(parsed.report) .. (err and (": " .. tostring(err)) or ""))
      code = 2
    end
  end
  quit(code)
  return code, summary
end

return TestRun
