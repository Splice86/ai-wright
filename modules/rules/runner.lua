-- Runner: runs flows (rules with `steps`) without ever blocking the frame. A run goes step by
-- step; a synchronous step finishes at once, an asynchronous one returns a handle that is
-- polled in `update`, once a frame, until it is done, fails or times out. Each step's output
-- is kept on the run, where later steps' templates read it ({{steps.snap.image}}).
--
--   local runner = Runner.new({ registry = registry, clock = clock, commands = commands, events = bus })
--   local run, status = runner:start(flow, ctx)     -- the engine calls this when a flow fires
--   runner:update()                                  -- once a frame: poll, time out, advance
--   runner:cancel("site")                        -- a flow's runs, or one run by id
--   runner:latest("site")                        -- the newest run (live: outputs, progress)
--   runner:trace("site")                         -- recent runs as plain data
--   print(runner:explain("site"))
--
-- When it happens. A run's first steps start inside `start` (so within the engine's `feed`
-- or `tick`); everything after that happens inside `update`, in run order, then step order.
-- A handle that finishes on a worker is only noticed in `update`, so the order in which
-- outputs enter the run does not depend on when a thread finished.
--
-- The record. Each finished step is dispatched as the command `flow.step` { flow, run, step,
-- action, ok, output (plain data: a LÖVE object becomes its description), error } on
-- `commands` (source "system"), so the command log, a replay and the dev panel see every
-- result. Steps that change the program (ui.notify, state.set, mqtt.publish) are commands of
-- their own. `record = false` turns the `flow.step` records off.
--
-- Events (opts.events): flow_started { flow, run }, flow_step { flow, run, step, status },
-- flow_finished { flow, run, status, error? }, flow_dropped { flow, reason }.
--
-- Boundaries: pure Lua, no love.*. Time is `clock()` or the `now` passed in. The registry's
-- actions are the only code that runs; flows are data.
local Eval = require("modules.rules.eval")
local Flow = require("modules.rules.flow")

local Runner = {}
Runner.__index = Runner

--- opts.registry (modules.rules.actions, required), opts.clock (required), opts.commands,
--- opts.events, opts.state (the table {{state.x}} reads), opts.utc_offset, opts.history (runs
--- kept per flow, default 8; a run still running is never dropped from it), opts.queue_limit
--- (runs waiting per flow, default 8), opts.max_parallel (runs of one flow at once under
--- concurrency = "parallel", default 8; a trigger past that is dropped), opts.record
--- (default true).
function Runner.new(opts)
  opts = opts or {}
  assert(type(opts.registry) == "table", "Runner.new needs registry = Actions.new(...)")
  assert(type(opts.clock) == "function", "Runner.new needs clock")
  return setmetatable({
    registry = opts.registry, clock = opts.clock, commands = opts.commands, events = opts.events,
    state = opts.state or {}, offset = opts.utc_offset or 0, history_capacity = opts.history or 8,
    queue_limit = opts.queue_limit or 8, max_parallel = opts.max_parallel or 8, record = opts.record ~= false,
    running = {}, queues = {}, histories = {}, counters = {}, by_id = {},
  }, Runner)
end

-- -- summaries -------------------------------------------------------------------

