-- The real path, end to end, with no camera: ffmpeg's own test source (lavfi testsrc) through
-- the same worker, Channels and Stream a camera uses. Skipped where ffmpeg is not installed.
local Jobs = require("modules.core.jobs")
pcall(require, "love.image")                     -- ImageData methods, on this test thread
local Process = require("modules.video.process")
local Stream = require("modules.video.stream")
local video = require("modules.video")

local function has_ffmpeg()
  local pipe = io.popen and io.popen("command -v ffmpeg 2>/dev/null")
  if not pipe then return false end
  local text = pipe:read("*a") or ""
  pipe:close()
  return text:match("%S") ~= nil
end

local function sleep(s) love.timer.sleep(s) end
local clock = function() return love.timer.getTime() end

-- A test source with a size no other test uses, so pgrep can find exactly this ffmpeg.
local marks = 0
local function testsrc(opts)
  opts = opts or {}
  marks = marks + 1
  -- Every source ends on its own (30 s at most), so nothing a failed test leaves behind runs forever.
  local mark = string.format("testsrc=size=%dx%d:rate=%d:duration=%s", 100 + (os.time() % 50) * 2 + marks, 90 + marks,
    opts.rate or 15, opts.duration or 30)
  local input = { "-f", "lavfi", "-i", mark }
  if opts.realtime ~= false then table.insert(input, 1, "-re") end
  return input, mark
end

