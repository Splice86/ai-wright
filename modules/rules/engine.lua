-- Engine: runs a set of rules. Facts go in (`feed`), time goes in (`tick`), state values go
-- in (`set`); the actions of the rules that fire come out as commands on a passed-in
-- `modules.core.commands`, in a defined order, and every decision is traced.
--
--   local Engine = require("modules.rules.engine")
--   local engine = Engine.new({ commands = commands, clock = function() return now end,
--     actions = { "mqtt.publish", "ui.show_camera", "notify" }, utc_offset = 3600 })
--   local count, problems = engine:load(rules)
--   engine:feed({ type = "mqtt", topic = "home/door/front", payload = "open" })
--   engine:tick()                         -- schedules, debounced fires, polled state values
--   engine:set("mode", "away")            -- write a state value; change/threshold triggers see it
--   print(engine:explain("door_night"))   -- why it fired, or why not
--
-- Order. Rules are visited in load order; a rule's triggers in their order; the first trigger
-- that matches fires the rule (once per input). A firing rule's actions are dispatched in
-- their order before the next rule is visited. Each call returns the fires, in that order:
-- { rule, at, trigger (index), input (text), actions = { { action, params, ok, result|error } } }.
--
-- A fire goes: enabled? -> debounce (wait, restart on each trigger; fires from `tick`) ->
-- cooldown (seconds since the last fire) -> conditions -> actions. Each step that stops it
-- is a trace entry, so `explain` can say why a rule did not fire.
--
-- Time. `clock()` is seconds (os.time() in a real run, a counter in a test); `utc_offset`
-- (seconds) turns it into local time for schedules, time windows and `{{time}}`. Nothing
-- here reads a wall clock, so a fact stream with a fake clock replays exactly.
--
-- Safety. An action is a command name on the `actions` allow-list (required), dispatched
-- with `source = "system"`. A rule names actions; it never carries code.
--
-- Flows. A rule with `steps` instead of `then` is a flow (`modules.rules.flow`): when it
-- fires, its steps run on `opts.steps`, a `modules.rules.actions` registry (the flows'
-- allow-list), through a `modules.rules.runner`. `tick` polls the running flows, so call it
-- once a frame when flows are in use; `feed` shows each fact to the actions first (an MQTT
-- reply a step waits for). `engine:runs(id)`, `engine:cancel(id)`, `engine:start(id)`.
--
-- Boundaries: pure Lua, no love.*. All state is on the engine instance; `state` is the
-- caller's table, read by conditions and written only by `set`.
local json = require("modules.core.json")
local Eval = require("modules.rules.eval")
local Format = require("modules.rules.format")

local Engine = {}
Engine.__index = Engine

