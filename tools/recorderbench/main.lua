-- The recorder benchmark: what keeping history on disk costs on this machine, as numbers.
--
--   love tools/recorderbench          (from the repository root, so the job workers find
--                                      modules/core/job_worker.lua)
--
-- It writes a day of one-second samples for one series into a scratch folder under TMPDIR
-- (never the save directory), then reports: write throughput on a worker, main-thread cost
-- per push and per update, disk bytes per sample, and the time to load the whole day raw
-- against the minute and hour rollups. It is a tool, not a suite: `love . --test` and
-- `love . --spec` never load it.
local source = love.filesystem.getSource()
local root = source:gsub("[/\\]tools[/\\]recorderbench[/\\]?$", "")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Jobs = require("modules.core.jobs")
local Recorder = require("modules.recorder")
local Format = require("modules.recorder.format")

local now = love.timer.getTime
local DAY = 86400

local function median(list)
  table.sort(list)
  return list[math.ceil(#list / 2)]
end

local function settle(rec, handle)
  local deadline = now() + 60
  while now() < deadline do
    rec:update()
    if handle and handle.done then return handle end
    if not handle and not rec.current and #rec.queue == 0 then return end
    love.timer.sleep(0.0002)
  end
  error("timed out")
end

function love.load()
  local base = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
  local dir = base .. "/ai-wright-recorder-bench-" .. os.time()
  local jobs = Jobs.new({ threads = 2 })
  local out = {}
  local function say(fmt, ...) out[#out + 1] = string.format(fmt, ...) print(out[#out]) end
  say("recorder benchmark, LÖVE %s, %s, ffi decode: %s", love.getVersion and table.concat({ love.getVersion() }, ".", 1, 3) or "?", love.system.getOS(), tostring(Format.ffi))

  -- 1. Main-thread cost of push: a day at 1 Hz, flushes held back so only push is timed.
  local rec = Recorder.new({ jobs = jobs, dir = dir, flush_every = 1e9, flush_samples = math.huge })
  settle(rec)
  collectgarbage(); collectgarbage()
  local t0 = now()
  for i = 0, DAY - 1 do rec:push("room1", 1700000000 + i, 20 + math.sin(i / 600) * 3) end
  local push_s = now() - t0
  say("push:   %.3f us per sample (%d samples, minute and hour rollups folded in)", push_s / DAY * 1e6, DAY)

  -- 2. One flush of the whole day: main-thread dispatch cost vs worker write time.
  t0 = now()
  rec:flush()
  local dispatch_s = now() - t0
  settle(rec)
  local st = rec:stats()
  say("flush:  %d samples written on a worker in %.1f ms = %.2f M samples/s; dispatch on the main thread %.2f ms",
    st.last_flush_samples, st.last_flush_seconds * 1000, st.last_flush_samples / st.last_flush_seconds / 1e6, dispatch_s * 1000)
  say("disk:   %d bytes for %d samples = %.2f bytes per sample (16 raw + rollups + headers)", st.bytes, DAY, st.bytes / DAY)

  -- 3. Steady state: 1 Hz into 10 series with a flush every 5 s (simulated), per update cost.
  local rec2_clock = 0
  local rec2 = Recorder.new({ jobs = jobs, dir = dir .. "-steady", flush_every = 5, clock = function() return rec2_clock end })
  settle(rec2)
  local idle, flushing = {}, {}
  for second = 1, 600 do
    for s = 1, 10 do rec2:push("sensor" .. s, second, s + second * 0.01) end
    for frame = 1, 60 do
      rec2_clock = second + frame / 60
      local a = now()
      local before = rec2:stats().flushes
      rec2:update()
      local cost = now() - a
      if rec2.current or rec2:stats().flushes ~= before then flushing[#flushing + 1] = cost else idle[#idle + 1] = cost end
    end
    -- let the worker finish so the next second measures its collection too
    while rec2.current do love.timer.sleep(0.0001); rec2:update() end
  end
  say("update: %.2f us median when idle; %.2f us median on a frame that starts or collects a flush (10 series x 5 samples)",
    median(idle) * 1e6, median(flushing) * 1e6)
  rec2:close()

  -- 4. Load one day: raw vs minute vs hour rollup.
  for _, resolution in ipairs({ "raw", 60, 3600 }) do
    local totals, reads, decodes, count = {}, {}, {}, 0
    for _ = 1, 5 do
      local a = now()
      local h = settle(rec, rec:query({ series = "room1", resolution = resolution }))
      totals[#totals + 1] = now() - a
      reads[#reads + 1] = h.result.read_seconds
      decodes[#decodes + 1] = h.result.decode_seconds
      count = h.result.count
    end
    say("query:  one day at %-5s %6d points: %7.2f ms start to result (worker read %.2f ms, main-thread decode %.2f ms)",
      tostring(resolution), count, median(totals) * 1000, median(reads) * 1000, median(decodes) * 1000)
  end
  rec:close()
  jobs:shutdown()
  os.execute("rm -rf '" .. dir .. "' '" .. dir .. "-steady'")
  love.event.quit(0)
end
