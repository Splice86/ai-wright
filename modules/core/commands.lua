-- Commands: validated intents, recorded and replayable.
--
-- Events describe what happened. Commands describe what someone wants to happen. Both a
-- person and an agent should use the same command path; that is what makes a run testable.
--
--   local Commands = require("modules.core.commands")
--   local commands = Commands.new({ state = program, events = bus })
--   commands:define("move", {
--     validate = function(state, p) return p.x and p.y end,
--     apply = function(state, p) state:set("player.x", p.x); state:set("player.y", p.y) end,
--   })
--   local ok, err = commands:dispatch("move", { x = 10, y = 20 })
--
-- `dispatch` applies immediately. `enqueue`/`drain` apply at a defined point (a tick or a
-- turn). Every command records source, result, error and sequence for replay.
--
-- Success and refusal never look alike. `dispatch` returns a truthy result (what `apply`
-- returned, or `true` when it returned nothing), or `nil, reason`. `validate` refuses with
-- `false, reason`; `apply` may refuse the same way with `nil, reason`.
--
-- Boundaries: pure Lua, no love.*. The module knows nothing about the state it is given:
-- `state` is passed to `validate` and `apply` untouched. Input devices, the UI, tests and
-- agents all call `dispatch`; none of them reaches into the state directly.
local Commands = {}
Commands.__index = Commands

-- Wall time in whole seconds. Not `os.clock`: that is CPU time, which stands still while the
-- process waits and runs fast across threads, so a "within one second" merge in `history`
-- would measure the wrong thing. This module stays pure (no love.*): a host that wants sub-second
-- stamps passes `clock = love.timer.getTime`.
local function now()
  return os.time()
end

-- A record keeps its own copy of the payload. An input adapter that reuses one table, or an apply
-- that edits what it was given, must not rewrite what was recorded (and what a replay re-applies).
-- Functions and userdata are kept as they are; a cycle is copied as a cycle.
local function copy(value, seen)
  if type(value) ~= "table" then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end
  local out = {}
  seen[value] = out
  for key, item in pairs(value) do out[copy(key, seen)] = copy(item, seen) end
  local mark = getmetatable(value)
  if type(mark) == "table" then setmetatable(out, mark) end   -- keeps json.object / json.array marks
  return out
end

--- opts.state (any value passed to apply), opts.events (optional bus), opts.clock (seconds,
--- stamped on each record as `at`; default wall time in whole seconds, `os.time`; pass
--- `love.timer.getTime` for finer stamps),
--- opts.name, opts.history (default 1000), opts.on_error
function Commands.new(opts)
  opts = opts or {}
  return setmetatable({
    state = opts.state,
    events = opts.events,
    clock = opts.clock or now,
    name = opts.name or "commands",
    history_capacity = opts.history or 1000,
    on_error = opts.on_error,
    definitions = {},
    queue = {},
    records = {},
    seq = 0,
  }, Commands)
end

function Commands:define(name, spec)
  assert(type(name) == "string" and name ~= "", "Commands:define needs a name")
  assert(type(spec) == "table" and type(spec.apply) == "function", "command " .. name .. " needs apply()")
  self.definitions[name] = spec
  return self
end

--- The spec given to `define` for `name`, or nil.
function Commands:get(name)
  return self.definitions[name]
end

