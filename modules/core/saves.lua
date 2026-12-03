-- Saves: gather the program's state, write it without stalling the frame, and put it back.
--
-- A save has two halves with different needs. Taking the snapshot must happen on the main
-- thread at one consistent moment. Encoding it and writing the file is slow and needs
-- nothing from the program, so it happens on a worker.
--
--   local Saves = require("modules.core.saves")
--   local saves = Saves.new({ dir = Persist.save_path("saves"), version = 2, jobs = jobs,
--     migrations = { [1] = function(data) data.store.root.wave = 0; return data end } })
--
--   -- each part of the program that has state registers how to take it and how to put it back
--   saves:source("store", function() return program:to_table() end, function(data) return program:from_table(data) end)
--   saves:source("world", function() return world:snapshot() end, function(data) return world:restore(data) end)
--   saves:source("rng",   function() return rng:save() end,       function(data) return rng:restore(data) end)
--
--   local handle = saves:save("slot1", { label = "The crypt, floor 2" })   -- returns at once
--   local loading = saves:load("slot1")
--   saves:update()                                    -- every frame: collects finished work
--   if loading.done and not loading.ok then show(loading.error) end
--
--   for _, slot in ipairs(saves:list()) do print(slot.slot, slot.label, slot.saved_at) end
--
-- A handle has `done`, then `ok` or `error`. Loading restores sources in the order they
-- were registered, on the main thread, when the file has been read: if any source refuses
-- its data the load fails and says which, and the sources already restored are put back
-- to what they held before the load (each is `take()`n first, then given that back with
-- `put`). A source whose `take()` raises at load time has nothing to go back to; if it
-- was already restored when a later one refused, the error says so.
--
-- Saves from one `Saves` write one at a time: the slot index is read, changed and written
-- by each save, and two at once would lose one of the entries. A save started while
-- another is writing waits for it (`busy()` is true meanwhile).
--
-- The slot name "index" (in any case) is reserved: it is the slot list's own file.
--
-- Files are `persist` envelopes: atomic writes, a `.bak` of the previous save, versions
-- and migrations. An index file beside them lists the slots, so listing needs no directory
-- scan.
--
-- Boundaries: an adapter over `persist` and `jobs`. It knows nothing about what a source
-- holds; every source must give plain, JSON-safe data. Without `jobs` (or with a
-- `Jobs.new({ threads = false })`) everything runs inline and the API is the same, which
-- is how a suite uses it.
local Saves = {}
Saves.__index = Saves

local function persist() return require("modules.core.persist") end

--- The worker's half of a save. args = { path, index_path, version, data, entry }.
function Saves.write_job(args)
  local Persist = persist()
  local ok, why = Persist.write(args.path, args.data, { version = args.version })
  if not ok then return { ok = false, error = tostring(why or "could not write " .. args.path) } end
  local index = Persist.read(args.index_path, { version = 1 }) or { slots = {} }
  if type(index.slots) ~= "table" then index.slots = {} end
  index.slots[args.entry.slot] = args.entry
  local indexed, index_why = Persist.write(args.index_path, index, { version = 1, backup = false })
  if not indexed then return { ok = false, error = tostring(index_why or "could not write the slot index") } end
  return { ok = true }
end

--- The worker's half of a load. args = { path, version }. Returns the data as saved and
--- the version it was saved with; migrating it is the main thread's job (functions cannot
--- cross to a worker).
function Saves.read_job(args)
  local data, info = persist().read(args.path, { version = args.version, on_old = "accept" })
  if data == nil then return { ok = false, error = tostring(info) } end
  return { ok = true, data = data, version = info.version, source = info.source }
end

