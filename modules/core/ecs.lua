-- A small, portable entity/component store.
--
-- It is optional. Not every program wants ECS, and a program can use it for one domain (units,
-- projectiles, particles) while keeping plain tables elsewhere. The point is stable IDs,
-- data components, explicit queries and an explicit system order.
--
--   local ECS = require("modules.core.ecs")
--   local world = ECS.new({ events = bus })
--   world:define("position", { default = { x = 0, y = 0 } })
--   world:define("velocity", { default = { x = 0, y = 0 } })
--   local id = world:spawn({ position = { x = 10, y = 20 }, velocity = { x = 1, y = 0 } })
--
--   world:add_system({
--     name = "movement", order = 10,
--     requires = { "position", "velocity" },
--     each = function(entity, position, velocity, dt)
--       position.x = position.x + velocity.x * dt
--       position.y = position.y + velocity.y * dt
--     end,
--   })
--   world:update(dt)
--
--   for id, position, velocity in world:query({ "position", "velocity" }) do ... end
--
-- Entities are integer IDs and are never reused. Components are plain data; IDs are
-- stable across snapshots. Systems run in ascending `order` (10 before 20), then in the
-- order they were added. A system error is caught and recorded; it does not stop the rest.
--
-- What is promised, so a replay and a restored save behave the same:
--   * every query visits entities in ascending ID order, whatever was spawned, despawned
--     or restored before it;
--   * a query works on the set that matched when it started: an entity spawned during the
--     loop is not visited by it, and one that stops matching (despawned, component
--     removed) before its turn is skipped. Spawning and despawning inside a loop is safe;
--   * a snapshot is JSON-safe (arrays and string keys only), so it survives `persist`.
--
-- Boundaries: pure Lua, no love.*. Components hold numbers, strings, booleans and plain
-- tables: no functions, userdata, images or references to other entities (store the ID).
-- Component names and systems belong to the program module; what a kind of entity *is*
-- belongs in content data, and a spawn copies it in.
local ECS = {}
ECS.__index = ECS

local unpack = table.unpack or unpack

local ERROR_CAPACITY = 64

local function copy(value, seen)
  if type(value) ~= "table" then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end
  local out = {}
  seen[value] = out
  for key, item in pairs(value) do out[key] = copy(item, seen) end
  return out
end

local function now()
  return os.clock()
end

-- -- an id-keyed column that iterates in ascending id order -----------------------
--
-- `values[id]` is the data. `ids` is the same keys as a sorted array, which is what makes
-- iteration order a property of the world instead of a hash table's history. A removal only
-- clears the value; its slot in `ids` is reclaimed later, in one pass, so despawning a
-- thousand bullets is not a thousand array shifts.

local function column()
  return { values = {}, ids = {}, listed = {}, count = 0, stale = 0 }
end

local function column_compact(col)
  local ids, values, listed = col.ids, col.values, col.listed
  local kept = 0
  for index = 1, #ids do
    local id = ids[index]
    if values[id] ~= nil then
      kept = kept + 1
      ids[kept] = id
    else
      listed[id] = nil
    end
  end
  for index = #ids, kept + 1, -1 do ids[index] = nil end
  col.stale = 0
end

local function column_put(col, id, value)
  if col.values[id] == nil then col.count = col.count + 1 end
  col.values[id] = value
  if col.listed[id] then
    return
  end
  col.listed[id] = true
  local ids = col.ids
  local n = #ids
  if n == 0 or ids[n] < id then
    ids[n + 1] = id
    return
  end
  -- An older entity gained this component: find its place by binary search.
  local low, high = 1, n
  while low < high do
    local mid = math.floor((low + high) / 2)
    if ids[mid] < id then low = mid + 1 else high = mid end
  end
  table.insert(ids, low, id)
end

local function column_take(col, id)
  local value = col.values[id]
  if value == nil then return nil end
  col.values[id] = nil
  col.count = col.count - 1
  col.stale = col.stale + 1
  if col.stale > 64 and col.stale > col.count then column_compact(col) end
  return value
end

--- opts.name, opts.events (an events bus), opts.on_error, opts.clock
function ECS.new(opts)
  opts = opts or {}
  return setmetatable({
    name = opts.name or "world",
    events = opts.events,
    on_error = opts.on_error,
    clock = opts.clock or now,
    next_id = 0,
    alive_ids = column(),
    stores = {},
    definitions = {},
    tags = {},
    systems = {},
    system_seq = 0,
    systems_version = 0,   -- bumped by add/remove_system, so update notices a change mid-loop
    errors = {},
  }, ECS)
