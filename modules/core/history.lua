-- History: remember applied changes so they can be undone and redone.
--
-- It is built on `commands`, not beside it. A command becomes undoable by saying how to
-- reverse it, and undo, redo and grouping are commands too, so a person, a test and an
-- agent use one path, and a recorded session replays its undos exactly.
--
--   local History = require("modules.core.history")
--   local history = History.new({ commands = commands, events = bus })
--
--   -- invert: after apply, return the command that reverses it (preferred)
--   history:define("spawn", {
--     label = "Add unit",
--     apply = function(s, p) return world:spawn(p.kind, p.x, p.y) end,          -- returns the id
--     invert = function(s, p, id) return "despawn", { id = id } end,
--   })
--   -- touches: the store paths it changes; history keeps their before/after values
--   history:define("set_hp", {
--     label = function(p) return "Set HP of " .. p.unit end,
--     touches = function(s, p) return { "units." .. p.unit .. ".hp" } end,
--     merge = function(p) return "hp:" .. p.unit end,     -- a slider drag is one undo step
--     apply = function(s, p) s:set("units." .. p.unit .. ".hp", p.value) end,
--   })
--
--   commands:dispatch("spawn", { kind = "grunt", x = 3, y = 4 })     -- recorded as one step
--   history:begin_group("Paste"); ...; history:end_group()          -- many commands, one step
--   if history:can_undo() then menu("Undo " .. history:undo_label()) end
--   history:undo(); history:redo()                                   -- = dispatch "history.undo"
--
-- How a change is reversed, per command definition (fields `commands` itself ignores):
--   invert(state, payload, result) -> name, payload | payload    after apply; the command that
--       reverses it (a payload alone means the same command). Undo applies it through that
--       definition's validate and apply; redo applies the original again and inverts afresh.
--   touches(state, payload) -> { path, ... }    before apply; history copies those paths of
--       the store (`get`/`set`) before and after. Undo writes the before values back, redo the
--       after values. For commands that cannot say their own inverse.
--   label: string | function(payload) -> string, for the menu. Default: the command name.
--   merge: string | function(payload) -> key. Consecutive changes with the same key, each
--       within `merge_window` seconds of the last, collapse into one step.
--
-- History defines `<prefix>.undo`, `.redo`, `.begin` ({ label }), `.end` and `.clear`
-- (prefix "history"). The methods dispatch them and pass `opts` (source, tick) through.
-- After every change it emits `history_changed` with `history:summary()` on the bus.
--
-- Replay: undo and redo are recorded commands, and the reversing commands they apply are
-- not dispatched again (they would be replayed twice). Merging reads `opts.clock`: give it
-- simulation time (`function() return clock.ticks * clock.step end`) and a replay merges
-- exactly as the session did. Without it, a change is timed by its dispatch record's `at`
-- (the commands' clock, wall time; or the `opts.now` the dispatch was given, which is what
-- `Commands:replay` passes), so a replayed history merges as the recorded one did.
--
-- Undo and redo change the store, and a store subscriber may react by dispatching a
-- tracked command (a mirror, a derived value). While an undo or redo is applying, such a
-- command is applied but not recorded: the reaction will happen again on every later undo
-- and redo, and recording it would clear the redo list and push a step in the middle of
-- the one being reversed.
--
-- A command that is not tracked still changes the state but is not undoable; undoing past
-- it reverses only what was tracked. Clear the history when that would be wrong (a load).
--
-- Boundaries: pure Lua, no love.*. The commands instance, the store and the bus are passed
-- in; definitions without `invert` or `touches` work exactly as before without a history.
local History = {}
History.__index = History

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = copy(item) end
  return out
end

