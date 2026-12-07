-- The program-side development platform.
--
-- The agent works in a real terminal beside the program, with whatever tool the human
-- chose. This is the program's half of that arrangement:
--
--   * senses and actuators the agent reaches through the MCP bridge: screenshot (always of
--     the program as the player sees it, never of the dev panel), state, logs, events,
--     context, reload, tests, time, control, the latest pin, and the text field the human
--     is in (read it, and edit it the way typing does: `modules.core.dev.text`);
--   * the ` panel for the human: it pauses the program, shows the log, and PINs the moment
--     (frame, state, recent actions, a note) so the agent can be told "look at my pin";
--   * a file watcher that reloads changed modules without a restart;
--   * a contained frame: the program's update, draw and input run through one guard
--     (`modules/core/guard.lua`), so a runtime error in new code does not end the process. An error
--     soon after a reload rolls that reload back; any other error stops the program's code, shows the
--     human a short message, and keeps every tool working until a reload or `resume` (see "When the
--     program breaks" in docs/DEV_PLATFORM.md). A hang watchdog reports what the guard cannot interrupt.
--
--   local dev = require("modules.core.host").dev({       -- nil in a packaged build
--     backend = require("modules.core.backend.love"),
--     title = "My Program",
--     state = function() return { scene = scene.name, player = player.summary() } end,
--     reload = { rebuild = function() Program = require("modules.program.program") end, watch = { "modules/program/ui/" } },
--     pause = function(on) program.paused = on end,
--     step = function(dt) program:step(dt) end,
--   })
--
-- `host.dev` creates and installs it; `Dev.new(opts):install()` is the same thing by hand.
-- The bridge process talks to the program over .ai-wright/run/to_program.jsonl / to_bridge.jsonl.
-- Everything here is for development and is left out of a packaged program.
local Backend = require("modules.core.backend")
local Capture = require("modules.core.dev.capture")
local Bridge = require("modules.core.dev.bridge")
local Context = require("modules.core.dev.context")
local Guard = require("modules.core.guard")
local Ledger = require("modules.core.dev.ledger")
local Overlay = require("modules.core.dev.overlay")
local Reload = require("modules.core.dev.reload")
local Testing = require("modules.core.dev.testing")
local Text = require("modules.core.dev.text")
local Act = require("modules.core.dev.act")
local Clocks = require("modules.core.dev.clocks")
local UiTree = require("modules.core.dev.uitree")
local Watches = require("modules.core.dev.watches")
local Watchdog = require("modules.core.dev.watchdog")

local Dev = {}
Dev.__index = Dev

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function ensure_dir(path)
  local ok, fileio = pcall(require, "modules.core.fileio")
  if ok then return fileio.ensure_dir(path) end
  return true
end

-- The process's real working directory (LÖVE's getcwd, with any symlink resolved), so the paths the agent is
-- given compare equal to the bridge's root; else $PWD, else `pwd`.
local function working_directory()
  if love and love.filesystem and love.filesystem.getWorkingDirectory then
    local ok, cwd = pcall(love.filesystem.getWorkingDirectory)
    if ok and type(cwd) == "string" and cwd ~= "" then return (cwd:gsub("[/\\]$", "")) end
  end
  local pwd = os.getenv("PWD")
  if pwd and pwd ~= "" then return pwd:gsub("[/\\]$", "") end
  local handle = io.popen("pwd 2>/dev/null")
  if handle then
    local value = handle:read("*l")
    handle:close()
    if value and value ~= "" then return value end
  end
  return "."
end

local function absolute(path)
  path = tostring(path)
  if path:sub(1, 1) == "/" then return path end
  if path:match("^%a:[/\\]") then return path end
  return working_directory() .. "/" .. path
end

local function copy(value, depth)
  if type(value) ~= "table" then return value end
  if (depth or 0) > 3 then return "<deep>" end
  local out = {}
  for key, item in pairs(value) do out[key] = copy(item, (depth or 0) + 1) end
  return out
end

local function list_artifacts(dir, limit)
  local out = {}
  local ok, fileio = pcall(require, "modules.core.fileio")
  local handle = io.popen("ls -1t '" .. tostring(dir):gsub("'", "'\\''") .. "' 2>/dev/null")
  if not handle then return out end
  for line in handle:lines() do
    if #out < (limit or 20) and line ~= "" then out[#out + 1] = dir .. "/" .. line end
  end
  handle:close()
  return out
end

--- opts.backend (required), opts.title, opts.dir, opts.name, opts.run, opts.session
--- opts.state, opts.events, opts.logs, opts.artifacts
--- opts.reload = { rebuild=, snapshot=, restore=, smoke=, watch=, ignore=, all= }
--- opts.tests = { { name=, suite=, thread=, timeout= }... } (default: every *_suite.lua found)
--- opts.pause(on), opts.step(dt), opts.resume(), opts.on_action(name)
--- opts.ui (the program's Ui: the audit, control, the text tools, program_ui and program_act need it; a program
---   that makes its Ui later calls `dev:attach_ui(ui)`)
--- opts.audit   a `modules.core.audit` to use, or false for none. Default: with a Ui, one is attached
---   (the human's steps for program_steps, program_watch and the context packet)
--- opts.program_clock () -> { tick =, time =, paused = }: the program's own clock, put in every `clock` block
--- opts.allow_secret_text  let the agent edit password fields (their text is never returned)
--- opts.restart()   what `resume { restart = true }` calls to start the scene again (default: reload's rebuild)
--- opts.safe = { hang_seconds = 5, check_every = 100000, rollback_seconds = 10, rollback_frames = 120,
---   exit_seconds = 30, watchdog = true } or false: the contained frame (see the module comment). An error
---   rolls the last reload back only within both rollback limits (false drops a limit: `within_rollback`).
---   `false` calls the program directly, so an error ends the process as in a release build.
function Dev.new(opts)
  opts = opts or {}
  local backend = Backend.check(assert(opts.backend, "Dev.new needs a backend"))
  local dir = absolute(opts.dir or ".ai-wright/run")
  ensure_dir(dir)
  ensure_dir(dir .. "/artifacts")
  local self = setmetatable({
    backend = backend,
    title = opts.title or "Program",
    dir = dir,
    run = opts.run or ("run-" .. tostring(os.time())),
    session = opts.session,
    state_fn = opts.state,
    events_fn = opts.events,
    logs_fn = opts.logs,
    artifacts_fn = opts.artifacts,
    pause_fn = opts.pause,
    step_fn = opts.step,
    resume_fn = opts.resume,
    on_action_fn = opts.on_action,
    auto_pause = opts.auto_pause ~= false,
    paused_by_overlay = false,
    capture_pending = {},
    tests = opts.tests or {},
    audit = type(opts.audit) == "table" and opts.audit or nil,
    ui = nil,
    gameinput = opts.gameinput,
    frame = 0,
    tick = 0,
    scene = nil,
    last_shot = nil,
    pending_tests = {},
    pending_text = {},
    pending_acts = {},
    audit_opt = opts.audit,
    control_opt = opts.control,
    program_clock_fn = opts.program_clock or opts.game_clock, -- opts.game_clock: deprecated
    allow_secret_text = opts.allow_secret_text == true,
    manual_tests = nil,
    heartbeat_at = 0,
    pins = {},
    pin_count = 0,
    restart_fn = opts.restart,
    broken = nil,          -- the error state: { message, where, file, line, summary, ... } while the program is stopped
    faults = 0,
    program_frames = 0,        -- program draws that ran to the end: how much the newest code has been exercised
    last_reload = nil,     -- { generation, at, frames, from_error }: the reload a runtime error may roll back
  }, Dev)
  local safe = opts.safe
  if safe ~= false then
    safe = type(safe) == "table" and safe or {}
    self.safe = {
      hang_seconds = safe.hang_seconds == nil and Guard.HANG_SECONDS or safe.hang_seconds,
      check_every = safe.check_every or Guard.CHECK_EVERY,
      rollback_seconds = safe.rollback_seconds == nil and 10 or safe.rollback_seconds,
      rollback_frames = safe.rollback_frames == nil and 120 or safe.rollback_frames,
      exit_seconds = safe.exit_seconds == nil and 30 or safe.exit_seconds,
      watchdog = safe.watchdog ~= false,
    }
    self.guard = Guard.new({ hang_seconds = self.safe.hang_seconds, check_every = self.safe.check_every })
  end
  ensure_dir(dir .. "/pins")

  self.clocks = Clocks.new({ frame = function() return self.frame end, program = function() return self:program_clock() end })
  local stamp = function() return self.clocks:stamp() end
  self.stamp = stamp
  self.ledger = Ledger.new({ dir = dir, run = self.run, session = self.session, name = opts.name or "program",
    stamp = stamp })
  self.watches = Watches.new({ path = dir .. "/watch.jsonl", stamp = stamp, on_hit = function(hit)
    self.ledger:emit("watch", "hit", { watch = hit.watch, hit = hit.hit, note = hit.note,
      action = hit.step.action, target = hit.step.target })
    self.bridge:send_event("watch", "hit", hit)
  end })
  self.context_builder = Context.new({
    ledger = self.ledger,
    state = function() return self:state() end,
    events = function(limit) return self:events(limit) end,
    logs = function(limit) return self:logs(limit) end,
    artifacts = function(limit) return self:artifacts(limit) end,
  })
  self.capture = Capture.new({ backend = backend, dir = dir .. "/artifacts", prefix = opts.prefix or "shot" })
  self.bridge = Bridge.new({ dir = dir, name = opts.name or "program", on_record = function(record)
    self:on_bridge(record)
  end, log = function(level, event, data) self.ledger:emit("agent", event, data, { level = level }) end })
  self.testing = Testing.new({
    contain = self.guard and function(fn) return self:contained("test", fn) end or nil,
    pulse = function()
      if self.guard then self.guard:pulse() end
      if self.watchdog then self.watchdog:pulse() end
      self:beat()
    end,
  })
  self.overlay = Overlay.new({
    backend = backend,
    title = self.title,
    on_action = function(action, value) self:action(action, value) end,
    records = function(limit) return self.ledger:recent(limit or 400) end,
    status = function()
      local last = self.pins[#self.pins]
      return {
        paused = self.paused == true, frame = self.frame, tick = self.tick, scene = self.scene,
        can_step = self.step_fn ~= nil, can_reload = self.reload ~= nil, broken = self.broken ~= nil,
        last_pin = last and (last.n .. (last.note and (": " .. last.note) or "")) or nil,
      }
    end,
  })
  if type(opts.control) == "table" and opts.control.set_mode then
    self.control = opts.control
    if not self.control.installed then self.control:install() end
  end
  self:attach_ui(opts.ui)
  if opts.reload then
    local r = opts.reload
    self.reload = Reload.new({
      snapshot = r.snapshot,
      restore = r.restore,
      rebuild = r.rebuild,
      smoke = r.smoke,
      watch = r.watch,
      ignore = r.ignore,
      interval = r.interval, all = r.all,
      log = function(level, event, data) self.ledger:emit("reload", event, data, { level = level }) end,
    })
  end
  self:register_tools()
  self.ledger:emit("session", "start", { title = self.title, run = self.run, dir = dir })
  return self
end

--- Give the dev layer the program's Ui, when the program makes it after `host.dev` (in `love.load`): the
--- audit (unless `opts.audit = false`), the control lock (`opts.control`), and the tools that read
--- and drive the interface. Safe to call again with the same Ui. Returns self.
function Dev:attach_ui(ui)
  if not ui or self.ui == ui then return self end
  self.ui = ui
  if not self.audit and self.audit_opt ~= false then
    if ui._audit then
      self.audit = ui._audit
    else
      local Audit = require("modules.core.audit")
      self.audit = Audit.new({ ui = ui, program = self.title }):install()
    end
  end
  if self.audit and self.audit.stamp == nil then self.audit.stamp = self.stamp end
  self.watches.audit = self.audit
  local want = self.control_opt
  if want and not self.control then
    local Control = require("modules.core.control")
    local config = want == true and {} or (type(want) == "table" and want or { mode = want })
    config.ui = ui
    config.gameinput = self.gameinput
    config.label = config.label or "AI CONTROL"
    self.control = Control.new(config)
    if not self.control.installed then self.control:install() end
  end
  return self
end

--- The program's own clock for the `clock` block: `opts.program_clock()`, else the tick the program gave
--- `dev:context` and whether the program is paused.
function Dev:program_clock()
  if self.program_clock_fn then
    local ok, value = pcall(self.program_clock_fn)
    if ok and type(value) == "table" then return value end
  end
  local out = { paused = self.paused == true }
  if self.tick and self.tick ~= 0 then out.tick = self.tick end
  return out
end

--- The clock block now: { wall, uptime, frame, program } (`modules.core.dev.clocks`).
function Dev:now() return self.clocks:stamp() end

--- Call this once after love.load / scene setup. It wires the standard LÖVE callbacks
--- without taking ownership of the caller's update/draw.
function Dev:install()
  local dev = self
  local previous = {}
  for _, name in ipairs(Dev.CALLBACKS) do previous[name] = love[name] end
  function love.update(dt)
    dev:run_program("update", previous.update, dt)
    dev:update(dt)
  end
  function love.draw()
    if dev:run_program("draw", previous.draw) and previous.draw then dev.program_frames = dev.program_frames + 1 end
    dev:draw()
  end
  -- Input the panel may take first (it returns true when it used the event).
  for _, name in ipairs({ "keypressed", "keyreleased", "textinput", "mousemoved", "mousepressed",
    "mousereleased", "wheelmoved" }) do
    love[name] = function(...)
      if dev[name](dev, ...) then return end
      dev:run_program(name, previous[name], ...)
    end
  end
  function love.resize(w, h)
    dev:resize(w, h)
    dev:run_program("resize", previous.resize, w, h)
  end
  -- The rest of the program's callbacks are only contained; a callback the program did not define stays undefined.
  for _, name in ipairs(Dev.CONTAINED) do
    if previous[name] then love[name] = function(...) dev:run_program(name, previous[name], ...) end end
  end
  -- A worker thread that died raises in LÖVE's default `love.threaderror`, which ends the program. The pool
  -- (`jobs.lua`) already fails that thread's job; here the death is a fact in the log, not a crash.
  local program_threaderror = previous.threaderror
  if program_threaderror and Dev.is_love_default(program_threaderror) then program_threaderror = nil end
  function love.threaderror(thread, message)
    dev.ledger:emit("error", "thread_error", { error = tostring(message) }, { level = "error" })
    dev.bridge:send_event("error", "thread_error", { error = tostring(message) })
    dev:run_program("threaderror", program_threaderror, thread, message)
  end
  -- The watchdog thread must end before LÖVE does.
  function love.quit(...)
    if previous.quit and previous.quit(...) then return true end
    dev:shutdown()
  end
  if self.safe and self.safe.watchdog and not self.watchdog then
    local crash = require("modules.core.crash")
    self.watchdog = Watchdog.start({ dir = self.dir, run = self.run, name = self.ledger.name,
      hang_seconds = self.safe.hang_seconds or 5, exit_seconds = self.safe.exit_seconds,
      error_file = crash.error_file(arg) })
  end
  -- A call known to block (`Guard.blocking`: a native file dialog) stands the watchdog down while it waits.
  if self.guard then
    self.guard.on_block = function(on) if self.watchdog then self.watchdog:stand_down(on) end end
  end
  return self
end

--- The LÖVE callbacks `install` wraps. `CONTAINED` are the ones the panel never takes.
Dev.CONTAINED = { "mousefocus", "focus", "visible", "textedited", "touchpressed", "touchmoved", "touchreleased",
  "joystickpressed", "joystickreleased", "joystickaxis", "joystickhat", "gamepadpressed", "gamepadreleased",
  "gamepadaxis", "joystickadded", "joystickremoved", "filedropped", "directorydropped", "lowmemory",
  "displayrotated" }
Dev.CALLBACKS = { "update", "draw", "keypressed", "keyreleased", "textinput", "mousemoved", "mousepressed",
  "mousereleased", "wheelmoved", "resize", "quit", "threaderror" }
for _, name in ipairs(Dev.CONTAINED) do Dev.CALLBACKS[#Dev.CALLBACKS + 1] = name end

--- Is `fn` one of LÖVE's own default callbacks (defined in its boot code), rather than the program's?
function Dev.is_love_default(fn)
  local info = type(fn) == "function" and debug.getinfo(fn, "S")
  return info and tostring(info.source):match('^=?%[love "') ~= nil or false
end

--- Stop the watchdog thread. `install` calls it from `love.quit`.
function Dev:shutdown()
  if self.watchdog then self.watchdog:stop() end
end

--- Run the program's `fn(...)` (`where` names it: "update", "draw", "keypressed", ...) inside the
--- contained frame. Returns true when it ran to the end. While the program is in the error state the
--- program is not called (false). An error becomes `fault`; nothing is raised.
function Dev:run_program(where, fn, ...)
  if fn == nil then return true end
  if self.broken then return false end
  if not self.guard then
    fn(...)
    return true
  end
  local outer = self.guard.depth == 0
  if outer and self.watchdog then self.watchdog:enter(where) end
  local ok, failure = self.guard:call(where, fn, ...)
  if outer and self.watchdog then self.watchdog:leave() end
  if not ok then self:fault(failure) end
  return ok
end
Dev.run_app = Dev.run_program  -- the deprecated name of `run_program`

--- Run `fn()` under the guard and the watchdog as `where`, without the program's fault handling: for the dev
--- layer's own main-thread work on program code (a `thread = false` test suite). Returns ok, failure.
function Dev:contained(where, fn)
  if not self.guard then
    local ok, err = pcall(fn)
    return ok, not ok and { message = tostring(err) } or nil
  end
  local outer = self.guard.depth == 0
  if outer and self.watchdog then self.watchdog:enter(where) end
  local ok, failure = self.guard:call(where, fn)
  if outer and self.watchdog then self.watchdog:leave() end
  return ok, failure
end

local function reset_graphics()
  -- An error in the middle of a draw leaves its pushes, canvas, shader and scissor behind.
  if not (love and love.graphics and love.graphics.reset) then return end
  pcall(function()
    local depth = love.graphics.getStackDepth and love.graphics.getStackDepth() or 0
    for _ = 1, depth do love.graphics.pop() end
    love.graphics.reset()
  end)
end

--- The human's one line: what stopped, and where, without the traceback (that is for the agent).
function Dev.summary(failure)
  local doing = ({ update = "while updating", draw = "while drawing", restart = "while restarting",
    step = "while stepping", pause = "while pausing" })[failure.where or ""]
    or ("while handling " .. tostring(failure.where or "an event"))
  local place = failure.file and (" in " .. tostring(failure.file) .. (failure.line and (" line " .. failure.line) or ""))
    or ""
  if failure.hang then return "A frame ran too long (it may be stuck in a loop)" .. place .. "." end
  return "It stopped " .. doing .. place .. "."
end

--- A runtime error in the program's code: record it, then roll the last reload back if it was recent,
--- or else enter the error state. Returns "rolled_back" or "error_state".
function Dev:fault(failure)
  self.faults = self.faults + 1
  -- A frame that raised never reached end_frame: drop the draws it left pending (opt-in batching),
  -- so the error screen or the rolled-back frame does not inherit them.
  local backend = self.ui and self.ui.backend
  if backend and backend.batch_reset then pcall(backend.batch_reset) end
  local generation = self.reload and self.reload.generation or nil
  local data = { where = failure.where, file = failure.file, line = failure.line, hang = failure.hang,
    seconds = failure.seconds, frame = self.frame, generation = generation }
  -- The artifact: the failure and the state at that moment, in one file the agent can read.
  local path = string.format("%s/artifacts/error-%03d.json", self.dir, self.faults)
  local document = { error = failure.message, traceback = failure.traceback, where = failure.where,
    file = failure.file, line = failure.line, hang = failure.hang, frame = self.frame, tick = self.tick,
    scene = self.scene, generation = generation, at = os.date("!%Y-%m-%dT%H:%M:%SZ"), state = copy(self:state()) }
  local encoded, text = pcall(require("modules.core.json").encode, document)
  if encoded and require("modules.core.fileio").write_atomic(path, text) then data.artifact = path end
  -- An error in draw leaves the partial frame on screen; it is what the player saw. Capture it, and draw
  -- nothing over it this frame. (After an error in update the last good frame is already gone.)
  if failure.where == "draw" and self.backend.capture then
    data.screenshot = self.capture:shot({ label = "error", frame = self.frame }, function(ok, result)
      if ok then self.ledger:emit("screenshot", "capture", result) end
    end)
  end
  reset_graphics()
  self.ledger:error("runtime", failure.message, failure.traceback, data)
  self.last_failure = { message = failure.message, where = failure.where, file = failure.file, line = failure.line,
    hang = failure.hang, artifact = data.artifact, screenshot = data.screenshot, frame = self.frame }

  local mark = self.last_reload
  if mark and self.reload and mark.generation == self.reload.generation and not mark.from_error
    and self:within_rollback(mark) then
    self.last_reload = nil
    local report = self.reload:revert(mark.generation, failure.message)
    if report and report.ok then
      local fact = { rolled_back = mark.generation, generation = report.generation, error = failure.message,
        where = failure.where, file = failure.file, line = failure.line, artifact = data.artifact }
      self.ledger:emit("reload", "rolled_back", fact, { level = "warn" })
      self.bridge:send_event("reload", "rolled_back", fact)
      self.overlay:say("Rolled back reload " .. mark.generation .. " because: " .. tostring(failure.message))
      self.last_failure.rolled_back = mark.generation
      return "rolled_back"
    end
    data.rollback_error = report and report.error or "nothing to roll back"
  end
  self:enter_error_state(failure, data)
  return "error_state"
end

--- Is a runtime error now still "soon after" the reload `mark`? Both limits must hold: at most
--- `rollback_seconds` since it (a program that draws on demand can take hours over 120 frames) and at most
--- `rollback_frames` program frames since it (a frame-heavy minute is not "soon"). A limit set to false is not applied.
function Dev:within_rollback(mark)
  local seconds, frames = self.safe.rollback_seconds, self.safe.rollback_frames
  if seconds and now() - mark.at > seconds then return false end
  if frames and self.program_frames - mark.frames > frames then return false end
  return true
end

--- Stop calling the program: the error state. The dev platform keeps running; the human sees a short message.
function Dev:enter_error_state(failure, data)
  self.broken = {
    message = failure.message, where = failure.where, file = failure.file, line = failure.line,
    hang = failure.hang, summary = Dev.summary(failure), at = now(), frame = self.frame,
    artifact = data and data.artifact, rollback_error = data and data.rollback_error,
    fresh = failure.where == "draw",     -- keep the partial frame on screen for its capture
  }
  local fact = { summary = self.broken.summary, error = failure.message, where = failure.where, file = failure.file,
    line = failure.line, hang = failure.hang, artifact = self.broken.artifact,
    rollback_error = self.broken.rollback_error,
    remedy = "fix the code and save it (or program_reload); program_resume continues, program_resume {restart=true} restarts" }
  self.ledger:emit("error", "error_state", fact, { level = "error" })
  self.bridge:send_event("error", "error_state", fact)
  if self.audit and self.audit.fact then
    pcall(self.audit.fact, self.audit, "error", { message = failure.message, where = failure.where,
      file = failure.file, line = failure.line, summary = self.broken.summary })
  end
  self.overlay:set_error({ summary = self.broken.summary, hang = failure.hang })
  self.redraw = true                   -- a program that draws on demand must still show the error screen
end

--- Leave the error state (after a reload, `resume`, or the human's R). `how` is logged. Returns true when it was in it.
function Dev:recover(how)
  local was = self.broken
  if not was then return false end
  self.broken = nil
  self.overlay:set_error(nil)
  self.redraw = true
  reset_graphics()
  local fact = { how = how, after_seconds = math.floor((now() - was.at) * 10) / 10, error = was.message }
  self.ledger:emit("error", "resumed", fact)
  self.bridge:send_event("error", "resumed", fact)
  return true
end

--- Continue from the error state; with `restart`, start the scene again first (`opts.restart`, else the
--- reload adapter's rebuild). Returns a result table, or nil and why.
function Dev:resume(restart)
  if not self.broken then return { resumed = false, running = true, note = "the program is not in the error state" } end
  if restart then
    local fn = self.restart_fn or (self.reload and self.reload.rebuild)
    if not fn then return nil, "nothing to restart with: pass opts.restart or a reload adapter" end
    local was = self.broken
    self.broken = nil                  -- run_program does not call the program while broken
    if not self:run_program("restart", fn) then
      local failure = self.last_failure or {}
      if self.broken == nil and failure.rolled_back then
        -- The restart ran new code that failed, and that reload was rolled back: the previous code runs.
        self.broken = was
        self:recover("rolled_back")
        return { resumed = true, restarted = false, rolled_back = failure.rolled_back,
          error = failure.message, artifact = failure.artifact,
          note = "the restart failed and reload " .. tostring(failure.rolled_back)
            .. " was rolled back: the program runs the code from before it" }
      end
      return nil, "the restart failed: " .. tostring(failure.message)
    end
    self.broken = was
  end
  self:recover(restart and "restart" or "continue")
  return { resumed = true, restarted = restart == true }
end

--- Every reload goes through here: the transaction (with the hang check over its rebuild), then the
--- bookkeeping a later runtime error needs, and the way out of the error state.
function Dev:apply_reload(paths)
  local report
  if self.guard then
    local ok, failure = self.guard:call("reload", function() report = self.reload:apply(paths) end)
    if not ok then error(failure.message .. "\n" .. tostring(failure.traceback), 0) end
  else
    report = self.reload:apply(paths)
  end
  return self:after_reload(report)
end

--- The file watcher's per-frame look, under the same hang check as `apply_reload`.
function Dev:guarded_reload_update(dt)
  if not self.guard then return self.reload:update(dt) end
  local report
  local ok, failure = self.guard:call("reload", function() report = self.reload:update(dt) end)
  if not ok then error(failure.message .. "\n" .. tostring(failure.traceback), 0) end
  return report
end

--- After any reload: remember a committed one (a runtime error soon after rolls it back), leave the
--- error state when it succeeded, and enter it when the reload could not even put the old code back.
function Dev:after_reload(report)
  if report and not report.ok and tostring(report.error):find("rollback failed", 1, true) and not self.broken then
    self:enter_error_state({ message = report.error, where = "reload", hang = self.guard and self.guard.hung ~= nil },
      { rollback_error = report.error })
  end
  if report and report.ok then
    self.last_reload = { generation = report.generation, at = now(), frames = self.program_frames,
      from_error = self.broken ~= nil }
    if self.broken then
      self:recover("reload")
      report.resumed = true
    end
  end
  return report
end

--- Tell the dev layer where the program is: `scene`, `tick`, `frame`. All optional. Without a
--- `frame`, the frames drawn are counted, so records and pins are still ordered.
function Dev:context(fields)
  if fields.frame then self.frame_given = true end
  self.frame = fields.frame or self.frame
  self.tick = fields.tick or self.tick
  self.scene = fields.scene or self.scene
  self.ledger:context(fields)
  return self
end

--- The program's state as the program describes it (`opts.state`), or the scene, frame and tick.
function Dev:state()
  if self.state_fn then
    local ok, value = pcall(self.state_fn)
    if ok then return value end
    return { error = tostring(value) }
  end
  return { scene = self.scene, frame = self.frame, tick = self.tick }
end

--- Recent events (the program's own source when it gave one, otherwise the ledger).
function Dev:events(limit)
  if self.events_fn then
    local ok, value = pcall(self.events_fn, limit)
    if ok then return value end
  end
  return self.ledger:recent(limit or 40, { kind = "event" })
end

--- Recent log records (the program's own source when it gave one, otherwise the ledger).
function Dev:logs(limit)
  if self.logs_fn then
    local ok, value = pcall(self.logs_fn, limit)
    if ok then return value end
  end
  return self.ledger:recent(limit or 40)
end

--- Recent artifact files: screenshots, pins, test reports.
function Dev:artifacts(limit)
  if self.artifacts_fn then
    local ok, value = pcall(self.artifacts_fn, limit)
    if ok then return value end
  end
  return list_artifacts(self.dir .. "/artifacts", limit or 20)
end

--- Write a record to the ledger: the same call as `ledger:emit`.
function Dev:log(kind, name, data, opts)
  return self.ledger:emit(kind, name, data, opts)
end

--- Capture the frame as the player sees it, without the dev panel: `done(ok, result)` gets the
--- file's path and size. With the panel open, the capture waits one frame for a clean one.
function Dev:screenshot(opts, done)
  opts = opts or {}
  opts.frame = opts.frame or self.frame
  opts.scene = opts.scene or self.scene
  opts.meta = opts.meta or {}
  opts.meta.clock = opts.meta.clock or self:now()
  -- The dev console is a client of the program, not part of the program's picture. If it is
  -- open, hide it for one draw and capture the clean frame underneath.
  if self.overlay:is_open() then
    self.capture_pending[#self.capture_pending + 1] = { opts = opts, done = done }
    return nil
  end
  return self.capture:shot(opts, function(ok, result)
    if ok then
      self.last_shot = result
      self.ledger:emit("screenshot", "capture", result)
    else
      self.ledger:error("screenshot", result)
    end
    if done then done(ok, result) end
  end)
end

--- The context packet for an agent (`modules.core.dev.context`), with the scene and frame filled in.
function Dev:context_packet(opts)
  opts = opts or {}
  opts.scene = opts.scene or self.scene
  opts.frame = opts.frame or self.frame
  opts.tick = opts.tick or self.tick
  if not opts.screenshot and self.last_shot then opts.screenshot = self.last_shot end
  if self.audit then opts.user_steps = self.audit:recent(opts.user_steps or 40) end
  local packet = self.context_builder:collect(opts)
  packet.pin = self.pins[#self.pins]            -- what the human last pinned, if anything
  packet.now = self:now()
  return packet
end

--- Pin the moment for the agent: the frame as the player sees it (the panel is hidden for
--- the capture), the state, the human's recent steps and an optional note. The pin is
--- written to `<run>/pins/pin-NNN.json`, kept for the `pin` tool, logged, and a one-line
--- pointer is copied to the clipboard to paste into the terminal. `done(pin)` is called
--- when it is written.
function Dev:pin(note, done)
  if note == "" then note = nil end
  self:screenshot({ label = "pin" }, function(ok, shot)
    self.pin_count = self.pin_count + 1
    local pin = {
      n = self.pin_count, at = os.date("!%Y-%m-%dT%H:%M:%SZ"), note = note,
      frame = self.frame, tick = self.tick, scene = self.scene, paused = self.paused == true,
      screenshot = ok and shot.path or nil, state = copy(self:state()),
      user_steps = self.audit and self.audit:recent(20) or nil,
    }
    pin.path = string.format("%s/pins/pin-%03d.json", self.dir, pin.n)
    local encoded, text = pcall(require("modules.core.json").encode, pin)
    if encoded then require("modules.core.fileio").write_atomic(pin.path, text) end
    self.pins[#self.pins + 1] = pin
    if #self.pins > 20 then table.remove(self.pins, 1) end
    self.ledger:emit("pin", "pinned", { n = pin.n, note = note, screenshot = pin.screenshot })
    local line = "See pin " .. pin.n .. " in the running program" .. (note and (": " .. note) or ".")
    if self.backend.clipboard_set then pcall(self.backend.clipboard_set, line) end
    self.overlay:say("Pinned " .. pin.n .. ". Copied to the clipboard: " .. line)
    if done then done(pin) end
  end)
end

--- What the panel asks for. "open"/"close" pause and resume; "pin" takes the note.
function Dev:action(name, value)
  self.ledger:emit("ui", "action", { name = name })
  if name == "pin" then
    self:pin(value)
  elseif name == "step" then
    if self.step_fn then
      self:run_program("step", self.step_fn, 1 / 60)
      self.overlay:say("Stepped one frame.")
    else
      self.overlay:say("This program has no step function.")
    end
  elseif name == "reload" then
    if self.reload then
      local report = self:apply_reload(nil)
      self.overlay:say(report.ok and ("Reloaded " .. #report.modules .. " module(s): generation " .. report.generation .. ".")
        or ("Reload failed and was rolled back: " .. tostring(report.error)))
    else
      self.overlay:say("This program has no reload adapter.")
    end
  elseif name == "test" then
    self:start_tests()
  elseif name == "resume" then
    self:resume(false)
  elseif name == "open" then
    if self.auto_pause and not self.paused then
      self:toggle_pause()
      self.paused_by_overlay = true
    end
    if self.on_action_fn then self.on_action_fn(name) end
  elseif name == "close" then
    if self.auto_pause and self.paused and self.paused_by_overlay then
      self:toggle_pause()
      self.paused_by_overlay = false
    end
    if self.on_action_fn then self.on_action_fn(name) end
  end
end

--- Pause the program, or let it run again. The program is told through `opts.pause`.
function Dev:toggle_pause()
  self.paused = not self.paused
  if self.paused then
    self:run_program("pause", self.pause_fn, true)
  else
    self:run_program("pause", self.pause_fn, false)
    self:run_program("resume", self.resume_fn)
  end
end

--- The suites to run: the ones passed to Dev.new, or else every *_suite.lua the program has
--- (the same discovery `love . --test` uses), so adding a suite is adding a file.
function Dev:test_suites()
  if self.tests and #self.tests > 0 then return self.tests end
  local ok, names = pcall(function() return require("modules.core.dev.testrun").discover() end)
  local suites = {}
  for _, name in ipairs(ok and names or {}) do suites[#suites + 1] = { name = name, suite = name } end
  return suites
end

--- Run the test suites from the panel's TEST button; the results are logged.
function Dev:start_tests()
  local tests = self:test_suites()
  if #tests == 0 then
    self.overlay:say("No test suites were found.")
    return
  end
  local jobs = {}
  for _, suite in ipairs(tests) do
    jobs[#jobs + 1] = self.testing:run(suite.suite, { name = suite.name, thread = suite.thread, timeout = suite.timeout })
  end
  self.manual_tests = jobs
  self.overlay:say("Running " .. #jobs .. " suite" .. (#jobs == 1 and "" or "s") .. " on worker threads...")
  return jobs
end

--- Records from the bridge that are not tool requests.
function Dev:on_bridge(record)
  if record.type == "control" and self.control then
    self.control:set_mode(record.mode or "off")
  end
end

-- One ledger record for an agent text edit: the facts, and never a secret field's text.
local function log_text_edit(self, ticket, result, err)
  local data = { id = ticket.id, op = ticket.op, source = "agent", ok = err == nil,
    applied = result and result.applied or false, chars = ticket.chars, error = err }
  if not ticket.secret and ticket.expected and result then
    data.text = #result.text > 200 and (result.text:sub(1, 200) .. "...") or result.text
  end
  self.ledger:emit("agent", "text_edit", data, { level = err and "warn" or "info" })
end

--- Give the bridge its tools: screenshot, state, logs, events, context, reload, test, time,
--- control, pin, text, text_edit and resume.
function Dev:register_tools()
  local bridge = self.bridge
  bridge:tool("screenshot", function(args, id)
    self:screenshot({ label = args.label or "tool", frame = args.frame }, function(ok, meta)
      bridge:respond(id, ok, meta, ok and nil or tostring(meta))
    end)
    return nil, nil, true
  end)
  bridge:tool("state", function(args)
    local state = self:state()
    if type(state) ~= "table" then return { state = state, now = self:now() } end
    local out = {}
    for key, value in pairs(state) do out[key] = value end
    out.now = self:now()
    return out
  end)
  bridge:tool("events", function(args)
    return self:events(args.limit or 40)
  end)
  bridge:tool("logs", function(args)
    return self:logs(args.limit or 80)
  end)
  bridge:tool("pin", function(args)
    local pin = self.pins[#self.pins]
    if args.n then
      pin = nil
      for _, candidate in ipairs(self.pins) do if candidate.n == args.n then pin = candidate end end
    end
    if not pin then return nil, args.n and ("there is no pin " .. tostring(args.n)) or "nothing has been pinned yet: the human presses ` and PIN" end
    return pin
  end)
  bridge:tool("context", function(args)
    return self:context_packet({ budget_tokens = args.budget_tokens, focus = args.focus })
  end)
  bridge:tool("reload", function(args)
    if not self.reload then return nil, "no reload adapter is configured" end
    local report = self:apply_reload(args.paths)
    return report, report.ok and nil or report.error
  end)
  bridge:tool("test", function(args, id)
    local suites = args.suite and { { name = args.name or args.suite, suite = args.suite, thread = args.thread } }
      or self:test_suites()
    if #suites == 0 then return nil, "no test suites were found: expected *_suite.lua under modules/<name>/tests/" end
    local jobs = {}
    for _, suite in ipairs(suites) do
      jobs[#jobs + 1] = self.testing:run(suite.suite, { name = suite.name, thread = suite.thread, timeout = suite.timeout })
    end
    self.pending_tests[id] = jobs
    return nil, nil, true
  end)
  bridge:tool("control", function(args)
    if not self.control then return nil, "no control adapter is configured" end
    self.control:set_mode(args.mode or "off")
    return { mode = self.control:mode_name(), label = self.control.label }
  end)
  bridge:tool("text", function(args)
    return Text.describe(self.ui, args.id)
  end)
  bridge:tool("text_edit", function(args, id)
    local ticket, err = Text.edit(self.ui, args, { allow_secret = self.allow_secret_text, audit = self.audit })
    if not ticket then
      self.ledger:emit("agent", "text_edit", { id = args.id, op = args.op, source = "agent", ok = false, error = err },
        { level = "warn" })
      return nil, err
    end
    if ticket.done then
      local result
      result, err = Text.settle(self.ui, ticket)
      log_text_edit(self, ticket, result, err)
      return result, err
    end
    ticket.waited = 0
    self.pending_text[id] = ticket
    return nil, nil, true
  end)
  bridge:tool("ui", function(args)
    if not self.ui then return nil, "the dev platform has no Ui: pass `ui` to host.dev (or call dev:attach_ui(ui))" end
    local tree, err = UiTree.describe(self.ui, args)
    if tree then tree.clock = self:now() end
    return tree, err
  end)
  bridge:tool("act", function(args, id)
    local ticket, err = Act.start(self.ui, args, { audit = self.audit, allow_secret = self.allow_secret_text })
    if not ticket then
      self.ledger:emit("agent", "act", { action = args.action, target = args.target or args.id, source = "agent",
        ok = false, error = err }, { level = "warn" })
      return nil, err
    end
    ticket.waited, ticket.shot, ticket.tree = 0, args.shot == true, args.tree == true
    self.pending_acts[id] = ticket
    self:settle_act(id, ticket)
    return nil, nil, true
  end)
  bridge:tool("steps", function(args)
    if not self.audit then return nil, "no audit is attached: the program passes its `ui` to host.dev" end
    local limit = math.max(1, math.min(200, tonumber(args.limit) or 50))
    local since = args.since
    if since == nil then since = math.max(0, self.audit.seq - limit) end
    local out = self.audit:since(since, limit)
    if args.agent ~= true then
      local kept = {}
      for _, step in ipairs(out.steps) do if step.source ~= "agent" then kept[#kept + 1] = step end end
      out.steps = kept
    end
    out.now = self:now()
    return out
  end)
  bridge:tool("watch", function(args)
    local watch, err = self.watches:add(args)
    if not watch then return nil, err end
    self.ledger:emit("agent", "watch", { id = watch.id, match = watch.match, note = watch.note, source = "agent" })
    return { watch = watch, file = self.watches.path, now = self:now() }
  end)
  bridge:tool("unwatch", function(args)
    if args.id == nil then return nil, "unwatch needs the watch's id (program_watches lists them)" end
    return { id = args.id, removed = self.watches:remove(args.id), now = self:now() }
  end)
  bridge:tool("watches", function()
    return { watches = self.watches:list(), file = self.watches.path, now = self:now() }
  end)
  bridge:tool("wait", function(args, id)
    self.watches:wait(id, args.watch, args.timeout, function(result, err)
      bridge:respond(id, err == nil, result, err)
    end, args.after)
    return nil, nil, true
  end, function(id) self.watches:cancel(id) end)
  bridge:tool("time", function(args)
    local action = args.action or "pause"
    if action == "pause" then
      self.paused = true; self:run_program("pause", self.pause_fn, true)
    elseif action == "resume" then
      self.paused = false; self:run_program("pause", self.pause_fn, false); self:run_program("resume", self.resume_fn)
    elseif action == "step" then
      self:run_program("step", self.step_fn, args.dt or 1 / 60)
    end
    return { paused = self.paused, broken = self.broken and self.broken.summary or nil }
  end)
  bridge:tool("resume", function(args)
    return self:resume(args.restart == true)
  end)
end

--- Answer a `program_act` once its step has played out (with a screenshot after it when asked).
function Dev:settle_act(id, ticket)
  local result, err = Act.settle(self.ui, ticket, { tree = ticket.tree })
  ticket.waited = ticket.waited + 1
  if not result and not err and ticket.waited > 900 then
    Act.cancel(ticket)
    err = "the program did not draw the frames this step needs, so it did not finish"
  end
  if not (result or err) then return false end
  self.pending_acts[id] = nil
  local target = ticket.target and (ticket.target.id or ticket.target)
  self.ledger:emit("agent", "act", { action = ticket.action, target = target, source = "agent", ok = err == nil,
    applied = result and result.applied or false, error = err,
    changed = result and #result.changed or nil }, { level = err and "warn" or "info" })
  if err then
    self.bridge:respond(id, false, nil, err)
    return true
  end
  result.clock = self:now()
  if ticket.shot then
    self:screenshot({ label = "act" }, function(ok, meta)
      if ok then result.shot = meta else result.shot_error = tostring(meta) end
      self.bridge:respond(id, true, result)
    end)
  else
    self.bridge:respond(id, true, result)
  end
  return true
end

--- Once a frame, before the program: answers the agent's requests, watches files for reload, gathers test results.
function Dev:update(dt)
  dt = dt or 0
  local records = self.bridge:poll()
  self.testing:update()
  for id, jobs in pairs(self.pending_tests) do
    local done = true
    for _, job in ipairs(jobs) do if not job.done then done = false break end end
    if done then
      local reports = {}
      for _, job in ipairs(jobs) do reports[#reports + 1] = job.report end
      self.bridge:respond(id, true, reports)
      self.pending_tests[id] = nil
      self.ledger:emit("test", "finished", { summary = Testing.summary(reports), by = "agent" })
    end
  end
  if self.manual_tests then
    local done = true
    for _, job in ipairs(self.manual_tests) do if not job.done then done = false break end end
    if done then
      local reports = {}
      for _, job in ipairs(self.manual_tests) do reports[#reports + 1] = job.report end
      local failed = 0
      for _, report in ipairs(reports) do failed = failed + (report.failed or 0) end
      self.ledger:emit("test", "finished", { summary = Testing.summary(reports) }, { level = failed > 0 and "error" or "info" })
      self.overlay:say("Tests: " .. Testing.summary(reports) .. ".")
      self.manual_tests = nil
    end
  end
  if not self.manual_tests and next(self.pending_tests) == nil then self.testing:forget_done() end
  -- An agent text edit is answered after the frame that took it, with the field as it is now.
  for id, ticket in pairs(self.pending_text) do
    local result, err = Text.settle(self.ui, ticket)
    ticket.waited = ticket.waited + 1
    if not result and not err and ticket.waited > 300 then
      err = "the program did not draw a frame with " .. tostring(ticket.id) .. " in it, so the edit was not taken"
    end
    if result or err then
      self.pending_text[id] = nil
      log_text_edit(self, ticket, result, err)
      self.bridge:respond(id, err == nil, result, err)
    end
  end
  for id, ticket in pairs(self.pending_acts) do self:settle_act(id, ticket) end
  self.watches:serve()
  if self.reload then
    local report = self:after_reload(self:guarded_reload_update(dt))
    if report then
      self.overlay:say(report.ok and ("Reloaded " .. #report.modules .. " module(s) in "
        .. string.format("%.0f ms", report.ms or 0) .. ".") or ("Reload failed and was rolled back: " .. tostring(report.error)))
    end
  end
  self:beat()
  -- While a clean screenshot is queued the console is not drawn, so it must not
  -- begin a UI frame either. Its next frame starts when the capture is done.
  if #self.capture_pending == 0 then self.overlay:update(dt) end
  return records
end

--- Write the heartbeat (status.json) when a second has passed since the last one. `update` calls it every
--- frame and `wants_frame` every time an on-demand loop wakes, so an idle program (one waiting in `program_wait`,
--- drawing nothing) still tells the bridge it is alive. Returns true when it wrote one.
function Dev:beat(force)
  local t = now()
  if not force and t - self.heartbeat_at < 1 then return false end
  self.heartbeat_at = t
  self.bridge:heartbeat({ frame = self.frame, tick = self.tick, scene = self.scene, paused = self.paused,
    pins = self.pin_count, generation = self.reload and self.reload.generation or nil,
    broken = self.broken and self.broken.summary or nil })
  local died = self.watchdog and self.watchdog.running and self.watchdog:error()
  if died then
    self.watchdog.running = false
    self.ledger:emit("error", "watchdog_died", { error = tostring(died) }, { level = "warn" })
  end
  return true
end

--- Once a frame, after the program has drawn: takes any pending capture, then draws the panel when it is open.
function Dev:draw()
  if not self.frame_given then
    self.frame = self.frame + 1
    self.ledger.context_fields.frame = self.frame
  end
  -- A screenshot request while the console is open: draw the program without the console,
  -- capture that frame, and let the console return next frame.
  local pending = table.remove(self.capture_pending, 1)
  if pending then
    self.capture:shot(pending.opts, function(ok, result)
      if ok then
        self.last_shot = result
        self.ledger:emit("screenshot", "capture", result)
      else
        self.ledger:error("screenshot", result)
      end
      if pending.done then pending.done(ok, result) end
    end)
    return
  end
  if self.broken and self.broken.fresh then
    self.broken.fresh = false          -- this frame shows (and captures) what the program drew before it failed
    return
  end
  self.overlay:draw()
  self.redraw = false
end

--- LÖVE callbacks, passed to the panel. Each returns true when the panel used the event, and the program should then ignore it.
function Dev:keypressed(key, scancode, repeatp)
  return self.overlay:keypressed(key, scancode, repeatp)
end

--- The rest of the LÖVE callbacks, passed to the panel in the same way.
function Dev:keyreleased(key) return self.overlay:keyreleased(key) end
function Dev:textinput(value) return self.overlay:textinput(value) end
function Dev:mousemoved(x, y, dx, dy) return self.overlay:mousemoved(x, y, dx, dy) end
function Dev:mousepressed(x, y, button) return self.overlay:mousepressed(x, y, button) end
function Dev:mousereleased(x, y, button) return self.overlay:mousereleased(x, y, button) end
function Dev:wheelmoved(dx, dy, x, y) return self.overlay:wheelmoved(dx, dy, x, y) end
function Dev:resize(w, h) return self.overlay:resize(w, h) end
--- Open or close the panel.
function Dev:toggle() return self.overlay:toggle() end

--- Does the dev layer need a frame now? A program that only draws on demand must ask, or an
--- agent's request would wait in its file until the human next moved the mouse. Asking also keeps the
--- heartbeat fresh while the program draws nothing (`beat`), and a `program_wait` whose time is up asks for the
--- frame that answers it; a wait still waiting does not (the human's input wakes the program anyway).
function Dev:wants_frame()
  self:beat()
  return self.overlay:is_open() or self.watches:due() or #self.capture_pending > 0 or self.manual_tests ~= nil
    or next(self.pending_tests) ~= nil or next(self.pending_text) ~= nil or next(self.pending_acts) ~= nil or self.bridge:has_input() or self.redraw == true
end
--- Is the panel showing?
function Dev:is_open() return self.overlay:is_open() end

return Dev
