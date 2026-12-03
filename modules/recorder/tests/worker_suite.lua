-- recorder on real worker threads: the same API, with every disk job on a modules.core.jobs
-- pool. Results cross back as ByteData; nothing here blocks except the settle loop.
local Jobs = require("modules.core.jobs")
local Recorder = require("modules.recorder")
local Series = require("modules.charts.series")
local Scratch = require("modules.recorder.tests.scratch")

return function(t)
  t.test("push, flush, restart and query through worker threads", function()
    local jobs = Jobs.new({ threads = 2 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local dir = Scratch.dir("worker")
    local rec = Recorder.new({ jobs = jobs, dir = dir, flush_every = 0 })
    t.eq(rec.ready, false, "the folder opens on a worker")
    local accepted = true
    for i = 0, 7199 do accepted = rec:push("room1", i, 20 + (i % 60) / 10) and accepted end
    t.ok(accepted, "held until the folder is open")
    Scratch.settle(rec)
    t.ok(rec.ready)
    t.eq(rec:stats().written, 7200, "everything flushed")
    local h = Scratch.settle(rec, rec:query({ series = "room1", t0 = 3600, t1 = 3659, resolution = "raw" }))
    t.ok(h.ok, tostring(h.error))
    t.eq(h.result.count, 60)
    t.eq(h.result.t[1], 3600); t.eq(h.result.v[60], 20 + 59 / 10)
    t.ok(rec:close(), "close waits for the last write")
    jobs:shutdown()

    local jobs2 = Jobs.new({ threads = 1 })
    local again = Recorder.new({ jobs = jobs2, dir = dir })
    local chart = Series.new({ name = "room1", capacity = 4000 })
    local load = Scratch.settle(again, again:load_into(chart, { window = 3599, resolution = "raw" }))
    t.ok(load.ok, tostring(load.error))
    t.eq(chart:count(), 3600, "the last hour, prefilled after a restart")
    local first_t = chart:at(1)
    t.eq(first_t, 3600)
    local minutes = Scratch.settle(again, again:query({ series = "room1", resolution = 60 }))
    t.eq(minutes.result.count, 120)
    t.eq(minutes.result.min[1], 20); t.eq(minutes.result.max[1], 20 + 59 / 10)
    again:close()
    jobs2:shutdown()
    Scratch.remove(dir)
  end)
end
