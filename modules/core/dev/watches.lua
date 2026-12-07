-- Watches: the agent's listeners on what the person does, delivered so they wake the agent.
--
-- Behind `program_watch`, `program_unwatch`, `program_watches` and `program_wait`. A watch is an audit watch
-- (`audit:watch`, `modules.core.audit`) on the person's steps; each hit is
--
--   { hit = 7, watch = "w2", note = "the human toggled sound", step = { action = "click", ... },
--     clock = { wall, uptime, frame, program } }
--
-- and goes two ways at once: one JSON line appended to `<run>/watch.jsonl` (a stable path an agent
-- harness can follow: Claude Code's Monitor tool on `tail -n0 -F .ai-wright/run/watch.jsonl` wakes
-- the agent on every line), and to anyone waiting in `wait` (the `program_wait` long poll), which gets
-- every hit it has not been given yet, so nothing is missed between two waits. The agent's own
-- steps never hit a watch unless it says `agent = true`: a reaction must not feed itself.
local json = require("modules.core.json")

local Watches = {}
Watches.__index = Watches

--- The fields a match may have.
Watches.MATCH = { "id", "id_prefix", "role", "label", "action", "kind", "value", "gesture", "source" }
local MATCH = {}
for _, key in ipairs(Watches.MATCH) do MATCH[key] = true end

local MAX_FILE = 1024 * 1024

local function default_mono()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- opts.audit (required to add watches), opts.path (the JSONL file), opts.stamp () -> clock,
--- opts.mono () -> seconds, opts.on_hit(hit) (the ledger and the bridge event), opts.keep (hits
--- kept for `wait`, default 200)
function Watches.new(opts)
  opts = opts or {}
  return setmetatable({
    audit = opts.audit, path = opts.path, stamp = opts.stamp, mono = opts.mono or default_mono,
    on_hit = opts.on_hit, keep = opts.keep or 200,
    defs = {}, order = {}, hits = {}, count = 0, waiters = {},
  }, Watches)
end

local function append(path, line)
  if not path then return false end
  local handle = io.open(path, "rb")
  if handle then
    local size = handle:seek("end") or 0
    handle:close()
    if size > MAX_FILE then os.remove(path .. ".1"); os.rename(path, path .. ".1") end
  end
  handle = io.open(path, "ab")
  if not handle then return false end
  handle:write(line, "\n")
  handle:close()
  return true
end

-- A step as the hit carries it: plain fields only.
local function plain_step(step)
  local out = {}
  for key, value in pairs(step) do
    if type(value) ~= "function" then out[key] = value end
  end
  return out
end

