-- recorder: keep metric and sensor history on disk across restarts, with every disk operation
-- on a worker thread.
--
--   local Recorder = require("modules.recorder.recorder")
--   local rec = Recorder.new({ jobs = jobs, dir = Persist.save_path("history"),
--     retention = { days = 30 }, flush_every = 5 })
--   rec:push("room1", os.time(), 21.5)          -- buffered; returns true or false, why
--   rec:update()                                  -- every frame: pumps jobs, flushes, collects
--   local h = rec:query({ series = "room1", t0 = a, t1 = b, resolution = "auto" })
--   if h.done and h.ok then use(h.result.t, h.result.v) end
--   rec:load_into(chart_series, { window = 3600 })  -- prefill a charts Series on start
--   rec:series()                                  -- { "room1", ... }
--   rec:close()                                   -- on quit: the last flush, then stop
--
-- Ordering: per series, a sample older than the newest one pushed (or found on disk) is
-- refused with "time went backwards"; an equal time is kept, as charts.series does. Values and
-- times must be finite numbers.
--
-- One disk job is in flight at a time, in the order asked (open, flush, query, ...). So a query
-- never races a write: when it starts, every sample is either on disk or still buffered here,
-- and the result is the disk records followed by the buffered ones.
--
-- A write that fails (or times out) puts its samples back and is retried with the next flush.
-- Each write carries every file's length as of the last confirmed write, and the worker drops
-- what lies past it before appending, so a retry never duplicates records that a timed-out
-- attempt did write. While writes keep failing a series buffers at most `max_buffered`
-- samples; older ones are dropped and counted.
--
-- Boundaries: the main-thread half. It owns buffers, rollup buckets still filling, the segment
-- index and retention decisions; `recorder.store` does the I/O on a worker. Pass `jobs` in.
local Format = require("modules.recorder.format")
local Rollup = require("modules.recorder.rollup")

local Recorder = {}
Recorder.__index = Recorder

local STORE = "modules.recorder.store"

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function finite(x)
  return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

--- opts: jobs (a modules.core.jobs, required), dir (an absolute directory, required),
--- retention = { days | seconds, bytes } (default: keep everything), flush_every (seconds,
--- default 5), flush_samples (default 4096), span (seconds per segment file, default 86400),
--- rollups (bucket widths in seconds, default { 60, 3600 }; false for none), timeout (seconds
--- a disk job may take, default 30), clock (seconds, default love.timer.getTime),
--- max_buffered (unwritten samples kept per series while writes fail, default 100000: past
--- it the oldest are dropped, a sixteenth of the limit at a time, counted in
--- `stats().dropped` and reported through `log`), log (function(event, fields), default
--- `modules.core.log.warn`).
function Recorder.new(opts)
  opts = opts or {}
  assert(opts.jobs, "Recorder.new needs jobs (a modules.core.jobs)")
  assert(type(opts.dir) == "string" and opts.dir ~= "", "Recorder.new needs dir, an absolute directory")
  local widths = opts.rollups == false and {} or (opts.rollups or { 60, 3600 })
  local retention = opts.retention or {}
  local self = setmetatable({
    jobs = opts.jobs, dir = opts.dir:gsub("[/\\]+$", ""), span = opts.span or 86400, widths = widths,
    flush_every = opts.flush_every or 5, flush_samples = opts.flush_samples or 4096,
    keep_seconds = retention.seconds or (retention.days and retention.days * 86400) or nil,
    keep_bytes = retention.bytes, timeout = opts.timeout or 30, clock = opts.clock or default_clock,
    max_buffered = opts.max_buffered or 100000,
    log = opts.log or function(event, fields) require("modules.core.log").warn(event, fields) end,
    by_name = {}, used = {}, queue = {}, current = nil, early = {},
    ready = false, closed = false, pending = 0, dirty = false, deletes = {}, flush_queued = false,
    counters = { pushed = 0, rejected = 0, written = 0, flushes = 0, repaired = 0, rebuilt = 0, dropped = 0,
      stale = 0 },
  }, Recorder)
  self.last_flush = self.clock()
  self:_check_widths()
  self:_enqueue({ start = Recorder._open_start, finish = Recorder._open_finish })
  self:_pump()
  return self
