-- recorder: the main-thread API over inline jobs (Jobs.new{threads = false}), so every disk
-- job finishes when it starts and the cases are deterministic. The thread path is
-- worker_suite.lua.
local Jobs = require("modules.core.jobs")
local Recorder = require("modules.recorder")
local Series = require("modules.charts.series")
local Scratch = require("modules.recorder.tests.scratch")

local DAY = 86400

-- Lists compared by value, with the first difference in the message.
local function list(a)
  local parts = {}
  for i = 1, #a do parts[i] = tostring(a[i]) end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function clock()
  local c = { now = 0 }
  c.fn = function() return c.now end
  return c
end

local function open(dir, opts)
  opts = opts or {}
  local c = opts.clock_obj or clock()
  local rec = Recorder.new({ jobs = Jobs.new({ threads = false }), dir = dir, clock = c.fn,
    retention = opts.retention, span = opts.span, rollups = opts.rollups, flush_every = opts.flush_every,
    flush_samples = opts.flush_samples })
  return rec, c
end

local function query(rec, q)
  local h = rec:query(q)
  rec:update()
  assert(h.done, "an inline query finishes at once")
  assert(h.ok, tostring(h.error))
  return h.result
end

return function(t)
  t.test("round trip: what is pushed and flushed reads back exactly", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    t.ok(rec.ready, "inline jobs open at once")
    for i = 0, 99 do t.ok(rec:push("room1", 1000 + i, 20 + i * 0.1)) end
    t.eq(rec:stats().pending, 100)
    rec:flush()
    t.eq(rec:stats().pending, 0); t.eq(rec:stats().written, 100); t.eq(rec:stats().error, nil)
    local r = query(rec, { series = "room1", resolution = "raw" })
    t.eq(r.resolution, "raw"); t.eq(r.count, 100)
    for i = 0, 99 do
      if r.t[i + 1] ~= 1000 + i or r.v[i + 1] ~= 20 + i * 0.1 then t.ok(false, "sample " .. i) end
    end
    t.eq(rec:bytes(), 16 + 100 * 16 + 16 + 40 * 2, "raw records, plus minutes 960 and 1020 (1080 is still filling)")
    Scratch.remove(dir)
  end)

  t.test("restart: a new recorder on the same folder reads back exactly what was flushed", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    local values = { 0.1, -1e-300, 1 / 3, 12345.678901234, -0.0, 2 ^ 53 }
    for i, v in ipairs(values) do rec:push("hall", 50 + i, v) end
    rec:push("Room1/temp °C", 60, 1)
    t.ok(rec:close(), "close flushes everything")
    t.eq(rec:push("hall", 99, 1), false, "a closed recorder refuses samples")
    local again = open(dir)
    t.eq(list(again:series()), list({ "Room1/temp °C", "hall" }), "both series, by their real names")
    local r = query(again, { series = "hall" })
    t.eq(r.count, #values)
    for i, v in ipairs(values) do t.eq(r.v[i], v, "value " .. i .. " to the bit"); t.eq(r.t[i], 50 + i) end
    t.eq(query(again, { series = "Room1/temp °C" }).v[1], 1)
    t.eq(again:info("hall").last_t, 56)
    Scratch.remove(dir)
  end)

  t.test("ordering: an older sample is refused, an equal time is kept, across a restart too", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    t.ok(rec:push("a", 10, 1))
    t.ok(rec:push("a", 10, 2), "equal time kept")
    local ok, why = rec:push("a", 9, 3)
    t.eq(ok, false); t.contains(why, "backwards")
    t.ok(rec:push("b", 5, 1), "another series has its own clock")
    t.eq(rec:push("a", 11, 0 / 0), false, "NaN")
    t.eq(rec:push("a", math.huge, 1), false, "infinite time")
    t.eq(rec:push("", 11, 1), false, "empty name")
    t.eq(rec:stats().rejected, 1)
    rec:close()
    local again = open(dir)
    t.eq(again:push("a", 9.5, 1), false, "older than what is on disk")
    t.ok(again:push("a", 10, 4), "equal to the newest on disk is kept")
    again:flush()
    local r = query(again, { series = "a" })
    t.eq(list(r.v), list({ 1, 2, 4 }))
    Scratch.remove(dir)
  end)

  t.test("query ranges are inclusive and include samples not yet flushed", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir, { flush_every = 1e9 })
    for i = 0, 199 do rec:push("s", i, i) end
    rec:flush()
    for i = 200, 249 do rec:push("s", i, i) end
    local r = query(rec, { series = "s", t0 = 190, t1 = 210, resolution = "raw" })
    t.eq(r.count, 21, "disk 190..199 then buffered 200..210")
    t.eq(r.t[1], 190); t.eq(r.t[21], 210)
    r = query(rec, { series = "s", window = 10, resolution = "raw" })
    t.eq(r.t[1], 239); t.eq(r.t[#r.t], 249, "window counts back from the newest sample")
    t.eq(query(rec, { series = "nobody" }).count, 0, "an unknown series is empty, not an error")
    t.eq(query(rec, { series = "s", t0 = 1000, t1 = 2000 }).count, 0)
    local h = rec:query({ series = "s", resolution = 17 })
    rec:update()
    t.eq(h.ok, false); t.contains(h.error, "no rollup of width 17")
    Scratch.remove(dir)
  end)

  t.test("resolution auto picks raw for short ranges and a rollup for long ones", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    for i = 0, DAY, 10 do rec:push("s", i, i % 100) end
    rec:flush()
    t.eq(query(rec, { series = "s", t0 = 0, t1 = 1800 }).resolution, "raw")
    t.eq(query(rec, { series = "s", t0 = 0, t1 = DAY / 2 }).resolution, 60)
    t.eq(query(rec, { series = "s", t0 = 0, t1 = DAY }).resolution, 60, "1440 minutes fit in 2000 points")
    t.eq(query(rec, { series = "s", t0 = 0, t1 = 7 * DAY }).resolution, 3600)
    t.eq(query(rec, { series = "s", t0 = 0, t1 = DAY, points = 100 }).resolution, 3600)
    t.eq(query(rec, { series = "s", resolution = "raw" }).count, DAY / 10 + 1)
    Scratch.remove(dir)
  end)

  -- Min, max, mean and count per bucket, straight from raw samples.
  local function buckets_of(raw, width)
    local out, index = {}, {}
    for i = 1, #raw.t do
      local b = math.floor(raw.t[i] / width) * width
      local e = index[b]
      if not e then
        e = { t = b, min = raw.v[i], max = raw.v[i], sum = 0, n = 0 }
        index[b] = e
        out[#out + 1] = e
      end
      e.min, e.max = math.min(e.min, raw.v[i]), math.max(e.max, raw.v[i])
      e.sum, e.n = e.sum + raw.v[i], e.n + 1
    end
    return out
  end

  local function same_as_raw(r, expected, label)
    t.eq(r.count, #expected, label .. ": bucket count")
    for i, e in ipairs(expected) do
      if r.t[i] ~= e.t or r.min[i] ~= e.min or r.max[i] ~= e.max or r.samples[i] ~= e.n
        or math.abs(r.mean[i] - e.sum / e.n) > 1e-9 then
        t.ok(false, label .. ": bucket " .. i .. " at " .. tostring(e.t) .. " differs")
        return
      end
    end
  end

  t.test("rollups match the raw data, flush after flush and across a restart mid-bucket", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir, { flush_samples = 97 })
    local seed = 7
    local function random()                          -- a small LCG: deterministic, no love.math
      seed = (seed * 1103515245 + 12345) % 2147483648
      return seed / 2147483648
    end
    local time = 0
    local function feed(n)
      for _ = 1, n do
        time = time + 1 + math.floor(random() * 30)
        rec:push("s", time, random() * 100 - 50)
        rec:update()
      end
    end
    feed(3000)
    rec:close()                                     -- in the middle of a minute and an hour
    rec = open(dir, { flush_samples = 97 })
    t.ok((rec.by_name.s.rollups[60].count or 0) > 0, "the minute still filling was rebuilt from raw")
    feed(2000)
    rec:flush()
    local raw = query(rec, { series = "s", resolution = "raw" })
    t.eq(raw.count, 5000)
    same_as_raw(query(rec, { series = "s", resolution = 60 }), buckets_of(raw, 60), "minutes")
    same_as_raw(query(rec, { series = "s", resolution = 3600 }), buckets_of(raw, 3600), "hours")
    local part = query(rec, { series = "s", t0 = 10000, t1 = 20000, resolution = 3600 })
    t.eq(part.t[1], 7200, "a rollup range starts at the bucket holding t0")
    rec:close()
    -- and once more from disk alone
    rec = open(dir)
    same_as_raw(query(rec, { series = "s", resolution = 60 }), buckets_of(raw, 60), "minutes after reopen")
    Scratch.remove(dir)
  end)

  t.test("a crash mid-write loses only the torn record; rollups are rebuilt to match raw", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    for i = 0, 299 do rec:push("s", i, i % 7) end
    rec:flush()                                      -- then the process dies: no close
    local path = dir .. "/s/0.raw"
    local bytes = Scratch.read(path)
    Scratch.write(path, bytes:sub(1, #bytes - 5))    -- the last record was half written
    Scratch.write(dir .. "/s/0.r60", Scratch.read(dir .. "/s/0.r60"):sub(1, 16 + 40 * 2))  -- two minutes made it
    local again = open(dir)
    t.eq(again:info("s").last_t, 298, "the torn record is not a sample")
    t.ok(again:push("s", 298.5, 1))
    again:flush()
    t.eq(again:stats().repaired, 11, "the torn tail was dropped before the append")
    local raw = query(again, { series = "s", resolution = "raw" })
    t.eq(raw.count, 300)
    t.eq(raw.t[299], 298); t.eq(raw.t[300], 298.5)
    same_as_raw(query(again, { series = "s", resolution = 60 }), buckets_of(raw, 60), "minutes")
    Scratch.remove(dir)
  end)

  t.test("retention by age deletes the oldest whole segments and their files", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir, { span = 3600, retention = { seconds = 2 * 3600 } })
    for h = 0, 5 do rec:push("s", h * 3600 + 10, h) end
    rec:flush()                                     -- retention decides after the write...
    rec:flush()                                     -- ...and the next write deletes
    local info = rec:info("s")
    t.eq(info.first_segment, 3 * 3600, "newest 5h+10s: segments ending at or before 3h+10s are gone")
    t.eq(info.segments, 3)
    t.ok(not Scratch.exists(dir .. "/s/0.raw") and not Scratch.exists(dir .. "/s/7200.raw"), "old files deleted")
    t.ok(not Scratch.exists(dir .. "/s/0.r60"), "with their rollups")
    t.ok(Scratch.exists(dir .. "/s/10800.raw"))
    t.eq(list(query(rec, { series = "s", resolution = "raw" }).v), list({ 3, 4, 5 }))
    rec:close()
    local again = open(dir)
    t.eq(again:info("s").segments, 3, "the manifest agrees after a restart")
    Scratch.remove(dir)
  end)

  t.test("retention by bytes drops the oldest segment of any series, never a series' newest", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir, { span = 3600, rollups = false, retention = { bytes = 1000 } })
    for h = 0, 3 do
      for i = 1, 10 do rec:push("a", h * 3600 + i, i) end
      for i = 1, 10 do rec:push("b", h * 3600 + 1800 + i, i) end
      rec:flush()
    end
    rec:flush()
    t.ok(rec:bytes() <= 1000, "under the cap: " .. rec:bytes())
    t.eq(rec:info("a").first_segment, 3 * 3600 - (rec:info("a").segments - 1) * 3600)
    t.ok(rec:info("a").segments >= 1 and rec:info("b").segments >= 1)
    t.ok(not Scratch.exists(dir .. "/a/0.raw") and not Scratch.exists(dir .. "/b/0.raw"), "the oldest went first")
    local tiny = open(Scratch.dir("rec"), { span = 3600, rollups = false, retention = { bytes = 1 } })
    for i = 1, 5 do tiny:push("x", i, i) end
    tiny:flush(); tiny:flush()
    t.eq(tiny:info("x").segments, 1, "a cap below one segment keeps the newest")
    Scratch.remove(tiny.dir)
    Scratch.remove(dir)
  end)

  t.test("load_into prefills a charts Series and keeps samples it already holds", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    for i = 0, 599 do rec:push("temp", i, i * 0.5) end
    rec:close()
    rec = open(dir)
    local chart = Series.new({ name = "temp", capacity = 1000 })
    chart:push(600, 300); rec:push("temp", 600, 300)     -- a live reading arrived first
    local h = rec:load_into(chart, { window = 100 })
    rec:update()
    t.ok(h.done and h.ok, tostring(h.error))
    t.eq(chart:count(), 101, "500..599 from history, then the live 600 kept after it")
    local first_t, first_v = chart:at(1)
    t.eq(first_t, 500); t.eq(first_v, 250)
    t.eq(select(2, chart:at(chart:count())), 300)
    local long = Series.new({ name = "temp", capacity = 20 })
    rec:load_into(long, {})
    rec:update()
    t.eq(long:count(), 11, "600 seconds into 20 points: the ten minutes, then the open one")
    t.eq(long:last(), 300, "minute 600's mean is its one sample")
    local into = Series.new({ capacity = 100 })
    query(rec, { series = "temp", t0 = 0, t1 = 9, resolution = "raw", into = into })
    t.eq(into:count(), 10, "query{into} fills a series too")
    Scratch.remove(dir)
  end)

  t.test("flushes come every flush_every seconds or flush_samples samples", function()
    local dir = Scratch.dir("rec")
    local rec, c = open(dir, { flush_every = 5, flush_samples = 50 })
    rec:push("s", 1, 1)
    rec:update()
    t.eq(rec:stats().flushes, 0, "not yet")
    c.now = 5
    rec:update()
    t.eq(rec:stats().flushes, 1, "five seconds later")
    for i = 2, 51 do rec:push("s", i, i) end
    rec:update()
    t.eq(rec:stats().flushes, 2, "fifty samples")
    rec:update()
    t.eq(rec:stats().flushes, 2, "nothing to write, nothing written")
    Scratch.remove(dir)
  end)

  t.test("samples pushed before the folder is open are kept, checked and written", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    rec:push("s", 5, 1)
    rec:close()
    -- Jobs that finish only on update, so there is a moment before the folder is open.
    local slow = { pending = {} }
    function slow:run(module, fn, args, opts)
      local job = { done = false }
      self.pending[#self.pending + 1] = { job = job, module = module, fn = fn, args = args }
      return job
    end
    function slow:update()
      for _, p in ipairs(self.pending) do
        p.job.result = require(p.module)[p.fn](p.args)
        p.job.ok, p.job.done = true, true
      end
      self.pending = {}
    end
    local later = Recorder.new({ jobs = slow, dir = dir })
    t.eq(later.ready, false)
    t.ok(later:push("s", 6, 2))
    t.ok(later:push("s", 4, 3), "accepted for now: the disk is not read yet")
    later:update()
    t.ok(later.ready)
    t.eq(later:stats().rejected, 1, "the sample older than the disk was refused once it was known")
    later:flush(); later:update()
    t.eq(list(query(later, { series = "s" }).v), list({ 1, 2 }))
    Scratch.remove(dir)
  end)

  t.test("many series each get their own safe folder", function()
    local dir = Scratch.dir("rec")
    local rec = open(dir)
    local names = { "home/room1/temperature", "Home/Room1/Temperature", "a b", "../escape" }
    for i, name in ipairs(names) do rec:push(name, 1, i) end
    rec:close()
    local again = open(dir)
    t.eq(#again:series(), 4)
    for i, name in ipairs(names) do t.eq(list(query(again, { series = name }).v), list({ i }), name) end
    t.ok(not Scratch.exists(dir .. "/../escape"), "no path escapes the folder")
    Scratch.remove(dir)
  end)

  -- Inline jobs whose disk writes can be made to report failure: `mode.write` = "lost" runs the
  -- write and then reports it failed (a timeout while the worker went on and finished), "fail"
  -- reports failure without writing (a disk that refuses).
  local function faulty_jobs(mode)
    local jobs = Jobs.new({ threads = false })
    local run = jobs.run
    jobs.run = function(self, module, fn, args, opts)
      if fn == "write" and mode.write == "fail" then
        return { done = true, ok = false, error = "the disk refused" }
      end
      local job = run(self, module, fn, args, opts)
      if fn == "write" and mode.write == "lost" then
        job.ok, job.result, job.error = false, nil, "the job did not finish in 30s"
      end
      return job
    end
    return jobs
  end

  t.test("a write that timed out but did reach the disk is retried without duplicating records", function()
    local dir = Scratch.dir("rec")
    local mode = { write = "lost" }
    local rec = Recorder.new({ jobs = faulty_jobs(mode), dir = dir, clock = function() return 0 end })
    for i = 1, 5 do rec:push("s", 100 + i, i) end
    rec:flush()
    t.eq(rec:stats().pending, 5, "the samples went back to the buffer")
    mode.write = nil
    rec:push("s", 106, 6)
    rec:push("other", 1, 1)
    rec:flush()
    t.eq(rec:stats().pending, 0)
    t.eq(rec:stats().error, nil)
    t.eq(list(query(rec, { series = "s", resolution = "raw" }).v), list({ 1, 2, 3, 4, 5, 6 }))
    t.ok((rec:stats().stale or 0) > 0, "the unconfirmed records were replaced")
    rec:close()
    local again = open(dir)
    t.eq(list(query(again, { series = "s", resolution = "raw" }).v), list({ 1, 2, 3, 4, 5, 6 }),
      "and the disk holds each record once")
    local minutes = query(again, { series = "s", resolution = 60 })
    t.eq(minutes.samples[1], 6, "the minute rollup counted each sample once")
    Scratch.remove(dir)
  end)

  t.test("while writes fail a series buffers at most max_buffered samples, dropping the oldest", function()
    local dir = Scratch.dir("rec")
    local mode = { write = "fail" }
    local logged = {}
    local rec = Recorder.new({ jobs = faulty_jobs(mode), dir = dir, clock = function() return 0 end,
      max_buffered = 32, log = function(event, fields) logged[#logged + 1] = { event = event, fields = fields } end })
    for i = 1, 100 do
      rec:push("s", i, i)
      if i % 10 == 0 then rec:flush() end
    end
    t.ok(rec:info("s").pending <= 32, "buffered " .. rec:info("s").pending)
    t.eq(rec:stats().dropped + rec:info("s").pending, 100, "every sample is written, buffered or counted")
    t.eq(rec:stats().pending, rec:info("s").pending)
    t.ok(#logged >= 1, "the drop was logged")
    t.eq(logged[1].event, "recorder_dropped"); t.eq(logged[1].fields.series, "s")
    t.contains(tostring(logged[1].fields.error), "the disk refused")
    mode.write = nil
    rec:flush()
    local r = query(rec, { series = "s", resolution = "raw" })
    t.eq(r.v[#r.v], 100, "the newest samples were kept")
    t.eq(rec:info("s").pending, 0, "and written once the disk came back")
    t.eq(r.count + rec:stats().dropped, 100)
    Scratch.remove(dir)
  end)
end