--- A value as short text for a trace: a LÖVE object (or anything with getDimensions) is
--- "<ImageData 640x360>", long text is cut, tables are {k=v} with sorted keys.
function Runner.summary(value, max)
  max = max or 160
  local function show(v, depth)
    local kind = type(v)
    if kind == "userdata" or (kind == "table" and type(v.getDimensions) == "function") then
      local name = kind
      local ok, typed = pcall(function() return v:type() end)
      if ok and typed then name = typed end
      local okd, w, h = pcall(function() return v:getDimensions() end)
      if okd and w then return string.format("<%s %dx%d>", name, w, h) end
      return "<" .. name .. ">"
    end
    if kind == "string" then
      if #v > 60 then return string.format("%q", v:sub(1, 57) .. "...") end
      return string.format("%q", v)
    end
    if kind ~= "table" then return Eval.show(v) end
    if depth > 2 then return "{...}" end
    local parts = {}
    if #v > 0 then
      for index = 1, math.min(#v, 4) do parts[#parts + 1] = show(v[index], depth + 1) end
      if #v > 4 then parts[#parts + 1] = "+" .. (#v - 4) end
      return "[" .. table.concat(parts, ", ") .. "]"
    end
    for _, key in ipairs(Eval.sorted_keys(v)) do parts[#parts + 1] = tostring(key) .. "=" .. show(v[key], depth + 1) end
    return "{" .. table.concat(parts, ", ") .. "}"
  end
  local text = show(value, 0)
  if #text > max then text = text:sub(1, max - 3) .. "..." end
  return text
end

-- A copy that is plain data: LÖVE objects become their summary, long text is cut.
local function plain(value, depth)
  depth = depth or 0
  local kind = type(value)
  if kind == "userdata" or kind == "function" or kind == "thread" then return Runner.summary(value) end
  if kind == "string" and #value > 4096 then return value:sub(1, 4093) .. "..." end
  if kind ~= "table" then return value end
  if type(value.getDimensions) == "function" then return Runner.summary(value) end
  if depth > 8 then return "{...}" end
  local out = {}
  for key, item in pairs(value) do
    if type(key) == "string" or type(key) == "number" then out[key] = plain(item, depth + 1) end
  end
  return out
end
Runner.plain = plain

-- -- records ---------------------------------------------------------------------

local function emit(self, name, fields)
  if self.events then self.events:emit(name, fields) end
end

local function record(self, run, entry, output)
  if not (self.record and self.commands) then return end
  if not self.commands:get("flow.step") then
    self.commands:define("flow.step", { apply = function() return true end })
  end
  self.commands:dispatch("flow.step", { flow = run.flow, run = run.id, step = entry.id, action = entry["do"],
    ok = entry.status == "ok", status = entry.status, output = output ~= nil and plain(output) or nil,
    error = entry.error and plain(entry.error) or nil }, { source = "system", now = entry.ended })
end

-- -- running ---------------------------------------------------------------------

local function template_ctx(self, run, now)
  local c = run.ctx
  return { fact = c.fact, state = self.state, rule = { id = run.flow, name = run.name }, value = c.value,
    previous = c.previous, trigger = c.trigger, now = now, offset = self.offset, cache = {},
    steps = run.outputs, run = { id = run.id, flow = run.flow, started = run.started, n = run.n },
    error = run.error_info }
end

local function finish_step(self, run, exec, now, ok, result, err, status)
  local entry = exec.entry
  entry.ended = now
  entry.duration = now - entry.started
  local step = exec.step
  if ok then
    entry.status = "ok"
    entry.output = Runner.summary(result)
    run.outputs[step.id] = result
  else
    entry.status = status or "failed"
    entry.error = err or { code = "failed", message = "failed" }
    if step.continue then
      run.outputs[step.id] = { error = entry.error }
    elseif not run.failure then
      run.failure = { step = step.id, action = step["do"], code = entry.error.code, message = entry.error.message }
    end
  end
  run.live[step.id] = nil
  record(self, run, entry, ok and result or nil)
  emit(self, "flow_step", { flow = run.flow, run = run.id, step = step.id, status = entry.status })
end

local function cancel_exec(exec)
  local h = exec.handle
  if h and not h.done and type(h.cancel) == "function" then pcall(h.cancel, h) end
end

-- Begin one step. A synchronous step (or a handle that is already done) finishes here.
-- `group`: the parallel group it starts in, whose timeout caps the step's.
local function begin(self, run, step, now, group)
  local tctx = template_ctx(self, run, now)
  local input = Eval.template(step.with or {}, tctx)
  local entry = { id = step.id, ["do"] = step["do"], status = "running", started = now, phase = run.phase,
    input = Runner.summary(input) }
  run.steps[#run.steps + 1] = entry
  local exec = { entry = entry, step = step }
  local spec = self.registry:spec(step["do"])
  if not spec then
    finish_step(self, run, exec, now, false, nil, { code = "unknown_action",
      message = "action " .. tostring(step["do"]) .. " is not registered" })
    return
  end
  local ctx = { now = now, flow = run.flow, run = run.id, step = step.id, registry = self.registry,
    emit = function(progress) entry.progress = Runner.summary(progress); run.live[step.id] = progress end }
  if spec.async then
    local ok, handle, why = pcall(spec.start, input, ctx)
    if not ok then
      finish_step(self, run, exec, now, false, nil, { code = "error", message = tostring(handle) })
    elseif type(handle) ~= "table" then
      finish_step(self, run, exec, now, false, nil, { code = "refused", message = tostring(why or "the action did not start") })
    elseif handle.done then
      finish_step(self, run, exec, now, handle.ok, handle.result, handle.error)
    else
      exec.handle = handle
      exec.deadline = now + (step.timeout or run.timeout)
      if group and group.timeout then exec.deadline = math.min(exec.deadline, now + group.timeout) end
      run.active[#run.active + 1] = exec
    end
  else
    local ok, result, why = pcall(spec.run, input, ctx)
    if not ok then
      finish_step(self, run, exec, now, false, nil, { code = "error", message = tostring(result) })
    elseif result == nil then
      local err = type(why) == "table" and why or { code = "refused", message = tostring(why or "the action refused") }
      finish_step(self, run, exec, now, false, nil, err)
    else
      finish_step(self, run, exec, now, true, result)
    end
  end
end

local end_run

-- Start steps until one is waiting, or the list ends.
local function advance(self, run, now)
  while run.status == "running" and #run.active == 0 do
    if run.failure then
      local failure = run.failure
      run.failure = nil
      if run.phase == "steps" and run.on_error then
        run.phase, run.list, run.index = "on_error", run.on_error, 0
        run.error_info = failure
        run.first_error = failure
      else
        run.first_error = run.first_error or failure
        end_run(self, run, now, "failed")
        return
      end
    end
    run.index = run.index + 1
    local step = run.list[run.index]
    if not step then
      end_run(self, run, now, run.first_error and "failed" or "ok")
      return
    end
    local tctx = template_ctx(self, run, now)
    local holds, why = Eval.condition(step["if"], tctx)
    if not holds then
      run.steps[#run.steps + 1] = { id = step.id, ["do"] = step["do"] or "parallel", status = "skipped",
        started = now, ended = now, duration = 0, phase = run.phase, detail = "if: " .. tostring(why) }
    elseif step.parallel then
      for _, child in ipairs(step.parallel) do
        local ok, reason = Eval.condition(child["if"], tctx)
        if run.failure then
          -- A step before it in the group failed at once: the rest are not started.
          run.steps[#run.steps + 1] = { id = child.id, ["do"] = child["do"], status = "cancelled", started = now,
            ended = now, duration = 0, phase = run.phase,
            error = { code = "cancelled", message = "a step beside it failed" } }
        elseif ok then
          begin(self, run, child, now, step)
        else
          run.steps[#run.steps + 1] = { id = child.id, ["do"] = child["do"], status = "skipped", started = now,
            ended = now, duration = 0, phase = run.phase, detail = "if: " .. tostring(reason) }
        end
      end
      if run.failure then
        for _, exec in ipairs(run.active) do
          cancel_exec(exec)
          finish_step(self, run, exec, now, false, nil, { code = "cancelled", message = "a step beside it failed" }, "cancelled")
        end
        run.active = {}
      end
    else
      begin(self, run, step, now)
    end
  end
end

local function remove_running(self, run)
  local list = self.running[run.flow] or {}
  for index, existing in ipairs(list) do
    if existing == run then table.remove(list, index) break end
  end
end

end_run = function(self, run, now, status, detail)
  run.status = status
  run.ended = now
  run.duration = now - run.started
  if run.first_error then run.error = run.first_error end
  if detail then run.detail = detail end
  run.active = {}
  remove_running(self, run)
  emit(self, "flow_finished", { flow = run.flow, run = run.id, status = status,
    error = run.error and run.error.message or nil })
  local queue = self.queues[run.flow]
  if queue and #queue > 0 and (self.running[run.flow] == nil or #self.running[run.flow] == 0) then
    local nextone = table.remove(queue, 1)
    self:start(nextone.flow, nextone.ctx, now)
  end
end

local function new_run(self, flow, ctx, now)
  self.counters[flow.id] = (self.counters[flow.id] or 0) + 1
  local n = self.counters[flow.id]
  local run = {
    id = flow.id .. "#" .. n, n = n, flow = flow.id, name = flow.name, status = "running", phase = "steps",
    started = now, input = ctx.input, trigger = ctx.trigger_index, steps = {}, outputs = {}, live = {},
    ctx = ctx, list = flow.steps, on_error = flow.on_error, index = 0, active = {},
    timeout = flow.timeout or Flow.DEFAULT_TIMEOUT,
  }
  local history = self.histories[flow.id] or {}
  self.histories[flow.id] = history
  history[#history + 1] = run
  -- Forget the oldest finished runs; one still running stays findable (cancel, run, latest).
  local index = 1
  while #history > self.history_capacity and index <= #history do
    local old = history[index]
    if old.status ~= "running" then
      table.remove(history, index)
      self.by_id[old.id] = nil
    else
      index = index + 1
    end
  end
  self.by_id[run.id] = run
  self.running[flow.id] = self.running[flow.id] or {}
  table.insert(self.running[flow.id], run)
  return run
end

--- Start a flow (a normalized rule with steps). ctx is the engine's fire context: { fact?,
--- value?, previous?, trigger?, input?, trigger_index? }. Returns run, "started" |
--- "restarted"; or nil, "queued" | "dropped" (the concurrency policy said so).
function Runner:start(flow, ctx, now)
  now = now or (ctx and ctx.now) or self.clock()
  ctx = ctx or {}
  local running = self.running[flow.id] or {}
  local status = "started"
  if #running > 0 then
    local policy = flow.concurrency or "drop"
    if policy == "drop" then
      emit(self, "flow_dropped", { flow = flow.id, reason = "running" })
      return nil, "dropped"
    elseif policy == "queue" then
      local queue = self.queues[flow.id] or {}
      self.queues[flow.id] = queue
      if #queue >= self.queue_limit then
        emit(self, "flow_dropped", { flow = flow.id, reason = "queue full" })
        return nil, "dropped"
      end
      queue[#queue + 1] = { flow = flow, ctx = ctx }
      return nil, "queued"
    elseif policy == "parallel" then
      if #running >= self.max_parallel then
        emit(self, "flow_dropped", { flow = flow.id, reason = "too many running" })
        return nil, "dropped"
      end
    elseif policy == "restart" then
      for _, run in ipairs({ unpack(running) }) do self:cancel(run.id, "restarted", now) end
      status = "restarted"
    end
  end
  local run = new_run(self, flow, ctx, now)
  emit(self, "flow_started", { flow = flow.id, run = run.id })
  advance(self, run, now)
  return run, status
end

--- Once a frame: update the actions (their clients), poll every waiting step, time out the
--- late ones, and move each run on. Returns the number of runs still running.
function Runner:update(now)
  now = now or self.clock()
  self.registry:update(now)
  local runs = {}
  for _, flow_id in ipairs(Eval.sorted_keys(self.running)) do
    for _, run in ipairs(self.running[flow_id]) do runs[#runs + 1] = run end
  end
  table.sort(runs, function(a, b)
    if a.started ~= b.started then return a.started < b.started end
    return a.id < b.id
  end)
  local count = 0
  for _, run in ipairs(runs) do
    if run.status == "running" then
      local still = {}
      for _, exec in ipairs(run.active) do
        local h = exec.handle
        if not h.done and type(h.poll) == "function" then
          local ok, err = pcall(h.poll, h, now)
          if not ok then h.done, h.ok, h.error = true, false, { code = "error", message = tostring(err) } end
        end
        if h.progress ~= nil and h.progress ~= exec.shown then
          exec.shown = h.progress
          exec.entry.progress = Runner.summary(h.progress)
          run.live[exec.step.id] = h.progress
        end
        if h.done then
          finish_step(self, run, exec, now, h.ok, h.result, h.error)
        elseif now >= exec.deadline then
          cancel_exec(exec)
          finish_step(self, run, exec, now, false, nil, { code = "timeout",
            message = string.format("%s did not finish in %s s", exec.step["do"], Eval.show(exec.deadline - exec.entry.started)) }, "timeout")
        else
          still[#still + 1] = exec
        end
      end
      run.active = still
      if run.failure and #run.active > 0 then
        for _, exec in ipairs(run.active) do
          cancel_exec(exec)
          finish_step(self, run, exec, now, false, nil, { code = "cancelled", message = "a step beside it failed" }, "cancelled")
        end
        run.active = {}
      end
      advance(self, run, now)
      if run.status == "running" then count = count + 1 end
    end
  end
  return count
end

--- Cancel a run (by id, "site#3") or every run of a flow (by flow id), and drop its
--- queue. Steps waiting are cancelled; on_error does not run. Returns how many runs stopped.
function Runner:cancel(id, reason, now)
  now = now or self.clock()
  local targets = {}
  if self.by_id[id] and self.by_id[id].status == "running" then
    targets[1] = self.by_id[id]
  else
    for _, run in ipairs(self.running[id] or {}) do targets[#targets + 1] = run end
    self.queues[id] = nil
  end
  for _, run in ipairs(targets) do
    for _, exec in ipairs(run.active) do
      cancel_exec(exec)
      local entry = exec.entry
      entry.status, entry.ended, entry.duration = "cancelled", now, now - entry.started
      entry.error = { code = "cancelled", message = reason or "cancelled" }
      run.live[exec.step.id] = nil
    end
    run.active = {}
    run.first_error = nil
    end_run(self, run, now, "cancelled", reason or "cancelled")
  end
  return #targets
end

--- Is a flow running? Returns the number of its runs in progress and waiting in its queue.
function Runner:busy(flow_id)
  return #(self.running[flow_id] or {}), #(self.queues[flow_id] or {})
end

--- The newest run of a flow (live: outputs, live progress), or nil.
function Runner:latest(flow_id)
  local history = self.histories[flow_id]
  return history and history[#history] or nil
end

--- A run by id (live), or nil.
function Runner:run(id) return self.by_id[id] end

local function run_data(run)
  local steps = {}
  for index, entry in ipairs(run.steps) do steps[index] = Eval.plain(entry) end
  return { id = run.id, flow = run.flow, status = run.status, phase = run.phase, started = run.started,
    ended = run.ended, duration = run.duration, input = run.input, error = run.error and Eval.plain(run.error) or nil,
    detail = run.detail, steps = steps }
end

--- A flow's recent runs, oldest first, as plain data: { id, flow, status (running | ok |
--- failed | cancelled), phase, started, ended, duration, input, error?, steps = { { id, do,
--- status (running | ok | failed | timeout | cancelled | skipped), started, ended, duration,
--- input, output, progress, error, detail, phase } } }. Inputs and outputs are summaries.
function Runner:trace(flow_id)
  local out = {}
  for index, run in ipairs(self.histories[flow_id] or {}) do out[index] = run_data(run) end
  return out
end

--- A flow's recent runs as text, for a person, an agent or a log.
function Runner:explain(flow_id, opts)
  opts = opts or {}
  local offset = self.offset
  local function stamp(t) return Eval.clock_text(Eval.day_seconds(t, offset), true) end
  local function secs(d) return d and string.format("%.2f s", d) or "" end
  local lines = {}
  local history = self.histories[flow_id] or {}
  local running, queued = self:busy(flow_id)
  if #history == 0 then return "never run" end
  lines[#lines + 1] = string.format("%d run%s kept; %d running, %d queued", #history, #history == 1 and "" or "s", running, queued)
  for _, run in ipairs(history) do
    lines[#lines + 1] = string.format("%s %s at %s%s%s%s", run.id, run.status, stamp(run.started),
      run.duration and (", " .. secs(run.duration)) or "", run.input and (" (" .. run.input .. ")") or "",
      run.error and (": " .. tostring(run.error.step) .. " " .. tostring(run.error.code) .. ": " .. tostring(run.error.message))
        or (run.detail and (": " .. run.detail) or ""))
    for _, entry in ipairs(run.steps) do
      local text = string.format("  %s%s %s %s", entry.phase == "on_error" and "on_error " or "", entry.id,
        tostring(entry["do"]), entry.status)
      if entry.duration then text = text .. " " .. secs(entry.duration) end
      if entry.status == "running" and entry.progress then text = text .. " ... " .. entry.progress end
      if entry.output then text = text .. " -> " .. entry.output end
      if entry.error then text = text .. ": " .. tostring(entry.error.code) .. ": " .. tostring(entry.error.message) end
      if entry.detail then text = text .. " (" .. entry.detail .. ")" end
      if opts.inputs and entry.input then text = text .. "\n    with " .. entry.input end
      lines[#lines + 1] = text
    end
  end
  return table.concat(lines, "\n")
end

--- Feed a fact to the actions that watch facts (an MQTT reply waiting to be matched).
function Runner:observe(fact)
  self.registry:observe(fact)
end

return Runner
