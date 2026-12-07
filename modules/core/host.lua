-- What every program's `main.lua` needs: read a plan, run it a frame at a time, report, take a
-- one-shot screenshot, and turn `--a11y` into the bridge's two paths.
--
-- The gallery, `starter`, `notepad` and `visual` share this, so exit codes and summaries agree across
-- them; `host_spec.lua` tests it.
--
-- Nothing here calls `love.*`. The things that need the host are passed in -- `quit(code)`, and
-- `capture(path, done)` (the backend's) -- so the same module runs under the stub backend in a spec.
--
--   local driver, why = host.driver({ ui = ui, build = paint, path = view.args(arg).drive,
--                                     quit = love.event.quit })
--   function love.draw() if driver and driver:step() then return end; ... end
--
--   local shooter = host.shooter({ path = view.args(arg).shot, capture = backend.capture,
--                                  quit = love.event.quit })
--   -- after drawing a frame:  shooter:tick()      -- and `needs_frame` while shooter:pending()

local a11y = require("modules.core.a11y")
local automation = require("modules.core.automation")
local crash = require("modules.core.crash")
local debughook = require("modules.core.debughook")
local drive = require("modules.core.drive")
local fileio = require("modules.core.fileio")
local json = require("modules.core.json")
local log = require("modules.core.log")
local shots = require("modules.core.shots")
local view = require("modules.core.view")

local host = {}

--- How a process ends. A harness reads the code first and the log second.
---   0 ok      the plan passed, the screenshot was written, or a person closed the window
---   1 failed  a plan step failed, or a screenshot was not written
---   2 broken  the plan could not be read, or the runner itself raised
---   70 crashed  an error reached the error handler (`crash.lua`)
---   71 timeout  the watchdog ended a process that ran longer than `--timeout`
host.EXIT = { ok = 0, failed = 1, broken = 2, crashed = crash.EXIT, timeout = 71 }

--- Seconds a run may take when it has an end in mind and `--timeout` was not given. A test must always have a
--- defined path to an exit; an interactive window (no `--drive`, no `--shot`) has none, and `--timeout 0`
--- turns the default off.
host.DEFAULT_TIMEOUT = { drive = 120, shot = 30 }

--- A deadline. `tick` is called every frame and from `needs_frame`; at the deadline it logs, writes the error
--- file, and quits 71. Idempotent: it fires once.
---   timeout   seconds, or nil for none
---   quit      `function(code, reason)`
---   now       a seconds clock (default LÖVE's timer, else `os.time`)
---   error_file  where to write the error document
function host.watchdog(opts)
  local timeout = opts.timeout
  local now = opts.now or (love and love.timer and love.timer.getTime) or os.time
  local started = now()
  local fired = false
  local self = { timeout = timeout }

  --- Seconds left, or nil when there is no deadline.
  function self:remaining()
    if timeout == nil then return nil end
    return timeout - (now() - started)
  end

  function self:tick()
    if timeout == nil or fired or self:remaining() > 0 then return false end
    fired = true
    local message = "the process ran longer than --timeout " .. tostring(timeout) .. "s and was ended"
    log.error("timeout", { seconds = timeout, error = message })
    if opts.error_file then crash.write_file(opts.error_file, message, message, host.EXIT.timeout) end
    opts.quit(host.EXIT.timeout, "timeout")
    return true
  end

  return self
end

--- Room for LuaJIT's compiled code. Its defaults (1,000 traces, 512 KB) are small for a
--- program: when they fill, every compiled trace is thrown away and the hot loops compile
--- again, which can be a stall of a fifth of a second or more in the middle of play.
function host.jit_budget(traces, megabytes)
  if not (jit and jit.opt and jit.opt.start) then return false end
  jit.opt.start("maxtrace=" .. tostring(traces or 20000), "maxmcode=" .. tostring((megabytes or 32) * 1024))
  return true
end

--- A worker thread that died raises in LÖVE's default `love.threaderror`, which ends the program. The
--- pool (`jobs.lua`) already fails that thread's job, so here the death is logged as a fact (`thread_error`)
--- instead. A program's own `love.threaderror` is left alone. `host.start` calls this; the dev layer
--- (`dev.install`) adds the ledger and the bridge on top.
function host.contain_thread_errors()
  if not love then return end
  local current = love.threaderror
  local info = type(current) == "function" and debug.getinfo(current, "S")
  local default = current == nil or (info and tostring(info.source):match('^=?%[love "') ~= nil)
  if not default then return end
  love.threaderror = function(_, message)
    log.error("thread_error", { error = tostring(message) })
  end
end

--- The first call of every program: the log, the crash handler, the flags, the exit funnel and the deadline.
--- Everything a run needs to be *observable* and to *end*, in one place, so a program cannot forget one.
---   opts.argv    the argument list (default the global `arg`)
---   opts.quit    `function(code)` that ends the process (default `love.event.quit`)
---   opts.reports false, or the crash-report settings (`crash.install`); conf.lua's handler is replaced here
---   opts.getenv, opts.now, opts.log_write, opts.stderr   replaceable, for a spec
--- Returns `{ argv, flags, quit, watchdog, shots }`. `shots` is the `--shots DIR [--shots-on ...]` command-line
--- policy (`shots.lua`), or nil: pass it to `host.driver` as `shots = run.shots`.
--- `quit(code, reason)` logs `exit` and then ends the process;
--- use it everywhere instead of `love.event.quit`.
--- Also gives LuaJIT room for its compiled code (`host.jit_budget`), and logs a dead worker thread
--- instead of ending the program (`host.contain_thread_errors`).
function host.start(opts)
  opts = opts or {}
  local argv = opts.argv or arg or {}
  if opts.jit_budget ~= false then host.jit_budget() end
  log.configure({ argv = argv, getenv = opts.getenv, name = view.option(argv, "--window"),
    write = opts.log_write, stderr = opts.stderr })
  view.install({ argv = argv, getenv = opts.getenv, configure = false, reports = opts.reports })
  local flags = view.args(argv)
  local end_process = opts.quit or function(code) love.event.quit(code) end
  local function quit(code, reason)
    log.info("exit", { code = code, reason = reason or (code == 0 and "ok" or "failed") })
    end_process(code)
  end
  local timeout = tonumber(view.option(argv, "--timeout"))
  if timeout == nil then
    timeout = (flags.drive and host.DEFAULT_TIMEOUT.drive) or (flags.shot and host.DEFAULT_TIMEOUT.shot) or nil
  end
  if timeout == 0 then timeout = nil end
  local error_file = crash.error_file(argv, opts.getenv)
  local watchdog = host.watchdog({ timeout = timeout, quit = quit, now = opts.now, error_file = error_file })
  local platform, version, directory = "?", "?", "?"
  if love then
    pcall(function() platform = love.system.getOS() end)
    pcall(function() version = table.concat({ love.getVersion() }, ".", 1, 3) end)
    pcall(function() directory = love.filesystem.getWorkingDirectory() end)
  end
  log.info("start", { argv = table.concat(argv, " "), cwd = directory, platform = platform, love = version,
    timeout = timeout, drive = flags.drive, shot = flags.shot })
  host.contain_thread_errors()
  return { argv = argv, flags = flags, quit = quit, watchdog = watchdog, shots = shots.from_args(argv) }
end

--- `--a11y PREFIX` (or the older `AI_WRIGHT_A11Y` environment variable) -> the bridge's options, or `false`.
--- A window started with this is one a `remote` driver can steer; without it nothing is published.
function host.accessibility(argv, getenv)
  local prefix = view.option(argv, "--a11y") or (getenv or os.getenv)("AI_WRIGHT_A11Y")
  if prefix == nil or prefix == "" then return false end
  return a11y.paths(prefix)
end

--- `--debug PREFIX` (or `AI_WRIGHT_DEBUG`) -> the debug hook's paths, or `false`. The hook only watches: see
--- `debughook.lua`. A window started without it publishes nothing of the kind.
function host.debug(argv, getenv)
  local prefix = view.option(argv or {}, "--debug") or (getenv or os.getenv)("AI_WRIGHT_DEBUG")
  if prefix == nil or prefix == "" then return false end
  return debughook.paths(prefix)
end

--- Read and decode a plan file. Returns the plan, or nil and why.
function host.load_plan(path)
  local text = fileio.read_all(path)
  if not text then return nil, "cannot read " .. tostring(path) end
  local ok, plan = pcall(json.decode, text)
  if not ok then return nil, "cannot parse " .. tostring(path) .. ": " .. tostring(plan) end
  return plan
end

--- The one line a finished plan prints. A failure says which step and why, not just that it failed.
function host.summary(report)
  local line = string.format("drive: %s  frames=%d  steps=%d", report.ok and "ok" or "failed",
    report.frames or 0, #(report.steps or {}))
  if not report.ok and report.error then
    line = line .. "  " .. (report.failed_at and ("step " .. report.failed_at .. ": ") or "") .. report.error
  end
  if report.report_path then line = line .. "  report=" .. report.report_path end
  return line
end

--- A plan run as a coroutine, resumed once per drawn frame.
---   ui, build      the window's `Ui` and the function that draws one frame into a frame it has begun
---   path | plan    a plan file, or an already decoded plan
---   quit(code)     0 passed, 1 a step failed, 2 the plan could not be read or the runner broke
---   out(line)      where the summary goes (default `print`)
---   spawn, now, pump   passed to `drive.run` (a spec supplies them; a real run needs none)
---   shots              the command-line screenshot policy (`run.shots`), which beats the plan's own
--- Returns the driver, or nil and a sentence the caller prints before quitting 2.
function host.driver(opts)
  local plan, why = opts.plan, nil
  if not plan then
    plan, why = host.load_plan(opts.path)
    if not plan then return nil, "drive: " .. why end
  end
  local out = opts.out or print
  local bot = automation.new({ ui = opts.ui, build = opts.build, coroutine = true })
  local co = coroutine.create(function()
    return drive.run(bot, plan, { spawn = opts.spawn, now = opts.now, pump = opts.pump, shots = opts.shots })
  end)
  local self = { bot = bot }

  --- True while the plan is running (the host must not also run its own update).
  function self:active()
    return co ~= nil
  end

  --- Advance the plan one frame. Returns true when the plan owned this frame.
  function self:step()
    if not co then return false end
    local ok, result = coroutine.resume(co)
    if not ok then
      co = nil
      out("drive: " .. tostring(result))
      log.error("runner", { error = tostring(result) })
      opts.quit(host.EXIT.broken, "the plan runner raised")
      return true
    end
    if coroutine.status(co) == "dead" then
      co = nil
      local report = result or {}
      out(report.report_path and host.summary(report) or json.encode(report))
      opts.quit(report.ok and host.EXIT.ok or host.EXIT.failed,
        report.ok and "plan passed" or ("plan failed: " .. tostring(report.error)))
    end
    return true
  end

  return self
end

--- The development layer, when this build has one: the ` panel (pause, pin, log) and the
--- senses the agent's tools use. Call it once, after the LÖVE callbacks are defined; it
--- wraps them. `opts` is `modules.core.dev`'s (`backend` required; `title`, `state`,
--- `reload`, `pause`, `step`, ...).
---
--- Returns the dev object, or nil when there is nothing to install:
---   * the build was packaged (`tools/package.sh` removes `modules/core/dev`);
---   * the run is an automated one (`--drive`, `--shot`, `--test`, `--spec`), which must
---     not depend on, or write to, a development session;
---   * it was switched off with `--no-dev` or `AI_WRIGHT_DEV=0`.
--- So a program calls this unconditionally and checks the result before using it.
function host.dev(opts)
  opts = opts or {}
  local getenv = opts.getenv or os.getenv
  if getenv("AI_WRIGHT_DEV") == "0" then return nil end
  for _, value in ipairs(opts.argv or arg or {}) do
    if value == "--no-dev" or value == "--drive" or value == "--shot" or value == "--test" or value == "--spec" then
      return nil
    end
  end
  local ok, Dev = pcall(require, "modules.core.dev")
  if not ok then
    -- Absent is expected (a packaged program). Present but broken is a bug, and must be loud.
    if tostring(Dev):find("^module 'modules%.core%.dev[%.init]*' not found") then return nil end
    error(Dev, 0)
  end
  return Dev.new(opts):install()
end

--- One-shot capture: draw `frames` frames so the screen has settled, capture, then quit. A screenshot that
--- was not written is a failure (a non-zero exit).
---   path, frames   where to write, and how many frames to let pass first (default 5)
---   capture, quit  the backend's `capture` and the host's quit
function host.shooter(opts)
  local frames = opts.frames or 5
  local count, requested = 0, false
  local out = opts.out or print
  local self = {}

  --- True while the window still has frames to draw before the capture; feed this to `needs_frame`.
  function self:pending()
    return opts.path ~= nil and count < frames
  end

  --- Call after each drawn frame.
  function self:tick()
    if opts.path == nil or requested then return end
    count = count + 1
    if count < frames then return end
    requested = true
    opts.capture(opts.path, function(ok)
      if ok then
        out("shot: wrote " .. opts.path)
      else
        out("shot: could not write " .. opts.path)
        log.error("shot", { error = "could not write " .. opts.path })
      end
      opts.quit(ok and host.EXIT.ok or host.EXIT.failed, ok and "shot written" or "shot not written")
    end)
  end

  return self
end

return host
