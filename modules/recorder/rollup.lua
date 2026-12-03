-- recorder.rollup: fold samples into fixed-width time buckets (min, max, sum, count each).
--
--   local Rollup = require("modules.recorder.rollup")
--   local minute = Rollup.new(60)
--   Rollup.add(minute, t, v)              -- a sample in a later bucket closes the current one
--   Rollup.take(minute)                   -- the closed buckets, { t, min, max, sum, count }; cleared
--   Rollup.open(minute)                   -- the bucket still filling, or nil
--
-- Buckets start at multiples of the width (floor(t / width) * width), so the same sample lands
-- in the same bucket on any run. Samples arrive in time order: a bucket closes when a sample
-- falls in a later one, and is never reopened.
--
-- Boundaries: pure Lua. The recorder keeps one per series and width on the main thread; the
-- worker uses the same code to rebuild buckets from raw records after a restart.
local Rollup = {}

local function empty() return { t = {}, min = {}, max = {}, sum = {}, count = {} } end

--- A rollup of buckets `width` seconds wide. `seed` (optional) is a bucket still filling,
--- { t, min, max, sum, count }, to continue.
function Rollup.new(width, seed)
  local state = { width = width, closed = empty() }
  if seed then
    state.t, state.min, state.max, state.sum, state.count = seed.t, seed.min, seed.max, seed.sum, seed.count
  end
  return state
end

local function close(state)
  local c = state.closed
  local n = #c.t + 1
  c.t[n], c.min[n], c.max[n], c.sum[n], c.count[n] = state.t, state.min, state.max, state.sum, state.count
end

--- Fold one sample in.
function Rollup.add(state, t, v)
  local b = math.floor(t / state.width) * state.width
  if state.t ~= b then
    if state.t ~= nil then close(state) end
    state.t, state.min, state.max, state.sum, state.count = b, v, v, v, 1
    return
  end
  if v < state.min then state.min = v end
  if v > state.max then state.max = v end
  state.sum = state.sum + v
  state.count = state.count + 1
end

--- The closed buckets since the last take, as { t, min, max, sum, count } arrays; clears them.
function Rollup.take(state)
  local c = state.closed
  state.closed = empty()
  return c
end

--- Put taken buckets back in front of any closed since (a write that failed is retried).
function Rollup.restore(state, taken)
  local c = state.closed
  for i = 1, #c.t do
    local n = #taken.t + 1
    taken.t[n], taken.min[n], taken.max[n], taken.sum[n], taken.count[n] = c.t[i], c.min[i], c.max[i], c.sum[i], c.count[i]
  end
  state.closed = taken
end

--- The bucket still filling: { t, min, max, sum, count }, or nil.
function Rollup.open(state)
  if state.t == nil then return nil end
  return { t = state.t, min = state.min, max = state.max, sum = state.sum, count = state.count }
end

return Rollup