--- opts.commands (required), opts.events (default: the commands' bus), opts.store (for
--- `touches`; default: the commands' state), opts.depth (steps kept, default 200),
--- opts.merge_window (seconds, default 1), opts.clock (default: each dispatch's `at`),
--- opts.prefix (command names, default "history")
function History.new(opts)
  opts = opts or {}
  local commands = opts.commands
  assert(type(commands) == "table" and commands.define, "History.new needs opts.commands")
  local self = setmetatable({
    commands = commands,
    events = opts.events or commands.events,
    store = opts.store or commands.state,
    depth = opts.depth or 200,
    merge_window = opts.merge_window or 1,
    clock = opts.clock,  -- nil: time a change by its dispatch record (see `now`)
    prefix = opts.prefix or "history",
    raw = {},            -- name -> the definition as given, unwrapped
    wrapped = {},        -- name -> the wrapper this history defined (to see a redefinition)
    reversing = false,   -- true while undo or redo applies a step
    undo_stack = {},
    redo_stack = {},
    group = nil,         -- the step being built by begin_group, with its nesting depth
    tail = nil,          -- the step a merge may extend: the last one recorded, nothing since
  }, History)
  self:define_controls()
  return self
end

--- The time a change happened: opts.clock, else the dispatch record's `at`, else the
--- commands' clock.
local function now(self)
  if self.clock then return self.clock() end
  local applying = self.commands.applying
  if applying and applying.at ~= nil then return applying.at end
  return (self.commands.clock or os.time)()
end

local function text_of(value, payload, fallback)
  if type(value) == "function" then value = value(payload) end
  if value == nil then return fallback end
  return tostring(value)
end

function History:summary()
  local top, next_redo = self.undo_stack[#self.undo_stack], self.redo_stack[#self.redo_stack]
  return {
    undo = #self.undo_stack, redo = #self.redo_stack,
    undo_label = top and top.label or nil, redo_label = next_redo and next_redo.label or nil,
    grouping = self.group ~= nil,
  }
end

local function changed(self, reason)
  if not self.events then return end
  local facts = self:summary()
  facts.reason = reason
  self.events:emit("history_changed", facts)
end

function History:can_undo() return #self.undo_stack > 0 and self.group == nil end
function History:can_redo() return #self.redo_stack > 0 and self.group == nil end
--- The label of the step undo would reverse ("Move unit"), or nil.
function History:undo_label() local s = self.undo_stack[#self.undo_stack]; return s and s.label end
function History:redo_label() local s = self.redo_stack[#self.redo_stack]; return s and s.label end

local function push(self, step)
  local stack = self.undo_stack
  stack[#stack + 1] = step
  if #stack > self.depth then table.remove(stack, 1) end
end

--- One applied change, written into the open group, merged into the tail, or a new step.
local function record(self, entry, spec, payload)
  self.redo_stack = {}
  local label = text_of(spec.label, payload, entry.name)
  if self.group then
    local entries = self.group.entries
    entries[#entries + 1] = entry
    self.group.label = self.group.label or label
    return
  end
  local key = spec.merge and text_of(spec.merge, payload, nil)
  local at = now(self)
  local tail = self.tail
  if key and tail and tail.key == key and tail == self.undo_stack[#self.undo_stack]
    and at - tail.at <= self.merge_window then
    local last = tail.entries[#tail.entries]
    if last.paths and entry.paths and #last.paths == #entry.paths then
      local same = true
      for index, path in ipairs(last.paths) do if entry.paths[index] ~= path then same = false end end
      if same then last.after = entry.after; last.payload = entry.payload; entry = nil end
    end
    if entry then tail.entries[#tail.entries + 1] = entry end
    tail.at = at
    changed(self, "merge")
    return
  end
  local step = { label = label, entries = { entry }, key = key, at = at }
  push(self, step)
  self.tail = key and step or nil
  changed(self, "record")
end

--- Apply a definition outside dispatch: validated, but neither recorded nor tracked again.
local function apply_raw(self, name, payload)
  local spec = self.raw[name] or self.commands:get(name)
  if not spec then return nil, "unknown command: " .. tostring(name) end
  local state = self.commands.state
  if spec.validate then
    local valid, reason = spec.validate(state, payload, self.commands)
    if not valid then return nil, reason or "command rejected" end
  end
  local result, err = spec.apply(state, payload, self.commands)
  if result == nil and err ~= nil then return nil, err end
  if result == nil then result = true end
  return result
end

local function inverse(spec, state, payload, result)
  local name, undo_payload = spec.invert(state, payload, result)
  if type(name) ~= "string" then name, undo_payload = nil, name end
  return name, undo_payload
end

local function capture(self, paths)
  local values = {}
  for index, path in ipairs(paths) do values[index] = copy(self.store:get(path)) end
  return values
end

local function write(self, paths, values)
  for index, path in ipairs(paths) do self.store:set(path, copy(values[index])) end
end

--- Make an existing definition undoable. It needs `invert` or `touches`. Tracking a name
--- again after it was redefined (a live reload defining its commands again) wraps the new
--- definition; tracking the same definition twice changes nothing.
function History:track(name)
  local spec = self.commands:get(name)
  assert(spec, "History:track: no command named " .. tostring(name))
  if self.wrapped[name] == spec then return self end
  assert(spec.invert or spec.touches, "command " .. name .. " needs invert() or touches() to be undone")
  self.raw[name] = spec
  local wrapped = {}
  for key, value in pairs(spec) do wrapped[key] = value end
  wrapped.apply = function(state, payload, commands)
    -- A reaction to an undo or redo: applied, not recorded (see the header).
    if self.reversing then return spec.apply(state, payload, commands) end
    local paths, before
    if not spec.invert then
      paths = spec.touches(state, payload) or {}
      before = capture(self, paths)
    end
    local result, err = spec.apply(state, payload, commands)
    if result == nil and err ~= nil then return nil, err end
    local entry = { name = name, payload = copy(payload) }
    if spec.invert then
      entry.undo_name, entry.undo_payload = inverse(spec, state, payload, result)
      entry.undo_name = entry.undo_name or name
    else
      entry.paths, entry.before, entry.after = paths, before, capture(self, paths)
    end
    record(self, entry, spec, payload)
    return result, err
  end
  self.wrapped[name] = wrapped
  self.commands:define(name, wrapped)
  return self
end

--- `commands:define(name, spec)` and `track(name)` in one call.
function History:define(name, spec)
  self.commands:define(name, spec)
  return self:track(name)
end

local function undo_entry(self, entry)
  if entry.paths then write(self, entry.paths, entry.before) return true end
  return apply_raw(self, entry.undo_name, copy(entry.undo_payload))
end

local function redo_entry(self, entry)
  if entry.paths then write(self, entry.paths, entry.after) return true end
  local result, err = apply_raw(self, entry.name, copy(entry.payload))
  if result == nil then return nil, err end
  local spec = self.raw[entry.name]
  entry.undo_name, entry.undo_payload = inverse(spec, self.commands.state, entry.payload, result)
  entry.undo_name = entry.undo_name or entry.name
  return true
end

--- Run `fn(self, step)` with tracked dispatches unrecorded (see the header).
local function reversing(self, fn, step)
  local outer = self.reversing
  self.reversing = true
  local ok, done, err = pcall(fn, self, step)
  self.reversing = outer
  if not ok then return nil, tostring(done) end
  return done, err
end

--- Take `step` itself out of `stack` (not whatever is on top). True when it was there.
local function take(stack, step)
  for index = #stack, 1, -1 do
    if stack[index] == step then table.remove(stack, index) return true end
  end
  return false
end

--- Undo a step's entries last to first; if one is refused, put the undone ones back.
local function reverse(self, step)
  local entries = step.entries
  for index = #entries, 1, -1 do
    local ok, done, err = pcall(undo_entry, self, entries[index])
    if not ok or done == nil then
      for again = index + 1, #entries do pcall(redo_entry, self, entries[again]) end
      return nil, "undo refused: " .. tostring(ok and err or done)
    end
  end
  return true
end

local function replay_step(self, step)
  local entries = step.entries
  for index = 1, #entries do
    local ok, done, err = pcall(redo_entry, self, entries[index])
    if not ok or done == nil then
      for again = index - 1, 1, -1 do pcall(undo_entry, self, entries[again]) end
      return nil, "redo refused: " .. tostring(ok and err or done)
    end
  end
  return true
end

function History:define_controls()
  local commands, prefix = self.commands, self.prefix
  local function no_group() return self.group == nil, "a group is open" end
  commands:define(prefix .. ".undo", {
    validate = function()
      if self.group then return false, "a group is open" end
      return #self.undo_stack > 0, "nothing to undo"
    end,
    apply = function()
      local step = self.undo_stack[#self.undo_stack]
      local ok, err = reversing(self, reverse, step)
      if not ok then return nil, err end
      take(self.undo_stack, step)
      self.redo_stack[#self.redo_stack + 1] = step
      self.tail = nil
      changed(self, "undo")
      return step.label
    end,
  })
  commands:define(prefix .. ".redo", {
    validate = function()
      if self.group then return false, "a group is open" end
      return #self.redo_stack > 0, "nothing to redo"
    end,
    apply = function()
      local step = self.redo_stack[#self.redo_stack]
      local ok, err = reversing(self, replay_step, step)
      if not ok then return nil, err end
      take(self.redo_stack, step)
      push(self, step)
      self.tail = nil
      changed(self, "redo")
      return step.label
    end,
  })
  commands:define(prefix .. ".begin", {
    apply = function(_, p)
      if self.group then
        self.group.nesting = self.group.nesting + 1
      else
        self.group = { label = p.label, entries = {}, nesting = 1 }
        self.tail = nil
      end
    end,
  })
  commands:define(prefix .. ".end", {
    validate = function() return self.group ~= nil, "no group is open" end,
    apply = function()
      local group = self.group
      group.nesting = group.nesting - 1
      if group.nesting > 0 then return true end
      self.group = nil
      if #group.entries == 0 then return true end
      push(self, { label = group.label, entries = group.entries, at = now(self) })
      changed(self, "record")
      return group.label
    end,
  })
  commands:define(prefix .. ".clear", {
    validate = no_group,
    apply = function()
      self.undo_stack, self.redo_stack, self.tail = {}, {}, nil
      changed(self, "clear")
    end,
  })
end

--- Each returns what `dispatch` returns: the step's label (or true), or nil and a reason.
--- opts are dispatch options: { source = "agent", tick = clock.ticks }.
function History:undo(opts) return self.commands:dispatch(self.prefix .. ".undo", {}, opts) end
function History:redo(opts) return self.commands:dispatch(self.prefix .. ".redo", {}, opts) end
function History:begin_group(label, opts)
  return self.commands:dispatch(self.prefix .. ".begin", { label = label }, opts)
end
function History:end_group(opts) return self.commands:dispatch(self.prefix .. ".end", {}, opts) end
function History:clear(opts) return self.commands:dispatch(self.prefix .. ".clear", {}, opts) end

return History
