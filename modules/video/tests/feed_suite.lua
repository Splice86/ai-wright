-- The feed's state machine against a fake ffmpeg: frames, the end of a stream, failures,
-- backoff, restart and close. No process, no thread, no clock but the one passed in.
local Feed = require("modules.video.feed")

-- A fake process that hands out `frames` whole frames, then ends with `stderr`.
local function fake(script)
  local spawned = {}
  local function spawn(argv)
    local run = script[#spawned + 1] or script[#script]
    if run.refuse then spawned[#spawned + 1] = { argv = argv }; return nil, run.refuse end
    local proc = { pid = 1000 + #spawned, argv = argv, left = run.frames or 0, killed = false }
    function proc.read(_, n)
      if proc.killed or proc.left <= 0 then return run.partial and string.rep("x", n - 1) or nil end
      proc.left = proc.left - 1
      return string.rep(string.char(proc.left % 256), n)
    end
    function proc.log() return run.log or "" end
    function proc.close() proc.closed = true; return run.stderr or "" end
    spawned[#spawned + 1] = proc
    return proc
  end
  return spawn, spawned
end

local function setup(script, opts)
  local now = 0
  local spawn, spawned = fake(script)
  local delivered, queue = {}, {}
  local o = { url = "rtsp://u:pw@cam/x", width = 2, height = 2, spawn = spawn, clock = function() return now end,
    deliver = function(bytes, seq) delivered[#delivered + 1] = { bytes = bytes, seq = seq } end,
    commands = function() return table.remove(queue, 1) end, reconnect_min = 1, reconnect_max = 4 }
  for k, v in pairs(opts or {}) do o[k] = v end
  local feed = assert(Feed.new(o))
  local log = {}
  local function step(n)
    local all = {}
    for _ = 1, n or 1 do
      for _, e in ipairs(feed:step()) do all[#all + 1] = e; log[#log + 1] = e end
    end
    return all
  end
  local function types(events)
    local out = {}
    for i, e in ipairs(events) do out[i] = e.type end
    return table.concat(out, ",")
  end
  return { feed = feed, step = step, types = types, delivered = delivered, spawned = spawned, queue = queue,
    log = log, at = function(n) now = n end }
end

return function(t)
  t.test("start, play, deliver whole frames in order", function()
    local s = setup({ { frames = 3, log = "Input #0, rtsp\n  Stream #0:0: Video: h264, yuv420p, 1280x720, 25 fps\nOutput #0" } })
    t.eq(s.types(s.step()), "connecting,process")
    t.eq(s.feed.state, "connecting")
    local e = s.step()[1]
    t.eq(e.type, "playing"); t.eq(e.width, 2); t.eq(e.height, 2)
    t.eq(e.source.width, 1280); t.eq(e.source.fps, 25)
    s.step(2)
    t.eq(#s.delivered, 3)
    t.eq(#s.delivered[1].bytes, 16, "2 x 2 x 4 bytes")
    t.eq(s.delivered[3].seq, 3)
    t.eq(s.spawned[1].argv[#s.spawned[1].argv], "-", "rawvideo to stdout")
  end)

  t.test("the stream ending is offline with a retry, and it starts again after the wait", function()
    local s = setup({ { frames = 1 }, { frames = 1 } })
    s.step(3)
    t.eq(s.types(s.log), "connecting,process,playing,offline")
    t.eq(s.log[4].reason, "the stream ended"); t.eq(s.log[4].retry_in, 1)
    t.ok(s.spawned[1].closed, "the ended process was reaped")
    t.eq(#s.step(), 0, "nothing before the retry is due")
    s.at(1)
    t.eq(s.types(s.step()), "connecting,process")
    t.eq(#s.spawned, 2)
  end)

  t.test("an unreachable camera is retried with growing backoff", function()
    local s = setup({ { frames = 0, stderr = "rtsp://u:pw@127.0.0.1:1/x: Connection refused\n" } })
    local waits = {}
    for second = 0, 20 do
      s.at(second)
      for _, e in ipairs(s.step(2)) do
        if e.type == "offline" then
          waits[#waits + 1] = e.retry_in
          t.eq(e.reason, "connection refused")
        end
      end
    end
    t.eq(table.concat(waits, ","), "1,2,4,4,4,4,4", "attempts at 0, 1, 3, 7, 11, 15, 19")
  end)

  t.test("backoff starts over once a frame has arrived", function()
    local s = setup({ { frames = 0 }, { frames = 0 }, { frames = 2 }, { frames = 0 } })
    for second = 0, 30 do s.at(second); s.step(3) end
    local waits = {}
    for _, e in ipairs(s.log) do if e.type == "offline" then waits[#waits + 1] = e.retry_in end end
    t.eq(table.concat(waits, ",", 1, 4), "1,2,1,2")
  end)

  t.test("a short read is the end of the stream, not a frame", function()
    local s = setup({ { frames = 0, partial = true } })
    s.step(2)
    t.eq(#s.delivered, 0)
    t.eq(s.log[#s.log].type, "offline")
  end)

  t.test("ffmpeg missing, or a refused password, stops instead of retrying", function()
    local s = setup({ { stderr = "sh: 1: exec: ffmpeg: not found\n" } })
    s.step(2)
    t.eq(s.feed.state, "closed"); t.contains(s.log[#s.log].reason, "not installed")
    s.at(100); t.eq(#s.step(), 0); t.eq(#s.spawned, 1)

    s = setup({ { stderr = "[rtsp @ 0x1] method DESCRIBE failed: 401 Unauthorized\n" } })
    s.step(2)
    t.eq(s.log[#s.log].type, "closed"); t.contains(s.log[#s.log].reason, "401")
  end)

  t.test("a shell that cannot start is offline with the reason", function()
    local s = setup({ { refuse = "could not start a shell" } })
    local events = s.step()
    t.eq(s.types(events), "connecting,offline")
    t.contains(events[2].reason, "could not start")
  end)

  t.test("reconnect = false ends at the end of the stream", function()
    local s = setup({ { frames = 1 } }, { reconnect = false })
    s.step(3)
    t.eq(s.types(s.log), "connecting,process,playing,closed")
    t.eq(s.log[4].reason, "the stream ended")
  end)

  t.test("a restart from the program reports the program's reason", function()
    local s = setup({ { frames = 0 } , { frames = 5 } })
    s.step()                                  -- started; now blocked reading in real life
    s.queue[1] = { op = "restart", reason = "no frame for 15s" }
    s.spawned[1].killed = true                -- the program killed the process
    local events = s.step()
    t.eq(events[1].type, "offline"); t.eq(events[1].reason, "no frame for 15s")
  end)

  t.test("close ends the process and says closed, once", function()
    local s = setup({ { frames = 100 } })
    s.step(3)
    s.queue[1] = { op = "close" }
    local events = s.step()
    t.eq(s.types(events), "closed"); t.eq(events[1].reason, "closed")
    t.ok(s.spawned[1].closed)
    t.eq(#s.step(), 0); t.eq(#s.feed:close(), 0)
  end)

  t.test("no event carries the password", function()
    local s = setup({ { frames = 0, stderr = "rtsp://u:pw@cam/x: Invalid data found when processing input\n" } })
    s.step(2)
    for _, e in ipairs(s.log) do
      for _, v in pairs(e) do t.ok(not tostring(v):find("pw", 1, true), "event " .. e.type .. " is clean") end
    end
  end)
end
