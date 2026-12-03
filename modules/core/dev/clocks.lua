-- Clocks: one set of timestamps for every record the agent reads.
--
-- A step the human took, a ledger record, a watch hit, a screenshot and a tool's answer all
-- carry the same block, so the agent can line them up without guessing which clock a number
-- came from:
--
--   { wall = "2026-11-26T14:03:07.412+01:00",   -- local wall time, milliseconds, UTC offset
--     uptime = 83.215,                          -- seconds since the program started (monotonic)
--     frame = 4981,                             -- the frame counter
--     program = { tick = 1200, time = 20.0, paused = false } }   -- the program's own clock, if it has one
--
--   local clocks = Clocks.new({ mono = love.timer.getTime, frame = function() return dev.frame end,
--     program = function() return { tick = world.tick, time = world.time, paused = world.paused } end })
--   record.clock = clocks:stamp()
--
-- Wall time has whole seconds from `os.time`; the milliseconds come from the monotonic clock,
-- lined up with the second boundary the first time `os.time` is seen to tick over (`calibrate`,
-- called by `stamp`), so a stamp is never off by more than the gap between two calls. The monotonic
-- clock does not follow the wall clock when the machine sleeps or the time is set (NTP), so every
-- reading is checked against `os.time`: more than a second apart, and the two are lined up again
-- (`recalibrate`), with the UTC offset read again too (it also is, once a minute, for a DST change).
-- Everything arrives in `opts`, so a test passes fixed clocks.
local Clocks = {}
Clocks.__index = Clocks

local function default_mono()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- The local UTC offset as "+01:00" (or "Z" when it is zero), from `os.date`.
function Clocks.offset(epoch)
  epoch = epoch or os.time()
  local z = os.date("%z", epoch)
  local seconds
  if type(z) == "string" and z:match("^[+-]%d%d%d%d$") then
    seconds = (tonumber(z:sub(2, 3)) * 3600 + tonumber(z:sub(4, 5)) * 60) * (z:sub(1, 1) == "-" and -1 or 1)
  else
    -- Both tables read back as local standard time, so the difference is the wall clocks' difference.
    local here, utc = os.date("*t", epoch), os.date("!*t", epoch)
    here.isdst, utc.isdst = false, false
    seconds = os.difftime(os.time(here), os.time(utc))
  end
  if seconds == 0 then return "Z" end
  local sign = seconds < 0 and "-" or "+"
  seconds = math.abs(seconds)
  return string.format("%s%02d:%02d", sign, math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

--- opts.mono() seconds, monotonic (default love.timer.getTime); opts.time() epoch seconds
--- (default os.time); opts.frame() -> number; opts.program() -> { tick, time, paused } or nil;
--- opts.started: the mono reading that is uptime 0 (default: now).
function Clocks.new(opts)
  opts = opts or {}
  local mono = opts.mono or default_mono
  local time = opts.time or os.time
  local self = setmetatable({
    mono = mono, time = time, frame_fn = opts.frame, program_fn = opts.program,
    started = opts.started or mono(),
  }, Clocks)
  self.last_second = time()
  self.base_epoch = self.last_second       -- wall = base_epoch + (mono - base_mono)
  self.base_mono = mono()
  self.calibrated = false
  self.zone = Clocks.offset(self.last_second)
  self.zone_at = self.base_mono
  return self
end

--- Start again from the wall clock now (after a sleep, or a change of the system time): whole seconds
--- from `os.time`, the milliseconds lined up at its next tick, and the UTC offset read again.
function Clocks:recalibrate()
  local second = self.time()
  self.last_second = second
  self.base_epoch, self.base_mono = second, self.mono()
  self.calibrated = false
  self.zone = Clocks.offset(second)
  self.zone_at = self.base_mono
  self.recalibrations = (self.recalibrations or 0) + 1
end

--- Line the milliseconds up with the wall clock's second. Cheap; `stamp` calls it.
function Clocks:calibrate()
  if self.calibrated then return end
  local second = self.time()
  if second ~= self.last_second then
    self.base_epoch, self.base_mono = second, self.mono()
    self.calibrated = true
  end
end

--- Wall-clock seconds since the epoch, with a fraction.
function Clocks:epoch()
  self:calibrate()
  local mono = self.mono()
  local epoch = self.base_epoch + (mono - self.base_mono)
  local wall = self.time()
  -- `wall` is the whole second: a true reading is in [wall, wall + 1).
  if epoch < wall - 1 or epoch >= wall + 2 then
    self:recalibrate()
    mono = self.mono()
    epoch = self.base_epoch + (mono - self.base_mono)
  elseif mono - (self.zone_at or mono) >= 60 then
    self.zone = Clocks.offset(wall)
    self.zone_at = mono
  end
  return epoch
end

--- `epoch` (default now) as local ISO 8601 with milliseconds and the UTC offset.
function Clocks:iso(epoch)
  epoch = epoch or self:epoch()
  local whole = math.floor(epoch)
  local ms = math.floor((epoch - whole) * 1000)
  return os.date("%Y-%m-%dT%H:%M:%S", whole) .. string.format(".%03d", ms) .. self.zone
end

--- Seconds since the program started, to the millisecond.
function Clocks:uptime()
  return math.floor((self.mono() - self.started) * 1000 + 0.5) / 1000
end

--- The clock block: wall, uptime, frame and (when the program has one) program.
function Clocks:stamp()
  local out = { wall = self:iso(), uptime = self:uptime() }
  if self.frame_fn then
    local ok, frame = pcall(self.frame_fn)
    if ok then out.frame = frame end
  end
  if self.program_fn then
    local ok, program = pcall(self.program_fn)
    if ok and type(program) == "table" and next(program) ~= nil then out.program = program end
  end
  return out
end

return Clocks
