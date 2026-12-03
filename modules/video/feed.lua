-- Feed: one video source that stays up. It starts ffmpeg, reads whole RGBA frames from its
-- stdout, hands each one on, and starts ffmpeg again with backoff when it stops.
--
-- It runs on a worker thread, started by `modules.video.stream`:
--
--   jobs:run("modules.video.feed", "run", { url = "rtsp://...", width = 640, height = 360, fps = 15,
--     frames = frames, free = free, events = events, control = control }, { timeout = math.huge })
--
-- Four Channels are the whole interface, not `ctx.emit`, because a job keeps every emitted
-- value and this job may run for days:
--   frames   worker -> program: { data = ImageData, seq, at }; at most one waits (latest only)
--   free     program -> worker: ImageData buffers the program has finished with, to be refilled
--   events   worker -> program: { type = "process"|"connecting"|"playing"|"offline"|"closed", ... }
--   control  program -> worker: { op = "close" } | { op = "restart", reason = "..." }
-- The program also kills the ffmpeg process when it closes or restarts, because the worker may
-- be blocked in a read that only the process ending can interrupt.
--
-- In-process, for tests, it is stepped by hand with a fake process:
--
--   local feed = Feed.new({ width = 4, height = 2, url = "rtsp://x", spawn = fake.spawn,
--     clock = function() return now end, deliver = function(bytes, seq) ... end,
--     commands = function() return table.remove(queue, 1) end })
--   local events = feed:step()
--
-- `opts.spawn(argv)` returns a process: pid, read(n) -> bytes (fewer than n, or nil, at the
-- end), log() -> stderr so far, close() -> the stderr tail. The default is `Process.spawn`.
--
-- Boundaries: an adapter. What the command line is and what ffmpeg's messages mean is in
-- `ffmpeg.lua`; this moves frames.
local Ffmpeg = require("modules.video.ffmpeg")

local Feed = {}
Feed.__index = Feed

Feed.POOL = 3            -- frame buffers: one shown, one waiting, one being filled

--- opts: url | input, width, height, fps, ffmpeg, transport, realtime, input_options, and
--- reconnect (default true), reconnect_min / reconnect_max (seconds, default 1 and 30),
--- spawn, clock, deliver(bytes, seq), commands() -> next control command or nil.
function Feed.new(opts)
  local ok, why = Ffmpeg.check(opts)
  if not ok then return nil, why end
  return setmetatable({
    opts = opts, argv = Ffmpeg.args(opts), size = Ffmpeg.frame_bytes(opts.width, opts.height),
    spawn = opts.spawn or require("modules.video.process").spawn,
    clock = opts.clock or (love and love.timer and love.timer.getTime) or os.clock,
    deliver = opts.deliver or function() end,
    commands = opts.commands or function() return nil end,
    reconnect = opts.reconnect ~= false,
    reconnect_min = opts.reconnect_min or 1, reconnect_max = opts.reconnect_max or 30,
    backoff = opts.reconnect_min or 1, next_attempt = nil,
    state = "idle", proc = nil, seq = 0, frames_this_run = 0, attempts = 0, restart_reason = nil,
  }, Feed)
end

local function closed_event(self, reason)
  self.state = "closed"
  self.closed_reason = reason
  return { type = "closed", reason = reason }
end

--- Apply one command from the program.
function Feed:command(cmd)
  if type(cmd) ~= "table" then return end
  if cmd.op == "close" then
    self.closing = true
  elseif cmd.op == "restart" then
    self.restart_reason = cmd.reason or "restarted"
  end
end

local function drain(self)
  while true do
    local cmd = self.commands()
    if not cmd then break end
    self:command(cmd)
  end
end

