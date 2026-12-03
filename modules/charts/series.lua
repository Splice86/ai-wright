-- charts.series: a rolling time series. A bounded ring buffer of (time, value) samples with
-- range queries, statistics, and min/max downsampling for drawing.
--
--   local Series = require("modules.charts.series")
--   local temp = Series.new({ name = "temperature", unit = "°C", capacity = 3600 })
--   temp:push(now, 21.5)                       -- oldest sample drops out when full
--   temp:last()                                -- 21.5, now
--   temp:stats(now - 60, now)                  -- { count, min, max, first, last, mean, ... }
--   temp:buckets(now - 60, now, 300)           -- 300 columns, min and max in each
--
-- Times are numbers in seconds (any clock: program time, os.time, a device's timestamp) and must
-- not go backwards: equal times are kept, an older one is refused. Values are finite numbers.
--
-- Boundaries: pure Lua, no love.*. The series is the program's data; a chart only reads it.
local Series = {}
Series.__index = Series

--- opts: capacity (default 1024), name, unit (text for summaries; the chart reads them).
function Series.new(opts)
  opts = opts or {}
  local capacity = opts.capacity or 1024
  assert(type(capacity) == "number" and capacity >= 1 and capacity % 1 == 0,
    "charts.series: capacity must be a positive integer")
  return setmetatable({
    name = opts.name, unit = opts.unit,
    cap = capacity, n = 0, start = 1, version = 0,
    ts = {}, vs = {},
  }, Series)
end

function Series:count() return self.n end
function Series:capacity() return self.cap end

-- The physical slot of the i-th oldest sample.
local function slot(self, i)
  return (self.start + i - 2) % self.cap + 1
end

--- The i-th sample, oldest first (1..count). Returns t, value, or nil.
function Series:at(i)
  if i < 1 or i > self.n then return nil end
  local p = slot(self, i)
  return self.ts[p], self.vs[p]
end

--- Add a sample. Returns true, or false and a reason (not a number, NaN, time went back).
function Series:push(t, value)
  if type(t) ~= "number" or t ~= t then return false, "time is not a number" end
  if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
    return false, "value is not a finite number"
  end
  if self.n > 0 then
    local last_t = self.ts[slot(self, self.n)]
    if t < last_t then return false, "time went backwards" end
  end
  local p
  if self.n < self.cap then
    self.n = self.n + 1
    p = slot(self, self.n)
  else
    p = self.start
    self.start = self.start % self.cap + 1
  end
  self.ts[p], self.vs[p] = t, value
  self.version = self.version + 1
  return true
end

function Series:clear()
  self.n, self.start, self.ts, self.vs = 0, 1, {}, {}
  self.version = self.version + 1
end

--- The newest sample: value, t (value first: it is what a reader wants). nil when empty.
function Series:last()
  if self.n == 0 then return nil end
  local p = slot(self, self.n)
  return self.vs[p], self.ts[p]
end

--- The oldest sample: value, t.
function Series:first()
  if self.n == 0 then return nil end
  return self.vs[self.start], self.ts[self.start]
end

--- Time span held: oldest t, newest t. nil when empty.
function Series:span()
  if self.n == 0 then return nil end
  return self.ts[self.start], self.ts[slot(self, self.n)]
end

-- First index whose time is >= t (n + 1 when none).
local function lower(self, t)
  local lo, hi = 1, self.n + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if self.ts[slot(self, mid)] < t then lo = mid + 1 else hi = mid end
  end
  return lo
end

-- Last index whose time is <= t (0 when none).
local function upper(self, t)
  local lo, hi = 1, self.n + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if self.ts[slot(self, mid)] <= t then lo = mid + 1 else hi = mid end
  end
  return lo - 1
end

--- The indices of the samples with t0 <= t <= t1: first, last (first > last when none).
--- Omitted bounds mean everything held.
function Series:range(t0, t1)
  local a = t0 and lower(self, t0) or 1
  local b = t1 and upper(self, t1) or self.n
  return a, b
end

--- The samples in [t0, t1] as plain arrays: { t = {...}, v = {...} }.
function Series:slice(t0, t1)
  local a, b = self:range(t0, t1)
  local out = { t = {}, v = {} }
  for i = a, b do
    local p = slot(self, i)
    out.t[#out.t + 1], out.v[#out.v + 1] = self.ts[p], self.vs[p]
  end
  return out
end

--- Statistics over [t0, t1] (everything when omitted):
--- { count, min, max, first, last, mean, min_t, max_t, first_t, last_t }; { count = 0 } when none.
function Series:stats(t0, t1)
  local a, b = self:range(t0, t1)
  if a > b then return { count = 0 } end
  local ts, vs = self.ts, self.vs
  local p = slot(self, a)
  local low, high, sum = vs[p], vs[p], 0
  local low_t, high_t = ts[p], ts[p]
  for i = a, b do
    p = slot(self, i)
    local v = vs[p]
    sum = sum + v
    if v < low then low, low_t = v, ts[p] end
    if v > high then high, high_t = v, ts[p] end
  end
  local pa, pb = slot(self, a), slot(self, b)
  return {
    count = b - a + 1, min = low, max = high, mean = sum / (b - a + 1),
    first = vs[pa], last = vs[pb], first_t = ts[pa], last_t = ts[pb], min_t = low_t, max_t = high_t,
  }
end

--- Smallest and largest value held. nil when empty.
function Series:min()
  local s = self:stats()
  return s.min
end

function Series:max()
  local s = self:stats()
  return s.max
end

--- The sample nearest in time to t: value, t, index. nil when empty.
function Series:nearest(t)
  if self.n == 0 then return nil end
  local i = lower(self, t)
  if i > self.n then i = self.n
  elseif i > 1 then
    local before = self.ts[slot(self, i - 1)]
    if t - before <= self.ts[slot(self, i)] - t then i = i - 1 end
  end
  local p = slot(self, i)
  return self.vs[p], self.ts[p], i
end

--- Downsample [t0, t1) into `n` equal time buckets, keeping each bucket's min, max, first and
--- last, so a one-sample spike survives any amount of reduction. Struct of arrays:
---   { n, t0, t1, width, count = {}, min = {}, max = {}, first = {}, last = {} }
--- An empty bucket has count 0 and nil values. A sample at exactly t1 goes in the last bucket.
--- The result of the last call is cached until the series or the arguments change: treat it as
--- read-only.
function Series:buckets(t0, t1, n)
  assert(type(n) == "number" and n >= 1, "charts.series: buckets needs n >= 1")
  n = math.floor(n)
  local c = self.cached
  if c and c.version == self.version and c.t0 == t0 and c.t1 == t1 and c.n == n then return c end
  local out = { n = n, t0 = t0, t1 = t1, width = (t1 - t0) / n, version = self.version,
    count = {}, min = {}, max = {}, first = {}, last = {} }
  local count, low, high, first, last = out.count, out.min, out.max, out.first, out.last
  for b = 1, n do count[b] = 0 end
  if t1 > t0 then
    local a, z = self:range(t0, t1)
    local ts, vs, cap, start = self.ts, self.vs, self.cap, self.start
    local per = n / (t1 - t0)
    for i = a, z do
      local p = (start + i - 2) % cap + 1
      local v = vs[p]
      local b = math.floor((ts[p] - t0) * per) + 1
      if b > n then b = n end
      local k = count[b]
      if k == 0 then
        low[b], high[b], first[b] = v, v, v
      else
        if v < low[b] then low[b] = v end
        if v > high[b] then high[b] = v end
      end
      last[b] = v
      count[b] = k + 1
    end
  end
  self.cached = out
  return out
end

return Series
