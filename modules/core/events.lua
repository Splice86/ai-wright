-- Events: deterministic, instance-scoped facts.
--
-- This is the portable event bus for program code. It is not the UI's input router and it
-- does not know about widgets. A fact is emitted after something happened:
--
--   local Events = require("modules.core.events")
--   local bus = Events.new({ name = "run" })
--   local h = bus:on("enemy_killed", function(e) ... end, { priority = 10, scope = "mission" })
--   bus:emit("enemy_killed", { id = "e12", by = "p1" })
--   bus:off(h)
--
-- Ordering is explicit: higher priority first, then registration order. A handler error
-- is caught, recorded and does not stop the other handlers. `post` queues a fact for the
-- next safe point; `drain` delivers it. `trace` keeps a bounded history for tests, agents
-- and reports.
--
-- Boundaries: pure Lua, no love.*, one bus per session (never a module-level singleton).
-- Payloads are plain data and IDs. A scope ("mission", "scene:shop") ties subscriptions to
-- an owner, so the owner removes all of them with one `clear(nil, scope)` when it goes away.
local Events = {}
Events.__index = Events

local function now()
  return os.clock()
end

local ERROR_CAPACITY = 256

--- opts.name, opts.trace (capacity, default 256; 0 keeps no history), opts.clock, opts.on_error
function Events.new(opts)
  opts = opts or {}
  return setmetatable({
    name = opts.name or "events",
    trace_capacity = opts.trace or 256,
    clock = opts.clock or now,
    on_error = opts.on_error,
    handlers = {},
    queue = {},
    trace_log = {},
    definitions = {},
    emitted = {},
    heard = {},
    seq = 0,
    trace_seq = 0,
    error_entries = {},
  }, Events)
end

--- Record a spec for an event name (kept in `bus.definitions`; nothing in this module reads
--- it). Returns the bus.
function Events:define(name, spec)
  self.definitions[name] = spec or {}
  return self
end

--- Subscribe. opts.priority (higher first), opts.scope, opts.once, opts.id.
--- Returns a handle for off().
function Events:on(name, fn, opts)
  assert(type(name) == "string" and name ~= "", "Events:on needs a name")
  assert(type(fn) == "function", "Events:on needs a function")
  opts = opts or {}
  self.seq = self.seq + 1
  local handle = {
    name = name, fn = fn, priority = opts.priority or 0, seq = self.seq,
    scope = opts.scope, once = opts.once == true, id = opts.id, live = true,
  }
  local list = self.handlers[name]
  if not list then list = {}; self.handlers[name] = list end
  -- Keep the list in delivery order (priority, then registration), so emit never sorts.
  local at = #list + 1
  while at > 1 and list[at - 1].priority < handle.priority do at = at - 1 end
  table.insert(list, at, handle)
  return handle
end

--- `on` with opts.once = true: the handler is removed after its first delivery (even one
--- that raised). Returns the handle.
function Events:once(name, fn, opts)
  opts = opts or {}
  opts.once = true
  return self:on(name, fn, opts)
end

--- Unsubscribe a handle. Returns false if it was already off (or nil).
function Events:off(handle)
  if not handle or not handle.live then return false end
  handle.live = false
  local list = self.handlers[handle.name]
  if list then
    for index = #list, 1, -1 do
      if list[index] == handle then table.remove(list, index) break end
    end
  end
  return true
end