end

--- Define a component's default and optional validator.
--- spec.default (table or function), spec.validate(value) -> true|false, reason
function ECS:define(name, spec)
  assert(type(name) == "string" and name ~= "", "ECS:define needs a name")
  self.definitions[name] = spec or {}
  self.stores[name] = self.stores[name] or column()
  return self
end

--- The names of every defined component (including any a `restore` brought in), sorted.
function ECS:component_names()
  local names = {}
  for name in pairs(self.stores) do names[#names + 1] = name end
  table.sort(names)
  return names
end

local function default_value(self, name)
  local spec = self.definitions[name]
  if not spec or spec.default == nil then return {} end
  if type(spec.default) == "function" then return spec.default() end
  return copy(spec.default)
end

local function valid(self, name, value)
  local spec = self.definitions[name]
  if not spec or not spec.validate then return true end
  local ok, accepted, reason = pcall(spec.validate, value, name, self)
  if not ok then return false, tostring(accepted) end
  return accepted ~= false, reason
end

--- Create an entity. `components` is a map name -> value. Returns the ID, or nil and why
--- (an undefined component, or a value its validator refused); nothing is left behind.
function ECS:spawn(components)
  self.next_id = self.next_id + 1
  local id = self.next_id
  column_put(self.alive_ids, id, true)
  for name, value in pairs(components or {}) do
    local ok, err = self:add(id, name, value)
    if not ok then
      self:despawn(id)
      return nil, err
    end
  end
  if self.events then self.events:emit("entity_spawned", { id = id, world = self.name }) end
  return id
end

--- True while `id` is a live entity.
function ECS:alive(id)
  return self.alive_ids.values[id] == true
end

--- How many entities are alive.
function ECS:entity_count()
  return self.alive_ids.count
end

--- Every live entity ID, ascending.
function ECS:entities()
  local out = {}
  local values = self.alive_ids.values
  for _, id in ipairs(self.alive_ids.ids) do
    if values[id] then out[#out + 1] = id end
  end
  return out
end

--- True when entity `id` has component `name`.
function ECS:has(id, name)
  local store = self.stores[name]
  return store ~= nil and store.values[id] ~= nil
end

--- The component's value (the stored table itself, not a copy), or nil.
function ECS:get(id, name)
  local store = self.stores[name]
  if not store then return nil end
  return store.values[id]
end

--- Add a component. Returns true, or false and why. Adding an existing component fails.
function ECS:add(id, name, value)
  assert(self:alive(id), "ECS:add: no entity " .. tostring(id))
  local store = self.stores[name]
  if not store then return false, "undefined component: " .. tostring(name) end
  if store.values[id] ~= nil then return false, "component already present: " .. tostring(name) end
  if value == nil then value = default_value(self, name) end
  local ok, why = valid(self, name, value)
  if not ok then return false, why or ("invalid " .. tostring(name)) end
  column_put(store, id, value)
  if self.events then self.events:emit("component_added", { id = id, name = name, value = value }) end
  return true
end

--- Replace a component (adding it when absent).
function ECS:set(id, name, value)
  assert(self:alive(id), "ECS:set: no entity " .. tostring(id))
  local store = self.stores[name]
  if not store then return false, "undefined component: " .. tostring(name) end
  if value == nil then return false, "ECS:set needs a value; use remove() to take a component away" end
  local ok, why = valid(self, name, value)
  if not ok then return false, why or ("invalid " .. tostring(name)) end
  column_put(store, id, value)
  if self.events then self.events:emit("component_set", { id = id, name = name, value = value }) end
  return true
end

--- Merge fields into an existing table component (or add one from the patch). The merged
--- value goes through the component's validator first, as `set` does; refused, the
--- component is left as it was. The stored table is updated in place and
--- `component_set` is emitted, as for `set`. Returns true, or false and why.
function ECS:patch(id, name, patch)
  local value = self:get(id, name)
  if value == nil then return self:add(id, name, patch) end
  if type(value) ~= "table" then return false, "cannot patch a non-table component: " .. tostring(name) end
  if self.definitions[name] and self.definitions[name].validate then
    local merged = {}
    for key, item in pairs(value) do merged[key] = item end
    for key, item in pairs(patch or {}) do merged[key] = item end
    local ok, why = valid(self, name, merged)
    if not ok then return false, why or ("invalid " .. tostring(name)) end
  end
  for key, item in pairs(patch or {}) do value[key] = item end
  if self.events then self.events:emit("component_set", { id = id, name = name, value = value }) end
  return true
end

--- Take a component off an entity and emit `component_removed`. Returns the removed value,
--- or nil when there was none.
function ECS:remove(id, name)
  local store = self.stores[name]
  if not store then return nil end
  local value = column_take(store, id)
  if value == nil then return nil end
  if self.events then self.events:emit("component_removed", { id = id, name = name }) end
  return value
end

--- Remove an entity, its components and its tags; emit `entity_despawned`. Returns false if
--- it was not alive.
function ECS:despawn(id)
  if not self:alive(id) then return false end
  for _, store in pairs(self.stores) do column_take(store, id) end
  for _, set in pairs(self.tags) do set[id] = nil end
  column_take(self.alive_ids, id)
  if self.events then self.events:emit("entity_despawned", { id = id, world = self.name }) end
  return true
end

--- Remove every entity. IDs keep counting up (never reused); definitions and systems stay.
function ECS:clear_entities()
  self.alive_ids = column()
  for name in pairs(self.stores) do self.stores[name] = column() end
  self.tags = {}
  return self
end

-- -- tags -----------------------------------------------------------------

--- Mark a live entity with tag `name` (a set, no value). Returns the world.
function ECS:tag(id, name)
  assert(self:alive(id), "ECS:tag: no entity " .. tostring(id))
  self.tags[name] = self.tags[name] or {}
  self.tags[name][id] = true
  return self
end

--- Clear tag `name` from an entity. Returns the world.
function ECS:untag(id, name)
  if self.tags[name] then self.tags[name][id] = nil end
  return self
end

--- True when the entity carries tag `name`.
function ECS:has_tag(id, name)
  return self.tags[name] ~= nil and self.tags[name][id] == true
end

--- The entity's tag names, sorted.
function ECS:tags_of(id)
  local out = {}
  for name, set in pairs(self.tags) do if set[id] then out[#out + 1] = name end end
  table.sort(out)
  return out
end

-- -- queries --------------------------------------------------------------

--- The IDs that match right now, ascending, written into `out`. Returns out, count and
--- the value tables of the required components (in the order asked for).
local function matching(self, names, opts, out)
  local columns = {}
  local smallest = nil
  for index, name in ipairs(names) do
    local store = self.stores[name]
    if not store then return out, 0, columns end        -- an undefined component matches nothing
    columns[index] = store.values
    if not smallest or store.count < smallest.count then smallest = store end
  end
  smallest = smallest or self.alive_ids
  local excluded
  if opts and opts.without then
    excluded = {}
    for _, name in ipairs(opts.without) do
      local store = self.stores[name]
      if store then excluded[#excluded + 1] = store.values end
    end
  end
  local tagged = nil
  if opts and opts.tag then
    tagged = self.tags[opts.tag]
    if not tagged then return out, 0, columns end
  end
  local count = 0
  local ids, present = smallest.ids, smallest.values
  local required = #columns
  for index = 1, #ids do
    local id = ids[index]
    local ok = present[id] ~= nil
    if ok then
      for c = 1, required do
        if columns[c][id] == nil then ok = false break end
      end
    end
    if ok and excluded then
      for c = 1, #excluded do
        if excluded[c][id] ~= nil then ok = false break end
      end
    end
    if ok and tagged and not tagged[id] then ok = false end
    if ok then
      count = count + 1
      out[count] = id
    end
  end
  return out, count, columns
end

local function names_of(first, ...)
  if type(first) == "table" then return first, (...) end
  return { first, ... }, nil
end

--- Generic-for iterator over entities that have every component in `names`:
---   for id, position, velocity in world:query({ "position", "velocity" }) do ... end
--- opts.without = { "dead" }, opts.tag = "enemy". Ascending ID order.
function ECS:query(...)
  local names, opts = names_of(...)
  local ids, count, columns = matching(self, names, opts, {})
  local required = #columns
  local at = 0
  return function()
    while at < count do
      at = at + 1
      local id = ids[at]
      -- The loop body may have despawned it or removed a component since the match.
      if required == 1 then
        local a = columns[1][id]
        if a ~= nil then return id, a end
      elseif required == 2 then
        local a, b = columns[1][id], columns[2][id]
        if a ~= nil and b ~= nil then return id, a, b end
      elseif required == 3 then
        local a, b, c = columns[1][id], columns[2][id], columns[3][id]
        if a ~= nil and b ~= nil and c ~= nil then return id, a, b, c end
      elseif required == 0 then
        if self:alive(id) then return id end
      else
        local values, ok = { id }, true
        for index = 1, required do
          local value = columns[index][id]
          if value == nil then ok = false break end
          values[index + 1] = value
        end
        if ok then return unpack(values, 1, required + 1) end
      end
    end
    return nil
  end
end

--- Call `fn(id, components..., extra)` for every match, with no table built per entity.
local function visit(self, names, opts, fn, extra)
  local ids, count, columns = matching(self, names, opts, {})
  local required = #columns
  if required == 1 then
    local ca = columns[1]
    for index = 1, count do
      local id = ids[index]
      local a = ca[id]
      if a ~= nil then fn(id, a, extra) end
    end
  elseif required == 2 then
    local ca, cb = columns[1], columns[2]
    for index = 1, count do
      local id = ids[index]
      local a, b = ca[id], cb[id]
      if a ~= nil and b ~= nil then fn(id, a, b, extra) end
    end
  elseif required == 3 then
    local ca, cb, cc = columns[1], columns[2], columns[3]
    for index = 1, count do
      local id = ids[index]
      local a, b, c = ca[id], cb[id], cc[id]
      if a ~= nil and b ~= nil and c ~= nil then fn(id, a, b, c, extra) end
    end
  elseif required == 4 then
    local ca, cb, cc, cd = columns[1], columns[2], columns[3], columns[4]
    for index = 1, count do
      local id = ids[index]
      local a, b, c, d = ca[id], cb[id], cc[id], cd[id]
      if a ~= nil and b ~= nil and c ~= nil and d ~= nil then fn(id, a, b, c, d, extra) end
    end
  else
    for index = 1, count do
      local id = ids[index]
      local values, ok = { id }, true
      for c = 1, required do
        local value = columns[c][id]
        if value == nil then ok = false break end
        values[c + 1] = value
      end
      if required == 0 then ok = self:alive(id) end
      if ok then
        values[required + 2] = extra
        fn(unpack(values, 1, required + 2))
      end
    end
  end
end

--- world:each({ "position" }, function(id, position) ... end, opts)
function ECS:each(names, fn, opts)
  visit(self, names, opts, fn, nil)
  return self
end

--- How many entities match `names` (with opts.without, opts.tag, as for `query`).
function ECS:count_with(names, opts)
  local _, count = matching(self, names, opts, {})
  return count
end

--- The lowest matching ID, or nil.
function ECS:first(names, opts)
  local ids, count = matching(self, names, opts, {})
  if count == 0 then return nil end
  return ids[1]
end

--- Every matching ID, ascending: a list to hand to another module, a test or an agent.
function ECS:ids(names, opts)
  local ids, count = matching(self, names, opts, {})
  for index = #ids, count + 1, -1 do ids[index] = nil end
  return ids
end

-- -- systems --------------------------------------------------------------

--- Add a system. Either:
---   spec.each = function(entity, ...components, dt) end   per matching entity
---   spec.update = function(world, dt) end                 once
--- spec.requires, spec.without, spec.tag, spec.enabled
--- spec.order: systems run in ascending order (10 before 20; default 0), then as added.
function ECS:add_system(spec)
  assert(type(spec) == "table", "ECS:add_system needs a table")
  assert(type(spec.each) == "function" or type(spec.update) == "function",
    "system " .. tostring(spec.name) .. " needs each() or update()")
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
function ECS:remove_system(name)
  for index = #self.systems, 1, -1 do
    if self.systems[index].name == name then
      table.remove(self.systems, index)
      self.systems_version = self.systems_version + 1
      return true
    end
  end
  return false
end

--- System names in the order they run: the update order, as data.
function ECS:system_order()
  local out = {}
  for index, system in ipairs(self.systems) do out[index] = system.name or ("#" .. system.seq) end
  return out
end

--- Run every enabled system once, in order. An `each` system visits its matches with `dt`
--- as the last argument. A system that raises is recorded in `world.errors` (up to 64
--- entries) and passed to `opts.on_error`; the rest still run. When `world.profiler` is set
--- (a `modules.core.profile`), each system is timed under its name. A system added during
--- the update first runs on the next one; one removed during it does not run again.
--- Returns the world.
function ECS:update(dt)
  dt = dt or 0
  local profiler = self.profiler          -- a modules.core.profile, when the owner set one
  -- Iterate a copy: add_system re-sorts the list and remove_system shifts it, and a system
  -- may do either. A change is noticed through the version, and only then is the live set built.
  local order, version, present = {}, self.systems_version, nil
  for index, system in ipairs(self.systems) do order[index] = system end
  for _, system in ipairs(order) do
    if self.systems_version ~= version then
      version, present = self.systems_version, {}
      for _, live in ipairs(self.systems) do present[live] = true end
    end
    if system.enabled and (present == nil or present[system]) then
      local ok, err
      local scope = profiler and (system.name or ("system#" .. system.seq))
      if scope then profiler:begin(scope) end
      if system.each then
        ok, err = pcall(visit, self, system.requires or {}, system, system.each, dt)
      else
        ok, err = pcall(system.update, self, dt)
      end
      if scope then profiler:finish(scope) end
      if not ok then
        local entry = { system = system.name, error = tostring(err) }
        if #self.errors < ERROR_CAPACITY then self.errors[#self.errors + 1] = entry end
        if self.on_error then pcall(self.on_error, entry) end
      end
    end
  end
  return self
end

--- Disable/enable a system by name.
function ECS:set_system(name, enabled)
  for _, system in ipairs(self.systems) do
    if system.name == name then system.enabled = enabled ~= false return true end
  end
  return false
end

-- -- snapshots ------------------------------------------------------------

local function live_ids(col)
  local out = {}
  for _, id in ipairs(col.ids) do
    if col.values[id] ~= nil then out[#out + 1] = id end
  end
  return out
end

--- The world as data. Arrays and string keys only, so it survives JSON:
--- { version, next_id, entities = { id... }, components = { name = { ids, values } }, tags = { name = { id... } } }
function ECS:snapshot()
  local components = {}
  for name, store in pairs(self.stores) do
    local ids = live_ids(store)
    local values = {}
    for index, id in ipairs(ids) do values[index] = copy(store.values[id]) end
    components[name] = { ids = ids, values = values }
  end
  local tags = {}
  for name, set in pairs(self.tags) do
    local ids = {}
    for id in pairs(set) do ids[#ids + 1] = id end
    table.sort(ids)
    tags[name] = ids
  end
  return {
    version = 2,
    next_id = self.next_id,
    entities = live_ids(self.alive_ids),
    components = components,
    tags = tags,
  }
end

--- Replace every entity, component and tag with the snapshot's. Definitions and systems
--- stay. Returns true, or false and why.
function ECS:restore(snapshot)
  if type(snapshot) ~= "table" or type(snapshot.entities) ~= "table" then return false, "not a snapshot" end
  self.next_id = tonumber(snapshot.next_id) or 0
  self.alive_ids = column()
  for name in pairs(self.stores) do self.stores[name] = column() end
  self.tags = {}
  local ids = {}
  for _, id in ipairs(snapshot.entities) do ids[#ids + 1] = tonumber(id) end
  table.sort(ids)
  for _, id in ipairs(ids) do
    column_put(self.alive_ids, id, true)
    if id > self.next_id then self.next_id = id end
  end
  for name, data in pairs(snapshot.components or {}) do
    local store = column()
    self.stores[name] = store
    self.definitions[name] = self.definitions[name] or {}
    local order = {}
    for index, id in ipairs(data.ids or {}) do order[index] = { tonumber(id), data.values[index] } end
    table.sort(order, function(a, b) return a[1] < b[1] end)
    for _, pair in ipairs(order) do
      if self.alive_ids.values[pair[1]] then column_put(store, pair[1], copy(pair[2])) end
    end
  end
  for name, tagged in pairs(snapshot.tags or {}) do
    local set = {}
    for _, id in ipairs(tagged) do
      id = tonumber(id)
      if self.alive_ids.values[id] then set[id] = true end
    end
    self.tags[name] = set
  end
  return true
end

--- Empty `world.errors`. Returns the world.
function ECS:clear_errors() self.errors = {} return self end

return ECS