end

function Recorder:_check_widths()
  for _, w in ipairs(self.widths) do
    assert(type(w) == "number" and w > 0 and self.span % w == 0,
      "recorder: every rollup width must divide the segment span (" .. tostring(w) .. ", " .. self.span .. ")")
  end
end

-- The op queue: one disk job at a time. An op's `start(self, op)` returns a store function name
-- and its arguments, or nil when it finished without one; `finish(self, op, job)` collects.
function Recorder:_enqueue(op)
  self.queue[#self.queue + 1] = op
end

function Recorder:_pump()
  while true do
    local current = self.current
    if current then
      if not current.job.done then return end
      self.current = nil
      current.op.finish(self, current.op, current.job)
    end
    local op = table.remove(self.queue, 1)
    if not op then return end
    local fn, args = op.start(self, op)
    if fn then
      self.current = { op = op, job = self.jobs:run(STORE, fn, args, { timeout = self.timeout }) }
    end
  end
end

local function new_series(self, name, safe)
  -- lengths: each file's bytes as of the last confirmed write ({ [start] = { [resolution] = bytes } }),
  -- sent with every write so a retry replaces what an unconfirmed attempt left (`store.append`).
  local s = { name = name, safe = safe, segments = {}, has = {}, sizes = {}, lengths = {}, t = {}, v = {},
    rollups = {}, dropped = 0 }
  for _, w in ipairs(self.widths) do s.rollups[w] = Rollup.new(w) end
  self.by_name[name] = s
  self.used[safe] = true
  return s
end

function Recorder:_open_start()
  return "open", { dir = self.dir, span = self.span, rollups = self.widths }
end

function Recorder._open_finish(self, _, job)
  if not job.ok then
    self.error = "cannot open " .. self.dir .. ": " .. tostring(job.error)
    self.broken = true
    return
  end
  local result = job.result
  self.span = result.span
  local ok, why = pcall(self._check_widths, self)
  if not ok then
    self.error, self.broken = tostring(why), true
    return
  end
  self.counters.rebuilt = result.rebuilt or 0
  for _, item in ipairs(result.series) do
    local s = new_series(self, item.name, item.safe)
    s.segments = item.segments
    for _, start in ipairs(item.segments) do s.has[start] = true end
    for start, bytes in pairs(item.sizes) do s.sizes[start] = bytes end
    for start, lengths in pairs(item.lengths or {}) do s.lengths[start] = lengths end
    s.last_t = item.last_t
    for _, w in ipairs(self.widths) do s.rollups[w] = Rollup.new(w, item.open and item.open[w]) end
  end
  self.ready = true
  local early = self.early
  self.early = {}
  self.counters.pushed = self.counters.pushed - #early
  for _, sample in ipairs(early) do self:push(sample[1], sample[2], sample[3]) end
  self:_retain()
end

--- Buffer one sample of series `name` at time `t`. Returns true, or false and why (not a
--- finite number, time went backwards, closed). Before the directory has been opened the
--- sample is held and checked when it is; a refusal then shows in `stats().rejected`.
function Recorder:push(name, t, value)
  if self.closed then return false, "the recorder is closed" end
  if self.broken then return false, self.error end
  if type(name) ~= "string" or name == "" then return false, "series name must be a non-empty string" end
  if not finite(t) then return false, "time is not a finite number" end
  if not finite(value) then return false, "value is not a finite number" end
  self.counters.pushed = self.counters.pushed + 1
  if not self.ready then
    self.early[#self.early + 1] = { name, t, value }
    return true
  end
  local s = self.by_name[name]
  if not s then
    local safe = Format.safe_name(name)
    local base, n = safe, 1
    while self.used[safe] do n = n + 1; safe = base .. "-" .. n end
    s = new_series(self, name, safe)
    self.dirty = true
  end
  if s.last_t and t < s.last_t then
    self.counters.rejected = self.counters.rejected + 1
    return false, "time went backwards"
  end
  local seg = Format.segment(t, self.span)
  if not s.has[seg] then
    s.has[seg] = true
    s.segments[#s.segments + 1] = seg
    s.sizes[seg] = s.sizes[seg] or 0
    self.dirty = true
  end
  local n = #s.t + 1
  s.t[n], s.v[n] = t, value
  s.last_t = t
  self.pending = self.pending + 1
  for _, w in ipairs(self.widths) do Rollup.add(s.rollups[w], t, value) end
  if n > self.max_buffered then self:_trim(s) end
  return true
end

-- A series holds more unwritten samples than `max_buffered` (the disk has been failing): drop
-- the oldest, a sixteenth of the limit at a time so a full buffer is not shifted on every push.
-- Counted here; reported through `log` once per write attempt (`_report_drops`).
function Recorder:_trim(s)
  local n = #s.t
  if n <= self.max_buffered then return end
  local drop = math.min(n, n - self.max_buffered + math.floor(self.max_buffered / 16))
  local ts, vs = {}, {}
  for k = drop + 1, n do ts[k - drop], vs[k - drop] = s.t[k], s.v[k] end
  s.t, s.v = ts, vs
  self.pending = self.pending - drop
  self.counters.dropped = self.counters.dropped + drop
  s.dropped = s.dropped + drop
end

function Recorder:_report_drops()
  for _, name in ipairs(self:series()) do
    local s = self.by_name[name]
    if s.dropped > 0 then
      self.log("recorder_dropped", { series = name, dropped = s.dropped, max_buffered = self.max_buffered,
        error = self.error })
      s.dropped = 0
    end
  end
end

-- The confirmed length of every file this batch appends to, for `store.write`'s `expect`.
local function expected(self, s, entry)
  local expect = {}
  local function note(ts, resolution)
    for i = 1, #ts do
      local seg = Format.segment(ts[i], self.span)
      expect[seg] = expect[seg] or {}
      if not expect[seg][resolution] then
        expect[seg][resolution] = (s.lengths[seg] and s.lengths[seg][resolution]) or 0
      end
    end
  end
  note(entry.t, Format.RAW)
  for _, w in ipairs(self.widths) do note(entry.rollups[w].t, w) end
  return expect
end

function Recorder:_manifest()
  local list = {}
  for _, name in ipairs(self:series()) do
    local s = self.by_name[name]
    list[#list + 1] = { name = name, dir = s.safe, segments = s.segments }
  end
  return { span = self.span, series = list }
end

function Recorder._flush_start(self, op)
  self.flush_queued = false
  self:_report_drops()
  if self.broken then return nil end
  local entries, owners = {}, {}
  for _, name in ipairs(self:series()) do
    local s = self.by_name[name]
    local rollups, any = {}, #s.t > 0
    for _, w in ipairs(self.widths) do
      rollups[w] = Rollup.take(s.rollups[w])
      if #rollups[w].t > 0 then any = true end
    end
    if any then
      entries[#entries + 1] = { safe = s.safe, t = s.t, v = s.v, rollups = rollups }
      entries[#entries].expect = expected(self, s, entries[#entries])
      owners[#owners + 1] = s
      s.t, s.v = {}, {}
    end
  end
  if #entries == 0 and not self.dirty and #self.deletes == 0 then return nil end
  local manifest = self.dirty and self:_manifest() or nil
  self.dirty = false
  local deletes = self.deletes
  self.deletes = {}
  op.entries, op.owners, op.manifest, op.deletes = entries, owners, manifest, deletes
  self.pending = 0
  return "write", { dir = self.dir, span = self.span, widths = self.widths, manifest = manifest,
    series = entries, deletes = deletes }
end

function Recorder._flush_finish(self, op, job)
  local result = job.ok and job.result or { done = 0, error = job.error, sizes = {} }
  local done = result.done or 0
  for i, entry in ipairs(op.entries) do
    local s = op.owners[i]
    if i <= done then
      for start, bytes in pairs(result.sizes[i] or {}) do
        if s.has[start] then s.sizes[start] = bytes end
      end
      for start, lengths in pairs(result.lengths and result.lengths[i] or {}) do
        if s.has[start] then
          s.lengths[start] = s.lengths[start] or {}
          for resolution, bytes in pairs(lengths) do s.lengths[start][resolution] = bytes end
        end
      end
      self.counters.written = self.counters.written + #entry.t
    else
      -- Not written: put the samples back in front of what arrived since, and try again.
      local ts, vs = entry.t, entry.v
      for k = 1, #s.t do ts[#ts + 1], vs[#vs + 1] = s.t[k], s.v[k] end
      s.t, s.v = ts, vs
      self.pending = self.pending + #entry.t
      for _, w in ipairs(self.widths) do Rollup.restore(s.rollups[w], entry.rollups[w]) end
      self:_trim(s)
    end
  end
  if result.error then
    self.error = result.error
    if op.manifest then self.dirty = true end
    for _, gone in ipairs(op.deletes) do self.deletes[#self.deletes + 1] = gone end
  else
    self.error = nil
  end
  self.counters.flushes = self.counters.flushes + 1
  self.counters.repaired = self.counters.repaired + (result.repaired or 0)
  self.counters.stale = self.counters.stale + (result.stale or 0)
  self.last_flush_seconds, self.last_flush_samples = result.seconds, result.samples
  self.last_flush = self.clock()
  self:_retain()
end

--- Write everything buffered now, instead of at the next `flush_every`. The write is queued
--- behind any disk job already asked for; it does not block.
function Recorder:flush()
  if self.flush_queued then return end
  self.flush_queued = true
  self:_enqueue({ start = Recorder._flush_start, finish = Recorder._flush_finish })
  self:_pump()
end

-- Drop segments past the retention limits: the oldest first, never a series' newest.
function Recorder:_retain()
  local function drop(s)
    local start = table.remove(s.segments, 1)
    s.has[start] = nil
    local bytes = s.sizes[start] or 0
    s.sizes[start] = nil
    s.lengths[start] = nil
    self.deletes[#self.deletes + 1] = { safe = s.safe, start = start }
    self.dirty = true
    return bytes
  end
  if self.keep_seconds then
    for _, s in pairs(self.by_name) do
      if s.last_t then
        local cutoff = s.last_t - self.keep_seconds
        while #s.segments > 1 and s.segments[1] + self.span <= cutoff do drop(s) end
      end
    end
  end
  if self.keep_bytes then
    local total = self:bytes()
    while total > self.keep_bytes do
      local oldest
      for _, s in pairs(self.by_name) do
        if #s.segments > 1 and (not oldest or s.segments[1] < oldest.segments[1]
          or (s.segments[1] == oldest.segments[1] and s.name < oldest.name)) then oldest = s end
      end
      if not oldest then break end
      total = total - drop(oldest)
    end
  end
end

--- Bytes on disk, over every series and resolution, as of the last write.
function Recorder:bytes()
  local total = 0
  for _, s in pairs(self.by_name) do
    for _, bytes in pairs(s.sizes) do total = total + bytes end
  end
  return total
end

--- Call once per frame: pumps `jobs`, collects finished disk jobs, starts the next, and
--- flushes when `flush_every` seconds or `flush_samples` samples have built up.
function Recorder:update()
  self.jobs:update()
  self:_pump()
  if self.ready and not self.closed and not self.flush_queued then
    local due = self.pending >= self.flush_samples
      or ((self.pending > 0 or self.dirty or #self.deletes > 0) and self.clock() - self.last_flush >= self.flush_every)
    if due then self:flush() end
  end
end

-- Which resolution a query reads: "raw" (or 0), a rollup width, or "auto": the finest whose
-- point count over the range is at most `points` (raw counted as one sample a second).
local function resolve(self, q, t0, t1)
  local r = q.resolution
  if r == nil or r == "auto" then
    local points = q.points or 2000
    local span = (t1 - t0)
    if span ~= span or span == math.huge then span = math.huge end
    if span <= points or #self.widths == 0 then return Format.RAW end
    local widths = {}
    for i, w in ipairs(self.widths) do widths[i] = w end
    table.sort(widths)
    for _, w in ipairs(widths) do
      if span / w <= points then return w end
    end
    return widths[#widths]
  end
  if r == "raw" or r == 0 then return Format.RAW end
  for _, w in ipairs(self.widths) do
    if w == r then return w end
  end
  return nil, "no rollup of width " .. tostring(r) .. " (have: raw, " .. table.concat(self.widths, ", ") .. ")"
end

local function done(handle, ok, value)
  handle.done, handle.ok = true, ok
  if ok then handle.result = value else handle.error = value end
end

-- The samples or buckets still in memory, in [t0, t1]: newer than anything on disk.
local function buffered(self, s, resolution, t0, t1)
  if resolution == Format.RAW then
    local out = { t = {}, v = {} }
    for i = 1, #s.t do
      local t = s.t[i]
      if t >= t0 and t <= t1 then out.t[#out.t + 1], out.v[#out.v + 1] = t, s.v[i] end
    end
    return out
  end
  local state = s.rollups[resolution]
  local out = { t = {}, min = {}, max = {}, sum = {}, count = {} }
  local from = Format.segment(t0, resolution)
  local function add(t, a, b, sum, count)
    if t >= from and t <= t1 then
      local n = #out.t + 1
      out.t[n], out.min[n], out.max[n], out.sum[n], out.count[n] = t, a, b, sum, count
    end
  end
  local c = state.closed
  for i = 1, #c.t do add(c.t[i], c.min[i], c.max[i], c.sum[i], c.count[i]) end
  local open = Rollup.open(state)
  if open then add(open.t, open.min, open.max, open.sum, open.count) end
  return out
end

local function append_buffered(result, extra, resolution)
  local n = #result.t
  for i = 1, #extra.t do
    n = n + 1
    result.t[n] = extra.t[i]
    if resolution == Format.RAW then
      result.v[n] = extra.v[i]
    else
      result.min[n], result.max[n] = extra.min[i], extra.max[i]
      result.mean[n], result.samples[n] = extra.sum[i] / extra.count[i], extra.count[i]
    end
  end
  result.count = n
end

-- Put a result into a series-like object (anything with push(t, v)). A charts Series that
-- already holds newer samples keeps them: the loaded ones go in front.
local function fill(into, result, field)
  local values = result.resolution == "raw" and result.v or result[field or "mean"]
  local existing
  if into.count and into.slice and into.clear and into:count() > 0 then
    existing = into:slice()
    into:clear()
  end
  local first = existing and existing.t[1]
  for i = 1, #result.t do
    local t = result.t[i]
    if first and t >= first then break end
    into:push(t, values[i])
  end
  if existing then
    for i = 1, #existing.t do into:push(existing.t[i], existing.v[i]) end
  end
end

function Recorder._query_start(self, op)
  local q, handle = op.q, op.handle
  if self.broken then
    done(handle, false, self.error)
    return nil
  end
  local s = self.by_name[q.series]
  local t0, t1 = q.t0 or -math.huge, q.t1 or math.huge
  if q.window then
    t1 = q.t1 or (s and s.last_t) or 0
    t0 = t1 - q.window
  end
  local resolution, why = resolve(self, q, t0 == -math.huge and ((s and s.segments[1]) or 0) or t0,
    t1 == math.huge and ((s and s.last_t) or 0) or t1)
  if not resolution then
    done(handle, false, why)
    return nil
  end
  op.resolution, op.t0, op.t1 = resolution, t0, t1
  if not s then
    op.finish(self, op, { ok = true, result = { count = 0 } })
    return nil
  end
  op.extra = buffered(self, s, resolution, t0, t1)
  local segments = {}
  for _, start in ipairs(s.segments) do
    if start <= t1 and start + self.span > t0 then segments[#segments + 1] = start end
  end
  if #segments == 0 then
    op.finish(self, op, { ok = true, result = { count = 0 } })
    return nil
  end
  return "read", { dir = self.dir, safe = s.safe, segments = segments, resolution = resolution, t0 = t0, t1 = t1 }
end

function Recorder._query_finish(self, op, job)
  local handle = op.handle
  if not job.ok then
    done(handle, false, job.error)
    return
  end
  local read = job.result
  local started = self.clock()
  local result = Format.decode(read.data, read.count or 0, op.resolution)
  result.series = op.q.series
  result.resolution = op.resolution == Format.RAW and "raw" or op.resolution
  result.t0, result.t1 = op.t0, op.t1
  result.count = read.count or 0
  result.bytes = read.bytes or 0
  result.read_seconds = read.seconds
  if op.extra then append_buffered(result, op.extra, op.resolution) end
  if op.q.into then fill(op.q.into, result, op.q.field) end
  result.decode_seconds = self.clock() - started
  done(handle, true, result)
end

--- Ask for a series' history. q: series (name), t0, t1 (seconds; omitted = everything) or
--- window (the last `window` seconds up to the newest sample), resolution ("raw", a rollup
--- width such as 60 or 3600, or "auto", the default: the finest with at most q.points points,
--- default 2000), into (a charts Series, or anything with push(t, v), to fill), field (for a
--- rollup into a series: "mean", "min" or "max"; default "mean").
--- Returns a handle: { done, ok, result, error }. result: raw { resolution = "raw", t = {},
--- v = {}, count } or rollup { resolution = width, t = {bucket starts}, min, max, mean,
--- samples (per bucket), count }, plus series, t0, t1, bytes, read_seconds, decode_seconds.
function Recorder:query(q)
  assert(type(q) == "table" and type(q.series) == "string", "recorder:query needs { series = name }")
  local handle = { done = false, series = q.series }
  self:_enqueue({ q = q, handle = handle, start = Recorder._query_start, finish = Recorder._query_finish })
  self:_pump()
  return handle
end

--- Fill a charts Series from history, typically once on start so a chart opens with the
--- past already drawn. opts: series (name; default series_obj.name), window (seconds back
--- from the newest sample; default everything), resolution (default "auto" with points =
--- the series' capacity), field. Samples it already holds are kept after the loaded ones.
--- Returns the query handle.
function Recorder:load_into(series_obj, opts)
  opts = opts or {}
  local name = opts.series or series_obj.name
  assert(type(name) == "string", "recorder:load_into needs a series name (opts.series or series_obj.name)")
  return self:query({ series = name, window = opts.window, t0 = opts.t0, t1 = opts.t1,
    resolution = opts.resolution, points = opts.points or (series_obj.capacity and series_obj:capacity()),
    into = series_obj, field = opts.field })
end

--- The names of the recorded series, sorted.
function Recorder:series()
  local names = {}
  for name in pairs(self.by_name) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- One series' extent: { name, last_t, first_segment, segments, bytes, pending }, or nil.
function Recorder:info(name)
  local s = self.by_name[name]
  if not s then return nil end
  local bytes = 0
  for _, b in pairs(s.sizes) do bytes = bytes + b end
  return { name = name, last_t = s.last_t, first_segment = s.segments[1], segments = #s.segments,
    bytes = bytes, pending = #s.t }
end

--- Counters for a debug view: { ready, pending, series, pushed, rejected, written, flushes,
--- repaired (torn bytes dropped), rebuilt (rollup buckets recomputed on open), dropped
--- (unwritten samples dropped past `max_buffered`), stale (bytes of unconfirmed writes
--- replaced by their retry), bytes, last_flush_seconds, last_flush_samples, busy, queued, error }.
function Recorder:stats()
  local c = self.counters
  return {
    ready = self.ready, pending = self.pending + #self.early, series = #self:series(), pushed = c.pushed,
    rejected = c.rejected, written = c.written, flushes = c.flushes, repaired = c.repaired,
    rebuilt = c.rebuilt, dropped = c.dropped, stale = c.stale, bytes = self:bytes(), last_flush_seconds = self.last_flush_seconds,
    last_flush_samples = self.last_flush_samples, busy = self.current ~= nil, queued = #self.queue,
    error = self.error,
  }
end

--- Write what is buffered and wait for the disk jobs to finish, up to `timeout` seconds
--- (default 5). For quitting only: it blocks. Rollup buckets still filling are not written;
--- the next open rebuilds them from the raw records. Returns true when everything was written.
function Recorder:close(timeout)
  if self.closed then return true end
  self:flush()
  local deadline = default_clock() + (timeout or 5)
  while self.current or #self.queue > 0 do
    self.jobs:update()
    self:_pump()
    if default_clock() > deadline then break end
    if (self.current or #self.queue > 0) and love and love.timer and love.timer.sleep then love.timer.sleep(0.001) end
  end
  self.closed = true
  return self.current == nil and #self.queue == 0 and self.pending == 0 and not self.error
end

return Recorder
