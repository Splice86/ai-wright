-- A data store for a program session.
--
-- This is not the UI's per-widget state (`state.lua`) and not an ECS. It is a small,
-- serializable root table with path access, defaults, validation, ordered systems,
-- snapshots and transactions.
--
--   local Store = require("modules.core.store")
--   local program = Store.new({
--     version = 1,
--     defaults = { player = { x = 0, y = 0, hp = 100 }, wave = 0 },
--     schema = { ["player.hp"] = "number", ["wave"] = "number" },
--   })
--   program:set("player.hp", 80)
--   program:add_system({ name = "regen", update = function(s, dt) ... end })
--   program:update(dt)
--   local snapshot = program:snapshot()
--   program:restore(snapshot)
--
-- Boundaries: pure Lua, no love.*, one store per session. The root holds plain data only
-- (numbers, strings, booleans, tables of those), keyed by strings or as dense arrays, so
-- a snapshot survives JSON. Definitions belong in content and are referenced by id; pixels,
-- images and widgets never go in the store.
local Store = {}
Store.__index = Store

local function copy(value, seen)
  if type(value) ~= "table" then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end
  local out = {}
  seen[value] = out
  for key, item in pairs(value) do out[key] = copy(item, seen) end
  return out
end

-- Parsed paths, shared by every store. It is a cache of a pure function of the path
-- string, not program state, and it is what keeps `get`/`set` from allocating on every call.
local PATHS = {}
local PATH_COUNT = 0

