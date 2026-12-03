-- modules/addons/slot.lua -- one place on a host where an add-on runs, and the switch: load, start, stop and
-- replace add-ons while the process keeps running. A failing add-on is stopped and reported; the host keeps
-- running and the slot goes back to what it showed before.
--
--   local slot = Slot.new({
--     load = loader,                                   -- a Loader (`loader.lua`) or function(name) -> source
--     context = function(info) return { ui = ui, emit = emit } end,   -- what the add-on's new(ctx) gets
--     methods = { "draw" },                            -- what an object must have (optional)
--     on_fault = function(failure, slot) report(failure) end,
--   })
--   slot:switch("room1", { room = "room1" })       -> true | false, failure   (the current one stays on failure)
--   slot:reload()                                      the same add-on, fresh from disk, with a state handoff
--   slot:stop()                                        nothing in the slot: the host shows its own
--   slot:update(dt); slot:draw(w, h); slot:input(event); slot:status()     contained calls
--   slot:current() -> { name, version, params, since } | nil;  slot:ctx();  slot:faults();  slot:snapshot()
--
-- AN ADD-ON is a Lua file returning a table with `new(ctx) -> object` (and anything else it likes: `title`).
-- The object's lifecycle, every method optional except those in `methods`:
--
--   new(ctx)           load: build the object. ctx is the host's context plus `params`, `addon` ({ name,
--                      version, manifest }), and, when it replaces itself (a newer version, a reload),
--                      `handoff` (what the old object's snapshot() returned) and `handoff_from` (its version)
--   object:enter()     it is now the one in front
--   object:update(dt) / object:draw(...) / object:input(event) / object:status() -> table
--   object:snapshot()  plain data (tables, text, numbers, booleans) handed to its next version
--   object:leave()     it is no longer in front
--   object:unload()    release what it holds; the last call it gets (`release` is accepted as the same)
--
-- THE SWITCH is ordered so the screen is never empty by accident: the new add-on is loaded and built while the
-- old one is still in front; only then is the old one left, the new one entered, and the old one unloaded. A
-- new add-on that fails to load, build or enter is unloaded, the old one is entered again, and the switch
-- returns false and the failure.
--
-- CONTAINMENT. Every call into an add-on runs through a `modules.core.guard`: an error comes back as a failure
-- (`{ name, version, phase, message, traceback, file, line, hang, time, fallback }`), and a call that runs
-- past `hang.load` (5 s; loading and building) or `hang.frame` (2 s; every other call) is interrupted where
-- LuaJIT runs a hook (the loader keeps add-on code out of the JIT for this). When the add-on in front fails,
-- it is unloaded and the slot falls back to what it showed before: the add-on that was in front before it,
-- built again from the code it ran then, from the snapshot it left; or nothing, when there was none or that
-- fails too. Then `on_fault(failure, slot)` is called. The failure is also kept (`faults()`, the last 20).
-- A host that draws in the add-on's call should reset its graphics state (transform, canvas, scissor) after
-- a failed draw. Inside a development run the dev layer's own guard is already running: its hang check
-- (`hang_seconds`) is the one that interrupts, and the slot still catches the error.
--
-- A hang the hook cannot see (a compiled loop, a C call) is outside what one Lua state can stop: that is the
-- kiosk supervisor's heartbeat (`tools/kiosk-run.sh`), which restarts the process.
--
-- Adapter: it runs foreign code under a debug hook. Time comes from `opts.clock` or the guard's clock.
local Guard = require("modules.core.guard")

local Slot = {}
Slot.__index = Slot

local unpack = table.unpack or unpack

Slot.HANG = { load = 5, frame = 2 }
Slot.KEEP_FAULTS = 20
Slot.HANDOFF_DEPTH = 16

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- opts.load       a Loader, or function(name) -> source | nil, reason. A source is
---                 `{ name, version, manifest, chunk = function -> module }` or `{ name, version, module = table }`
--- opts.context    function(info) -> table: the host's part of ctx (info: name, version, manifest, params)
--- opts.methods    names every object must have (e.g. { "draw" })
--- opts.hang       { load = seconds, frame = seconds }, or false: no hang check
--- opts.on_fault   function(failure, slot), after the fallback
--- opts.clock      seconds clock (for `since` and failure times)
--- opts.guard      the guard module (a spec passes one with its own debug library)
--- opts.debug      passed to the guards (a spec's sethook/gethook)
function Slot.new(opts)
  opts = opts or {}
  local load = opts.load
  assert(type(load) == "function" or (type(load) == "table" and load.load),
    "Slot.new: opts.load must be a Loader or function(name) -> source")
  local GuardModule = opts.guard or Guard
  local hang = opts.hang
  if hang == nil then hang = Slot.HANG end
  local clock = opts.clock or default_clock
  local function guard(seconds)
    return GuardModule.new({ hang_seconds = hang and (seconds or false) or false, clock = clock,
                             debug = opts.debug })
  end
  return setmetatable({
    loader = load,
    context = opts.context,
    methods = opts.methods or {},
    on_fault = opts.on_fault,
    clock = clock,
    load_guard = guard(hang and hang.load or Slot.HANG.load),
    frame_guard = guard(hang and hang.frame or Slot.HANG.frame),
    front = nil,       -- { name, version, manifest, module, object, params, since }
    previous = nil,    -- { name, version, manifest, module, params, handoff }: what to fall back to
    fault_list = {},
    switches = 0,
  }, Slot)
end

-- Plain data only, bounded: what may cross from one version to the next.
local function plain(value, depth, seen)
  local kind = type(value)
  if kind == "string" or kind == "number" or kind == "boolean" or kind == "nil" then return value end
  if kind ~= "table" then error("a snapshot may hold only tables, text, numbers and booleans (found a " .. kind .. ")", 0) end
  if depth > Slot.HANDOFF_DEPTH then error("a snapshot is nested deeper than " .. Slot.HANDOFF_DEPTH, 0) end
  if seen[value] then error("a snapshot may not refer to itself", 0) end
  seen[value] = true
  local out = {}
  for k, v in pairs(value) do
    if type(k) ~= "string" and type(k) ~= "number" then error("a snapshot's keys must be text or numbers", 0) end
    out[k] = plain(v, depth + 1, seen)
  end
  seen[value] = nil
  return out
end

--- Keep a failure (the last KEEP_FAULTS) and stamp its time. Returns it.
function Slot:record(failure)
  failure.time = self.clock()
  local list = self.fault_list
  list[#list + 1] = failure
  while #list > Slot.KEEP_FAULTS do table.remove(list, 1) end
  return failure
end

-- Call a method of `entry.object` (if it has it) through `guard`. Returns ok, failure-or-result.
local function call(self, guard, entry, phase, method, ...)
  local fn = entry.object and entry.object[method]
  if method == "unload" and fn == nil and entry.object then fn = entry.object.release end
  if type(fn) ~= "function" then return true end
  local result
  local args = { n = select("#", ...), ... }
  local ok, failure = guard:call(phase, function()
    result = fn(entry.object, unpack(args, 1, args.n))
  end)
  if ok then return true, result end
  failure.name, failure.version, failure.phase = entry.name, entry.version, phase
  if not failure.hang and tostring(failure.message):find("frame exceeded", 1, true) then failure.hang = true end
  return false, failure
end

local function failure_of(entry, phase, message)
  return { name = entry and entry.name, version = entry and entry.version, phase = phase,
           message = tostring(message), traceback = tostring(message) }
end

--- Build an object from a loaded entry: new(ctx) under the load guard. Returns the entry or nil, failure.
function Slot:build(entry, params, handoff, handoff_from)
  local info = { name = entry.name, version = entry.version, manifest = entry.manifest, params = params }
  local ctx = {}
  if self.context then
    local ok, made = pcall(self.context, info)
    if not ok then return nil, self:record(failure_of(entry, "context", made)) end
    if type(made) == "table" then ctx = made end
  end
  if ctx.params == nil then ctx.params = params end
  if ctx.addon == nil then ctx.addon = { name = entry.name, version = entry.version, manifest = entry.manifest } end
  ctx.handoff, ctx.handoff_from = handoff, handoff and handoff_from or nil
  local object
  local ok, failure = self.load_guard:call("new", function() object = entry.module.new(ctx) end)
  if not ok then
    failure.name, failure.version, failure.phase = entry.name, entry.version, "new"
    if not failure.hang and tostring(failure.message):find("frame exceeded", 1, true) then failure.hang = true end
    return nil, self:record(failure)
  end
  if type(object) ~= "table" then
    return nil, self:record(failure_of(entry, "new", entry.name .. ": new(ctx) must return an object (a table)"))
  end
  for _, method in ipairs(self.methods) do
    if type(object[method]) ~= "function" then
      return nil, self:record(failure_of(entry, "new", entry.name .. ": the object needs " .. method .. "()"))
    end
  end
  entry.object, entry.params, entry.since, entry.ctx = object, params, self.clock(), ctx
  return entry
end

--- Load an add-on by name: the source, then its chunk under the load guard. Returns an entry or nil, failure.
function Slot:fetch(name)
  local loader = self.loader
  local ok, source, reason
  if type(loader) == "function" then ok, source, reason = pcall(loader, name)
  else ok, source, reason = pcall(loader.load, loader, name) end
  if not ok then reason, source = source, nil end
  if type(source) ~= "table" then
    return nil, self:record(failure_of({ name = name }, "load", reason or ("cannot load " .. tostring(name))))
  end
  local entry = { name = source.name or name, version = source.version or (source.manifest and source.manifest.version),
                  manifest = source.manifest, module = source.module }
  if entry.module == nil and type(source.chunk) == "function" then
    local module
    local ran, failure = self.load_guard:call("load", function() module = source.chunk(source.module_name) end)
    if not ran then
      failure.name, failure.version, failure.phase = entry.name, entry.version, "load"
      if not failure.hang and tostring(failure.message):find("frame exceeded", 1, true) then failure.hang = true end
      return nil, self:record(failure)
    end
    entry.module = module
  end
  if type(entry.module) ~= "table" or type(entry.module.new) ~= "function" then
    return nil, self:record(failure_of(entry, "load",
      entry.name .. " must return { new = function(ctx) ... end }"))
  end
  return entry
end

-- What to keep of the entry leaving the front, to fall back to: its code and its snapshot.
local function keep(self, entry)
  local handoff = nil
  local ok, data = call(self, self.frame_guard, entry, "snapshot", "snapshot")
  if ok then
    local copied, copy = pcall(plain, data, 0, {})
    if copied then handoff = copy else self:record(failure_of(entry, "snapshot", copy)) end
  else
    self:record(data)
  end
  return { name = entry.name, version = entry.version, manifest = entry.manifest, module = entry.module,
           params = entry.params, handoff = handoff }, handoff
end

local function report(self, failure)
  if self.on_fault then pcall(self.on_fault, failure, self) end
end

--- Put add-on `name` in front, loaded fresh, with `params`. When it replaces itself (same name), the old object's
--- snapshot() is handed to the new one. Returns true, or false and the failure (what was in front stays).
function Slot:switch(name, params)
  params = params or {}
  local entry, failure = self:fetch(name)
  if not entry then report(self, failure); return false, failure end
  local old = self.front
  local kept, handoff = nil, nil
  if old then kept, handoff = keep(self, old) end
  local same = old and old.name == entry.name
  local built
  built, failure = self:build(entry, params, same and handoff or nil, same and old.version or nil)
  if not built then report(self, failure); return false, failure end
  if old then
    local ok, problem = call(self, self.frame_guard, old, "leave", "leave")
    if not ok then self:record(problem) end
  end
  local entered, problem = call(self, self.frame_guard, built, "enter", "enter")
  if not entered then
    self:record(problem)
    call(self, self.frame_guard, built, "unload", "unload")
    if old then
      local back, again = call(self, self.frame_guard, old, "enter", "enter")
      if not back then
        self:record(again)
        call(self, self.frame_guard, old, "unload", "unload")
        self.front = nil
        problem.fallback = nil
      else
        problem.fallback = old.name
      end
    end
    report(self, problem)
    return false, problem
  end
  if old then
    local ok, trouble = call(self, self.frame_guard, old, "unload", "unload")
    if not ok then self:record(trouble) end
    -- Replacing itself: fall back to the version it replaced. Otherwise to the other add-on.
    self.previous = kept
  end
  self.front = built
  self.switches = self.switches + 1
  return true
end

--- The add-on in front, again, fresh from disk, with its state handed over. Returns as `switch`.
function Slot:reload()
  if not self.front then return false, { phase = "reload", message = "nothing is in the slot" } end
  return self:switch(self.front.name, self.front.params)
end

--- Leave and unload the add-on in front: the slot is empty and the host shows its own. It is kept to fall back
--- to. Returns true, or false and the failure of its leave or unload (it is gone either way).
function Slot:stop()
  local old = self.front
  if not old then return true end
  local kept = keep(self, old)
  self.front = nil
  local ok, failure = call(self, self.frame_guard, old, "leave", "leave")
  local unloaded, trouble = call(self, self.frame_guard, old, "unload", "unload")
  self.previous = kept
  if not ok then self:record(failure); return false, failure end
  if not unloaded then self:record(trouble); return false, trouble end
  return true
end

--- The add-on in front failed: unload it, rebuild what was in front before it, report. Returns false, failure.
function Slot:fail(failure)
  local broken = self.front
  self.front = nil
  self:record(failure)
  if broken then call(self, self.frame_guard, broken, "unload", "unload") end
  local before = self.previous
  self.previous = nil
  if before then
    local entry = { name = before.name, version = before.version, manifest = before.manifest, module = before.module }
    local built = self:build(entry, before.params, before.handoff, before.handoff and before.version or nil)
    if built then
      local ok, problem = call(self, self.frame_guard, built, "enter", "enter")
      if ok then
        self.front = built
        failure.fallback = built.name
      else
        self:record(problem)
        call(self, self.frame_guard, built, "unload", "unload")
      end
    end
  end
  report(self, failure)
  return false, failure
end

-- A contained call into the add-on in front; a failure takes it down (`fail`).
local function run(self, method, ...)
  local entry = self.front
  if not entry then return true end
  local ok, result = call(self, self.frame_guard, entry, method, method, ...)
  if ok then return true, result end
  return self:fail(result)
end

--- Contained calls into the add-on in front. Each returns true (and, for status, its table), or false and the
--- failure after the fallback. With nothing in front they do nothing and return true.
function Slot:update(dt) return run(self, "update", dt) end
function Slot:draw(...) return run(self, "draw", ...) end
function Slot:input(event) return run(self, "input", event) end
function Slot:status()
  local ok, result = run(self, "status")
  if ok and type(result) == "table" then return true, result end
  return ok, (not ok) and result or nil
end

--- The object in front (for a host that calls a method of its own on it), or nil.
function Slot:object()
  return self.front and self.front.object or nil
end

--- The ctx the add-on in front was built with (the host's context: its Ui, say), or nil. After a fallback the
--- add-on in front changed without a switch from the host; this is how the host finds what it gave it.
function Slot:ctx()
  return self.front and self.front.ctx or nil
end

--- What is in front: `{ name, version, params, since, labels }`, or nil.
function Slot:current()
  local entry = self.front
  if not entry then return nil end
  return { name = entry.name, version = entry.version, params = entry.params, since = entry.since,
           labels = entry.manifest and entry.manifest.labels or nil,
           title = type(entry.module.title) == "string" and entry.module.title or nil }
end

--- The kept failures, oldest first (the last 20).
function Slot:faults()
  return self.fault_list
end

--- For program_state and status reports: plain data.
function Slot:snapshot()
  local current = self:current()
  local faults = {}
  for index = math.max(1, #self.fault_list - 4), #self.fault_list do
    local f = self.fault_list[index]
    faults[#faults + 1] = { name = f.name, version = f.version, phase = f.phase, message = f.message,
                            hang = f.hang or nil, time = f.time, fallback = f.fallback }
  end
  return {
    current = current and { name = current.name, version = current.version, since = current.since } or nil,
    previous = self.previous and { name = self.previous.name, version = self.previous.version } or nil,
    switches = self.switches, faults = faults,
  }
end

return Slot
