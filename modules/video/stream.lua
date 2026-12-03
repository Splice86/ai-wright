-- Stream: the program's handle on one live video source. It never blocks: ffmpeg and the reading
-- live on a worker thread, and the program takes the newest frame once per frame.
--
--   local Jobs = require("modules.core.jobs")
--   local Stream = require("modules.video.stream")
--   local jobs = Jobs.new()
--   local cam = assert(Stream.new({ jobs = jobs, url = "rtsp://user:pass@192.168.1.64:554/Streaming/Channels/102",
--     width = 640, height = 360, fps = 15 }))
--
--   -- each frame
--   jobs:update()
--   for _, e in ipairs(cam:update()) do log(e.type, e.reason) end
--   local image = cam:image()          -- a love Image, updated in place, or nil before the first frame
--   cam:status()                       -- { state = "playing", width, height, fps, ... }
--
--   cam:close()                        -- on leaving the screen, and before jobs:shutdown()
--
-- States: "connecting", "playing", "stalled" (playing, but no frame for `stall_after`
-- seconds), "offline" (ffmpeg stopped; `reason`, `retry_in`), "closed" (`reason`).
-- Events from `update`: connecting, playing, stalled, offline, closed, in order.
--
-- The GPU texture is made once, on the first frame, and each newer frame is copied into it
-- with `Image:replacePixels`. With no graphics (a test on a worker) there is no Image, and
-- `imagedata()` is the newest frame's pixels.
--
-- Boundaries: main-thread glue over Channels. It tracks the status and owns the Image; it
-- knows nothing about what is in the picture.
local Ffmpeg = require("modules.video.ffmpeg")
local Process = require("modules.video.process")

local Stream = {}
Stream.__index = Stream

-- What the worker is given; everything else in opts stays here.
local FEED_OPTS = { "url", "input", "width", "height", "fps", "ffmpeg", "transport", "realtime",
  "input_options", "reconnect", "reconnect_min", "reconnect_max", "pool", "pool_size" }

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function graphics_ready()
  return love and love.graphics and love.graphics.newImage and
    (not love.graphics.isCreated or love.graphics.isCreated()) and true or false
end

--- opts.jobs: a `modules.core.jobs` with worker threads. opts.url (rtsp://, http://, a file,
--- /dev/video0) or opts.input (ffmpeg input arguments, verbatim). opts.width, opts.height:
--- the frame size ffmpeg scales to. opts.fps: a rate limit. opts.label: what the widget and
--- automation call it (default: the URL with credentials hidden).
--- Timing: stall_after (seconds without a frame before "stalled", default 3), restart_after
--- (seconds without a frame, playing or connecting, before ffmpeg is killed and started
--- again, default 15). reconnect (default true), reconnect_min / reconnect_max (default 1, 30).
--- opts.upload = false: never make an Image. opts.clock.
--- Returns the stream, or nil and why.
function Stream.new(opts)
  opts = opts or {}
  local ok, why = Ffmpeg.check(opts)
  if not ok then return nil, why end
  if not opts.jobs then return nil, "a video stream needs jobs (a modules.core.jobs)" end
  if opts.jobs.limit == 0 then return nil, "a video stream needs worker threads; this jobs runs inline" end
  local self = setmetatable({
    state = "connecting", reason = nil, retry_in = nil,
    width = opts.width, height = opts.height, fps = nil, source = nil,
    label = opts.label or (opts.url and Ffmpeg.redact(opts.url)) or "video",
    clock = opts.clock or default_clock,
    stall_after = opts.stall_after or 3, restart_after = opts.restart_after or 15,
    upload = opts.upload ~= false,
    frames = love.thread.newChannel(), free = love.thread.newChannel(),
    events = love.thread.newChannel(), control = love.thread.newChannel(),
    seq = 0, received = 0, pid = nil, latest = nil, gpu = nil,
    since = nil, rate = {},
  }, Stream)
  self.since = self.clock()
  local args = { frames = self.frames, free = self.free, events = self.events, control = self.control }
  for _, key in ipairs(FEED_OPTS) do args[key] = opts[key] end
  self.job = opts.jobs:run("modules.video.feed", "run", args, { timeout = math.huge })
  return self
end