local function pgrep(mark)
  -- "[t]estsrc" matches ffmpeg's command line but not this shell's own.
  local pipe = io.popen("pgrep -f -- '[" .. mark:sub(1, 1) .. "]" .. mark:sub(2) .. "' 2>/dev/null")
  local text = pipe:read("*a") or ""
  pipe:close()
  local pids = {}
  for pid in text:gmatch("%d+") do pids[#pids + 1] = tonumber(pid) end
  return pids
end

local function pump(jobs, stream, until_fn, seconds)
  local all = {}
  local deadline = clock() + (seconds or 5)
  while clock() < deadline do
    jobs:update()
    for _, e in ipairs(stream:update()) do all[#all + 1] = e end
    if until_fn(all) then return true, all end
    sleep(0.005)
  end
  return false, all
end

local function find(events, kind)
  for _, e in ipairs(events) do if e.type == kind then return e end end
end

-- Every stream a test opens is closed when the test ends, passed or failed, so a failed
-- assertion does not leave an ffmpeg running for the rest of the run.
local opened = {}

local function setup(t, opts)
  if not has_ffmpeg() then return t.skip("ffmpeg is not installed") end
  local jobs = Jobs.new({ threads = 1 })
  if jobs.limit == 0 then return t.skip("no worker threads here") end
  opts.jobs = jobs
  opts.width, opts.height = opts.width or 160, opts.height or 120
  if opts.reconnect == nil then opts.reconnect = false end   -- a test that wants it says so
  local stream = assert(Stream.new(opts))
  opened[#opened + 1] = { jobs = jobs, stream = stream }
  return jobs, stream
end

local function cleanup()
  for _, o in ipairs(opened) do
    pcall(o.stream.close, o.stream)
    pcall(o.jobs.shutdown, o.jobs)
  end
  opened = {}
end

local function live(t, name, body)
  t.test(name, function()
    local ok, err = pcall(body)
    cleanup()
    if not ok then error(err, 0) end
  end)
end

local function finish(jobs, stream)
  local job = stream.job
  stream:close()
  local ok = pump(jobs, stream, function() return stream.job == nil end, 3)
  jobs:shutdown()
  return ok, job
end

return function(t)
  live(t, "frames arrive at the asked size, with changing content, at the asked rate", function()
    local input = testsrc()
    local jobs, stream = setup(t, { input = input, width = 160, height = 120 })
    if not jobs then return end
    local frames, last = {}, nil
    local ok, events = pump(jobs, stream, function()
      local data = stream:imagedata()
      if data and data ~= last then
        last = data
        frames[#frames + 1] = data:getString()
      end
      return #frames >= 45
    end, 8)
    t.ok(ok, "45 frames arrived")
    local playing = find(events, "playing")
    t.ok(playing, "a playing event")
    t.eq(playing.width, 160); t.eq(playing.height, 120)
    t.eq(playing.source.width % 1, 0, "the source size was read from ffmpeg")
    local w, h = stream:imagedata():getDimensions()
    t.eq(w, 160); t.eq(h, 120)
    t.eq(#frames[1], 160 * 120 * 4)
    t.ok(frames[1] ~= frames[#frames], "the picture changes")
    local s = stream:status()
    t.eq(s.state, "playing")
    t.ok(s.fps and s.fps > 11 and s.fps < 19, "measured about 15 fps, got " .. tostring(s.fps))
    t.eq(stream:image(), nil, "no Image without graphics")
    finish(jobs, stream)
  end)

  live(t, "only the newest frame is kept: a program that looks away does not fall behind", function()
    local input = testsrc({ realtime = false, rate = 30 })   -- as fast as ffmpeg can make them
    local jobs, stream = setup(t, { input = input, width = 160, height = 120 })
    if not jobs then return end
    t.ok(pump(jobs, stream, function() return stream:imagedata() ~= nil end, 5), "first frame")
    local before = stream:status().seq
    -- The program is busy: it does not call update while the worker makes at least 20 frames.
    -- Peek (without taking) to see how far the worker has got; never more than one waits.
    local deadline, waiting, most = clock() + 5, nil, 0
    while clock() < deadline do
      sleep(0.01)
      most = math.max(most, stream.frames:getCount())
      waiting = stream.frames:peek()
      if waiting and waiting.seq - before >= 20 then break end
    end
    t.ok(waiting and waiting.seq - before >= 20, "the worker kept making frames")
    t.eq(most, 1, "at most one frame ever waits in the channel")
    jobs:update(); stream:update()
    local after = stream:status()
    t.ok(after.seq >= waiting.seq, "the frame taken is the newest: seq " .. before .. " -> " .. after.seq)
    t.eq(after.frames, 2, "one frame taken for all that time")
    t.ok(after.dropped >= 18, "the frames in between were dropped: " .. after.dropped)
    local ended, job = finish(jobs, stream)
    t.ok(ended, "worker ended: " .. tostring(job.done) .. " " .. tostring(job.error))
  end)

  live(t, "close ends ffmpeg at once: no orphan", function()
    local input, mark = testsrc()
    local jobs, stream = setup(t, { input = input })
    if not jobs then return end
    t.ok(pump(jobs, stream, function() return stream:imagedata() ~= nil end, 5), "playing")
    local pid = stream.pid
    t.eq(#pgrep(mark), 1, "one ffmpeg is running")
    t.ok(Process.alive(pid, "ffmpeg"), "the pid the stream holds is that ffmpeg")
    local started = clock()
    stream:close()
    t.eq(stream:status().state, "closed")
    t.ok(pump(jobs, stream, function() return #pgrep(mark) == 0 end, 2), "ffmpeg is gone")
    t.ok(clock() - started < 0.5, "promptly: " .. string.format("%.3f s", clock() - started))
    t.ok(pump(jobs, stream, function() return stream.job == nil end, 2), "the worker finished")
    jobs:shutdown()
  end)

  live(t, "shutting the jobs down without close still ends ffmpeg", function()
    local input, mark = testsrc()
    local jobs, stream = setup(t, { input = input })
    if not jobs then return end
    t.ok(pump(jobs, stream, function() return stream:imagedata() ~= nil end, 5), "playing")
    jobs:shutdown()
    local deadline = clock() + 2
    while #pgrep(mark) > 0 and clock() < deadline do sleep(0.01) end
    t.eq(#pgrep(mark), 0, "no orphan ffmpeg")
  end)

  live(t, "an unreachable camera is offline with a retry, and keeps retrying", function()
    local jobs, stream = setup(t, { url = "rtsp://admin:hunter2@127.0.0.1:1/x", reconnect = true, reconnect_min = 0.2 })
    if not jobs then return end
    t.eq(stream:status().label, "rtsp://***@127.0.0.1:1/x")
    local ok, events = pump(jobs, stream, function(all)
      local n = 0
      for _, e in ipairs(all) do if e.type == "offline" then n = n + 1 end end
      return n >= 2
    end, 8)
    t.ok(ok, "two offline events")
    local e = find(events, "offline")
    t.eq(e.reason, "connection refused"); t.eq(e.retry_in, 0.2)
    t.contains(stream:describe(), "offline: connection refused")
    for _, ev in ipairs(events) do
      for _, v in pairs(ev) do t.ok(not tostring(v):find("hunter2", 1, true), "no password in " .. ev.type) end
    end
    finish(jobs, stream)
  end)

  live(t, "ffmpeg missing is closed with the reason, not retried", function()
    local jobs, stream = setup(t, { input = testsrc(), ffmpeg = "/nonexistent/ffmpeg" })
    if not jobs then return end
    local ok = pump(jobs, stream, function(all) return find(all, "closed") ~= nil end, 3)
    t.ok(ok, "closed")
    t.contains(stream:status().reason, "not installed")
    jobs:shutdown()
  end)

  live(t, "a stream that ends is offline and starts again; reconnect = false stops", function()
    local jobs, stream = setup(t, { input = testsrc({ realtime = false, duration = 0.2 }), reconnect = true, reconnect_min = 0.1 })
    if not jobs then return end
    local ok, events = pump(jobs, stream, function(all)
      local plays = 0
      for _, e in ipairs(all) do if e.type == "playing" then plays = plays + 1 end end
      return plays >= 2
    end, 6)
    t.ok(ok, "played twice")
    t.eq(find(events, "offline").reason, "the stream ended")
    finish(jobs, stream)

    jobs, stream = setup(t, { input = testsrc({ realtime = false, duration = 0.2 }), reconnect = false })
    ok = pump(jobs, stream, function(all) return find(all, "closed") ~= nil end, 4)
    t.ok(ok, "closed at the end"); t.eq(stream:status().reason, "the stream ended")
    jobs:shutdown()
  end)

  live(t, "a stalled source is noticed, killed and started again", function()
    local input, mark = testsrc()
    local jobs, stream = setup(t, { input = input, reconnect = true, stall_after = 0.4, restart_after = 1 })
    if not jobs then return end
    t.ok(pump(jobs, stream, function() return stream:imagedata() ~= nil end, 5), "playing")
    local first = stream.pid
    os.execute("kill -STOP " .. first)            -- the camera goes quiet without hanging up
    -- Whatever happens to this test, the stopped ffmpeg is let go again in a few seconds.
    os.execute("(sleep 4; kill -CONT " .. first .. ") >/dev/null 2>&1 &")
    local ok, events = pump(jobs, stream, function(all)
      local seen_offline = find(all, "offline")
      return seen_offline and stream:status().state == "playing" and stream.pid ~= first
    end, 8)
    t.ok(ok, "back to playing on a new process")
    t.ok(find(events, "stalled"), "stalled was reported")
    t.eq(find(events, "offline").reason, "no frame for 1s")
    t.ok(not Process.alive(first, "ffmpeg"), "the stopped ffmpeg was killed")
    t.eq(#pgrep(mark), 1, "exactly one ffmpeg")
    finish(jobs, stream)
  end)

  live(t, "a snapshot is one frame", function()
    if not has_ffmpeg() then return t.skip("ffmpeg is not installed") end
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local job = video.snapshot(jobs, { input = testsrc({ realtime = false }), width = 64, height = 48 })
    t.ok(jobs:wait(job, 10), "done")
    t.ok(job.ok, tostring(job.error))
    t.eq(job.result.width, 64)
    t.eq(select(1, job.result.data:getDimensions()), 64)
    local bad = video.snapshot(jobs, { url = "rtsp://127.0.0.1:1/x", width = 64, height = 48 })
    jobs:wait(bad, 10)
    t.eq(bad.result.error, "connection refused")
    jobs:shutdown()
  end)

  -- A live camera and an unreachable one on a pool of two threads. LuaJIT's io.popen flushes every
  -- open FILE first, and a FILE read blocked on a source with no picture yet holds that FILE's
  -- lock; read that way, the second stream could not start ffmpeg until the first sent a frame.
  live(t, "a source with no picture yet does not hold up another stream's start", function()
    if not has_ffmpeg() then return t.skip("ffmpeg is not installed") end
    local fifo = os.tmpname()
    os.remove(fifo)
    if not os.execute("mkfifo " .. fifo .. " 2>/dev/null") then return t.skip("no mkfifo here") end
    local jobs = Jobs.new({ threads = 2 })
    if jobs.limit == 0 then os.remove(fifo); return t.skip("no worker threads here") end
    -- ffmpeg waits in open() on a FIFO nobody writes: a camera that has not sent a picture.
    local slow = assert(Stream.new({ jobs = jobs, width = 8, height = 8, reconnect = false,
      input = { "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "8x8", "-i", fifo } }))
    opened[#opened + 1] = { jobs = jobs, stream = slow }
    t.ok(pump(jobs, slow, function() return slow.pid ~= nil end, 3), "the slow source's ffmpeg started")
    sleep(0.2)                                 -- its worker is now blocked reading
    local refused = assert(Stream.new({ jobs = jobs, url = "rtsp://127.0.0.1:1/x", width = 8, height = 8,
      reconnect = false }))
    opened[#opened + 1] = { jobs = jobs, stream = refused }
    local started = clock()
    local ok = pump(jobs, refused, function(all) return find(all, "closed") ~= nil end, 4)
    t.ok(ok, "the unreachable stream gave up, in " .. string.format("%.2f s", clock() - started))
    t.eq(refused:status().reason, "connection refused")
    slow:update()
    t.eq(slow:status().state, "connecting", "while the slow one still waits for its picture")
    cleanup()
    os.remove(fifo)
  end)
end