--- A copy of the live handlers, already in delivery order. Emit iterates the copy, so a
--- handler may subscribe or unsubscribe while a fact is being delivered.
local function ordered(list)
  local copy = {}
  for _, item in ipairs(list or {}) do if item.live then copy[#copy + 1] = item end end
  return copy
end

--- Drop the oldest half-capacity at once instead of shifting the whole log on every emit.
local function trim(log, capacity)
  if #log <= capacity * 2 then return log end
  local kept = {}
  for index = #log - capacity + 1, #log do kept[#kept + 1] = log[index] end
  return kept
end

local function push_trace(self, record)
  if self.trace_capacity <= 0 then return end
  self.trace_log[#self.trace_log + 1] = record
  self.trace_log = trim(self.trace_log, self.trace_capacity)
end

local function push_error(self, entry)
  self.error_entries[#self.error_entries + 1] = entry
  self.error_entries = trim(self.error_entries, ERROR_CAPACITY)
end

--- Deliver a fact now to every live handler, as `fn(payload, { name, bus, scope })`. A
--- raising handler is recorded in `errors()` and passed to `opts.on_error`; the rest still
--- run. Records the emit in the trace (opts.scope is kept on the record).
--- Returns the number of handlers and the number that raised.
function Events:emit(name, payload, opts)
  opts = opts or {}
  payload = payload or {}
  local list = self.handlers[name]
  local entries = ordered(list)
  local started = self.clock()
  local errors = {}
  self.emitted[name] = (self.emitted[name] or 0) + 1
  for _, handle in ipairs(entries) do
    if handle.live then
      local ok, err = pcall(handle.fn, payload, { name = name, bus = self, scope = handle.scope })
      if ok then
        self.heard[name] = (self.heard[name] or 0) + 1
      else
        errors[#errors + 1] = { id = handle.id, error = tostring(err) }
        push_error(self, { name = name, id = handle.id, error = tostring(err) })
        if self.on_error then pcall(self.on_error, name, err, handle) end
      end
      if handle.once then self:off(handle) end
    end
  end
  self.trace_seq = self.trace_seq + 1
  local record = {
    seq = self.trace_seq, name = name, payload = payload,
    listeners = #entries, errors = #errors, ms = (self.clock() - started) * 1000,
    scope = opts.scope,
  }
  push_trace(self, record)
  return #entries, #errors
end

--- Queue a fact for the next safe point.
function Events:post(name, payload, opts)
  self.queue[#self.queue + 1] = { name = name, payload = payload or {}, opts = opts or {} }
  return self
end

--- Deliver queued facts in order, including any posted by the handlers it runs. `limit`
--- bounds one drain, which is what stops a fact that re-posts itself from looping forever.
--- Returns the number delivered.
function Events:drain(limit)
  if self.draining then return 0 end
  self.draining = true
  local queue, head, count = self.queue, 1, 0
  while head <= #queue and (not limit or count < limit) do
    local item = queue[head]
    head = head + 1
    self:emit(item.name, item.payload, item.opts)
    count = count + 1
  end
  local rest = {}
  for index = head, #queue do rest[#rest + 1] = queue[index] end
  self.queue = rest
  self.draining = false
  return count
end

--- How many live handlers `name` has; with no name, across every event.
function Events:count(name)
  if name then
    local n = 0
    for _, handle in ipairs(self.handlers[name] or {}) do if handle.live then n = n + 1 end end
    return n
  end
  local n = 0
  for _, list in pairs(self.handlers) do
    for _, handle in ipairs(list) do if handle.live then n = n + 1 end end
  end
  return n
end

--- The live handles for `name`, in delivery order (a copy of the list).
function Events:listeners(name)
  return ordered(self.handlers[name])
end

--- Remove handlers by event name and/or scope: `clear("hit")`, `clear("hit", "mission")`,
--- `clear(nil, "mission")` for everything an owner subscribed. No arguments clears everything.
function Events:clear(name, scope)
  for event, list in pairs(self.handlers) do
    if name == nil or event == name then
      for index = #list, 1, -1 do
        if scope == nil or list[index].scope == scope then
          list[index].live = false
          table.remove(list, index)
        end
      end
      if #list == 0 then self.handlers[event] = nil end
    end
  end
  return self
end

--- The most recent facts, oldest first, at most `trace` capacity of them.
function Events:trace()
  local log, capacity = self.trace_log, self.trace_capacity
  if #log > capacity then
    local kept = {}
    for index = #log - capacity + 1, #log do kept[#kept + 1] = log[index] end
    self.trace_log = kept
  end
  return self.trace_log
end

--- Forget the trace. Returns the bus.
function Events:clear_trace()
  self.trace_log = {}
  return self
end

--- The recorded handler errors, oldest first: { name, id, error }. Bounded: past 512 it
--- keeps the newest 256. The live list, not a copy.
function Events:errors()
  return self.error_entries
end

--- Forget the recorded errors. Returns the bus.
function Events:clear_errors()
  self.error_entries = {}
  return self
end

--- Event names, sorted: { emitted, heard (delivered to a handler without error),
--- missing (emitted but never heard) }. Names given to `define` are not consulted.
function Events:coverage()
  local emitted, heard, missing = {}, {}, {}
  for name in pairs(self.emitted) do emitted[#emitted + 1] = name end
  for name in pairs(self.heard) do heard[#heard + 1] = name end
  for name in pairs(self.emitted) do if not self.heard[name] then missing[#missing + 1] = name end end
  table.sort(emitted); table.sort(heard); table.sort(missing)
  return { emitted = emitted, heard = heard, missing = missing }
end

--- A JSON-ready trace (payloads must be data-only for a clean export).
function Events:to_table()
  local records = {}
  for _, record in ipairs(self:trace()) do
    records[#records + 1] = {
      seq = record.seq, name = record.name, payload = record.payload,
      listeners = record.listeners, errors = record.errors, ms = record.ms,
    }
  end
  return { name = self.name, trace = records }
end

return Events
