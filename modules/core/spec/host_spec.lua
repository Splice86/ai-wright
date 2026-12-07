local helpers = require("modules.core.spec.helpers")
local host = require("modules.core.host")
local json = require("modules.core.json")
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

return function(t)
  local function screen_with_button(program)
    return helpers.screen(function(ui, a)
      if widgets.button(ui, { id = "go", rect = rect.new(0, 0, 100, 30), label = "Go" }) then
        a.clicks = a.clicks + 1
      end
    end, { program = program })
  end

  local function run_to_end(driver)
    local guard = 0
    while driver:active() and guard < 500 do
      driver:step()
      guard = guard + 1
    end
  end

  t.test("--a11y (or the older environment variable) becomes the bridge's two paths", function()
    local none = function() return nil end
    t.eq(host.accessibility({}, none), false, "nothing asked, nothing published")
    local paths = host.accessibility({ "--a11y", "/tmp/w" }, none)
    t.eq(paths.path, "/tmp/w.json")
    t.eq(paths.actions, "/tmp/w.actions.jsonl")
    local from_env = host.accessibility({}, function(name) return name == "AI_WRIGHT_A11Y" and "/tmp/e" or nil end)
    t.eq(from_env.path, "/tmp/e.json")
    local flag_wins = host.accessibility({ "--a11y", "/tmp/f" }, function() return "/tmp/e" end)
    t.eq(flag_wins.path, "/tmp/f.json", "the flag beats the environment")
  end)

  t.test("a plan that cannot be read is a sentence, not a crash", function()
    local plan, why = host.load_plan(helpers.tmp_path("no-such-plan.json"))
    t.eq(plan, nil)
    t.contains(why, "cannot read")
    local path = helpers.tmp_path("bad-plan.json")
    local handle = io.open(path, "wb")
    handle:write("{ not json")
    handle:close()
    local bad, bad_why = host.load_plan(path)
    t.eq(bad, nil)
    t.contains(bad_why, "cannot parse")
    os.remove(path)
  end)

  t.test("the driver runs a plan a frame at a time, reports, and quits 0", function()
    local program = { clicks = 0 }
    local s = screen_with_button(program)
    local code, lines = nil, {}
    local driver = host.driver({
      ui = s.ui, build = function(ui) s.build(ui, program) end,
      plan = { steps = { { action = "click", target = "id=go" }, { action = "check", target = "id=go" } } },
      quit = function(c) code = c end, out = function(line) lines[#lines + 1] = line end,
    })
    t.eq(driver:active(), true)
    run_to_end(driver)
    t.eq(driver:active(), false)
    t.eq(program.clicks, 1)
    t.eq(code, 0)
    local report = json.decode(lines[1])
    t.eq(report.ok, true, "with no report path the whole report goes to stdout as JSON")
  end)

  t.test("a failing step quits 1 and the summary says which step and why", function()
    local program = { clicks = 0 }
    local s = screen_with_button(program)
    local code, lines = nil, {}
    local driver = host.driver({
      ui = s.ui, build = function(ui) s.build(ui, program) end,
      plan = { report = helpers.tmp_path("host-report.json"),
        steps = { { action = "check", target = "id=go" },
          { action = "check", target = "id=missing", expect = { exists = true } } } },
      quit = function(c) code = c end, out = function(line) lines[#lines + 1] = line end,
    })
    run_to_end(driver)
    t.eq(code, 1)
    t.contains(lines[1], "failed")
    t.contains(lines[1], "step 2:")
    t.contains(lines[1], "no element matches id=missing")
    os.remove(helpers.tmp_path("host-report.json"))
  end)

  t.test("a step that raises is a failed step with a report, not a dead host", function()
    local program = { clicks = 0 }
    local s = screen_with_button(program)
    local code, lines = nil, {}
    local driver = host.driver({
      ui = s.ui, build = function(ui) s.build(ui, program) end,
      plan = { steps = { { action = "click", target = "id=nope" } } },
      quit = function(c) code = c end, out = function(line) lines[#lines + 1] = line end,
    })
    run_to_end(driver)
    t.eq(code, 1, "failed, not 2 (the runner did not break)")
    local report = json.decode(lines[1])
    t.eq(report.ok, false)
    t.contains(report.error, "no element matches id=nope")
    t.contains(report.error, "go (Go)", "and says what is there")
  end)

  t.test("a missing plan file is refused up front", function()
    local driver, why = host.driver({
      ui = screen_with_button({ clicks = 0 }).ui, build = function() end,
      path = helpers.tmp_path("missing-plan.json"), quit = function() end,
    })
    t.eq(driver, nil)
    t.contains(why, "drive: cannot read")
  end)

  t.test("the shooter lets the screen settle, captures once, and quits with the result", function()
    local captured, code, said = {}, nil, {}
    local shooter = host.shooter({
      path = "/tmp/x.png", frames = 3,
      capture = function(path, done) captured[#captured + 1] = path done(true) end,
      quit = function(c) code = c end, out = function(line) said[#said + 1] = line end,
    })
    t.eq(shooter:pending(), true)
    shooter:tick()
    shooter:tick()
    t.eq(#captured, 0, "two frames is not enough")
    shooter:tick()
    t.eq(#captured, 1)
    t.eq(captured[1], "/tmp/x.png")
    t.eq(code, 0)
    t.contains(said[1], "wrote /tmp/x.png")
    t.eq(shooter:pending(), false)
    shooter:tick()
    t.eq(#captured, 1, "never twice")
  end)

  t.test("a screenshot that was not written is a failure, not a quiet success", function()
    local code, said = nil, {}
    local shooter = host.shooter({
      path = "/nowhere/x.png", frames = 1,
      capture = function(_, done) done(false) end,
      quit = function(c) code = c end, out = function(line) said[#said + 1] = line end,
    })
    shooter:tick()
    t.eq(code, 1)
    t.contains(said[1], "could not write")
  end)

  t.test("a shooter with no path never captures and never asks for frames", function()
    local called = false
    local shooter = host.shooter({ path = nil, capture = function() called = true end, quit = function() end })
    t.eq(shooter:pending(), false)
    shooter:tick()
    t.eq(called, false)
  end)

  -- -- the deadline and the start-up call: every run is observable and has an end ---------------------

  local function started(argv, extra)
    local lines, exits = {}, {}
    local saved = love.errorhandler
    local options = { argv = argv, quit = function(code) exits[#exits + 1] = code end, stderr = false,
      log_write = function(line) lines[#lines + 1] = line end, getenv = function() return nil end,
      now = function() return 0 end }
    for key, value in pairs(extra or {}) do options[key] = value end
    local run = host.start(options)
    local installed = love.errorhandler
    love.errorhandler = saved
    if not options.keep_log then require("modules.core.log").configure({}) end
    return run, lines, exits, installed
  end

  t.test("a dead worker thread is logged, not raised, unless the program handles it", function()
    local saved = love.threaderror
    love.threaderror = nil
    local _, lines = started({}, { keep_log = true })
    local ok = pcall(love.threaderror, nil, "worker.lua:3: boom")
    require("modules.core.log").configure({})
    t.ok(ok, "the default handler no longer raises")
    t.contains(table.concat(lines, "\n"), "thread_error")
    local mine = function() end
    love.threaderror = mine
    started({})
    t.eq(love.threaderror, mine, "a program's own handler is kept")
    love.threaderror = saved
  end)

  t.test("the watchdog ends a run at its deadline, once, and says why", function()
    local now, exits = 0, {}
    local path = helpers.tmp_path("watchdog-error.json")
    os.remove(path)
    local dog = host.watchdog({ timeout = 5, now = function() return now end, error_file = path,
      quit = function(code, reason) exits[#exits + 1] = { code, reason } end })
    now = 4.9
    t.eq(dog:tick(), false, "not yet")
    t.ok(dog:remaining() > 0)
    now = 5
    t.eq(dog:tick(), true)
    t.eq(exits[1][1], 71)
    t.eq(exits[1][2], "timeout")
    now = 99
    t.eq(dog:tick(), false, "it fires once")
    t.eq(#exits, 1)
    local document = json.decode(require("modules.core.fileio").read_all(path))
    t.eq(document.exit, 71)
    t.contains(document.error, "longer than --timeout 5s")
    os.remove(path)
  end)

  t.test("a watchdog with no timeout never fires", function()
    local fired = false
    local dog = host.watchdog({ now = function() return 1e9 end, quit = function() fired = true end })
    t.eq(dog:tick(), false)
    t.eq(dog:remaining(), nil)
    t.eq(fired, false)
  end)

  t.test("a run that has an end in mind gets a deadline by default; an interactive one does not", function()
    t.eq(started({ "--drive", "p.json" }).watchdog.timeout, host.DEFAULT_TIMEOUT.drive)
    t.eq(started({ "--shot", "x.png" }).watchdog.timeout, host.DEFAULT_TIMEOUT.shot)
    t.eq(started({}).watchdog.timeout, nil, "a person's window may stay open")
    t.eq(started({ "--drive", "p", "--timeout", "7" }).watchdog.timeout, 7, "the flag decides")
    t.eq(started({ "--timeout", "9" }).watchdog.timeout, 9, "and works with no plan")
    t.eq(started({ "--drive", "p", "--timeout", "0" }).watchdog.timeout, nil, "0 turns the default off")
  end)

  t.test("start logs how the process began, and every exit logs its code and reason", function()
    local run, lines, exits = started({ "--drive", "p.json", "--window", "notes" }, { keep_log = true })
    local begin = json.decode(lines[1])
    t.eq(begin.event, "start")
    t.eq(begin.name, "notes", "a child's lines carry its window id")
    t.eq(begin.timeout, 120)
    t.eq(begin.drive, "p.json")
    t.contains(begin.argv, "--drive p.json")
    run.quit(3, "because")
    local finish = json.decode(lines[#lines])
    t.eq(finish.event, "exit")
    t.eq(finish.code, 3)
    t.eq(finish.reason, "because")
    t.eq(exits[1], 3, "and then the process is actually asked to end")
    require("modules.core.log").configure({})
  end)

  t.test("start installs the crash handler, so an error ends the process instead of waiting", function()
    local before = love.errorhandler
    local _, _, _, installed = started({})
    t.eq(type(installed), "function")
    t.eq(installed ~= before, true)
  end)

  t.test("the exit codes are fixed, so a harness can read them", function()
    t.eq(host.EXIT.ok, 0)
    t.eq(host.EXIT.failed, 1)
    t.eq(host.EXIT.broken, 2)
    t.eq(host.EXIT.crashed, 70)
    t.eq(host.EXIT.timeout, 71)
  end)
end