--- opts.commands (modules.core.commands, required unless mode = "none"), opts.clock
--- (function -> seconds, required), opts.actions (the allow-list: action names, required),
--- opts.state (the table conditions read; default {}), opts.events (a bus: rule_fired and
--- rule_action_failed are emitted), opts.utc_offset (seconds, default 0), opts.mode
--- ("dispatch" (default) | "enqueue" | "none": only return the actions), opts.trace (entries
--- kept per rule, default 32), opts.source (the commands' source, default "system").
function Engine.new(opts)
  opts = opts or {}
  assert(type(opts.clock) == "function", "Rules.new needs clock = function() return seconds end")
  assert(type(opts.actions) == "table" or type(opts.steps) == "table",
    "Rules.new needs actions = { allowed action names } (or steps = an actions registry, for flows)")
  local mode = opts.mode or "dispatch"
  assert(mode == "dispatch" or mode == "enqueue" or mode == "none", "mode is dispatch, enqueue or none")
  assert(mode == "none" or opts.commands, "Rules.new needs commands (or mode = \"none\")")
  local allowed = Format.allowed_set(opts.actions or {})
  local list = {}
  for name in pairs(allowed) do list[#list + 1] = name end
  table.sort(list)
  local self = setmetatable({
    commands = opts.commands, clock = opts.clock, events = opts.events,
    state = opts.state or {}, offset = opts.utc_offset or 0, mode = mode,
    source = opts.source or "system", trace_capacity = opts.trace or 32,
    allowed = allowed, allowed_list = list,
    list = {}, by_id = {}, runtime = {}, problems_by_id = {}, last_problems = {},
    facts_seen = 0, registry = opts.steps,
  }, Engine)
  if opts.steps then
    self.runner = require("modules.rules.runner").new({ registry = opts.steps, clock = opts.clock,
      commands = opts.commands, events = opts.events, state = self.state, utc_offset = self.offset,
      history = opts.runs, record = opts.record })
  end
  return self
end

-- -- loading ---------------------------------------------------------------------

local function key_of(rule)
  local ok, text = pcall(json.encode, rule)
  return ok and text or tostring(rule)
end

local function new_runtime(self, rule, now)
  local rt = { key = key_of(rule), fires = 0, trace = {}, triggers = {} }
  for index, trigger in ipairs(rule.when) do
    local ts = { armed = true, last = nil, sched_from = now }
    if trigger.value ~= nil then ts.last = Eval.get(self.state, trigger.value) end
    rt.triggers[index] = ts
  end
  return rt
end

--- Replace the rule set. Valid rules are loaded; invalid ones are left out and their problems
--- returned. A rule whose definition is unchanged keeps its runtime (cooldown, hysteresis,
--- last values, trace). Returns count loaded, problems (a list, empty when all are sound).
function Engine:load(rules)
  local now = self.clock()
  local problems = Format.validate_all(rules, { actions = self.allowed, steps = self.registry or {} })
  local bad = {}
  self.problems_by_id = {}
  for _, p in ipairs(problems) do
    if p.rule then
      bad[p.rule] = true
      self.problems_by_id[p.rule] = self.problems_by_id[p.rule] or {}
      table.insert(self.problems_by_id[p.rule], p)
    end
  end
  local list, by_id, runtime = {}, {}, {}
  for _, raw in ipairs(type(rules) == "table" and rules or {}) do
    local id = type(raw) == "table" and raw.id
    if type(id) == "string" and not bad[id] and not by_id[id] then
      local rule = Format.normalize(raw)
      list[#list + 1] = rule
      by_id[id] = rule
      local old = self.runtime[id]
      if old and old.key == key_of(rule) then
        runtime[id] = old
      else
        runtime[id] = new_runtime(self, rule, now)
      end
    end
  end
  self.list, self.by_id, self.runtime = list, by_id, runtime
  self.last_problems = problems
  return #list, problems
end

--- Add or replace one rule (kept in place if its id exists, else appended). Returns true, or
--- nil and its problems.
function Engine:put(rule)
  local problems = Format.validate(rule, { actions = self.allowed, steps = self.registry or {} })
  if #problems > 0 then return nil, problems end
  local rules = self:rules()
  local replaced = false
  for index, existing in ipairs(rules) do
    if existing.id == rule.id then rules[index] = rule; replaced = true end
  end
  if not replaced then rules[#rules + 1] = rule end
  local _, all = self:load(rules)
  if #all > 0 then return nil, all end
  return true
end

--- Remove a rule by id. Returns true when there was one.
function Engine:remove(id)
  if not self.by_id[id] then return false end
  local rules = {}
  for _, rule in ipairs(self:rules()) do
    if rule.id ~= id then rules[#rules + 1] = rule end
  end
  self:load(rules)
  return true
end

--- The loaded rules (canonical copies), in order.
function Engine:rules()
  local out = {}
  for index, rule in ipairs(self.list) do out[index] = Eval.plain(rule) end
  return out
end

--- One loaded rule (a copy), or nil.
function Engine:rule(id)
  return self.by_id[id] and Eval.plain(self.by_id[id]) or nil
end

--- The problems of the last load.
function Engine:problems()
  return self.last_problems
end

--- Turn a rule on (default) or off. Its runtime is kept. Returns true when the rule exists.
function Engine:enable(id, on)
  local rule = self.by_id[id]
  if not rule then return false end
  rule.enabled = on ~= false
  self.runtime[id].key = key_of(rule)
  return true
end

function Engine:disable(id) return self:enable(id, false) end

-- -- tracing ---------------------------------------------------------------------

local function trace(self, rt, entry)
  local list = rt.trace
  list[#list + 1] = entry
  if #list > self.trace_capacity then table.remove(list, 1) end
end

local function fact_text(fact)
  if type(fact) ~= "table" then return "fact" end
  local parts = { "fact" }
  if fact.type ~= nil then parts[#parts + 1] = tostring(fact.type) end
  if fact.topic ~= nil then parts[#parts + 1] = tostring(fact.topic) end
  if fact.payload ~= nil and type(fact.payload) ~= "table" then
    local text = tostring(fact.payload)
    if #text > 40 then text = text:sub(1, 37) .. "..." end
    parts[#parts + 1] = string.format("%q", text)
  end
  return table.concat(parts, " ")
end

-- -- matching --------------------------------------------------------------------

-- Does a fact match a trigger's selector? Returns ok, and the reason when not.
local function selects(trigger, fact, cache)
  if type(fact) ~= "table" then return false, "the fact is not a table" end
  if trigger.type ~= nil and fact.type ~= trigger.type then
    return false, "type " .. Eval.show(fact.type) .. " is not " .. Eval.show(trigger.type), "type"
  end
  if trigger.topic ~= nil and not Eval.topic_match(trigger.topic, fact.topic) then
    return false, "topic " .. tostring(fact.topic) .. " does not match " .. trigger.topic
  end
  for _, field in ipairs(Eval.sorted_keys(trigger.match or {})) do
    local want = trigger.match[field]
    local have = Eval.get(fact, field, cache)
    local ok
    if type(want) == "table" and want.op ~= nil then
      ok = Eval.compare(have, want.op, want.value)
    else
      ok = Eval.equal(have, want)
    end
    if not ok then
      return false, field .. " is " .. Eval.show(have) .. ", wanted " ..
        ((type(want) == "table" and want.op) and (want.op .. " " .. Eval.show(want.value)) or Eval.show(want))
    end
  end
  return true
end

-- Next local time-of-day `at` (seconds after midnight) on an allowed day, strictly after `t`.
local function next_at(t, at, days, offset)
  local day = math.floor((t + offset) / Eval.DAY)
  local candidate = day * Eval.DAY + at - offset
  if candidate <= t then candidate = candidate + Eval.DAY end
  for _ = 1, 8 do
    if Eval.day_in(days, Eval.weekday(candidate, offset)) then return candidate end
    candidate = candidate + Eval.DAY
  end
  return math.huge
end

-- The last schedule time in (from, now], or nil.
local function schedule_due(trigger, from, now, offset)
  if now <= from then return nil end
  if trigger.every ~= nil then
    local every = Eval.parse_every(trigger.every)
    local slot = math.floor((now + offset) / every)
    if slot > math.floor((from + offset) / every) then return slot * every - offset end
    return nil
  end
  local at = Eval.parse_clock(trigger.at)
  local first = next_at(from, at, trigger.days, offset)
  if first > now then return nil end
  local last = first
  while true do
    local following = next_at(last, at, trigger.days, offset)
    if following > now then break end
    last = following
  end
  return last
end

-- -- firing ----------------------------------------------------------------------

local function context(self, rule, extra)
  local ctx = { state = self.state, offset = self.offset, cache = {},
    rule = { id = rule.id, name = rule.name or rule.id } }
  for key, value in pairs(extra) do ctx[key] = value end
  return ctx
end

local function run_actions(self, rule, ctx)
  local results, failed = {}, false
  for index, action in ipairs(rule["then"]) do
    local params = Eval.template(action.params or {}, ctx)
    local entry = { action = action.action, params = params }
    if not self.allowed[action.action] then
      entry.ok, entry.error = false, "not on the allow-list"
    elseif self.mode == "dispatch" then
      local result, err = self.commands:dispatch(action.action, params, { source = self.source, now = ctx.now })
      entry.ok = result ~= nil
      if entry.ok then entry.result = result else entry.error = err end
    elseif self.mode == "enqueue" then
      self.commands:enqueue(action.action, params, { source = self.source, now = ctx.now })
      entry.ok, entry.result = true, "queued"
    else
      entry.ok = true
    end
    if not entry.ok then
      failed = true
      if self.events then
        self.events:emit("rule_action_failed", { rule = rule.id, action = action.action, index = index, error = entry.error })
      end
    end
    results[index] = entry
  end
  return results, failed
end

-- Past the debounce: cooldown, conditions, actions. Returns the fire record or nil.
local function decide(self, rule, rt, ctx, out)
  local now = ctx.now
  local base = { at = now, input = ctx.input, trigger = ctx.trigger_index }
  local function note(result, detail)
    base.result, base.detail = result, detail
    trace(self, rt, base)
  end
  if rule.cooldown and rt.last_fired and now < rt.last_fired + rule.cooldown then
    note("cooldown", string.format("cooldown, %s s left", Eval.show(rt.last_fired + rule.cooldown - now)))
    return nil
  end
  local ok, why = Eval.condition(rule["if"], ctx)
  if not ok then note("condition_false", "condition false: " .. tostring(why)); return nil end
  if rule.steps then
    local run, status = self.runner:start(rule, ctx, now)
    if not run then note(status, "flow " .. status .. " (" .. (rule.concurrency or "drop") .. ": a run is in progress)"); return nil end
    rt.last_fired, rt.fires = now, rt.fires + 1
    note("started", (status == "restarted" and "restarted: " or "started: ") .. run.id)
    local record = { rule = rule.id, at = now, trigger = ctx.trigger_index, input = ctx.input, actions = {}, run = run.id }
    out[#out + 1] = record
    if self.events then
      self.events:emit("rule_fired", { rule = rule.id, at = now, trigger = ctx.trigger_index, input = ctx.input,
        actions = 0, failed = false, run = run.id })
    end
    return record
  end
  local results, failed = run_actions(self, rule, ctx)
  rt.last_fired, rt.fires = now, rt.fires + 1
  local parts = {}
  for index, entry in ipairs(results) do
    parts[index] = entry.action .. (entry.ok and " ok" or (" failed: " .. tostring(entry.error)))
  end
  note(failed and "fired_with_errors" or "fired", table.concat(parts, "; "))
  local record = { rule = rule.id, at = now, trigger = ctx.trigger_index, input = ctx.input, actions = results }
  out[#out + 1] = record
  if self.events then
    self.events:emit("rule_fired", { rule = rule.id, at = now, trigger = ctx.trigger_index, input = ctx.input,
      actions = #results, failed = failed })
  end
  return record
end

-- A trigger matched: enabled? debounce? then decide.
local function attempt(self, rule, rt, ctx, out)
  if not rule.enabled then
    trace(self, rt, { at = ctx.now, input = ctx.input, trigger = ctx.trigger_index, result = "disabled", detail = "the rule is disabled" })
    return
  end
  if rule.debounce then
    rt.pending = { due = ctx.now + rule.debounce, ctx = ctx }
    trace(self, rt, { at = ctx.now, input = ctx.input, trigger = ctx.trigger_index, result = "debounced",
      detail = "waiting until " .. Eval.clock_text(Eval.day_seconds(rt.pending.due, self.offset), true) })
    return
  end
  decide(self, rule, rt, ctx, out)
end

-- Feed a value to a threshold or change trigger. Returns extra context when it fires.
local function observe(trigger, ts, value)
  if trigger.on == "threshold" then
    local v = tonumber(value)
    if v == nil then return nil end
    local h = trigger.hysteresis or 0
    if trigger.above ~= nil then
      if ts.armed and v > trigger.above then ts.armed = false; return { value = v } end
      if not ts.armed and v <= trigger.above - h then ts.armed = true end
    else
      if ts.armed and v < trigger.below then ts.armed = false; return { value = v } end
      if not ts.armed and v >= trigger.below + h then ts.armed = true end
    end
    return nil
  end
  local previous = ts.last
  ts.last = value
  if Eval.equal(previous, value) then return nil end
  if trigger.from ~= nil and not Eval.equal(previous, trigger.from) then return nil end
  if trigger.to ~= nil and not Eval.equal(value, trigger.to) then return nil end
  return { value = value, previous = previous }
end

-- Visit every rule for one input. `kind` is "fact", "tick" or "set".
local function visit(self, kind, now, fact, input)
  local out = {}
  for _, rule in ipairs(self.list) do
    local rt = self.runtime[rule.id]
    if kind == "tick" and rt.pending and now >= rt.pending.due then
      local ctx = rt.pending.ctx
      rt.pending = nil
      ctx.now, ctx.input = now, ctx.input .. " (debounced)"
      decide(self, rule, rt, ctx, out)
    end
    local fired = false
    for index, trigger in ipairs(rule.when) do
      local ts = rt.triggers[index]
      local extra
      if trigger.on == "fact" then
        if kind == "fact" then
          local cache = {}
          local ok, why, field = selects(trigger, fact, cache)
          if ok then
            extra = { fact = fact, cache = cache }
          elseif field ~= "type" then
            rt.last_miss = { at = now, input = input, trigger = index, detail = why }
          end
        end
      elseif trigger.on == "schedule" then
        if kind == "tick" then
          local due = schedule_due(trigger, ts.sched_from or now, now, self.offset)
          ts.sched_from = now
          if due then extra = { value = due } end
        end
      elseif trigger.value ~= nil then
        local hit = observe(trigger, ts, Eval.get(self.state, trigger.value))
        if hit then extra = hit end
      elseif kind == "fact" then
        local cache = {}
        if selects(trigger, fact, cache) then
          local hit = observe(trigger, ts, Eval.get(fact, trigger.field or "payload", cache))
          if hit then hit.fact, hit.cache = fact, cache; extra = hit end
        end
      end
      if extra and not fired then
        fired = true
        extra.now, extra.input, extra.trigger_index = now, input, index
        extra.trigger = trigger.on
        attempt(self, rule, rt, context(self, rule, extra), out)
      end
    end
  end
  return out
end

--- Feed one fact ({ type, topic?, payload?, ... }: an MQTT message, a UI event, anything).
--- `now` defaults to fact.at, then the clock. Returns the fires.
function Engine:feed(fact, now)
  now = now or (type(fact) == "table" and tonumber(fact.at)) or self.clock()
  self.facts_seen = self.facts_seen + 1
  if self.runner then self.runner:observe(fact) end
  return visit(self, "fact", now, fact, fact_text(fact))
end

--- Advance time: schedules due since the last tick, debounced fires that are due, and state
--- values that changed (polled). Call it once a frame or once a second. Returns the fires.
function Engine:tick(now)
  now = now or self.clock()
  if self.runner then self.runner:update(now) end
  return visit(self, "tick", now, nil, "tick " .. Eval.clock_text(Eval.day_seconds(now, self.offset), true))
end

--- Write a state value (a dotted path) and let change and threshold triggers see it.
--- Returns the fires.
function Engine:set(path, value, now)
  now = now or self.clock()
  local target = self.state
  local parts = {}
  for part in tostring(path):gmatch("[^%.]+") do parts[#parts + 1] = part end
  for index = 1, #parts - 1 do
    local key = parts[index]
    if type(target[key]) ~= "table" then target[key] = {} end
    target = target[key]
  end
  target[parts[#parts]] = value
  return visit(self, "set", now, nil, "set " .. tostring(path) .. " = " .. Eval.show(value))
end

-- -- explaining ------------------------------------------------------------------

--- A rule's trace entries, oldest first: { at, input, trigger, result, detail }. result is
--- fired | fired_with_errors | condition_false | cooldown | debounced | disabled.
function Engine:trace(id)
  local rt = self.runtime[id]
  if not rt then return {} end
  return Eval.plain(rt.trace)
end

--- Why a rule fired or did not, as text for a person, an agent or a log.
function Engine:explain(id)
  local rule = self.by_id[id]
  if not rule then
    local problems = self.problems_by_id[id]
    if problems then
      local lines = { tostring(id) .. ": not loaded, because:" }
      for _, p in ipairs(problems) do lines[#lines + 1] = "  " .. p.code .. ": " .. p.message end
      return table.concat(lines, "\n")
    end
    return tostring(id) .. ": no such rule"
  end
  local rt = self.runtime[id]
  local flags = { rule.enabled and "enabled" or "disabled" }
  if rule.cooldown then flags[#flags + 1] = "cooldown " .. Eval.show(rule.cooldown) .. " s" end
  if rule.debounce then flags[#flags + 1] = "debounce " .. Eval.show(rule.debounce) .. " s" end
  local lines = { string.format("%s%s (%s)", id, rule.name and (" " .. Eval.show(rule.name)) or "", table.concat(flags, ", ")) }
  for index, trigger in ipairs(rule.when) do lines[#lines + 1] = string.format("  when %d: %s", index, Format.trigger_text(trigger)) end
  if rule["if"] then lines[#lines + 1] = "  if: " .. Format.condition_text(rule["if"]) end
  for index, action in ipairs(rule["then"] or {}) do lines[#lines + 1] = string.format("  then %d: %s", index, Format.action_text(action)) end
  local Flow = require("modules.rules.flow")
  for index, step in ipairs(rule.steps or {}) do lines[#lines + 1] = string.format("  step %d: %s", index, Flow.step_text(step)) end
  for index, step in ipairs(rule.on_error or {}) do lines[#lines + 1] = string.format("  on error %d: %s", index, Flow.step_text(step)) end
  local function stamp(t) return Eval.clock_text(Eval.day_seconds(t, self.offset), true) end
  if rt.fires == 0 then
    lines[#lines + 1] = "never fired"
  else
    lines[#lines + 1] = string.format("fired %d time%s, last at %s", rt.fires, rt.fires == 1 and "" or "s", stamp(rt.last_fired))
  end
  if rt.pending then lines[#lines + 1] = "waiting (debounce) until " .. stamp(rt.pending.due) end
  if #rt.trace > 0 then
    lines[#lines + 1] = "recent:"
    for _, entry in ipairs(rt.trace) do
      lines[#lines + 1] = string.format("  %s %s: when %d matched; %s", stamp(entry.at), entry.input,
        entry.trigger or 0, entry.result == "fired" and ("fired: " .. entry.detail) or entry.detail)
    end
  else
    lines[#lines + 1] = "no trigger has matched yet"
  end
  if rt.last_miss then
    local miss = rt.last_miss
    lines[#lines + 1] = string.format("last miss: %s %s: when %d: %s", stamp(miss.at), miss.input, miss.trigger, miss.detail)
  end
  if rule.steps and self.runner then
    lines[#lines + 1] = "runs: " .. (self.runner:explain(id):gsub("\n", "\n  "))
  end
  return table.concat(lines, "\n")
end

--- The loaded rules as text (Format.describe).
function Engine:describe()
  return Format.describe(self.list, { actions = self.allowed, steps = self.registry or {} })
end

--- A flow's recent runs as plain data (Runner:trace); {} for a rule or without flows.
function Engine:runs(id)
  return self.runner and self.runner:trace(id) or {}
end

--- The newest run of a flow, live (outputs, progress), or nil.
function Engine:latest(id)
  return self.runner and self.runner:latest(id) or nil
end

--- One run by its id ("site#2"), live, or nil.
function Engine:get_run(run_id)
  return self.runner and self.runner:run(run_id) or nil
end

--- Cancel a flow's runs (or one run by its id, "site#2"). Returns how many stopped.
function Engine:cancel(id, reason)
  return self.runner and self.runner:cancel(id, reason, self.clock()) or 0
end

--- Run a flow now, as if a trigger had fired, past its conditions and cooldown: for a
--- "run now" control or a test. `fact` is optional. Returns the run, or nil and why.
function Engine:start(id, fact, now)
  local rule = self.by_id[id]
  if not rule then return nil, "no such flow" end
  if not rule.steps or not self.runner then return nil, id .. " is not a flow" end
  now = now or self.clock()
  local ctx = context(self, rule, { fact = fact, now = now, input = "start", trigger = "start" })
  return self.runner:start(rule, ctx, now)
end

return Engine