local function record(self, entry, silent)
  local records = self.records
  records[#records + 1] = entry
  -- Trim in blocks: shifting a thousand records on every command is a hidden per-command cost.
  if #records > self.history_capacity * 2 then
    local kept = {}
    for index = #records - self.history_capacity + 1, #records do kept[#kept + 1] = records[index] end
    self.records = kept
  end
  if self.events and not silent then
    self.events:emit(entry.ok and "command" or "command_failed", entry)
  end
  return entry
end

local function dispatch(self, name, payload, opts)
  opts = opts or {}
  payload = payload or {}
  local spec = self.definitions[name]
  local entry = {
    seq = self.seq + 1,
    name = name,
    payload = copy(payload),
    source = opts.source or "human",
    at = opts.now or self.clock(),
    tick = opts.tick,
    ok = false,
  }
  self.seq = entry.seq
  self.applying = entry
  if not spec then
    entry.error = "unknown command: " .. tostring(name)
    record(self, entry, opts.silent)
    return nil, entry.error
  end
  if spec.validate then
    local ok, valid, reason = pcall(spec.validate, self.state, payload, self)
    if not ok then
      entry.error = "validate failed: " .. tostring(valid)
      record(self, entry, opts.silent)
      if self.on_error then pcall(self.on_error, name, entry.error, entry) end
      return nil, entry.error
    end
    if not valid then
      entry.error = reason or "command rejected"
      record(self, entry, opts.silent)
      return nil, entry.error
    end
  end
  local ok, result, err = pcall(spec.apply, self.state, payload, self)
  if not ok then
    entry.error = tostring(result)
    record(self, entry, opts.silent)
    if self.on_error then pcall(self.on_error, name, entry.error, entry) end
    return nil, entry.error
  end
  if result == nil and err ~= nil then
    entry.error = tostring(err)
    record(self, entry, opts.silent)
    return nil, entry.error
  end
  if result == nil then result = true end
  entry.ok = true
  entry.result = result
  record(self, entry, opts.silent)
  return result
end

--- Dispatch one command now. Returns a truthy result, or nil and the reason.
--- opts.source ("human"|"agent"|"system"), opts.now, opts.tick,
--- opts.silent (record it, but emit no `command`/`command_failed` fact)
--- The record holds a deep copy of `payload` taken before validate runs; validate and apply
--- get the caller's table. While they run, `commands.applying` is the record (so a wrapper
--- such as `history` can read its `at` and `tick`); it is restored afterwards.
function Commands:dispatch(name, payload, opts)
  local outer = self.applying
  local result, err = dispatch(self, name, payload, opts)
  self.applying = outer
  return result, err
end

--- Queue a command for the next drain.
function Commands:enqueue(name, payload, opts)
  self.queue[#self.queue + 1] = { name = name, payload = payload or {}, opts = opts or {} }
  return self
end

--- Apply queued commands in order. `limit` bounds one drain. Stops on the first error
--- unless opts.continue is true. Returns applied, failed.
function Commands:drain(limit, opts)
  opts = opts or {}
  local applied, failed = 0, 0
  local queue, head = self.queue, 1
  while head <= #queue and (not limit or applied + failed < limit) do
    local item = queue[head]
    head = head + 1
    if self:dispatch(item.name, item.payload, item.opts) == nil then
      failed = failed + 1
      if not opts.continue then break end
    else
      applied = applied + 1
    end
  end
  local rest = {}
  for index = head, #queue do rest[#rest + 1] = queue[index] end
  self.queue = rest
  return applied, failed
end

--- The most recent records, oldest first, at most `history` capacity of them.
function Commands:history()
  local records, capacity = self.records, self.history_capacity
  if #records > capacity then
    local kept = {}
    for index = #records - capacity + 1, #records do kept[#kept + 1] = records[index] end
    self.records = kept
  end
  return self.records
end

--- The newest record ({ seq, name, payload, source, at, tick, ok, result | error }), or nil.
function Commands:last()
  return self.records[#self.records]
end

--- Commands waiting for the next drain.
function Commands:pending()
  return #self.queue
end

--- Every defined command name, sorted: what an agent or a controls screen can offer.
function Commands:names()
  local names = {}
  for name in pairs(self.definitions) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- Forget every record. The sequence number keeps counting. Returns self.
function Commands:clear_history()
  self.records = {}
  return self
end

--- Replay records (default: this history) through the current definitions. A record with
--- `ok == false` failed when it was recorded and is skipped, so a replay reproduces the
--- original outcome. A record that now fails stops the replay, unless opts.continue.
--- opts.source overrides each record's source; opts.silent as in dispatch.
--- Returns applied, failed, skipped.
function Commands:replay(records, opts)
  opts = opts or {}
  local source = records or self.records
  local replay = {}
  for index, entry in ipairs(source) do replay[index] = entry end
  local applied, failed, skipped = 0, 0, 0
  for _, entry in ipairs(replay) do
    if entry.ok == false then
      skipped = skipped + 1
      goto next_entry
    end
    local result = self:dispatch(entry.name, copy(entry.payload), {
      source = opts.source or entry.source, now = entry.at, tick = entry.tick, silent = opts.silent,
    })
    if result == nil then
      failed = failed + 1
      if not opts.continue then break end
    else
      applied = applied + 1
    end
    ::next_entry::
  end
  return applied, failed, skipped
end

--- JSON-ready records for a trace/report.
function Commands:to_table()
  local out = {}
  for index, entry in ipairs(self:history()) do
    out[index] = {
      seq = entry.seq, name = entry.name, payload = entry.payload, source = entry.source,
      ok = entry.ok, error = entry.error, result = entry.result, at = entry.at, tick = entry.tick,
    }
  end
  return { name = self.name, records = out }
end

return Commands
