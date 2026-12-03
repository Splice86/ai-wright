-- A plan runner: JSON in, frames out, JSON and PNGs beside it.
--
-- This is the outside-facing automation entry point. An agent that cannot host Lua can write
-- a plan file, launch the application with `--drive plan.json`, and read the report:
--
--   {
--     "report": "/tmp/report.json",
--     "windows": { "notes": { "prefix": "/tmp/notes",
--                             "launch": { "source": "programs/notepad", "binary": "love" } } },
--     "steps": [
--       {"action": "click", "target": "label=New project"},
--       {"action": "type",  "text": "shopcart"},
--       {"action": "check", "target": "id=name", "expect": {"value": "shopcart"}},
--       {"action": "launch", "window": "notes"},
--       {"action": "menu",   "window": "notes", "path": ["File", "Save"]},
--       {"action": "shot",   "window": "notes", "path": "/tmp/notes.png"}
--     ]
--   }
--
-- Every step reports its own verdict and the frame it happened on. A failing step stops the
-- plan unless it says `"continue": true`, so a broken assumption is never silently skipped. A step that
-- *raises* (a target that does not exist, a window that never answers) is a failing step with its message
-- in the report, not a crashed host with no report at all.
--
-- A step with a `window` runs in that child process (`remote.lua`); without one it runs in this window. The
-- same table below serves both: `automation.Bot` and `remote`'s handle have the same method names.
--
-- `drive.docs()` is the list `AUTOMATION.md` is held to by `spec/drive_spec.lua`.

local a11y = require("modules.core.a11y")
local fileio = require("modules.core.fileio")
local json = require("modules.core.json")
local log = require("modules.core.log")
local shots = require("modules.core.shots")
local procwindow = require("modules.core.procwindow")
local remote = require("modules.core.remote")

local drive = {}

local STEPS = {}
local DOCS = {}