--- Record one hit of `watch` (the audit calls this): the file, `on_hit`, and any waiter.
function Watches:hit(step, watch)
  self.count = self.count + 1
  local hit = { hit = self.count, watch = watch.id, note = watch.note, step = plain_step(step),
    clock = self.stamp and self.stamp() or step.clock }
  self.hits[#self.hits + 1] = hit
  if #self.hits > self.keep then table.remove(self.hits, 1) end
  local def = self.defs[watch.id]
  if def then
    def.hits = def.hits + 1
    if def.once then self:forget(watch.id) end
  end
  local ok, line = pcall(json.encode, hit)
  if ok then append(self.path, line) end
  if self.on_hit then pcall(self.on_hit, hit) end
  self:serve()
  return hit
end

--- Add a watch. args: match = { id?, id_prefix?, role?, label?, action? (or kind), value?,
--- gesture?, source? } (the fields may also be given at the top level), once, note, cooldown
--- (seconds), agent (also the agent's own steps). Returns the watch's description, or nil and why.
function Watches:add(args)
  args = args or {}
  if not (self.audit and self.audit.watch) then
    return nil, "no audit is attached: the program passes its `ui` to host.dev (or dev:attach_ui(ui))"
  end
  local match = {}
  local source = type(args.match) == "table" and args.match or args
  for key, value in pairs(source) do
    if MATCH[key] then
      match[key] = value
    elseif source == args.match then
      return nil, "unknown match field " .. tostring(key) .. ": use " .. table.concat(Watches.MATCH, ", ")
    end
  end
  if args.cooldown ~= nil and type(args.cooldown) ~= "number" then return nil, "cooldown must be a number of seconds" end
  local id
  id = self.audit:watch(match, function(step, watch) self:hit(step, watch) end, {
    once = args.once == true, cooldown = args.cooldown, agent = args.agent == true, note = args.note,
  })
  local def = { id = id, match = match, once = args.once == true or nil, note = args.note,
    cooldown = args.cooldown, agent = args.agent == true or nil, hits = 0,
    created = self.stamp and self.stamp() or nil }
  self.defs[id] = def
  self.order[#self.order + 1] = id
  return def
end

--- Drop a watch's description (the audit's watch is already gone, or `remove` takes it).
function Watches:forget(id)
  self.defs[id] = nil
  for index = #self.order, 1, -1 do
    if self.order[index] == id then table.remove(self.order, index) end
  end
end

--- Remove a watch. Returns true when there was one.
function Watches:remove(id)
  local had = self.defs[id] ~= nil
  if self.audit and self.audit.unwatch then self.audit:unwatch(id) end
  self:forget(id)
  return had
end

--- Every watch, oldest first.
function Watches:list()
  local out = {}
  for _, id in ipairs(self.order) do out[#out + 1] = self.defs[id] end
  return out
end

-- Hits not yet given to a waiter, for one watch or all. `after` is the newest hit the agent is known to
-- have received (the bridge says so): a later one handed to a request nobody was still waiting on (a
-- cancelled or abandoned `program_wait`) is given again.
local function undelivered(self, watch, after)
  local out = {}
  for _, hit in ipairs(self.hits) do
    if (not hit.delivered or (after ~= nil and hit.hit > after)) and (watch == nil or hit.watch == watch) then
      out[#out + 1] = hit
    end
  end
  return out
end

--- Wait for a hit: `respond(result)` is called once, with { hits = [...] } as soon as there is a hit
--- the waiters have not been given (at once if one is already waiting), or { hits = [], timed_out =
--- true } after `timeout` seconds (default 60, at most 300). `watch` limits it to one watch. `after`, when
--- given, is the newest hit number the agent has really received: any later hit counts as not given yet,
--- even if it went to a request that was abandoned. `cancel(key)` drops a waiter that is no longer wanted.
function Watches:wait(key, watch, timeout, respond, after)
  timeout = math.min(300, math.max(0, tonumber(timeout) or 60))
  after = tonumber(after)
  if watch ~= nil and not self.defs[watch] then
    local known = undelivered(self, watch, after)
    if #known == 0 then
      respond(nil, "there is no watch " .. tostring(watch) .. " (program_watches lists them)")
      return
    end
  end
  self.waiters[#self.waiters + 1] = { key = key, watch = watch, deadline = self.mono() + timeout, respond = respond,
    after = after }
  self:serve()
end

--- Drop the waiter for `key` without answering it: its hits stay for the next wait. Returns true when there was one.
function Watches:cancel(key)
  for index = #self.waiters, 1, -1 do
    if self.waiters[index].key == key then
      table.remove(self.waiters, index)
      return true
    end
  end
  return false
end

--- Is a waiter's time up (so a frame should run to answer it)?
function Watches:due()
  local now = self.mono()
  for _, waiter in ipairs(self.waiters) do
    if now >= waiter.deadline then return true end
  end
  return false
end

--- Answer every waiter that has a hit, and every one whose time is up. Call once a frame.
function Watches:serve()
  local now, keep = self.mono(), {}
  local due = {}
  for _, waiter in ipairs(self.waiters) do
    local hits = undelivered(self, waiter.watch, waiter.after)
    if #hits > 0 then
      for _, hit in ipairs(hits) do hit.delivered = true end
      due[#due + 1] = { waiter, { hits = hits } }
    elseif now >= waiter.deadline then
      due[#due + 1] = { waiter, { hits = {}, timed_out = true } }
    else
      keep[#keep + 1] = waiter
    end
  end
  self.waiters = keep
  for _, item in ipairs(due) do
    item[2].clock = self.stamp and self.stamp() or nil
    local copy = {}
    for index, hit in ipairs(item[2].hits) do
      copy[index] = { hit = hit.hit, watch = hit.watch, note = hit.note, step = hit.step, clock = hit.clock }
    end
    item[2].hits = copy
    pcall(item[1].respond, item[2])
  end
end

--- Is anyone waiting?
function Watches:waiting() return #self.waiters > 0 end

return Watches
