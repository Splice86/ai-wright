-- Object pool: reuse short-lived objects instead of allocating them repeatedly.
--
-- Use it for bullets, particles, effects, damage numbers or short-lived network messages.
-- Do not pool long-lived objects just for the label.
--
--   local Pool = require("modules.core.pool")
--   local bullets = Pool.new({
--     create = function() return { active = false } end,
--     reset = function(b) b.x, b.y, b.active = 0, 0, false end,
--     initial = 32,
--     max = 512,
--   })
--   local bullet = bullets:acquire()
--   bullets:release(bullet)
--   bullets:each_active(fn)
--   bullets:stats()
--
-- Active objects are kept in a dense list, so `each_active` visits them in a repeatable
-- order (never by table address) and an object may be released while it is being visited.
--
-- Boundaries: pure Lua, no love.*. The pool owns lifetimes, not meaning: `create` and
-- `reset` come from the caller, and every mutable field must be reset there.
local Pool = {}
Pool.__index = Pool

--- opts.create() -> object, opts.reset(obj), opts.initial, opts.max,
--- opts.on_acquire(obj), opts.on_release(obj)
function Pool.new(opts)
  opts = opts or {}
  local self = setmetatable({
    create = opts.create or function() return {} end,
    reset = opts.reset,
    on_acquire = opts.on_acquire,
    on_release = opts.on_release,
    max = opts.max,
    free = {},
    list = {},          -- active objects, dense
    slot = {},          -- object -> index in list
    active_count = 0,
    created = 0,
    peak = 0,
  }, Pool)
  for _ = 1, opts.initial or 0 do
    local object = self.create()
    self.created = self.created + 1
    self.free[#self.free + 1] = object
  end
  return self
end

--- Acquire an object, or nil and a reason when the pool is exhausted.
function Pool:acquire()
  local object = table.remove(self.free)
  if not object then
    if self.max and self.created >= self.max then return nil, "exhausted" end
    object = self.create()
    self.created = self.created + 1
  end
  if self.reset then self.reset(object) end
  self.active_count = self.active_count + 1
  self.list[self.active_count] = object
  self.slot[object] = self.active_count
  if self.active_count > self.peak then self.peak = self.active_count end
  if self.on_acquire then self.on_acquire(object) end
  return object
end

--- Return an object. Returns false when it is not active (double release or foreign object).
function Pool:release(object)
  local index = object ~= nil and self.slot[object]
  if not index then return false end
  local bound = self.visit_bound
  if bound and index <= bound then
    -- Inside each_active, slots 1..bound are not visited yet. Fill the hole from the top
    -- of that range, then fill slot `bound` from the end, so no visited object moves
    -- back into the unvisited range and no unvisited one leaves it.
    local edge = self.list[bound]
    self.list[index] = edge
    self.slot[edge] = index
    if bound < self.active_count then
      local last = self.list[self.active_count]
      self.list[bound] = last
      self.slot[last] = bound
    end
    self.visit_bound = bound - 1
  else
    -- Swap the last active object into the hole: O(1), and the list stays dense.
    local last = self.list[self.active_count]
    self.list[index] = last
    self.slot[last] = index
  end
  self.list[self.active_count] = nil
  self.slot[object] = nil
  self.active_count = self.active_count - 1
  if self.on_release then self.on_release(object) end
  if self.reset then self.reset(object) end
  self.free[#self.free + 1] = object
  return true
end

--- True while `object` is acquired from this pool and not yet released.
function Pool:is_active(object) return self.slot[object] ~= nil end

local function visit(self, fn)
  while self.visit_bound >= 1 do
    local object = self.list[self.visit_bound]
    self.visit_bound = self.visit_bound - 1
    fn(object)
  end
end

--- Visit every active object, newest first (releasing an object not yet reached can move
--- another unvisited one later in the order). `fn(object)` may release the object it was
--- given (or any other): each object active at the start is visited exactly once, unless
--- it is released before it is reached; an object acquired during the visit is not
--- visited by it. Allocation-free. Calling each_active on the same pool from inside `fn`
--- is an error. An error raised by `fn` ends the visit and is re-raised.
function Pool:each_active(fn)
  assert(self.visit_bound == nil, "Pool:each_active cannot be nested on the same pool")
  self.visit_bound = self.active_count
  local ok, err = pcall(visit, self, fn)
  self.visit_bound = nil
  if not ok then error(err, 0) end
  return self
end

--- Release every active object (each gets on_release and reset). Returns self.
function Pool:release_all()
  for index = self.active_count, 1, -1 do self:release(self.list[index]) end
  return self
end

function Pool:stats()
  return {
    free = #self.free,
    active = self.active_count,
    created = self.created,
    peak = self.peak,
    max = self.max,
  }
end

return Pool