local function path_parts(path)
  if path == nil or path == "" then return {} end
  local cached = PATHS[path]
  if cached then return cached end
  local out = {}
  for part in tostring(path):gmatch("[^%.]+") do
    -- Only plain digits index an array: tonumber also reads "nan" (a key Lua refuses),
    -- "0x10" and "1e3", which are names.
    out[#out + 1] = part:match("^%d+$") and tonumber(part) or part
  end
  if PATH_COUNT > 4096 then PATHS, PATH_COUNT = {}, 0 end   -- generated paths must not grow it forever
  PATHS[path] = out
  PATH_COUNT = PATH_COUNT + 1
  return out
end

local function push_error(self, entry)
  local errors = self.error_entries
  if #errors < 64 then errors[#errors + 1] = entry end
  if self.on_error then pcall(self.on_error, entry.system or entry.subscriber, entry.error) end
end

--- opts.version, opts.defaults, opts.schema, opts.systems, opts.on_error, opts.name
function Store.new(opts)
  opts = opts or {}
  local self = setmetatable({
    version = opts.version or 1,
    name = opts.name or "store",
    schema = opts.schema or {},
    systems = {},
    system_seq = 0,
    subscribers = {},      -- { fn, live }; a removal while notifying only marks it (see notify)
    notifying = 0,
    systems_version = 0,   -- bumped by add/remove, so update notices a change it is iterating over
    dirty = false,
    on_error = opts.on_error,
    error_entries = {},
    defaults = copy(opts.defaults or {}),
    root = copy(opts.defaults or {}),
  }, Store)
  for _, system in ipairs(opts.systems or {}) do self:add_system(system) end
  return self
end

--- The value at a dotted path ("player.hp", "units.3.x": parts of plain digits index arrays), or
--- `fallback` when any step is missing. The empty path is the root. Returns the stored
--- table itself, not a copy.
function Store:get(path, fallback)
  local node = self.root
  for _, part in ipairs(path_parts(path)) do
    if type(node) ~= "table" then return fallback end
    node = node[part]
    if node == nil then return fallback end
  end
  return node
end

-- A subscriber may unsubscribe itself or another, or subscribe a new one, while it is being
-- called. The list is not changed under the loop: a removal marks the entry dead (it is not
-- called again) and the dead are dropped when the outermost notify ends; one added now is
-- first called on the next change. No copy is made, so a `set` still allocates nothing.
local function notify(self, path, value)
  self.dirty = true
  local list = self.subscribers
  self.notifying = self.notifying + 1
  for index = 1, #list do
    local entry = list[index]
    if entry.live then
      local ok, err = pcall(entry.fn, path, value, self)
      if not ok then push_error(self, { subscriber = "subscriber", path = path, error = tostring(err) }) end
    end
  end
  self.notifying = self.notifying - 1
  if self.notifying == 0 and self.subscribers_dead then
    self.subscribers_dead = false
    local kept = {}
    for _, entry in ipairs(list) do if entry.live then kept[#kept + 1] = entry end end
    self.subscribers = kept
  end
end

--- Store a value at a dotted path, creating (or replacing with) tables along the way; a nil
--- value removes the key. The empty path replaces the root. Not checked against the schema
--- (that is `validate`). Notifies subscribers with (path, value, store). Returns true.
function Store:set(path, value)
  local parts = path_parts(path)
  if #parts == 0 then
    self.root = value
    notify(self, "", value)
    return true
  end
  local node = self.root
  for index = 1, #parts - 1 do
    local key = parts[index]
    if type(node[key]) ~= "table" then node[key] = {} end
    node = node[key]
  end
  node[parts[#parts]] = value
  notify(self, path, value)
  return true
end

--- Modify one value through a function and store the result.
function Store:modify(path, fn)
  local value = self:get(path)
  local next_value = fn(value, self)
  self:set(path, next_value)
  return next_value
end

--- True when the path leads to a non-nil value.
function Store:has(path)
  local marker = {}
  return self:get(path, marker) ~= marker
end

--- Replace the root with a copy of `defaults`, or without it a fresh copy of the defaults
--- given to `new` (kept as a copy taken at `new`, so neither the caller's table nor later
--- changes to the store alter them), and notify subscribers with path "". Returns self.
function Store:reset(defaults)
  if defaults == nil then defaults = self.defaults end
  self.root = copy(defaults)
  notify(self, "", self.root)
  return self
end

--- Call `fn(path, value, store)` after every `set`, `reset` and `restore` (the root ones
--- with path ""). A raising subscriber is recorded in `errors()`. Returns an unsubscribe
--- function.
function Store:subscribe(fn)
  local entry = { fn = fn, live = true }
  self.subscribers[#self.subscribers + 1] = entry
  return function()
    if not entry.live then return end
    entry.live = false
    if self.notifying > 0 then self.subscribers_dead = true return end
    for index = #self.subscribers, 1, -1 do
      if self.subscribers[index] == entry then table.remove(self.subscribers, index) break end
    end
  end
end

--- Check every schema rule: a type name ("number") or a function(value, store) -> false,
--- why. Returns ok, and a list of { path, error } for the rules that failed.
function Store:validate()
  local errors = {}
  for path, rule in pairs(self.schema) do
    local value = self:get(path)
    local ok, reason
    if type(rule) == "string" then
      ok = type(value) == rule
      reason = "expected " .. rule .. ", got " .. type(value)
    elseif type(rule) == "function" then
      local called, accepted, why = pcall(rule, value, self)
      ok = called and accepted ~= false
      reason = called and why or tostring(accepted)
    end
    if not ok then errors[#errors + 1] = { path = path, error = reason or "invalid" } end
  end
  return #errors == 0, errors
end

--- A deep copy of the root.
function Store:snapshot()
  return copy(self.root)
end

--- Replace the root with a deep copy of `snapshot` and notify subscribers with path "".
--- Returns true, or false and why when it is not a table.
function Store:restore(snapshot)
  if type(snapshot) ~= "table" then return false, "snapshot must be a table" end
  self.root = copy(snapshot)
  notify(self, "", self.root)
  return true
end

--- Run fn; restore the snapshot if it raises. Returns result, or nil and error.
function Store:transaction(fn)
  local before = self:snapshot()
  local ok, result = pcall(fn, self)
  if not ok then
    self:restore(before)
    return nil, result
  end
  return result
end

--- Add a system. `update(store, dt)` runs once per update. Systems run in ascending
--- `order` (10 before 20; default 0), and in the order they were added when it is equal.
function Store:add_system(spec)
  assert(type(spec) == "table" and type(spec.update) == "function", "Store:add_system needs update()")
  self.system_seq = self.system_seq + 1
  spec.seq = self.system_seq
  spec.enabled = spec.enabled ~= false
  self.systems_version = self.systems_version + 1
  self.systems[#self.systems + 1] = spec
  table.sort(self.systems, function(a, b)
    local ao, bo = a.order or 0, b.order or 0
    if ao ~= bo then return ao < bo end
    return a.seq < b.seq
  end)
  return spec
end

--- Remove a system by name (the last added, if several share it). Returns true if one was
--- removed.
function Store:remove_system(name)
  for index = #self.systems, 1, -1 do
    if self.systems[index].name == name then
      table.remove(self.systems, index)
      self.systems_version = self.systems_version + 1
      return true
    end
  end
  return false
end

--- Run every enabled system's `update(store, dt)` in order. A raising system is recorded in
--- `errors()` and passed to `opts.on_error`; the rest still run. When `store.profiler` is
--- set (a `modules.core.profile`), each system is timed under its name. A system added
--- during the update first runs on the next one; one removed during it does not run again.
--- Returns self.
function Store:update(dt)
  local profiler = self.profiler          -- a modules.core.profile, when the owner set one
  local order, version, present = {}, self.systems_version, nil
  for index, system in ipairs(self.systems) do order[index] = system end
  for _, system in ipairs(order) do
    if self.systems_version ~= version then
      version, present = self.systems_version, {}
      for _, live in ipairs(self.systems) do present[live] = true end
    end
    if system.enabled and (present == nil or present[system]) then
      local scope = profiler and (system.name or ("system#" .. system.seq))
      if scope then profiler:begin(scope) end
      local ok, err = pcall(system.update, self, dt or 0)
      if scope then profiler:finish(scope) end
      -- One bad system must not stop the others, and must not fail in silence either.
      if not ok then push_error(self, { system = system.name, error = tostring(err) }) end
    end
  end
  return self
end

--- Disable/enable a system by name.
function Store:set_system(name, enabled)
  for _, system in ipairs(self.systems) do
    if system.name == name then system.enabled = enabled ~= false return true end
  end
  return false
end

--- Errors raised by systems and subscribers: { { system|subscriber, error } }, the first 64.
function Store:errors() return self.error_entries end
function Store:clear_errors() self.error_entries = {} return self end

--- The store as data: { version, name, root (a deep copy) }.
function Store:to_table()
  return { version = self.version, name = self.name, root = self:snapshot() }
end

--- Load a table from `to_table`: takes its version and name (when present) and restores its
--- root. No migration is run. Returns true, or false and why.
function Store:from_table(data)
  if type(data) ~= "table" then return false, "not a store table" end
  self.version = data.version or self.version
  self.name = data.name or self.name
  return self:restore(data.root or {})
end

return Store
