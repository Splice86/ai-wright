-- The headless test run (`love . --test`) and the worker-thread runner under it.
local Testing = require("modules.core.dev.testing")
local TestRun = require("modules.core.dev.testrun")
local Testkit = require("modules.core.dev.testkit")
local Fs = require("modules.core.fs")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

local PASSING = "modules.core.spec.fixtures.passing_suite"
local FAILING = "modules.core.spec.fixtures.failing_suite"
local EMPTY = "modules.core.spec.fixtures.empty_suite"

--- A nested table of folders as the flat path map Fs.memory takes.
local function fake_fs(tree)
  local files = {}
  local function walk(node, path)
    for name, child in pairs(node) do
      local full = path == "" and name or (path .. "/" .. name)
      if type(child) == "table" then walk(child, full) else files[full] = "return function() end" end
    end
  end
  walk(tree, "")
  return Fs.memory(files)
end

local function has_threads()
  return love and love.thread and love.thread.newThread and love.timer and love.timer.sleep
end

return function(t)
  t.test("--test is recognised, and only then switches the window off", function()
    t.eq(TestRun.requested({ ".", "--shot", "x.png" }), false)
    t.eq(TestRun.requested({ ".", "--test" }), true)
    local conf = { modules = {} }
    t.eq(TestRun.conf(conf, { "." }), false)
    t.eq(conf.modules.window, nil, "an ordinary run keeps its window")
    t.eq(TestRun.conf(conf, { ".", "--test" }), true)
    t.eq(conf.modules.window, false)
    t.eq(conf.modules.graphics, false)
    t.eq(conf.modules.audio, false)
  end)

  t.test("suite names are the bare words after --test, as modules or as paths", function()
    local parsed = TestRun.parse({ "program", "--test", "modules.program.tests.rules_suite",
      "modules/program/tests/ui_suite.lua", "--report", "/tmp/r.json", "--jobs", "2", "--timeout", "5", "stray" })
    t.eq(#parsed.suites, 2, "the program directory, flag values and words after a flag are not suites")
    t.eq(parsed.suites[1], "modules.program.tests.rules_suite")
    t.eq(parsed.suites[2], "modules.program.tests.ui_suite")
    t.eq(parsed.report, "/tmp/r.json")
    t.eq(parsed.jobs, 2)
    t.eq(parsed.timeout, 5)
    t.eq(parsed.thread, true)
    t.eq(TestRun.parse({ ".", "--test", "--main-thread" }).thread, false)
  end)

  t.test("discovery finds *_suite.lua under modules/*/tests and tests, in a stable order", function()
    local names = TestRun.discover(fake_fs({
      modules = {
        core = { ["widgets.lua"] = true },
        program = { ["rules.lua"] = true, tests = {
          ["rules_suite.lua"] = true, ["helper.lua"] = true, ["notes.md"] = true,
          combat = { ["damage_suite.lua"] = true },
        } },
        editor = { tests = { ["doc_suite.lua"] = true } },
      },
      tests = { ["smoke_suite.lua"] = true },
    }))
    t.eq(table.concat(names, " "), "modules.editor.tests.doc_suite modules.program.tests.combat.damage_suite "
      .. "modules.program.tests.rules_suite tests.smoke_suite")
    t.eq(#TestRun.discover(fake_fs({ modules = { core = {} } })), 0)
  end)

  t.test("a main-thread run counts cases, and a suite that ran nothing is a failure", function()
    local summary = TestRun.run({ PASSING, FAILING, EMPTY }, { thread = false })
    t.eq(summary.ok, false)
    t.eq(summary.passed, 3)
    t.eq(summary.failed, 2, "one real failure, one empty suite")
    t.eq(summary.skipped, 1)
    t.eq(summary.on_threads, 0)
    t.eq(summary.suites[1].module, PASSING)
    t.eq(summary.suites[1].thread, false)
    local text = table.concat(TestRun.format(summary), "\n")
    t.contains(text, "FAIL  " .. FAILING)
    t.contains(text, "fails on purpose")
    t.contains(text, "skipped: skips on purpose: fixture")
    t.contains(text, "ran no case and took no t.skip")
    t.contains(text, "3 suites: 3 passed, 2 failed, 1 skipped")
  end)

  t.test("a suite named by a path of any length is formatted, padded to the longest", function()
    -- string.format takes a width of two digits at most; a long absolute path must not reach it.
    local long = "/" .. string.rep("very_long_directory/", 8) .. "x_suite.lua"
    t.ok(#long > 100, "the name is longer than a format width can say")
    local lines = TestRun.format({ suites = {
      { module = long, passed = 1, ms = 1, thread = true },
      { module = "short", passed = 2, ms = 1, thread = true },
    }, passed = 3, failed = 0, skipped = 0, ms = 2, on_threads = 2 })
    t.contains(lines[1], "ok    " .. long .. "  1 passed")
    t.contains(lines[2], "ok    short" .. string.rep(" ", #long - 5) .. "  2 passed")
  end)

  t.test("a suite that cannot be loaded fails with the reason", function()
    local summary = TestRun.run({ "modules.core.spec.fixtures.no_such_suite" }, { thread = false })
    t.eq(summary.failed, 1)
    t.contains(summary.suites[1].cases[1].error, "no_such_suite")
  end)

  t.test("a main-thread suite is read again on every run", function()
    local loads = 0
    package.preload["ai-wright_spec_reloaded_suite"] = function()
      loads = loads + 1
      return function(tt) tt.test("x", function() tt.ok(true) end) end
    end
    local testing = Testing.new()
    testing:run("ai-wright_spec_reloaded_suite", { thread = false })
    testing:run("ai-wright_spec_reloaded_suite", { thread = false })
    package.preload["ai-wright_spec_reloaded_suite"] = nil
    package.loaded["ai-wright_spec_reloaded_suite"] = nil
    t.eq(loads, 2, "an edited suite must not be answered from package.loaded")
  end)

  t.test("suites run in parallel on worker threads, without a graphics module", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local summary = TestRun.run({ PASSING, FAILING, PASSING }, { timeout = 20 })
    t.eq(summary.on_threads, 3, "every suite ran on its own worker")
    t.eq(summary.passed, 5)
    t.eq(summary.failed, 1)
    t.eq(summary.suites[2].module, FAILING, "reports keep launch order, whichever thread finished first")
    t.eq(summary.suites[1].thread, true)
  end)

  t.test("a worker that cannot load its suite fails at once, not at the timeout", function()
    if not has_threads() then t.skip("needs love.thread and love.timer") end
    local started = love.timer.getTime()
    local summary = TestRun.run({ "modules.core.spec.fixtures.no_such_suite" }, { timeout = 20 })
    t.eq(summary.failed, 1)
    t.ok(love.timer.getTime() - started < 5, "the failure did not wait for the timeout")
    t.contains(summary.suites[1].cases[1].error, "no_such_suite")
  end)

  t.test("the worker limit holds: jobs = 1 runs one suite at a time", function()
    local running, peak = 0, 0
    local fake = { clock = function() return 0 end, jobs = {} }
    function fake:run()
      running = running + 1
      peak = math.max(peak, running)
      local job = { done = false, report = { passed = 1, failed = 0, skipped = 0, cases = { { name = "x", ok = true } } } }
      self.jobs[#self.jobs + 1] = job
      return job
    end
    function fake:update()
      local finished = 0
      for _, job in ipairs(self.jobs) do
        if not job.done then
          job.done = true
          running = running - 1
          finished = finished + 1
        end
      end
      return finished
    end
    local summary = TestRun.run({ "a", "b", "c" }, { testing = fake, jobs = 1, sleep = function() end })
    t.eq(peak, 1)
    t.eq(summary.passed, 3)
  end)

  t.test("main prints the verdict and exits 0, 1 or 2", function()
    local function run(argv, extra)
      local lines, code = {}, nil
      local opts = { argv = argv, print = function(line) lines[#lines + 1] = line end,
        quit = function(value) code = value end }
      for key, value in pairs(extra or {}) do opts[key] = value end
      local returned = TestRun.main(opts)
      t.eq(returned, code, "the returned code is the one given to quit")
      return code, table.concat(lines, "\n")
    end
    local code, text = run({ ".", "--test", PASSING, "--main-thread" })
    t.eq(code, 0)
    t.contains(text, "1 suite: 2 passed, 0 failed")

    code = run({ ".", "--test", FAILING, "--main-thread" })
    t.eq(code, 1)

    code, text = run({ ".", "--test", "--main-thread" }, { fs = fake_fs({}) })
    t.eq(code, 2)
    t.contains(text, "no suites found")

    local written
    code = run({ ".", "--test", PASSING, "--main-thread", "--report", "/nowhere/report.json" },
      { write = function(path, payload) written = { path = path, payload = payload } return true end })
    t.eq(code, 0)
    t.eq(written.path, "/nowhere/report.json")
    t.contains(written.payload, '"passed":2')

    code, text = run({ ".", "--test", PASSING, "--main-thread", "--report", "/nowhere/report.json" },
      { write = function() return false end })
    t.eq(code, 2, "a report that was asked for and not written is not a pass")
    t.contains(text, "could not write the report")
  end)

  t.test("Testkit.screen drives a screen by id with no window", function()
    local screen = Testkit.screen(function(ui, program)
      if widgets.button(ui, { id = "more", rect = rect.new(10, 10, 120, 30), label = "More" }) then
        program.count = program.count + 1
      end
    end, { program = { count = 0 } })
    screen.bot:click("#more")
    screen.bot:click("#more")
    t.eq(screen.program.count, 2)
    t.ok(screen.bot:check("#more", { role = "button", label = "More" }))
    t.eq(screen.frame(3), screen, "frame() returns the screen, so calls chain")
  end)
end
