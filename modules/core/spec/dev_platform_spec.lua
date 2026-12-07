-- Tests for the AI development platform primitives: testkit, context, ledger, reload.
local helpers = require("modules.core.spec.helpers")
local Testkit = require("modules.core.dev.testkit")
local Context = require("modules.core.dev.context")
local Ledger = require("modules.core.dev.ledger")
local Reload = require("modules.core.dev.reload")
local backend = require("modules.core.backend")
local Dev = require("modules.core.dev")

return function(t)
  t.test("testkit counts passes, failures and skips", function()
    local report = Testkit.run(function(tt)
      tt.test("passes", function() tt.eq(1, 1) end)
      tt.test("fails", function() tt.eq(1, 2) end)
      tt.test("skips", function() tt.skip("not today") end)
    end)
    t.eq(report.passed, 1)
    t.eq(report.failed, 1)
    t.eq(report.skipped, 1)
    t.eq(#report.cases, 3)
  end)

  t.test("testkit catches suite errors", function()
    local report = Testkit.run(function() error("boom") end)
    t.eq(report.ok, false)
    t.eq(report.failed, 1)
  end)

  t.test("context keeps errors and the newest facts under budget", function()
    local ledger = Ledger.new({ dir = helpers.tmp_path("dev-context"), run = "r", session = "s" })
    ledger:emit("event", "quiet", { n = 1 })
    ledger:emit("error", "boom", { error = "bad" }, { level = "error" })
    local ctx = Context.new({ ledger = ledger, state = function() return { hp = 10 } end,
      events = function() return { "one" } end, logs = function() return { "line" } end })
    local packet = ctx:collect({ budget_tokens = 2000 })
    t.ok(packet.timeline and #packet.timeline >= 2)
    t.ok(#packet.timeline > 0)
    local rendered = Context.render(packet)
    t.contains(rendered, "Program context")
    t.contains(rendered, "hp")
  end)

  t.test("ledger writes JSONL and keeps a ring", function()
    local dir = helpers.tmp_path("dev-ledger")
    local ledger = Ledger.new({ dir = dir, run = "r", session = "s", ring = 3 })
    for i = 1, 5 do ledger:emit("event", "tick", { i = i }) end
    t.eq(#ledger:recent(10), 3)
    t.eq(ledger:recent(10)[3].data.i, 5)
    local tail = Ledger.tail(dir .. "/ledger.jsonl", 2)
    t.eq(#tail, 2)
    t.contains(tail[1], '"event":"tick"')
  end)

  t.test("reload commits a successful rebuild", function()
    local calls = 0
    local reload = Reload.new({ rebuild = function() calls = calls + 1 end })
    local report = reload:apply({ "no.such.module" })
    t.eq(report.ok, true)
    t.eq(report.generation, 1)
    t.eq(calls, 1)
  end)

  t.test("the toggle key is never typed into the note field", function()
    local stub = backend.stub({ width = 800, height = 600 })
    local dev = Dev.new({ backend = stub, dir = helpers.tmp_path("dev-toggle"), title = "Spec" })
    dev:toggle()
    t.eq(dev.overlay:textinput("`"), true)
    t.eq(dev.overlay.note, "")
    t.eq(dev.overlay:textinput("~"), true)
    t.eq(dev.overlay.note, "")
  end)

  t.test("opening the console pauses and closing resumes", function()
    local paused = nil
    local stub = backend.stub({ width = 800, height = 600 })
    local dev = Dev.new({ backend = stub, dir = helpers.tmp_path("dev-pause"), title = "Spec",
      pause = function(on) paused = on end })
    dev:toggle()
    t.eq(paused, true)
    dev:toggle()
    t.eq(paused, false)
  end)

  t.test("a screenshot while the console is open waits for a clean frame", function()
    local stub = backend.stub({ width = 800, height = 600 })
    local dev = Dev.new({ backend = stub, dir = helpers.tmp_path("dev-clean-shot"), title = "Spec" })
    dev:toggle()
    dev:update(0)
    dev:screenshot({ label = "clean" })
    t.eq(#dev.capture_pending, 1)
    dev:draw()
    t.eq(#dev.capture_pending, 0)
  end)

  t.test("the development overlay installs on a headless backend", function()
    local stub = backend.stub({ width = 800, height = 600 })
    local dev = Dev.new({ backend = stub, dir = helpers.tmp_path("dev-platform"), title = "Spec" })
    t.ok(dev.overlay)
    t.eq(dev:is_open(), false)
    dev:toggle()
    t.eq(dev:is_open(), true)
    dev:update(1 / 60)
    dev:draw()
    dev:toggle()
    t.eq(dev:is_open(), false)
  end)

  t.test("reload actually re-requires a changed module", function()
    local dir = helpers.tmp_path("dev-reload")
    require("modules.core.fileio").ensure_dir(dir)
    local file = dir .. "/reload_mod.lua"
    local handle = assert(io.open(file, "wb"))
    handle:write("return { value = 1 }")
    handle:close()
    local old_path = package.path
    package.path = dir .. "/?.lua;" .. package.path
    local value = require("reload_mod").value
    t.eq(value, 1)
    handle = assert(io.open(file, "wb"))
    handle:write("return { value = 2 }")
    handle:close()
    local reload = Reload.new({ rebuild = function() require("reload_mod") end })
    local report = reload:apply({ "reload_mod" })
    t.eq(report.ok, true)
    t.eq(require("reload_mod").value, 2)
    package.path = old_path
  end)

  t.test("reload rolls back when the smoke frame fails", function()
    local calls, fail = 0, true
    local reload = Reload.new({
      rebuild = function() calls = calls + 1 end,
      smoke = function() if fail then error("smoke failed") end end,
    })
    local report = reload:apply({ "no.such.module" })
    t.eq(report.ok, false)
    t.contains(report.error, "smoke failed")
    t.ok(calls >= 2, "rebuild ran once for the new generation and once for the rollback")
  end)

  local json = require("modules.core.json")
  local Overlay = require("modules.core.dev.overlay")
  local Testkit = require("modules.core.dev.testkit")
  local host = require("modules.core.host")

  --- A Dev on the stub backend with its panel open, and a way to press things in the panel.
  local function panel(name, opts)
    local stub = backend.stub({ width = 900, height = 640 })
    opts = opts or {}
    opts.backend, opts.dir, opts.title = stub, helpers.tmp_path("dev-" .. name), "Spec"
    os.remove(opts.dir .. "/to_program.jsonl")
    local dev = Dev.new(opts)
    dev:toggle()
    local function frame(count)
      for _ = 1, count or 1 do dev:update(1 / 60); dev:draw() end
    end
    local function click(id)
      local zone = dev.overlay.ui:find_zone(id)
      assert(zone, "no zone " .. id)
      local x, y = zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h / 2
      dev:mousemoved(x, y, 0, 0); dev:mousepressed(x, y, 1); frame(); dev:mousereleased(x, y, 1); frame(2)
    end
    frame(2)
    return dev, stub, frame, click
  end

  t.test("a pin captures the program without the panel, the state and the note, and tells the human where it went", function()
    local dev, stub, frame, click = panel("pin", { state = function() return { hp = 7, room = "crypt" } end })
    for _, char in ipairs({ "t", "o", "o", " ", "d", "a", "r", "k" }) do dev:textinput(char) end
    frame()
    click("dev:pin")
    frame(3)
    t.eq(#dev.pins, 1)
    local pin = dev.pins[1]
    t.eq(pin.n, 1); t.eq(pin.note, "too dark"); t.eq(pin.state.room, "crypt"); t.eq(pin.paused, true)
    t.ok(pin.screenshot, "the pin has a frame")
    t.eq(dev.overlay.note, "", "the note field is cleared")
    t.contains(stub.clipboard, "See pin 1 in the running program: too dark")
    t.contains(dev.overlay.message, "Pinned 1")
    local saved = json.decode(require("modules.core.fileio").read_all(pin.path))
    t.eq(saved.note, "too dark"); t.eq(saved.state.hp, 7)
    t.eq(dev:context_packet().pin.n, 1, "the context packet carries the latest pin")
  end)

  t.test("the pin tool returns the latest pin, or one by number, or says there is none", function()
    local dev = panel("pin-tool")
    local tool = dev.bridge.tools.pin
    local result, why = tool({})
    t.eq(result, nil); t.contains(why, "nothing has been pinned yet")
    dev:pin("first"); dev:update(0); dev:draw(); dev:update(0); dev:draw()
    dev:pin("second"); dev:update(0); dev:draw(); dev:update(0); dev:draw()
    t.eq(tool({}).note, "second")
    t.eq(tool({ n = 1 }).note, "first")
    result, why = tool({ n = 9 })
    t.eq(result, nil); t.contains(why, "no pin 9")
  end)

  t.test("the log shows what happened, filtered, with the agent's tool calls among it", function()
    local dev, _, frame = panel("log")
    dev:log("command", "move", { unit = 3, x = 10 })
    dev:log("event", "enemy_killed", { id = 9 })
    dev.ledger:error("rules", "attempt to index nil")
    local handle = assert(io.open(dev.dir .. "/to_program.jsonl", "ab"))
    handle:write(json.encode({ type = "request", id = "r1", name = "state", args = {} }) .. "\n")
    handle:close()
    t.eq(dev:wants_frame(), true)
    frame()
    local function shown(filter)
      dev.overlay.filter = filter
      local lines = {}
      for index, record in ipairs(dev.overlay:visible_records()) do lines[index] = Overlay.line(record) end
      return table.concat(lines, "\n"), #lines
    end
    local all = shown("all")
    t.contains(all, "command move  unit=3 x=10")
    local agent, count = shown("agent")
    t.eq(count, 2, "the request and its response")
    t.contains(agent, "agent tool_request  args=")
    t.contains(agent, "name=state")
    local program = shown("program")
    t.contains(program, "enemy_killed"); t.eq(program:find("tool_request", 1, true), nil)
    local _, problems = shown("problems")
    t.eq(problems, 1)
    local _, dev_count = shown("dev")
    t.ok(dev_count >= 1, "the session start is a dev record")
  end)

  t.test("STEP, RELOAD and TEST say what they did; closing resumes", function()
    local stepped, paused = 0, nil
    local dev, _, _, click = panel("actions", { step = function() stepped = stepped + 1 end, pause = function(on) paused = on end })
    t.eq(paused, true)
    click("dev:step")
    t.eq(stepped, 1); t.contains(dev.overlay.message, "Stepped one frame")
    t.ok(dev.overlay.ui:find_zone("dev:reload"), "the reload button is drawn")
    dev:action("reload")
    t.contains(dev.overlay.message, "no reload adapter")
    t.eq(dev.overlay.ui:find_zone("dev:resume").closes, true, "CLOSE says it closes, so an exerciser holds it to that")
    click("dev:resume")
    t.eq(dev:is_open(), false); t.eq(paused, false)
  end)

  t.test("nothing on the panel can crash it: every action on every control", function()
    -- TEST starts suites. Given one fixture on the main thread, pressing it runs and reports at once;
    -- left to discovery it would start every suite on worker threads the spec never waits for.
    local dev, stub = panel("exercise", { step = function() end,
      tests = { { name = "passing", suite = "modules.core.spec.fixtures.passing_suite", thread = false } } })
    local started = {}
    local run = dev.testing.run
    dev.testing.run = function(testing, name, opts)
      started[#started + 1] = { name = name, thread = opts and opts.thread }
      return run(testing, name, opts)
    end
    local ui = dev.overlay.ui
    local automation = require("modules.core.automation")
    local screen = { ui = ui, backend = stub }
    screen.bot = automation.new({ ui = ui, build = function()
      -- The panel owns its begin and end; the bot only needs a frame to have been drawn.
    end })
    -- The bot begins and ends frames itself, so drive the panel's own draw between them.
    screen.bot.step = function(self, count)
      for _ = 1, count or 1 do dev:update(1 / 60); dev:draw(); self.frame = self.frame + 1 end
      return self
    end
    local result = Testkit.exercise(screen, { rounds = 2, skip = function(node) return node.id == "dev:resume" end })
    t.ok(result.ok, result.message)
    t.ok(result.controls >= 5, "found " .. result.controls .. " controls")
    t.ok(#dev.pins >= 1, "pressing PIN pinned")
    t.ok(#started >= 1, "pressing TEST started the suites")
    for _, run_ in ipairs(started) do
      t.eq(run_.thread, false, "TEST ran " .. tostring(run_.name) .. " on the main thread, not a worker")
    end
  end)

  t.test("a new program does not carry out requests left over from an earlier run", function()
    local dir = helpers.tmp_path("dev-stale")
    require("modules.core.fileio").ensure_dir(dir)
    local handle = assert(io.open(dir .. "/to_program.jsonl", "wb"))
    handle:write(json.encode({ type = "request", id = "old", name = "time", args = { action = "pause" } }) .. "\n")
    handle:close()
    local dev = Dev.new({ backend = backend.stub({}), dir = dir, title = "Spec" })
    t.eq(dev:wants_frame(), false)
    dev:update(0)
    t.eq(dev.paused, nil, "yesterday's pause was not applied")
    handle = assert(io.open(dir .. "/to_program.jsonl", "ab"))
    handle:write(json.encode({ type = "request", id = "new", name = "time", args = { action = "pause" } }) .. "\n")
    handle:close()
    t.eq(dev:wants_frame(), true)
    dev:update(0)
    t.eq(dev.paused, true)
  end)

  t.test("host.dev installs nothing in automated runs or when switched off", function()
    local stub = backend.stub({})
    for _, flag in ipairs({ "--shot", "--drive", "--test", "--spec", "--no-dev" }) do
      t.eq(host.dev({ backend = stub, argv = { ".", flag, "x" } }), nil, flag)
    end
    t.eq(host.dev({ backend = stub, argv = { "." }, getenv = function(name) return name == "AI_WRIGHT_DEV" and "0" or nil end }), nil)
  end)

  t.test("host.dev is nil in a packaged build, where the dev layer was removed; a broken one is loud", function()
    local stub = backend.stub({})
    local saved, saved_init = package.loaded["modules.core.dev"], package.loaded["modules.core.dev.init"]
    local real_loaders = package.loaders
    local function with_loader(message, fn)
      package.loaded["modules.core.dev"], package.loaded["modules.core.dev.init"] = nil, nil
      package.loaders = { function(name)
        if name:find("^modules%.core%.dev") then error(message:gsub("NAME", name), 0) end
        return nil
      end }
      for _, loader in ipairs(real_loaders) do package.loaders[#package.loaders + 1] = loader end
      local ok, value = pcall(fn)
      package.loaders = real_loaders
      package.loaded["modules.core.dev"], package.loaded["modules.core.dev.init"] = saved, saved_init
      return ok, value
    end
    local ok, value = with_loader("module 'NAME' not found:\n\tno file", function()
      return host.dev({ backend = stub, argv = { "." }, getenv = function() return nil end })
    end)
    t.eq(ok, true); t.eq(value, nil)
    ok, value = with_loader("modules/core/dev/init.lua:12: unexpected symbol", function()
      return host.dev({ backend = stub, argv = { "." }, getenv = function() return nil end })
    end)
    t.eq(ok, false); t.contains(tostring(value), "unexpected symbol")
  end)

  t.test("the watcher reloads an edited file, and a file under a watched directory, by itself", function()
    local now, stamps = 0, { ["program/rules.lua"] = 1, ["program/ui/hud.lua"] = 1 }
    local files = { "program/ui/hud.lua" }
    local applied = {}
    local reload = Reload.new({
      rebuild = function() end, interval = 0.25, watch = { "program/rules.lua", "program/ui/" },
      stamp = function(path) return stamps[path] end, list = function() return files end,
      clock = function() return now end,
    })
    local real_apply = reload.apply
    reload.apply = function(self, paths)
      for _, path in ipairs(paths or self.pending or {}) do applied[#applied + 1] = path end
      return real_apply(self, paths)
    end
    local function tick(seconds)
      now = now + seconds
      return reload:update(0)
    end
    t.eq(tick(0.3), nil, "the first look only learns what is there")
    stamps["program/ui/hud.lua"] = 2                       -- the agent saved a file in the directory
    tick(0.3); tick(0.3)
    t.eq(applied[1], "program/ui/hud.lua")
    stamps["program/rules.lua"] = 2
    tick(0.3); tick(0.3)
    t.eq(applied[2], "program/rules.lua")
    files[2] = "program/ui/shop.lua"; stamps["program/ui/shop.lua"] = 1     -- a new file appears
    tick(0.3); tick(0.3)
    t.eq(applied[3], "program/ui/shop.lua")
    local count = #applied
    tick(0.3); tick(0.3)
    t.eq(#applied, count, "nothing changed, nothing reloaded")
  end)

  t.test("host.dev passes the reload ignore list to the watcher", function()
    local dev = Dev.new({ backend = backend.stub({}), dir = helpers.tmp_path("dev-ignore"), title = "Spec",
      reload = { rebuild = function() end, watch = { "modules/program/" },
        ignore = { "modules/program/init.lua" } } })
    t.eq(dev.reload.ignore[1], "modules/program/init.lua")
  end)

  t.test("the watcher ignores the files and directories an adapter excludes", function()
    local now, stamps = 0, {
      ["program/init.lua"] = 1, ["program/ui/hud.lua"] = 1, ["program/scratch/tmp.lua"] = 1,
    }
    local files = { "program/init.lua", "program/ui/hud.lua", "program/scratch/tmp.lua" }
    local reload = Reload.new({
      rebuild = function() end, interval = 0.25,
      watch = { "program/" },
      ignore = { "program/init.lua", "program/scratch/" },
      stamp = function(path) return stamps[path] end, list = function() return files end,
      clock = function() return now end,
    })
    local function tick(seconds)
      now = now + seconds
      return reload:update(0)
    end
    local watched = {}
    for _, path in ipairs(reload:watched()) do watched[#watched + 1] = path end
    t.eq(table.concat(watched, ","), "program/ui/hud.lua", "only the adapter's own layer is watched")
    tick(0.3)                                                   -- learn what is there
    stamps["program/init.lua"] = 2                              -- the host adapter changed
    stamps["program/scratch/tmp.lua"] = 2                       -- and an ignored scratch file
    tick(0.3); tick(0.3)
    t.eq(reload.last_report, nil, "ignored changes do not reload")
    stamps["program/ui/hud.lua"] = 2                            -- a real module changed
    tick(0.3); tick(0.3)
    t.ok(reload.last_report and reload.last_report.ok, "the watched module reloads")
    t.eq(table.concat(reload.last_report.paths, ","), "program/ui/hud.lua")
  end)
end
