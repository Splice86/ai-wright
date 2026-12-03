-- Dirty flag / lazy derived value.
--
-- Use when an expensive value changes rarely and is read often. Mark it dirty on every
-- mutation; recompute only when read while dirty. Do not let a dirty flag become hidden
-- second state: every invalidation path belongs to the owner and has a test.
--
--   local Dirty = require("modules.core.dirty")
--   local wrapped = Dirty.new(function() return expensive_wrap(text, width) end)
--   wrapped:get()
--   wrapped:invalidate()
--   if wrapped:is_dirty() then ... end
local Dirty = {}
Dirty.__index = Dirty

--- opts.compute (required), opts.equals (optional), opts.value (initial, marks clean)
function Dirty.new(compute, opts)
  if type(compute) == "table" then opts, compute = compute, compute.compute end
  opts = opts or {}
  return setmetatable({
    compute = assert(compute, "Dirty.new needs a compute function"),
    equals = opts.equals,
    value = opts.value,
    dirty = opts.value == nil,
    version = 0,
  }, Dirty)
end

--- Return the cached value, recomputing if dirty.
function Dirty:get(...)
  if self.dirty then
    local value = self.compute(...)
    if not self.dirty then return self.value end -- compute stored a value itself (set, or a nested get): keep that one
    self.value = value
    self.dirty = false
    self.version = self.version + 1
  end
  return self.value
end

--- Return the cached value without recomputing.
function Dirty:peek() return self.value end

--- Store a value directly and mark it clean, bumping `version`. With opts.equals, a value
--- equal to the current clean one is ignored (no version bump). Returns the value kept.
function Dirty:set(value)
  if self.equals and not self.dirty and self.equals(self.value, value) then return self.value end
  self.value = value
  self.dirty = false
  self.version = self.version + 1
  return value
end

--- Mark the value dirty: the next `get` recomputes. Returns self.
function Dirty:invalidate()
  self.dirty = true
  return self
end

--- `is_dirty`: whether the next `get` will recompute. `mark_clean`: clear the flag and keep
--- the current value as it is (returns self).
function Dirty:is_dirty() return self.dirty end
function Dirty:mark_clean() self.dirty = false; return self end

return Dirty