--- Register a step under one or more names. `run(target, step, ctx)` returns `true`, or `false, message`.
local function define(names, fields, doc, run, opts)
  local entry = { names = names, fields = fields, doc = doc, run = run,
    needs_window = opts and opts.needs_window or false }
  for _, name in ipairs(names) do STEPS[name] = entry end
  DOCS[#DOCS + 1] = entry
end

local function accessibility_step(verb)
  return function(target, step)
    if not target:action(step.target, verb, step.value) then
      return false, "the target does not support " .. verb
    end
    return true
  end
end

--- A menu path is a list of labels, or one string `"File>Theme>Dark"`.
local function menu_path(step)
  if type(step.path) == "table" then return step.path end
  local out = {}
  for label in tostring(step.path or ""):gmatch("[^>]+") do
    out[#out + 1] = label:match("^%s*(.-)%s*$")
  end
  return out
end

define({ "click" }, "target, mods?, button?", "click the element", function(t, s)
  t:click(s.target, { mods = s.mods, button = s.button })
  return true
end)
define({ "click_at" }, "x, y, mods?, button?", "click a point (in the target window's coordinates)", function(t, s)
  t:click_at(tonumber(s.x) or 0, tonumber(s.y) or 0, { mods = s.mods, button = s.button })
  return true
end)
define({ "move" }, "x, y", "move the pointer", function(t, s)
  t:move(tonumber(s.x) or 0, tonumber(s.y) or 0)
  return true
end)
define({ "type" }, "text", "type text into the focused element", function(t, s)
  t:type(s.text or "")
  return true
end)
define({ "key" }, "key, mods?", "press a key: `esc`, `enter`, `ctrl+s`", function(t, s)
  t:key(s.key, s.mods)
  return true
end)
define({ "scroll" }, "dy, target?", "wheel over the element (or the pointer)", function(t, s)
  t:scroll(tonumber(s.dy) or 0, s.target)
  return true
end)
define({ "drag" }, "from, to, mods?, button?", "press on `from`, release on `to` (selectors or {x, y})", function(t, s)
  t:drag(s.from or s.target, s.to, { mods = s.mods, button = s.button })
  return true
end)
define({ "focus" }, "target", "give the element keyboard focus", function(t, s)
  t:focus(s.target)
  return true
end)
define({ "tap" }, "target", "tap with a finger, not a mouse", function(t, s)
  t:tap(s.target)
  return true
end)
define({ "touch_drag" }, "target, to, steps?, hold?", "press a finger on `target`, slide to `to` (selectors or {x, y}), lift",
  function(t, s)
    t:touch_drag(s.target or s.from, s.to, { steps = tonumber(s.steps), hold = tonumber(s.hold) })
    return true
  end)
define({ "swipe" }, "target, dx, dy, frames?", "flick a finger from `target` by dx, dy and let go while moving",
  function(t, s)
    t:swipe(s.target, tonumber(s.dx) or 0, tonumber(s.dy) or 0, { frames = tonumber(s.frames) })
    return true
  end)
define({ "long_press" }, "target, seconds?", "hold a finger still on `target` (default 0.8 s)", function(t, s)
  t:long_press(s.target, tonumber(s.seconds))
  return true
end)
define({ "pinch" }, "target, from, to, steps?", "two fingers about `target`, `from` px apart to `to` px apart",
  function(t, s)
    t:pinch(s.target, tonumber(s.from) or 100, tonumber(s.to) or 200, { steps = tonumber(s.steps) })
    return true
  end)
define({ "rotate" }, "target, radians, distance?, steps?", "two fingers about `target`, turned by `radians` (clockwise +)",
  function(t, s)
    t:rotate(s.target, tonumber(s.radians) or 0, { distance = tonumber(s.distance), steps = tonumber(s.steps) })
    return true
  end)
define({ "press" }, "target", "accessibility press", accessibility_step("press"))
define({ "set_value" }, "target, value", "accessibility set_value", accessibility_step("set_value"))
define({ "increment" }, "target", "accessibility increment", accessibility_step("increment"))
define({ "decrement" }, "target", "accessibility decrement", accessibility_step("decrement"))
define({ "wait" }, "seconds", "let frames pass", function(t, s)
  t:wait(tonumber(s.seconds) or 0)
  return true
end)
define({ "shot", "screenshot" }, "path (absolute)", "write a PNG of the window", function(t, s)
  if not t:shot(s.path) then return false, t.shot_error or ("the host did not write " .. tostring(s.path)) end
  return true
end)
define({ "check", "expect" }, "target, expect?, exists?", "assert on an element; never throws", function(t, s)
  local expect = s.expect
  if not expect then
    expect = { exists = s.exists == nil and true or s.exists }
  end
  local ok, message = t:check(s.target, expect)
  if not ok then return false, message end
  return true
end)
define({ "note" }, "text", "put a sentence in the trace", function(t, s)
  t:record("note", { text = s.text })
  return true
end)
define({ "menu" }, "path", "open menus by label and press the last: `[\"File\",\"Save\"]` or `\"File>Save\"`",
  function(t, s)
    t:menu(menu_path(s))
    return true
  end)
define({ "menus" }, "", "open every menubar entry, submenus included, and record the tree of labels",
  function(t)
    t:menus()
    return true
  end)
define({ "launch" }, "window", "start the window's process from `windows.<name>.launch` and wait for it",
  function(t, s, ctx)
    local spec = ctx.specs[s.window]
    local launch = spec.launch
    if type(launch) ~= "table" or not launch.source then
      return false, "window '" .. s.window .. "' has no `launch.source` in the plan's `windows`"
    end
    local files = a11y.paths(spec.prefix)
    for _, stale in ipairs({ files.path, files.actions, files.log, files.error }) do
      os.remove(stale)   -- a file from an earlier run must not pass for this one
    end
    ctx.launched[s.window] = true   -- before the wait: a window that never came up is still ours to close
    t.quit_sent = false             -- a window launched again can be told to quit again
    -- Every child gets its own log and error file, and a lifetime: a window that outlives its plan ends
    -- itself (`--timeout`, exit 71) instead of waiting for a click that nobody will make.
    local args = { "--a11y", spec.prefix, "--log-file", files.log, "--error-file", files.error,
      "--timeout", tostring(spec.lifetime or 300) }
    for _, argument in ipairs(launch.args or {}) do args[#args + 1] = argument end
    local ok, why = ctx.spawn({
      source = launch.source, binary = launch.binary, id = s.window,
      state = spec.prefix .. ".state.json", actions = spec.prefix .. ".procactions.jsonl",
      args = args,
    })
    log.info("launch", { window = s.window, ok = ok == true, command = ok and why or nil, error = (not ok) and why or nil })
    if not ok then return false, why end
    t:ready(s.seconds)
    return true
  end, { needs_window = true })
define({ "wait_window" }, "window, seconds?", "wait for the window's first snapshot", function(t, s)
  t:ready(s.seconds)
  return true
end, { needs_window = true })
define({ "quit_window" }, "window, code?", "ask the window's process to exit", function(t, s)
  t:quit(s.code)
  return true
end, { needs_window = true })

--- The steps, for documentation: `{ { names, fields, doc }, ... }`, in definition order.
function drive.docs()
  return DOCS
end

local function known_names()
  local names = {}
  for name in pairs(STEPS) do names[#names + 1] = name end
  table.sort(names)
  return table.concat(names, ", ")
end

-- -- the string shorthand ---------------------------------------------------

local function split_pair(text, separator)
  local first, rest = tostring(text or ""):match("^(.-)" .. separator .. "(.*)$")
  return first, rest
end

--- `"click:id=save"` -> `{ action = "click", target = "id=save" }`. Shorthand is for this window only.
local function from_string(text)
  local action, rest = split_pair(text, ":")
  if not action then return nil, "a step string must look like action:arguments" end
  if action == "click" or action == "focus" or action == "check" or action == "expect"
    or action == "tap" or action == "press" or action == "long_press" then
    return { action = action, target = rest }
  elseif action == "type" or action == "note" then
    return { action = action, text = rest }
  elseif action == "key" then
    return { action = "key", key = rest }
  elseif action == "move" then
    local x, y = split_pair(rest, ",")
    if not tonumber(x) or not tonumber(y) then return nil, "move wants x,y" end
    return { action = "move", x = x, y = y }
  elseif action == "scroll" then
    return { action = "scroll", dy = rest }
  elseif action == "wait" then
    return { action = "wait", seconds = rest }
  elseif action == "shot" or action == "screenshot" then
    return { action = "shot", path = rest }
  elseif action == "menu" then
    return { action = "menu", path = rest }
  end
  return nil, "unknown action " .. action
end

-- -- running ------------------------------------------------------------------

local function clean(message)
  return (tostring(message):gsub("^[^%s]+:%d+: ", ""))
end

local function run_step(ctx, step)
  if type(step) == "string" then
    local converted, why = from_string(step)
    if not converted then return false, why end
    step = converted
  end
  if type(step) ~= "table" then return false, "a step must be a table or a string" end
  local entry = STEPS[step.action]
  if not entry then
    return false, "unknown action " .. tostring(step.action) .. "; known: " .. known_names()
  end
  local target = ctx.bot
  if step.window ~= nil then
    target = ctx.windows[step.window]
    if not target then
      return false, "no window '" .. tostring(step.window) .. "' is declared in the plan's `windows`"
    end
  elseif entry.needs_window then
    return false, step.action .. " needs a `window`"
  end
  -- pcall: a step that raises (no such element, a window that never answers) is a failed step with a
  -- message in the report. LuaJIT lets the bot yield a frame from inside it.
  local ok, passed, message = pcall(entry.run, target, step, ctx)
  if not ok then return false, clean(passed) end
  return passed ~= false, message
end

--- Read and check the screenshot policy (`shots.lua`) before anything runs, so a typo is a refusal and not a
--- plan that quietly photographs nothing. Returns the policy, or nil and why.
local function prepare_shots(plan, opts, steps)
  local policy, why = shots.policy(shots.merge(plan.screenshots, opts.shots))
  if not policy then return nil, why end
  for name in pairs(policy.actions) do
    if not STEPS[name] then
      return nil, "screenshots.on names an unknown action '" .. name .. "'; known: " .. known_names()
    end
  end
  local explicit = false
  for _, step in ipairs(steps) do
    if type(step) == "table" and step.shot ~= nil and step.shot ~= false then explicit = true end
  end
  if explicit and policy.dir == nil then
    return nil, "a step asks for a screenshot (`shot`) but the plan has no `screenshots.dir`"
  end
  if shots.enabled(policy) or explicit then
    local ok, dir_why = fileio.ensure_dir(policy.dir)
    if not ok then return nil, dir_why end
  end
  return policy
end

--- Take one automatic picture for a step, in the window the step runs in. Never fails the plan: a picture
--- that could not be taken is `entry.shot_error` and a log warning (`shots.lua` says why).
local function take_shot(ctx, policy, index, phase, step, entry)
  local target = ctx.bot
  if step.window ~= nil then
    target = ctx.windows[step.window]
    local spec = ctx.specs[step.window]
    if not target or target.quit_sent or (spec and spec.launch and not ctx.launched[step.window]) then
      entry.shot_error = "window '" .. tostring(step.window) .. "' is not running"
      return
    end
  end
  local path = shots.path(policy, index, phase, step)
  local ok, result = pcall(target.shot, target, path)
  if ok and result then
    entry.shots = entry.shots or {}
    entry.shots[#entry.shots + 1] = { phase = phase, path = path }
    ctx.screenshots[#ctx.screenshots + 1] = { index = index, phase = phase, window = step.window, path = path }
    log.info("shot", { index = index, phase = phase, window = step.window, path = path })
  else
    local why = ok and (target.shot_error or ("the host did not write " .. path)) or clean(result)
    entry.shot_error = why
    log.warn("shot", { index = index, phase = phase, window = step.window, path = path, error = why })
  end
end

local function declare_windows(bot, plan, opts)
  local windows, specs = {}, plan.windows or {}
  for name, spec in pairs(specs) do
    if type(spec) ~= "table" or type(spec.prefix) ~= "string" then
      return nil, specs, "window '" .. tostring(name) .. "' needs a `prefix` (its --a11y path prefix)"
    end
    windows[name] = remote.new({
      bot = bot, name = name, prefix = spec.prefix, timeout = spec.timeout,
      now = opts.now, pump = opts.pump,
    })
  end
  return windows, specs
end

--- Execute a decoded plan. Returns the report and writes it when `plan.report` is set.
---   opts.spawn  replaces `procwindow.spawn` (a spec records the command instead of starting a process)
---   opts.pump   called once per frame a child is awaited (a spec runs the child's frame in-process)
---   opts.now    a clock in seconds for the window timeouts
function drive.run(bot, plan, opts)
  opts = opts or {}
  plan = plan or {}
  local steps = plan.steps or plan
  local report = {
    ok = true,
    frames = 0,
    steps = {},
  }

  local windows, specs, setup_error = declare_windows(bot, plan, opts)
  if setup_error then
    report.ok = false
    report.error = setup_error
    windows = {}
    steps = {}
  end
  local ctx = { bot = bot, windows = windows, specs = specs, launched = {}, screenshots = {},
    spawn = opts.spawn or procwindow.spawn }

  -- Automatic screenshots (`shots.lua`): optional, none unless the plan or the command line asks.
  local policy = nil
  if not setup_error then
    local why
    policy, why = prepare_shots(plan, opts, steps)
    if not policy then
      report.ok = false
      report.error = why
      steps = {}
    end
  end

  for index, step in ipairs(steps) do
    local table_step = type(step) == "table"
    local info = table_step and step or (from_string(step))
    local entry = {
      index = index,
      action = table_step and step.action or tostring(step),
      target = table_step and step.target or nil,
      window = table_step and step.window or nil,
    }
    if info and policy and shots.before(policy, index, info) then
      take_shot(ctx, policy, index, "before", info, entry)
    end
    local ok, message = run_step(ctx, step)
    entry.ok = ok
    entry.frame = bot.frame
    if not ok then entry.error = tostring(message) end
    if info and policy and shots.after(policy, index, info, ok) then
      take_shot(ctx, policy, index, "after", info, entry)
    end
    log.event(ok and "info" or "warn", "step", { index = index, action = entry.action, window = entry.window,
      target = entry.target, ok = ok, error = entry.error })
    report.steps[#report.steps + 1] = entry
    if not ok and not (table_step and step.continue == true) then
      report.ok = false
      report.error = tostring(message)
      report.failed_at = index
      break
    end
  end

  local described = bot:describe()
  report.frames = described.frame
  report.focus = described.focus
  report.width = described.width
  report.height = described.height
  report.report_path = plan.report
  report.shots = bot.shots
  report.screenshots = ctx.screenshots   -- the automatic ones (`shots.lua`), in step order
  report.trace = bot.trace
  report.nodes = described.nodes

  -- Where each child ended up, so one report shows every window -- and, for a window that did not behave, why:
  -- the tail of its own log and its error document, if it wrote one. A child that is gone is not a failure of
  -- the plan, only a window with nothing more to say.
  report.windows = {}
  for name, window in pairs(windows) do
    local got, view = pcall(window.describe, window)
    local entry = {}
    if got then entry = { focus = view.focus, nodes = view.nodes, ack = view.ack } end
    local files = a11y.paths(specs[name].prefix)
    entry.log_path = files.log
    entry.log = log.tail(files.log, 20)
    local text = fileio.read_all(files.error)
    if text then
      local decoded, document = pcall(json.decode, text)
      entry.error = decoded and document or text
    end
    report.windows[name] = entry
  end

  -- A window this plan started is closed when the plan ends, passed or failed: a failed plan that leaves a
  -- window open leaves a process waiting for a click, which is the hang this toolkit exists to prevent.
  -- `"keep": true` on the window opts out, for a plan that wants to leave something to look at.
  report.closed = {}
  for name in pairs(ctx.launched) do
    if not (specs[name] and specs[name].keep == true) and not windows[name].quit_sent then
      pcall(windows[name].quit, windows[name])
      report.closed[#report.closed + 1] = name
    end
  end
  table.sort(report.closed)

  if plan.report then
    local handle = io.open(plan.report, "wb")
    if handle then
      handle:write(json.encode(report))
      handle:close()
    else
      report.ok = false
      report.error = report.error or ("cannot write report " .. plan.report)
    end
  end
  return report
end

return drive