--- opts.dir (required: a directory outside the project, normally inside the save
--- directory), opts.version (default 1), opts.migrations = { [from] = function(data) ->
--- data } (each takes data one version up), opts.jobs (a `modules.core.jobs`; optional),
--- opts.clock = function() -> string (the timestamp put in the index; default os.date)
function Saves.new(opts)
  assert(type(opts) == "table" and type(opts.dir) == "string", "Saves.new needs opts.dir")
  require("modules.core.fileio").ensure_dir(opts.dir)
  return setmetatable({
    dir = opts.dir:gsub("[/\\]$", ""), version = opts.version or 1, migrations = opts.migrations or {},
    jobs = opts.jobs, sources = {}, pending = {},
    stamp = opts.clock or function() return os.date("!%Y-%m-%dT%H:%M:%SZ") end,
  }, Saves)
end

--- Register a part of the program. `take()` returns plain data; `put(data)` restores it and
--- returns false (and optionally why) to refuse. Sources are restored in this order.
function Saves:source(name, take, put)
  assert(type(name) == "string" and type(take) == "function" and type(put) == "function",
    "Saves:source needs a name, a take() and a put(data)")
  for _, source in ipairs(self.sources) do assert(source.name ~= name, "duplicate save source: " .. name) end
  self.sources[#self.sources + 1] = { name = name, take = take, put = put }
  return self
end

local BAD_SLOT = "a slot name is letters, digits, _ and -"

--- nil when `slot` can name a save, else why not.
local function slot_problem(slot)
  if type(slot) ~= "string" or slot:match("^[%w_%-]+$") == nil then return BAD_SLOT end
  -- `<dir>/index.json` is the slot list. A slot called "index" would overwrite it with a
  -- save (and on a case-insensitive disk, so would "Index").
  if slot:lower() == "index" then return "the slot name \"" .. slot .. "\" is reserved for the slot index" end
  return nil
end

local function slot_ok(slot) return slot_problem(slot) == nil end

--- Where a slot's file is; and where the list of slots is.
function Saves:path(slot) return self.dir .. "/" .. slot .. ".json" end
function Saves:index_path() return self.dir .. "/index.json" end

local function result_of(job)
  return job.ok and job.result or { ok = false, error = job.error }
end

--- Start a pending piece of work on the jobs. True when it settled at once.
local function start(self, pending)
  pending.job = self.jobs:run("modules.core.saves", pending.fn, pending.args)
  if pending.job.done then pending.settle(result_of(pending.job)) return true end
  return false
end

local function run(self, fn, args, on_done)
  local handle = { done = false, ok = false }
  local function settle(reply)
    handle.done = true
    if reply.ok then
      local ok, why = true, nil
      if on_done then ok, why = on_done(reply) end
      handle.ok = ok ~= false
      if not handle.ok then handle.error = tostring(why or "failed") end
    else
      handle.error = reply.error
    end
  end
  if self.jobs then
    local pending = { fn = fn, args = args, settle = settle, write = fn == "write_job" }
    local writing = false
    for _, other in ipairs(self.pending) do if other.write then writing = true end end
    if pending.write and writing then
      self.pending[#self.pending + 1] = pending      -- waits for the write in flight (see the header)
    elseif not start(self, pending) then
      self.pending[#self.pending + 1] = pending
    end
  else
    -- Inline, a raising job must fail the handle as a worker's would, not the caller.
    local ok, reply = pcall(Saves[fn], args)
    settle(ok and reply or { ok = false, error = tostring(reply) })
  end
  return handle
end

--- Save every source into a slot. The snapshot is taken now; the write happens on a
--- worker. opts.label and opts.meta (plain data) go in the slot index.
--- Returns a handle, already failed when a source raised or the slot name is bad.
function Saves:save(slot, opts)
  opts = opts or {}
  local problem = slot_problem(slot)
  if problem then return { done = true, ok = false, error = problem } end
  local data = {}
  for _, source in ipairs(self.sources) do
    local ok, part = pcall(source.take)
    if not ok then return { done = true, ok = false, error = "source " .. source.name .. " failed: " .. tostring(part) } end
    data[source.name] = part
  end
  local entry = { slot = slot, label = opts.label or slot, saved_at = self.stamp(), version = self.version, meta = opts.meta }
  return run(self, "write_job", { path = self:path(slot), index_path = self:index_path(),
    version = self.version, data = data, entry = entry })
end

local function migrate(self, data, version)
  while version < self.version do
    local step = self.migrations[version]
    if not step then return nil, "no migration from save version " .. version end
    local ok, migrated = pcall(step, data)
    if not ok or migrated == nil then return nil, "migration from version " .. version .. " failed: " .. tostring(migrated) end
    data, version = migrated, version + 1
  end
  return data
end

--- Load a slot: read on a worker, then migrate and restore on the main thread.
function Saves:load(slot)
  local problem = slot_problem(slot)
  if problem then return { done = true, ok = false, error = problem } end
  return run(self, "read_job", { path = self:path(slot), version = self.version }, function(reply)
    local data, why = migrate(self, reply.data, reply.version or self.version)
    if not data then return false, why end
    for _, source in ipairs(self.sources) do
      if data[source.name] == nil then return false, "the save has no data for " .. source.name end
    end
    -- What each source holds now, to put back if a later source refuses (see the header).
    local before = {}
    for index, source in ipairs(self.sources) do
      local ok, part = pcall(source.take)
      before[index] = { ok = ok, data = part }
    end
    local function roll_back(applied)
      local lost = {}
      for index = applied, 1, -1 do
        local source, previous = self.sources[index], before[index]
        local ok, accepted = false, false
        if previous.ok then ok, accepted = pcall(source.put, previous.data) end
        if not ok or accepted == false then lost[#lost + 1] = source.name end
      end
      if #lost == 0 then return "" end
      return "; could not put back " .. table.concat(lost, ", ")
    end
    for index, source in ipairs(self.sources) do
      local ok, accepted, reason = pcall(source.put, data[source.name])
      if not ok then return false, "source " .. source.name .. " failed: " .. tostring(accepted) .. roll_back(index - 1) end
      if accepted == false then
        return false, "source " .. source.name .. " refused the save: " .. tostring(reason or "no reason given") .. roll_back(index - 1)
      end
    end
    return true
  end)
end

--- Collect finished saves and loads. Call once per frame. Returns how many are still open.
function Saves:update()
  if self.jobs then self.jobs:update() end
  local open, writing = {}, false
  for _, pending in ipairs(self.pending) do
    local job = pending.job
    if job and job.done then
      pending.settle(result_of(job))
    else
      open[#open + 1] = pending
      if job and pending.write then writing = true end
    end
  end
  -- The write in flight has finished: start the next waiting one (several, if each settles at once).
  local index = 1
  while not writing and index <= #open do
    local pending = open[index]
    if not pending.job then
      if start(self, pending) then table.remove(open, index) else writing = true; index = index + 1 end
    else
      index = index + 1
    end
  end
  self.pending = open
  return #open
end

--- True while a save or a load is still under way in the background.
function Saves:busy() return #self.pending > 0 end

--- The slots, newest first: { { slot, label, saved_at, version, meta } }.
function Saves:list()
  local index = persist().read(self:index_path(), { version = 1 }) or { slots = {} }
  local out = {}
  for _, entry in pairs(index.slots or {}) do out[#out + 1] = entry end
  table.sort(out, function(a, b)
    if a.saved_at ~= b.saved_at then return tostring(a.saved_at) > tostring(b.saved_at) end
    return a.slot < b.slot
  end)
  return out
end

--- Is there a save in this slot?
function Saves:exists(slot)
  return slot_ok(slot) and persist().exists(self:path(slot))
end

--- Delete a slot and its backup. Small and rare, so it is done at once.
function Saves:delete(slot)
  local problem = slot_problem(slot)
  if problem then return false, problem end
  local Persist = persist()
  Persist.remove(self:path(slot))
  local index = Persist.read(self:index_path(), { version = 1 })
  if index and index.slots and index.slots[slot] then
    index.slots[slot] = nil
    Persist.write(self:index_path(), index, { version = 1, backup = false })
  end
  return true
end

return Saves
