-- recorder.store: the disk work, called directly (no thread), in a scratch directory.
local Store = require("modules.recorder.store")
local Format = require("modules.recorder.format")
local Scratch = require("modules.recorder.tests.scratch")

local SPAN = 3600

local function samples(from, to, step)
  local ts, vs = {}, {}
  for time = from, to, step or 1 do ts[#ts + 1], vs[#vs + 1] = time, time * 0.25 end
  return ts, vs
end

local function manifest(segments)
  return { span = SPAN, series = { { name = "Temp", dir = "temp-x", segments = segments } } }
end

local function write(dir, ts, vs, segments, extra)
  local args = { dir = dir, span = SPAN, widths = { 60 }, manifest = manifest(segments),
    series = { { safe = "temp-x", t = ts, v = vs } } }
  for k, v in pairs(extra or {}) do args[k] = v end
  return Store.write(args)
end

local function read_all(dir, segments, t0, t1, resolution)
  local r = Store.read({ dir = dir, safe = "temp-x", segments = segments, resolution = resolution or 0, t0 = t0, t1 = t1 })
  return Format.decode(r.data, r.count, resolution or 0), r
end

return function(t)
  t.test("write then read gives back exactly the records in range, across segments", function()
    local dir = Scratch.dir("store")
    Store.open({ dir = dir, span = SPAN, rollups = { 60 } })
    local ts, vs = samples(3000, 4200)
    local result = write(dir, ts, vs, { 0, 3600 })
    t.eq(result.error, nil)
    t.eq(result.done, 1); t.eq(result.samples, #ts)
    t.eq(result.sizes[1][0], 16 + 600 * 16, "the first segment holds 3000..3599")
    t.ok(Scratch.exists(dir .. "/temp-x/3600.raw"))
    local out = read_all(dir, { 0, 3600 }, 3590, 3610)
    t.eq(#out.t, 21, "both ends inclusive")
    t.eq(out.t[1], 3590); t.eq(out.t[21], 3610); t.eq(out.v[11], 3600 * 0.25)
    t.eq(#read_all(dir, { 0, 3600 }).t, #ts, "no bounds means everything")
    t.eq(read_all(dir, { 0, 3600 }, 5000, 6000).count, nil)
    local _, r = read_all(dir, { 0, 3600 }, 5000, 6000)
    t.eq(r.count, 0); t.eq(r.data, nil)
    Scratch.remove(dir)
  end)

  t.test("a torn last record is ignored by readers and dropped by the next append", function()
    local dir = Scratch.dir("store")
    local ts, vs = samples(0, 9)
    write(dir, ts, vs, { 0 })
    local path = dir .. "/temp-x/0.raw"
    local bytes = Scratch.read(path)
    Scratch.write(path, bytes .. Format.pack_raw({ 10 }, { 99 }):sub(1, 7))  -- the process died mid-record
    t.eq(#read_all(dir, { 0 }).t, 10, "the torn tail is not a record")
    local more_t, more_v = samples(11, 12)
    local result = write(dir, more_t, more_v, { 0 })
    t.eq(result.repaired, 7, "seven torn bytes dropped")
    local out = read_all(dir, { 0 })
    t.eq(#out.t, 12)
    t.eq(out.t[11], 11, "the next record follows the last whole one, aligned")
    t.eq((#Scratch.read(path) - 16) % 16, 0)
    Scratch.remove(dir)
  end)

  t.test("a torn header or a listed but missing segment reads as empty and is rewritten", function()
    local dir = Scratch.dir("store")
    local ts, vs = samples(0, 4)
    write(dir, ts, vs, { 0 })
    Scratch.write(dir .. "/temp-x/0.raw", "AILR")
    t.eq(#read_all(dir, { 0, 3600 }).t, 0, "torn header, and a segment the index lists that was never written")
    write(dir, ts, vs, { 0 })
    t.eq(#read_all(dir, { 0 }).t, 5, "rewritten with a fresh header")
    Scratch.remove(dir)
  end)

  t.test("open finds each series' newest sample and rebuilds missing rollup buckets from raw", function()
    local dir = Scratch.dir("store")
    local ts, vs = samples(0, 299)                           -- five minutes, no rollups written
    write(dir, ts, vs, { 0 })
    local opened = Store.open({ dir = dir, span = SPAN, rollups = { 60 } })
    t.eq(opened.span, SPAN)
    t.eq(#opened.series, 1)
    local s = opened.series[1]
    t.eq(s.name, "Temp"); t.eq(s.safe, "temp-x"); t.eq(s.last_t, 299)
    t.eq(opened.rebuilt, 4, "minutes 0..3 closed; minute 4 is still filling")
    t.eq(s.open[60].t, 240); t.eq(s.open[60].count, 60)
    local r = read_all(dir, { 0 }, nil, nil, 60)
    t.eq(#r.t, 4)
    t.eq(r.min[2], 60 * 0.25); t.eq(r.max[2], 119 * 0.25); t.eq(r.samples[2], 60)
    local again = Store.open({ dir = dir, span = SPAN, rollups = { 60 } })
    t.eq(again.rebuilt, 0, "a second open has nothing to rebuild")
    t.eq(#read_all(dir, { 0 }, nil, nil, 60).t, 4, "and writes no duplicates")
    t.ok(s.sizes[0] > 0)
    Scratch.remove(dir)
  end)

  t.test("the manifest is written before the records, and deleted segments lose their files", function()
    local dir = Scratch.dir("store")
    local ts, vs = samples(0, 7199, 60)
    write(dir, ts, vs, { 0, 3600 })
    t.ok(Scratch.exists(dir .. "/recorder.json"))
    t.ok(Scratch.exists(dir .. "/temp-x/0.raw"))
    local result = Store.write({ dir = dir, span = SPAN, widths = { 60 }, manifest = manifest({ 3600 }),
      series = {}, deletes = { { safe = "temp-x", start = 0 } } })
    t.eq(result.error, nil)
    t.ok(not Scratch.exists(dir .. "/temp-x/0.raw"), "the deleted segment's file is gone")
    t.ok(Scratch.exists(dir .. "/temp-x/3600.raw"), "the kept one is not")
    local opened = Store.open({ dir = dir, span = SPAN, rollups = { 60 } })
    t.eq(#opened.series[1].segments, 1)
    t.eq(opened.series[1].segments[1], 3600)
    Scratch.remove(dir)
  end)

  t.test("a write that cannot reach the disk reports how far it got", function()
    local result = Store.write({ dir = "/proc/ai-wright-recorder-cannot-write", span = SPAN, widths = {},
      manifest = manifest({ 0 }), series = { { safe = "temp-x", t = { 1 }, v = { 1 } } } })
    t.ok(result.error ~= nil, "an error, not a raise")
    t.eq(result.done, 0)
  end)

  t.test("expect drops records past the last confirmed length, and a cancelled write stops", function()
    local dir = Scratch.dir("store")
    Store.open({ dir = dir, span = SPAN, rollups = { 60 } })
    local ts, vs = samples(10, 14)
    local first = write(dir, ts, vs, { 0 })
    local confirmed = first.lengths[1][0][0]
    t.eq(confirmed, 16 + 5 * 16)
    -- The same batch again, as a retry of a write whose success was never seen, plus one more.
    ts[#ts + 1], vs[#vs + 1] = 15, 15 * 0.25
    local retry = Store.write({ dir = dir, span = SPAN, widths = {}, series = {
      { safe = "temp-x", t = ts, v = vs, expect = { [0] = { [0] = 16 } } } } })
    t.eq(retry.error, nil); t.eq(retry.stale, 5 * 16)
    t.eq(#read_all(dir, { 0 }).t, 6, "each record once")
    t.eq(retry.lengths[1][0][0], 16 + 6 * 16)
    local cancelled = Store.write({ dir = dir, span = SPAN, widths = {}, series = {
      { safe = "temp-x", t = { 20 }, v = { 1 } } } }, { cancelled = function() return true end })
    t.contains(tostring(cancelled.error), "cancelled"); t.eq(cancelled.done, 0)
    t.eq(#read_all(dir, { 0 }).t, 6, "a cancelled write appends nothing")
    Scratch.remove(dir)
  end)
end
