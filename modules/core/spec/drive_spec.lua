local helpers = require("modules.core.spec.helpers")
local automation = require("modules.core.automation")
local drive = require("modules.core.drive")
local fileio = require("modules.core.fileio")
local fixture = require("modules.core.spec.remote_fixture")
local json = require("modules.core.json")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local rect = require("modules.core.rect")

local function build(ui, program)
  if widgets.button(ui, { id = "go", rect = rect.new(0, 0, 100, 30), label = "Go" }) then
    program.clicks = program.clicks + 1
  end
  program.value = field.widget(ui, {
    id = "name", rect = rect.new(0, 40, 240, 30), value = program.value, label = "Name",
  })
end

local function make(program)
  local s = helpers.screen(build, { program = program })
  local bot = automation.new({
    ui = s.ui,
    build = function(ui) build(ui, program) end,
  })
  return s, bot
end

return function(t)
  t.test("a plan runs, reports and writes JSON", function()
    local program = { clicks = 0, value = "" }
    local _, bot = make(program)
    local report_path = helpers.tmp_path("drive.json")
    local report = drive.run(bot, {
      report = report_path,
      steps = {
        { action = "click", target = "label=Go" },
        { action = "click", target = "#name" },
        { action = "type", text = "Ada" },
        { action = "check", target = "#name", expect = { value = "Ada" } },
        { action = "shot", path = helpers.tmp_path("drive.png") },
      },
    })
    t.eq(report.ok, true, report.error)
    t.eq(program.clicks, 1)
    t.eq(#report.steps, 5)
    t.eq(report.steps[4].ok, true)
    t.eq(#report.shots, 1)

    local text = fileio.read_all(report_path)
    t.ok(text ~= nil, "the report file exists")
    local decoded = json.decode(text)
    t.eq(decoded.ok, true)
    t.eq(decoded.frames, report.frames)
    os.remove(report_path)
  end)

  t.test("a failing check stops the plan and names the step", function()
    local program = { clicks = 0, value = "" }
    local _, bot = make(program)
    local report = drive.run(bot, {
      steps = {
        { action = "click", target = "label=Go" },
        { action = "check", target = "#name", expect = { value = "wrong" } },
        { action = "click", target = "label=Go" },
      },
    })
    t.eq(report.ok, false)
    t.eq(report.failed_at, 2)
    t.contains(report.error, "value")
    t.eq(program.clicks, 1, "the step after the failure did not run")
  end)

  t.test("a plan's check can require that a value contains text, and refuses an unknown operator", function()
    local program = { clicks = 0, value = "" }
    local _, bot = make(program)
    local report = drive.run(bot, {
      steps = {
        { action = "click", target = "#name" },
        { action = "type", text = "Ada Lovelace" },
        { action = "check", target = "#name", expect = { value = { contains = "Love" } } },
        { action = "check", target = "#name", expect = { value = { contain = "Love" } } },
      },
    })
    t.eq(report.ok, false)
    t.eq(report.steps[3].ok, true)
    t.eq(report.failed_at, 4)
    t.contains(report.error, "unknown operator 'contain'")
  end)

  t.test("continue allows a known failure", function()
    local program = { clicks = 0, value = "" }
    local _, bot = make(program)
    local report = drive.run(bot, {
      steps = {
        { action = "check", target = "#nothing", expect = { exists = false }, continue = true },
        { action = "click", target = "label=Go" },
      },
    })
    t.eq(report.ok, true)
    t.eq(program.clicks, 1)
  end)

  t.test("string shorthand works", function()
    local program = { clicks = 0, value = "" }
    local _, bot = make(program)
    local report = drive.run(bot, {
      steps = { "click:label=Go", "click:#name", "type:hi", "check:#name" },
    })
    t.eq(report.ok, true, report.error)
    t.eq(program.clicks, 1)
    t.eq(program.value, "hi")
  end)

  t.test("a step that raises is a failed step and the report is still written", function()
    local program = { clicks = 0, value = "" }
    local _, bot = make(program)
    local report_path = helpers.tmp_path("drive-raise.json")
    local report = drive.run(bot, {
      report = report_path,
      steps = { { action = "click", target = "#nope" } },
    })
    t.eq(report.ok, false)
    t.eq(report.failed_at, 1)
    t.contains(report.error, "no element matches #nope")
    t.contains(report.error, "go (Go)", "the message says what is there")
    t.ok(fileio.read_all(report_path), "the report exists even though a step raised")
    os.remove(report_path)
  end)

  t.test("an unknown action lists the known ones", function()
    local _, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { steps = { { action = "teleport" } } })
    t.eq(report.ok, false)
    t.contains(report.error, "unknown action teleport")
    t.contains(report.error, "click")
    t.contains(report.error, "menu")
  end)

  t.test("a screenshot to a relative path fails the step with the reason", function()
    local _, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { steps = { { action = "shot", path = "relative.png" } } })
    t.eq(report.ok, false)
    t.contains(report.error, "absolute")
  end)

  t.test("menu and menus work on this window, with a path as a list or as File>Theme>Dark", function()
    local program = { count = 0, name = "" }
    local prefix = helpers.tmp_path("drive-local")
    fixture.clean(prefix)
    local child = fixture.make_child(prefix, program)
    local bot = automation.new({ ui = child.ui, build = function(ui) child.build(ui, child.program) end })
    local report = drive.run(bot, { steps = {
      { action = "menus" },
      { action = "menu", path = { "File", "New" } },
      "menu:File>Theme>Dark",
    } })
    t.eq(report.ok, true, report.error)
    t.eq(child.program.ran, "dark")
    local listed
    for _, entry in ipairs(report.trace) do
      if entry.action == "menus" then listed = entry.menus end
    end
    t.ok(listed, "the discovered menus are in the trace")
    t.eq(listed[1].label, "File")
    t.eq(listed[1].items[2].items[1].label, "Dark")
    fixture.clean(prefix)
  end)

  t.test("a step with a window runs in that process, and the report shows every window", function()
    local pair = fixture.make_pair("drive-window")
    local shot = helpers.tmp_path("drive-window.png")
    local report = drive.run(pair.bot, {
      windows = { child = { prefix = pair.prefix } },
      steps = {
        { action = "menu", window = "child", path = "File>Theme>Light" },
        { action = "check", window = "child", target = "#go", expect = { label = "Go" } },
        { action = "click", window = "child", target = "#go" },
        { action = "shot", window = "child", path = shot },
      },
    }, { pump = pair.pump, now = pair.now })
    t.eq(report.ok, true, report.error)
    t.eq(pair.program.ran, "light")
    t.eq(pair.program.count, 1)
    t.eq(pair.child.backend.captures[1], shot)
    t.eq(report.steps[1].window, "child", "each step says which window it ran in")
    t.ok(#report.windows.child.nodes > 0, "the child's tree is in the report")
    fixture.clean(pair.prefix)
  end)

  t.test("launch starts the declared process, then drives it", function()
    local prefix = helpers.tmp_path("drive-launch")
    fixture.clean(prefix)
    local program, child, spawned = { count = 0, name = "" }, nil, nil
    local ticks = 0
    local parent = helpers.screen(function() end)
    local bot = automation.new({ ui = parent.ui, build = function() end })
    local report = drive.run(bot, {
      windows = { notes = { prefix = prefix, launch = {
        source = "gui/programs/notepad", binary = "love", args = { "--page", "2" } } } },
      steps = {
        { action = "launch", window = "notes" },
        { action = "menu", window = "notes", path = "File>New" },
        { action = "quit_window", window = "notes" },
      },
    }, {
      -- The spec's "process": it starts a child on the same prefix, as the real command would.
      spawn = function(options)
        spawned = options
        child = fixture.make_child(prefix, program)
        child:frame()
        return true, "love gui/programs/notepad"
      end,
      pump = function() ticks = ticks + 0.1 if child then child:frame() end end,
      now = function() return ticks end,
    })
    t.eq(report.ok, true, report.error)
    t.eq(spawned.source, "gui/programs/notepad")
    t.eq(spawned.id, "notes")
    t.eq(spawned.args[1], "--a11y", "the child is told where to publish")
    t.eq(spawned.args[2], prefix)
    local joined = " " .. table.concat(spawned.args, " ") .. " "
    t.contains(joined, " --log-file " .. prefix .. ".log ", "every child gets its own log")
    t.contains(joined, " --error-file " .. prefix .. ".error.json ", "and its own error document")
    t.contains(joined, " --timeout 300 ", "and a lifetime, so an orphan ends itself")
    t.eq(spawned.args[#spawned.args - 1], "--page", "the plan's own arguments follow")
    t.eq(spawned.args[#spawned.args], "2")
    t.eq(program.ran, "new")
    child:frame()
    t.eq(child.backend.quit_code, 0, "quit_window ended it")
    fixture.clean(prefix)
  end)

  t.test("a window the plan launched is closed when the plan ends, even when it failed", function()
    local function run(keep)
      local prefix = helpers.tmp_path("drive-close")
      fixture.clean(prefix)
      local program, child, ticks = { count = 0, name = "" }, nil, 0
      local bot = automation.new({ ui = helpers.screen(function() end).ui, build = function() end })
      local report = drive.run(bot, {
        windows = { w = { prefix = prefix, keep = keep, launch = { source = "x" } } },
        steps = { { action = "launch", window = "w" }, { action = "click", window = "w", target = "#nope" } },
      }, {
        spawn = function()
          child = fixture.make_child(prefix, program)
          child:frame()
          return true, "cmd"
        end,
        pump = function() ticks = ticks + 0.1 if child then child:frame() end end,
        now = function() return ticks end,
      })
      child:frame()
      fixture.clean(prefix)
      return report, child
    end
    local report, child = run(false)
    t.eq(report.ok, false, "the plan failed on the missing element")
    t.eq(child.backend.quit_code, 0, "and still closed the window it opened")
    t.eq(report.closed[1], "w")
    local kept, kept_child = run(true)
    t.eq(kept_child.backend.quit_code, nil, "keep: true leaves it open")
    t.eq(#kept.closed, 0)
  end)

  t.test("launch refuses a window with nothing to launch, and reports a spawn that failed", function()
    local _, bot = make({ clicks = 0, value = "" })
    local prefix = helpers.tmp_path("drive-nolaunch")
    local report = drive.run(bot, {
      windows = { notes = { prefix = prefix } },
      steps = { { action = "launch", window = "notes" } },
    })
    t.eq(report.ok, false)
    t.contains(report.error, "no `launch.source`")

    local failed = drive.run(bot, {
      windows = { notes = { prefix = prefix, launch = { source = "x" } } },
      steps = { { action = "launch", window = "notes" } },
    }, { spawn = function() return nil, "love: not found" end })
    t.eq(failed.ok, false)
    t.contains(failed.error, "love: not found")
    fixture.clean(prefix)
  end)

  t.test("window mistakes are named: undeclared, missing prefix, and window-only steps", function()
    local _, bot = make({ clicks = 0, value = "" })
    local undeclared = drive.run(bot, { steps = { { action = "click", window = "ghost", target = "x" } } })
    t.contains(undeclared.error, "no window 'ghost' is declared")
    local no_prefix = drive.run(bot, { windows = { w = {} }, steps = { { action = "wait", seconds = 0 } } })
    t.eq(no_prefix.ok, false)
    t.contains(no_prefix.error, "needs a `prefix`")
    t.eq(#no_prefix.steps, 0, "nothing ran against a plan that could not be set up")
    local needs = drive.run(bot, { steps = { { action = "launch" } } })
    t.contains(needs.error, "needs a `window`")
  end)

  -- -- automatic screenshots (`shots.lua`) --------------------------------------------------------

  local function names(list)
    local out = {}
    for _, path in ipairs(list) do out[#out + 1] = path:match("[^/]+$") end
    return out
  end

  local STEPS_ABC = {
    { action = "click", target = "label=Go" },
    { action = "check", target = "#name" },
    { action = "type", text = "hi" },
  }

  t.test("no screenshots are taken unless asked: the default is none", function()
    local s, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { steps = STEPS_ABC })
    t.eq(report.ok, true, report.error)
    t.eq(#report.screenshots, 0)
    t.eq(#s.backend.captures, 0)
  end)

  t.test("all photographs the steps that trigger something, in step order, in a directory it makes", function()
    local dir = helpers.tmp_path("auto-all")
    local s, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { screenshots = { dir = dir, on = "all" }, steps = STEPS_ABC })
    t.eq(report.ok, true, report.error)
    local got = names(s.backend.captures)
    t.eq(#got, 2, "click and type; the check only looks")
    t.eq(got[1], "001-click-label-go.png")
    t.eq(got[2], "003-type-hi.png")
    t.eq(report.steps[1].shots[1].phase, "after")
    t.eq(report.steps[2].shots, nil, "the check has no picture")
    t.eq(#report.screenshots, 2, "and the report lists them")
    t.eq(report.screenshots[2].index, 3)
  end)

  t.test("one: a single marked step, with nothing else selected", function()
    local dir = helpers.tmp_path("auto-one")
    local s, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { screenshots = { dir = dir }, steps = {
      { action = "click", target = "label=Go" },
      { action = "type", text = "hi", shot = "typed" },
      { action = "check", target = "#name" },
    } })
    t.eq(report.ok, true, report.error)
    t.eq(#s.backend.captures, 1)
    t.eq(names(s.backend.captures)[1], "002-typed.png", "the label names the file")
  end)

  t.test("a set: named actions and step numbers, and nothing else", function()
    local dir = helpers.tmp_path("auto-set")
    local s, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { screenshots = { dir = dir, on = { "type", 2 } }, steps = STEPS_ABC })
    t.eq(report.ok, true, report.error)
    local got = names(s.backend.captures)
    t.eq(#got, 2)
    t.eq(got[1], "002-check-name.png", "step 2, whatever it is")
    t.eq(got[2], "003-type-hi.png")
  end)

  t.test("failed photographs the step that failed, which is the picture you want", function()
    local dir = helpers.tmp_path("auto-failed")
    local s, bot = make({ clicks = 0, value = "" })
    local report = drive.run(bot, { screenshots = { dir = dir, on = "failed" }, steps = {
      { action = "click", target = "label=Go" },
      { action = "check", target = "#name", expect = { value = "wrong" } },
    } })
    t.eq(report.ok, false)
    t.eq(#s.backend.captures, 1, "the click passed and is not photographed")
    t.eq(names(s.backend.captures)[1], "002-check-name.png")
  end)

  t.test("when = both takes the picture before and after", function()
    local dir = helpers.tmp_path("auto-both")
    local s, bot = make({ clicks = 0, value = "" })
    drive.run(bot, { screenshots = { dir = dir, on = { "click" }, when = "both" },
      steps = { { action = "click", target = "label=Go" } } })
    local got = names(s.backend.captures)
    t.eq(got[1], "001-before-click-label-go.png")
    t.eq(got[2], "001-click-label-go.png")
  end)

  t.test("the command line photographs a plan that never mentions screenshots, and can silence one that does", function()
    local dir = helpers.tmp_path("auto-cli")
    local s, bot = make({ clicks = 0, value = "" })
    drive.run(bot, { steps = STEPS_ABC }, { shots = { dir = dir, on = { "click" } } })
    t.eq(#s.backend.captures, 1)

    local quiet, quiet_bot = make({ clicks = 0, value = "" })
    drive.run(quiet_bot, { screenshots = { dir = dir, on = "all" }, steps = STEPS_ABC },
      { shots = { dir = dir, on = "none" } })
    t.eq(#quiet.backend.captures, 0, "--shots-on none beats the plan")
  end)

  t.test("a step marked shot=false is skipped even when everything else is photographed", function()
    local dir = helpers.tmp_path("auto-skip")
    local s, bot = make({ clicks = 0, value = "" })
    drive.run(bot, { screenshots = { dir = dir, on = "all" }, steps = {
      { action = "click", target = "label=Go", shot = false },
      { action = "type", text = "hi" },
    } })
    t.eq(#s.backend.captures, 1)
    t.eq(names(s.backend.captures)[1], "002-type-hi.png")
  end)

  t.test("a typo in the policy refuses the plan: it must not quietly photograph nothing", function()
    local dir = helpers.tmp_path("auto-typo")
    local s, bot = make({ clicks = 0, value = "" })
    local typo = drive.run(bot, { screenshots = { dir = dir, on = { "clik" } }, steps = STEPS_ABC })
    t.eq(typo.ok, false)
    t.contains(typo.error, "unknown action 'clik'")
    t.eq(#typo.steps, 0, "nothing ran")
    local no_dir = drive.run(bot, { steps = { { action = "click", target = "label=Go", shot = true } } })
    t.eq(no_dir.ok, false)
    t.contains(no_dir.error, "no `screenshots.dir`")
    local relative = drive.run(bot, { screenshots = { dir = "shots", on = "all" }, steps = STEPS_ABC })
    t.contains(relative.error, "absolute")
    t.eq(#s.backend.captures, 0)
  end)

  t.test("a picture that cannot be taken is reported on the step and does not fail the plan", function()
    local dir = helpers.tmp_path("auto-broken")
    local s, bot = make({ clicks = 0, value = "" })
    s.backend.capture = function(_, done) done(false) end
    local report = drive.run(bot, { screenshots = { dir = dir, on = "all" },
      steps = { { action = "click", target = "label=Go" } } })
    t.eq(report.ok, true, "a diagnostic must not fail a passing run")
    t.ok(report.steps[1].shot_error, "but it says it could not")
    t.eq(#report.screenshots, 0)
  end)

  t.test("a step in another window is photographed in that window", function()
    local dir = helpers.tmp_path("auto-window")
    local pair = fixture.make_pair("auto-window")
    local report = drive.run(pair.bot, {
      windows = { child = { prefix = pair.prefix } },
      screenshots = { dir = dir, on = { "menu" } },
      steps = { { action = "menu", window = "child", path = "File>New" } },
    }, { pump = pair.pump, now = pair.now })
    t.eq(report.ok, true, report.error)
    t.eq(#pair.child.backend.captures, 1, "the child captured it")
    t.eq(#pair.bot.ui.backend.captures, 0, "the parent did not")
    t.contains(pair.child.backend.captures[1], "001-menu-child-file-new.png")
    t.eq(report.screenshots[1].window, "child")
    fixture.clean(pair.prefix)
  end)

  t.test("every action drive knows is documented in docs/AUTOMATION.md", function()
    local text = fileio.read_all("docs/AUTOMATION.md")
    t.ok(text, "docs/AUTOMATION.md not found: run the specs from the repository root")
    for _, entry in ipairs(drive.docs()) do
      for _, name in ipairs(entry.names) do
        t.ok(text:find("`" .. name .. "`", 1, true), "AUTOMATION.md does not document the `" .. name .. "` step")
      end
    end
  end)
end
