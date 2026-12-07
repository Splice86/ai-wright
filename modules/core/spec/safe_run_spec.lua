-- A development run survives its own errors: the guard, the contained frame, rollback after a reload,
-- the error state (with every dev tool still answering), the hang watchdog, and the cases that must still
-- end the process (the bootstrap, the dev platform itself, a hang nothing can interrupt).
local helpers = require("modules.core.spec.helpers")
local backend = require("modules.core.backend")
local fileio = require("modules.core.fileio")
local json = require("modules.core.json")
local Guard = require("modules.core.guard")
local Dev = require("modules.core.dev")

local function now() return love.timer.getTime() end

--- A loop the JIT cannot compile (it creates a closure each time round), so the count hook runs in it.
local function interpreted_spin()
  while true do local _ = function() end end
end

--- Read the JSON lines of a file.
local function lines_of(path)
  local out = {}
  for line in (fileio.read_all(path) or ""):gmatch("[^\n]+") do
    local ok, record = pcall(json.decode, line)
    if ok then out[#out + 1] = record end
  end
  return out
end

local function find(records, field, value)
  for _, record in ipairs(records) do
    if record[field] == value then return record end
  end
  return nil
end

--- A program the specs can break on purpose: a module whose version decides whether it fails, a Dev with a
--- reload adapter for it, and LÖVE callbacks installed through the dev layer (put back by `done`).
local function program(name, opts)
  opts = opts or {}
  local module = "ai-wright_spec_safe_" .. name
  local world = { version = 1, fails = {}, score = 0, updates = 0, draws = 0, keys = 0 }
  package.loaded[module] = nil
  package.preload[module] = function()
    local version = world.version
    local function maybe(where)
      if world.fails[where] == version then
        local nothing = nil
        return nothing.field             -- attempt to index a nil value
      end
    end
    return {
      version = version,
      update = function() maybe("update"); world.updates = world.updates + 1; world.score = world.score + 1 end,
      draw = function() maybe("draw"); world.draws = world.draws + 1 end,
      keypressed = function() maybe("keypressed"); world.keys = world.keys + 1 end,
    }
  end
  local code = require(module)
  local dir = helpers.tmp_path("safe-" .. name)
  os.remove(dir .. "/to_program.jsonl"); os.remove(dir .. "/to_bridge.jsonl"); os.remove(dir .. "/ledger.jsonl")
  local saved = {}
  for _, callback in ipairs(Dev.CALLBACKS) do saved[callback] = love[callback] end
  love.update = function(dt) code.update(dt) end
  love.draw = function() code.draw() end
  love.keypressed = function(key) code.keypressed(key) end
  local stub = backend.stub({ width = 800, height = 600 })
  local dev = Dev.new({
    backend = stub, dir = dir, title = "Spec",
    state = function() return { score = world.score, version = code.version } end,
    safe = opts.safe == nil and { watchdog = false } or opts.safe,
    restart = opts.restart,
    reload = opts.reload ~= false and {
      watch = {},
      rebuild = function() code = require(module) end,
      snapshot = function() return { score = world.score } end,
      restore = function(state) world.score = state.score end,
    } or nil,
  }):install()
  local env = { dev = dev, world = world, stub = stub, dir = dir, module = module }
  function env.frame(count)
    for _ = 1, count or 1 do love.update(1 / 60); love.draw() end
  end
  --- Change the "file" and reload it, as a save would.
  function env.save(version)
    world.version = version
    return dev:apply_reload({ module })
  end
  function env.code() return code end
  --- Send a request on the bridge's channel, run a frame, and return the program's answer.
  function env.request(tool, args)
    env.n = (env.n or 0) + 1
    local id = "spec-" .. env.n
    local handle = assert(io.open(dir .. "/to_program.jsonl", "ab"))
    handle:write(json.encode({ type = "request", id = id, name = tool, args = args or {} }) .. "\n")
    handle:close()
    for _ = 1, 3 do
      env.frame()
      local answer = find(lines_of(dir .. "/to_bridge.jsonl"), "id", id)
      if answer then return answer end
    end
    return nil
  end
  function env.done()
    dev:shutdown()
    for _, callback in ipairs(Dev.CALLBACKS) do love[callback] = saved[callback] end
    package.preload[module] = nil
    package.loaded[module] = nil
  end
  return env
end

--- Run a fixture program as its own process (`modules/core/spec/fixtures/safe_run/<name>`). Returns the exit
--- code, or nil and why when this machine cannot run one (no `love` binary on PATH, no `timeout`).
local function run_fixture(name, args)
  if love.system and love.system.getOS() == "Windows" then return nil, "needs a POSIX shell" end
  local root = love.filesystem.getSource()
  local probe = io.popen("command -v love >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1 && echo yes")
  local found = probe and probe:read("*l")
  if probe then probe:close() end
  if found ~= "yes" then return nil, "needs love and timeout on PATH" end
  local quoted = {}
  for _, value in ipairs(args or {}) do quoted[#quoted + 1] = "'" .. tostring(value):gsub("'", "'\\''") .. "'" end
  local command = string.format("cd '%s' && timeout -s KILL 30 love 'modules/core/spec/fixtures/safe_run/%s' "
    .. "--root '%s' %s >/dev/null 2>&1; echo $?", root, name, root, table.concat(quoted, " "))
  local handle = io.popen(command)
  local code = handle and tonumber(handle:read("*l"))
  if handle then handle:close() end
  return code
end

return function(t)
  -- The guard ----------------------------------------------------------------------------------

  t.test("the guard returns an error as data: message, traceback, where, file and line", function()
    local guard = Guard.new({ hang_seconds = false })
    t.eq(guard:call("update", function() end), true)
    local ok, failure = guard:call("draw", function() local x = nil; return x.y end)
    t.eq(ok, false)
    t.contains(failure.message, "attempt to index")
    t.contains(failure.traceback, "stack traceback")
    t.eq(failure.where, "draw")
    t.contains(failure.file, "safe_run_spec.lua")
    t.ok(type(failure.line) == "number" and failure.line > 0)
    t.eq(Guard.locate("modules/program/ui.lua:42: boom"), "modules/program/ui.lua")
    t.eq(select(2, Guard.locate("modules/program/ui.lua:42: boom")), 42)
    t.eq(Guard.locate("no place", "stack traceback:\n\t[C]: in function 'error'\n\tprogram/rules.lua:7: in f"), "program/rules.lua")
  end)

  t.test("the guard's hook interrupts an interpreted infinite loop", function()
    local guard = Guard.new({ hang_seconds = 0.15 })
    local started = now()
    local ok, failure = guard:call("update", interpreted_spin)
    t.eq(ok, false)
    t.eq(failure.hang, true)
    t.contains(failure.message, "frame exceeded 0.15s (possible infinite loop) at ")
    t.contains(failure.message, "safe_run_spec.lua:")
    t.ok(now() - started < 2, "interrupted promptly")
    t.eq(debug.gethook(), nil, "the hook is gone after the call")
  end)

  t.test("the guard leaves someone else's hook alone, and a nested call is the outer call's", function()
    local guard = Guard.new({ hang_seconds = 1 })
    local function other() end
    debug.sethook(other, "", 1000000)
    t.eq(guard:call("update", function() end), true)
    t.eq(debug.gethook(), other, "a debugger's hook is still set")
    debug.sethook()
    local ok, failure = guard:call("outer", function()
      guard:call("inner", function() error("deep", 0) end)
      error("not reached", 0)
    end)
    t.eq(ok, false); t.eq(failure.message, "deep"); t.eq(failure.where, "outer")
  end)

  -- Rollback after a reload --------------------------------------------------------------------

  for _, where in ipairs({ "update", "draw", "keypressed" }) do
    t.test("an error in " .. where .. " soon after a reload rolls that reload back and the program keeps running", function()
      local env = program("rollback-" .. where)
      local dev, world = env.dev, env.world
      env.frame(3)
      t.eq(world.updates, 3)
      world.fails[where] = 2
      local report = env.save(2)
      t.eq(report.ok, true, "the reload itself succeeds: the bug is only met at run time")
      t.eq(env.code().version, 2)
      world.score = 99                         -- what the new code did before it failed
      if where == "keypressed" then love.keypressed("a") end
      env.frame()
      t.eq(dev.broken, nil, "not in the error state")
      t.eq(env.code().version, 1, "the previous generation is back")
      t.eq(world.score, 3 + (where == "keypressed" and 1 or 0), "the state from before the reload")
      local rolled = find(dev.ledger:recent(50), "event", "rolled_back")
      t.ok(rolled, "a rolled_back record")
      t.eq(rolled.data.rolled_back, 1); t.contains(rolled.data.error, "attempt to index")
      t.eq(rolled.data.where, where)
      t.ok(find(dev.ledger:recent(50), "event", "runtime"), "the error itself is a record, with its traceback")
      t.ok(find(lines_of(env.dir .. "/to_bridge.jsonl"), "name", "rolled_back"), "the bridge was told")
      local before = world.updates
      env.frame(2)
      if where == "keypressed" then love.keypressed("a") end
      t.eq(world.updates, before + 2, "the old code runs on")
      env.done()
    end)
  end

  t.test("an error long after a reload is not blamed on it: it enters the error state", function()
    local env = program("late", { safe = { watchdog = false, rollback_seconds = 0, rollback_frames = 2 } })
    env.save(2)
    env.frame(5)
    env.world.fails.update = 2
    env.frame()
    t.ok(env.dev.broken, "the error state")
    t.eq(env.code().version, 2, "nothing was rolled back")
    env.done()
  end)

  t.test("an error within 10 s but many frames after a reload is not blamed on it: both limits must hold", function()
    local env = program("late-frames", { safe = { watchdog = false, rollback_seconds = 10, rollback_frames = 3 } })
    env.save(2)
    env.frame(5)                              -- 5 frames, well within 10 s
    env.world.fails.update = 2
    env.frame()
    t.ok(env.dev.broken, "the error state: an on-demand program's frames can be hours apart")
    t.eq(env.code().version, 2, "nothing was rolled back")
    env.done()
  end)

  t.test("a rollback limit set to false is not applied", function()
    local env = program("no-frame-limit", { safe = { watchdog = false, rollback_seconds = 10, rollback_frames = false } })
    env.save(2)
    env.frame(200)
    env.world.fails.update = 2
    env.frame()
    t.eq(env.dev.broken, nil); t.eq(env.code().version, 1, "rolled back on the seconds alone")
    env.done()
  end)

  t.test("resume { restart = true } whose restart fails and is rolled back says so, and the program runs", function()
    local env
    env = program("restart-rollback", { restart = function() env.code().update() end })
    env.world.fails.update = 2
    env.save(2)                               -- new code that fails in update
    env.dev:enter_error_state({ message = "stopped", where = "update" }, {})
    local answer = env.request("resume", { restart = true })
    t.eq(answer.ok, true, tostring(answer.error))
    t.eq(answer.result.rolled_back, 2 - 1); t.eq(answer.result.restarted, false)
    t.contains(answer.result.error, "attempt to index")
    t.eq(env.dev.broken, nil, "not in the error state")
    t.eq(env.dev.overlay.error, nil, "the error screen is gone")
    t.eq(env.code().version, 1, "the code from before the reload")
    local updates = env.world.updates
    env.frame()
    t.eq(env.world.updates, updates + 1, "running")
    env.done()
  end)

  -- The error state ----------------------------------------------------------------------------

  t.test("an error with no reload behind it stops the program, and every dev tool still answers", function()
    local env = program("state")
    local dev, world = env.dev, env.world
    env.frame(2)
    world.fails.update = 1
    env.frame()
    t.ok(dev.broken, "in the error state")
    t.contains(dev.broken.summary, "while updating")
    t.eq(dev.broken.summary:find("traceback", 1, true), nil, "the human's line is not a traceback")
    world.fails.update = nil
    local updates, draws = world.updates, world.draws
    env.frame(3)
    t.eq(world.updates, updates, "update is not called"); t.eq(world.draws, draws, "nor draw")
    love.keypressed("a"); t.eq(world.keys, 0, "nor input")

    local state = env.request("state")
    t.eq(state.ok, true); t.eq(state.result.score, 2)
    local logs = env.request("logs", { limit = 100 })
    t.eq(logs.ok, true)
    local runtime = find(logs.result, "event", "runtime")
    t.ok(runtime, "the error is in the logs")
    t.contains(runtime.data.traceback, "stack traceback")
    t.ok(runtime.data.artifact, "with an artifact")
    local artifact = json.decode(fileio.read_all(runtime.data.artifact))
    t.eq(artifact.state.score, 2, "the artifact holds the state at the error"); t.ok(artifact.traceback)
    local context = env.request("context", { focus = "error" })
    t.eq(context.ok, true)
    local shot = env.request("screenshot")
    t.eq(shot.ok, true); t.ok(shot.result.path, "a screenshot of the error screen")
    t.ok(dev.overlay.ui:find_zone("dev:error:title"), "the error screen is drawn")
    t.contains(dev.overlay.ui:find_zone("dev:error:title").label, "The program hit an error. The AI has the details")
    dev.heartbeat_at = -math.huge             -- the next frame writes one
    env.frame()
    local status = json.decode(fileio.read_all(env.dir .. "/status.json"))
    t.contains(status.broken, "while updating", "the heartbeat says it is stopped")
    t.ok(find(lines_of(env.dir .. "/to_bridge.jsonl"), "name", "error_state"), "the bridge was told")

    -- The panel still opens over it.
    dev:keypressed("`"); env.frame()
    t.eq(dev:is_open(), true)
    dev:keypressed("escape"); env.frame()

    -- A fix, saved: the reload succeeds and the program resumes from where it was.
    local reload = env.request("reload", { paths = { env.module } })
    t.eq(reload.ok, true); t.eq(reload.result.resumed, true)
    t.eq(dev.broken, nil)
    env.frame(2)
    t.eq(world.updates, updates + 2, "running again")
    t.eq(world.score, 4, "from the state it stopped in")
    t.ok(find(dev.ledger:recent(50), "event", "resumed"))
    env.done()
  end)

  t.test("a fix that fails again soon after resuming is not rolled back into the code that broke", function()
    local env = program("again")
    env.world.fails.update = 1
    env.frame()
    t.ok(env.dev.broken)
    env.world.fails.update = 2
    env.save(2)
    t.eq(env.dev.broken, nil, "the reload resumed the program")
    env.frame()
    t.ok(env.dev.broken, "the new code failed too: the error state, not a rollback to the broken code")
    t.eq(env.code().version, 2)
    env.done()
  end)

  t.test("resume continues from the error state, restart rebuilds first, and R on the error screen continues", function()
    local restarts = 0
    local env = program("resume", { restart = function() restarts = restarts + 1 end })
    local answer = env.request("resume")
    t.eq(answer.ok, true); t.eq(answer.result.resumed, false, "nothing to resume while running")
    env.world.fails.update = 1
    env.frame()
    t.ok(env.dev.broken)
    env.world.fails.update = nil
    answer = env.request("resume", { restart = true })
    t.eq(answer.ok, true); t.eq(answer.result.restarted, true); t.eq(restarts, 1)
    t.eq(env.dev.broken, nil)
    env.world.fails.draw = 1
    env.frame()
    t.ok(env.dev.broken); t.contains(env.dev.broken.summary, "while drawing")
    env.world.fails.draw = nil
    env.frame()
    love.keypressed("r")
    t.eq(env.dev.broken, nil, "R continued")
    local draws = env.world.draws
    env.frame()
    t.eq(env.world.draws, draws + 1)
    env.done()
  end)

  t.test("the error screen: every control can be pressed without raising", function()
    local env = program("exercise")
    env.world.fails.update = 1
    env.frame(2)
    local Testkit = require("modules.core.dev.testkit")
    local automation = require("modules.core.automation")
    local ui = env.dev.overlay.ui
    local screen = { ui = ui, backend = env.stub }
    screen.bot = automation.new({ ui = ui, build = function() end })
    screen.bot.step = function(self, count)
      for _ = 1, count or 1 do env.frame(); self.frame = self.frame + 1 end
      return self
    end
    local result = Testkit.exercise(screen, { rounds = 1 })
    t.ok(result.ok, result.message)
    env.done()
  end)

  t.test("an infinite loop in program code is interrupted by the watchdog and enters the error state", function()
    local env = program("hang", { safe = { watchdog = false, hang_seconds = 0.2 } })
    env.frame()
    env.code().update = interpreted_spin     -- the program's module, as the wrapped love.update calls it
    local started = now()
    love.update(1 / 60)
    t.ok(now() - started < 3, "the frame ended")
    t.ok(env.dev.broken, "the error state")
    t.eq(env.dev.broken.hang, true)
    t.contains(env.dev.broken.message, "frame exceeded 0.2s (possible infinite loop) at ")
    t.contains(env.dev.broken.summary, "ran too long")
    local state = env.request("state")
    t.eq(state.ok, true, "the tools answer after a hang")
    env.done()
  end)

  t.test("an error in the dev platform itself is not contained: it reaches the crash handler", function()
    local env = program("platform")
    env.dev.bridge.poll = function() error("the bridge broke") end
    local ok, err = pcall(love.update, 1 / 60)
    t.eq(ok, false); t.contains(err, "the bridge broke")
    env.done()
  end)

  t.test("safe = false calls the program directly: an error ends the process as in a release build", function()
    local env = program("unsafe", { safe = false })
    env.world.fails.update = 1
    local ok, err = pcall(love.update, 1 / 60)
    t.eq(ok, false); t.contains(err, "attempt to index")
    t.eq(env.dev.broken, nil)
    env.done()
  end)

  t.test("a dead thread is a record, not a crash; a program's own threaderror is still called", function()
    local env = program("threaderror")
    t.eq(Dev.is_love_default(function() end), false)
    love.threaderror(nil, "worker: boom")
    t.ok(find(env.dev.ledger:recent(20), "event", "thread_error"), "logged")
    t.eq(env.dev.broken, nil)
    env.done()
  end)

  -- The watchdog thread --------------------------------------------------------------------------

  t.test("the watchdog thread reports a call that has run too long (the case the hook cannot reach)", function()
    local Watchdog = require("modules.core.dev.watchdog")
    local dir = helpers.tmp_path("safe-watchdog")
    fileio.ensure_dir(dir)
    os.remove(dir .. "/ledger.jsonl"); os.remove(dir .. "/to_bridge.jsonl")
    local dog = Watchdog.start({ dir = dir, run = "spec", hang_seconds = 0.2, grace = 0, exit_seconds = false, poll = 0.05 })
    if not dog then t.skip("needs love.thread") end
    dog:enter("update")
    local deadline = now() + 0.7
    while now() < deadline do end         -- compiled, and calling C: no hook would ever run here
    dog:leave()
    love.timer.sleep(0.15)
    dog:stop()
    t.eq(dog:error(), nil, "the thread ended cleanly")
    local hang = find(lines_of(dir .. "/ledger.jsonl"), "event", "hang")
    t.ok(hang, "a hang record in the ledger")
    t.eq(hang.data.where, "update"); t.eq(hang.data.interruptible, false)
    t.ok(find(lines_of(dir .. "/to_bridge.jsonl"), "name", "hang"), "and on the bridge")
  end)

  -- Processes that must still end ------------------------------------------------------------------

  t.test("an error in the bootstrap still exits 70 with the error file", function()
    local path = helpers.tmp_path("safe-bootstrap.json")
    os.remove(path)
    local code, why = run_fixture("bootstrap", { "--error-file", path })
    if code == nil then t.skip(why) end
    t.eq(code, 70)
    local document = json.decode(fileio.read_all(path) or "{}")
    t.eq(document.ok, false); t.contains(document.error, "attempt to index")
  end)

  t.test("a hang nothing can interrupt ends the process: exit 70, the error file, a hang record", function()
    local path = helpers.tmp_path("safe-hang.json")
    local dir = helpers.tmp_path("safe-hang")
    fileio.ensure_dir(dir)
    os.remove(path); os.remove(dir .. "/ledger.jsonl")
    local started = now()
    local code, why = run_fixture("hang", { "--error-file", path, "--dir", dir })
    if code == nil then t.skip(why) end
    t.eq(code, 70)
    t.ok(now() - started < 15, "it did not wait for the 30 s kill")
    local document = json.decode(fileio.read_all(path) or "{}")
    t.contains(document.error, "did not respond")
    t.ok(find(lines_of(dir .. "/ledger.jsonl"), "event", "hang_exit"))
  end)

  t.test("in the real love.run, a runtime error and a dead worker thread leave the program running", function()
    local dir = helpers.tmp_path("safe-survive")
    fileio.ensure_dir(dir)
    os.remove(dir .. "/ledger.jsonl")
    local code, why = run_fixture("survive", { "--dir", dir })
    if code == nil then t.skip(why) end
    t.eq(code, 0, "it quit by itself, after 30 frames in the error state")
    local records = lines_of(dir .. "/ledger.jsonl")
    t.ok(find(records, "event", "error_state"), "the error state was entered")
    local deaths = 0
    for _, record in ipairs(records) do if record.event == "thread_error" then deaths = deaths + 1 end end
    t.eq(deaths, 2, "the pool's worker and a raw thread, both recorded")
  end)
end