-- The process ended (or was ended): reap it, say why, and decide what happens next.
local function ended(self, events)
  local text = self.proc:close()
  self.proc = nil
  drain(self)
  if self.closing then
    events[#events + 1] = closed_event(self, "closed")
    return events
  end
  local why
  if self.restart_reason then
    why = { reason = self.restart_reason, kind = "restarted" }
    self.restart_reason = nil
  else
    why = Ffmpeg.reason(text)
  end
  if why.kind == "missing" then
    events[#events + 1] = closed_event(self, why.reason)
    return events
  end
  if why.kind == "unauthorized" then
    -- Trying a wrong password again only gets the camera to lock the account.
    events[#events + 1] = closed_event(self, why.reason)
    return events
  end
  if not self.reconnect then
    events[#events + 1] = closed_event(self, why.reason)
    return events
  end
  local now = self.clock()
  if self.frames_this_run > 0 then self.backoff = self.reconnect_min end
  self.state = "offline"
  self.next_attempt = now + self.backoff
  events[#events + 1] = { type = "offline", reason = why.reason, retry_in = self.backoff }
  self.backoff = math.min(self.backoff * 2, self.reconnect_max)
  return events
end

--- Do the next thing: start ffmpeg, or read one frame (which blocks until it arrives), or
--- notice that ffmpeg ended. Returns the events, in order. While waiting to retry it returns
--- at once with nothing; the caller sleeps a little.
function Feed:step()
  local events = {}
  drain(self)
  if self.state == "closed" then return events end
  if self.closing then
    if self.proc then return ended(self, events) end
    events[1] = closed_event(self, "closed")
    return events
  end

  if not self.proc then
    if self.next_attempt and self.clock() < self.next_attempt then return events end
    self.attempts = self.attempts + 1
    self.state = "connecting"
    events[#events + 1] = { type = "connecting", attempt = self.attempts }
    local proc, why = self.spawn(self.argv)
    if not proc then
      self.proc = { close = function() return "" end }
      self.restart_reason = Ffmpeg.redact(why or "could not start ffmpeg")
      return ended(self, events)
    end
    self.proc, self.frames_this_run, self.restart_reason = proc, 0, nil
    events[#events + 1] = { type = "process", pid = proc.pid }
    return events
  end

  local bytes = self.proc:read(self.size)
  if not bytes or #bytes < self.size then return ended(self, events) end
  self.seq = self.seq + 1
  self.frames_this_run = self.frames_this_run + 1
  self.deliver(bytes, self.seq)
  if self.frames_this_run == 1 then
    self.state = "playing"
    self.backoff = self.reconnect_min
    local source = Ffmpeg.source_info(self.proc:log())
    events[#events + 1] = { type = "playing", width = self.opts.width, height = self.opts.height,
      fps = self.opts.fps, source = source }
  end
  return events
end

--- Stop: end ffmpeg and say so. Safe to call twice.
function Feed:close()
  self.closing = true
  if self.state == "closed" then return {} end
  return self:step()
end

-- -- the worker ---------------------------------------------------------------

local function sleep(seconds)
  if love and love.timer and love.timer.sleep then love.timer.sleep(seconds) end
end

local function swap(channel, frame)
  local stale = channel:pop()
  channel:push(frame)
  return stale
end

--- A frame sink over the Channels: copies each frame into a pooled ImageData (no allocation
--- per frame where LuaJIT's FFI is on), and keeps at most one frame waiting for the program.
--- Returns deliver(bytes, seq) and a stats table { dropped, allocated }.
function Feed.sink(frames, free, width, height, opts)
  opts = opts or {}
  require("love.image")
  local clock = love.timer and love.timer.getTime or os.clock
  local ffi_ok, ffi = pcall(require, "ffi")
  local pooled = ffi_ok and jit and jit.status() and opts.pool ~= false
  local limit = opts.pool_size or Feed.POOL
  local spare, stats = {}, { dropped = 0, allocated = 0, pooled = pooled and true or false }
  local function take()
    local data = table.remove(spare)
    if data then return data end
    data = free:pop()
    if data then return data end
    if stats.allocated < limit then
      stats.allocated = stats.allocated + 1
      return love.image.newImageData(width, height, "rgba8")
    end
    return nil
  end
  local function deliver(bytes, seq)
    local data
    if pooled then
      data = take()
      if not data then stats.dropped = stats.dropped + 1; return end
      ffi.copy(data:getFFIPointer(), bytes, #bytes)
    else
      data = love.image.newImageData(width, height, "rgba8", bytes)
    end
    -- Latest only: a frame the program has not taken yet is out of date now. Swap it for the
    -- new one in one step, so the program never finds the channel empty in between.
    local stale = frames:performAtomic(swap, { data = data, seq = seq, at = clock() })
    if stale then
      stats.dropped = stats.dropped + 1
      if pooled then spare[#spare + 1] = stale.data end
    end
  end
  return deliver, stats
end

--- The worker's entry point (see the top of this file). Returns when closed or cancelled.
function Feed.run(args, ctx)
  local events, control = args.events, args.control
  local deliver, stats = Feed.sink(args.frames, args.free, args.width, args.height, args)
  local opts = {}
  for k, v in pairs(args) do opts[k] = v end
  opts.deliver = deliver
  opts.commands = function() return control:pop() end
  local feed, why = Feed.new(opts)
  if not feed then
    events:push({ type = "closed", reason = why })
    return false
  end
  while true do
    if ctx and ctx.cancelled() then feed.closing = true end
    for _, e in ipairs(feed:step()) do
      if e.type == "closed" then e.dropped = stats.dropped end
      events:push(e)
    end
    if feed.state == "closed" then break end
    if not feed.proc then sleep(0.02) end
  end
  return true
end

--- One frame and done, for a thumbnail. args: url | input, width, height, ffmpeg, and the
--- other input options. Returns { width, height, data = ImageData } or { error = reason }.
function Feed.snapshot(args)
  local opts = {}
  for k, v in pairs(args) do opts[k] = v end
  opts.frame_limit, opts.fps, opts.realtime = 1, nil, false
  local ok, why = Ffmpeg.check(opts)
  if not ok then return { error = why } end
  local spawn = args.spawn or require("modules.video.process").spawn
  local proc, failed = spawn(Ffmpeg.args(opts))
  if not proc then return { error = Ffmpeg.redact(failed) } end
  local size = Ffmpeg.frame_bytes(opts.width, opts.height)
  local bytes = proc:read(size)
  local text = proc:close()
  if not bytes or #bytes < size then return { error = Ffmpeg.reason(text).reason } end
  require("love.image")
  return { width = opts.width, height = opts.height,
    data = love.image.newImageData(opts.width, opts.height, "rgba8", bytes) }
end

return Feed