local function set_state(self, events, state, extra)
  self.state = state
  local e = { type = state }
  for k, v in pairs(extra or {}) do e[k] = v end
  events[#events + 1] = e
end

-- Frames per second from the worker's sequence numbers over the last second or so, so a
-- frame the program skipped still counts.
local function measure(self, seq, at)
  local rate = self.rate
  rate[#rate + 1] = { seq = seq, at = at }
  while #rate > 2 and at - rate[1].at > 2 do table.remove(rate, 1) end
  local first = rate[1]
  if at - first.at >= 0.5 then self.fps = (seq - first.seq) / (at - first.at) end
end

local function upload(self, data)
  if not self.upload or not graphics_ready() then return end
  local w, h = data:getDimensions()
  if self.gpu and self.gpu:getWidth() == w and self.gpu:getHeight() == h then
    self.gpu:replacePixels(data)
  else
    if self.gpu then self.gpu:release() end
    self.gpu = love.graphics.newImage(data)
  end
end

--- Take the newest frame and what happened since the last call. Call once per frame.
--- Returns the events, in order.
function Stream:update()
  local events = {}
  if self.state == "closed" then
    -- Closed by the program: let the worker's last messages drain away, show nothing more.
    while self.frames:pop() do end
    while true do
      local e = self.events:pop()
      if not e then break end
      if e.type == "process" then self.pid = e.pid
      elseif e.type == "offline" then self.pid = nil
      elseif e.type == "closed" then self.pid, self.job = nil, nil end
    end
    return events
  end
  while true do
    local e = self.events:pop()
    if not e then break end
    if e.type == "process" then
      self.pid, self.kicked = e.pid, nil
    elseif e.type == "connecting" then
      self.since = self.clock()
      self.reason, self.retry_in = nil, nil
      if self.state ~= "connecting" then set_state(self, events, "connecting", { attempt = e.attempt }) end
    elseif e.type == "playing" then
      self.source = e.source
      self.reason, self.retry_in = nil, nil
      set_state(self, events, "playing", { width = e.width, height = e.height, fps = e.fps, source = e.source })
    elseif e.type == "offline" then
      self.pid, self.rate, self.fps = nil, {}, nil
      self.reason, self.retry_in = e.reason, e.retry_in
      set_state(self, events, "offline", { reason = e.reason, retry_in = e.retry_in })
    elseif e.type == "closed" then
      self.pid, self.fps = nil, nil
      if self.state ~= "closed" or not self.reason then self.reason = e.reason end
      if self.state ~= "closed" then set_state(self, events, "closed", { reason = e.reason }) end
      self.job = nil
    end
  end

  -- Latest only: everything older than the newest frame goes straight back to the pool.
  local newest = nil
  while true do
    local f = self.frames:pop()
    if not f then break end
    if newest then self.free:push(newest.data) end
    newest = f
  end
  local now = self.clock()
  if newest then
    if self.latest then self.free:push(self.latest) end
    self.latest = newest.data
    self.received = self.received + 1
    self.dropped = newest.seq - self.received
    self.seq = newest.seq
    self.last_frame_at = now
    self.frame_at = newest.at          -- when the worker finished reading it (same clock)
    measure(self, newest.seq, newest.at)
    upload(self, newest.data)
    if self.state == "stalled" then set_state(self, events, "playing", { width = self.width, height = self.height, fps = self.fps }) end
  end

  -- The worker cannot tell a camera that went quiet from a slow one: it is blocked in a read.
  -- Time it here, and end ffmpeg when it has been quiet too long; the worker starts it again.
  if self.state == "playing" and now - (self.last_frame_at or now) > self.stall_after then
    set_state(self, events, "stalled", { seconds = now - self.last_frame_at })
  end
  local quiet_since = (self.state == "connecting") and self.since
    or (self.state == "stalled" and self.last_frame_at) or nil
  if quiet_since and self.pid and now - math.max(quiet_since, self.kicked or quiet_since) > self.restart_after then
    local reason = self.state == "connecting" and ("no picture after " .. self.restart_after .. "s")
      or ("no frame for " .. self.restart_after .. "s")
    self.control:push({ op = "restart", reason = reason })
    Process.kill(self.pid)
    self.kicked = now          -- the pid is kept until the worker says it ended; kill again if it did not
  end

  if self.job and self.job.done and not self.job.ok and self.state ~= "closed" then
    set_state(self, events, "closed", { reason = "the video worker stopped: " .. tostring(self.job.error) })
    self.reason = events[#events].reason
    self.job = nil
  end
  return events
end

--- The newest frame as a love Image (one texture, updated in place), or nil.
function Stream:image() return self.gpu end

--- The newest frame's pixels (an ImageData, width x height RGBA), or nil before the first.
--- It is valid until the next `update`.
function Stream:imagedata() return self.latest end

--- { state, label, width, height, fps (measured), source = { width, height, fps, codec } | nil,
---   reason, retry_in, frames (received), dropped (produced but never shown), seq }
function Stream:status()
  return { state = self.state, label = self.label, width = self.width, height = self.height,
    fps = self.fps, source = self.source, reason = self.reason, retry_in = self.retry_in,
    frames = self.received, dropped = self.dropped or 0, seq = self.seq }
end

--- One line for a person or a zone value: "playing 640x360", "offline: connection refused
--- (retry in 2s)". Stable while the state is: the measured rate is in `status()`, not here.
function Stream:describe()
  local s = self.state
  if s == "playing" or s == "stalled" then
    return string.format("%s %dx%d", s, self.width, self.height)
  elseif (s == "offline" or s == "closed") and self.reason then
    local text = s .. ": " .. self.reason
    if s == "offline" and self.retry_in then text = text .. string.format(" (retry in %gs)", self.retry_in) end
    return text
  end
  return s
end

--- Stop: tell the worker, and end ffmpeg so a read in progress returns at once. The worker
--- reaps the process and ends; `update` reports "closed". Safe to call twice.
function Stream:close()
  if self.closed_by_program then
    if self.pid then Process.kill(self.pid) end
    return
  end
  self.closed_by_program = true
  self.control:push({ op = "close" })
  -- The worker may have started ffmpeg since the last update: find out which one.
  while true do
    local e = self.events:pop()
    if not e then break end
    if e.type == "process" then self.pid = e.pid
    elseif e.type == "offline" then self.pid = nil
    elseif e.type == "closed" then self.pid, self.job = nil, nil end
  end
  if self.pid then Process.kill(self.pid) end
  self.state, self.reason = "closed", "closed"
  if self.gpu then self.gpu:release(); self.gpu = nil end
end

return Stream
