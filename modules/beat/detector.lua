-- beat.detector: the bass of a stream of audio, as a kick envelope. Guide: docs/BEAT.md.
--
--   local Detector = require("modules.beat.detector")
--   local beat = Detector.new({ sensitivity = 1 })
--   -- each frame, with the samples that arrived (floats -1..1, any chunk size)
--   local out = beat:feed(samples, count, sample_rate)
--   out.level    0..1  how loud the bass is now, against the loudest bass of the last few seconds
--   out.energy   0..1  the kick envelope: jumps to how hard a kick hit, then dies away
--   out.beat     true  on the one chunk where a kick started
--   out.strength 0..1  how hard that kick is (also on the chunks that follow it within `window`)
--   out.interval seconds between kicks lately (median of the last few), nil until two kicks were heard
--   out.wave     128 numbers, -1..1: the last stretch of the audio itself, oldest first (scaled to the recent peak)
--   out.hist     120 numbers, 0..1: the kick envelope over the last 4 seconds, oldest first (30 a second)
--   out.bpm      the kick rate as beats per minute (60 / interval), nil until it is known
--   out.pace     how fast the kicks are against a 128 bpm four-on-the-floor (1.0): 2 for a kick on every
--                half beat, 0.5 for half time. Multiply animation speed by it.
--   out.wobble   0..1  how much the bass is wobbling or grinding: a dubstep wub, a drum-and-bass reese.
--                0 for kicks, steady bass and silence.
--
-- Wobble is fast, deep ups and downs in the loudness of the bass, many times a second: it is
-- found by counting how often the bass envelope crosses its own slower average (kicks cross it
-- about twice each, wubs and grinds far more) and how deep those swings are.
--
-- The envelope follows the tempo: it falls away in about a third of the gap between kicks, so
-- kicks on every beat give short quick flashes and half-time bass gives long slow swells.

-- The bass is what is left under `cutoff` Hz after two one-pole filters. A kick is the bass
-- energy rising `ratio` times above its own recent average; `sensitivity` lowers that ratio.
--
-- Boundaries: pure Lua, no love.*. It holds only numbers, so it runs in a test and on a worker.
local Beat = {}
Beat.__index = Beat

local exp, sqrt, min, max, pi, abs = math.exp, math.sqrt, math.min, math.max, math.pi, math.abs

Beat.WAVE, Beat.HIST = 128, 120
local HIST_RATE = 30
local REF_TAU = 0.14      -- the envelope fall time at the reference tempo (128 bpm kicks)
local FLOOR = 0.003        -- the quietest bass peak we normalise against (rms, full scale = 1)
local GATE = 0.004         -- bass quieter than this is never a kick

function Beat.new(opts)
  opts = opts or {}
  return setmetatable({
    cutoff = opts.cutoff or 140,
    sensitivity = opts.sensitivity or 1,
    min_interval = opts.min_interval or 0.18,   -- seconds between kicks
    window = opts.window or 0.08,               -- seconds after a kick in which it may still get harder
    decay = opts.decay or 0.16,                 -- seconds for the envelope to fall by 1/e before a tempo is known
    gaps = {}, interval = nil,
    y1 = 0, y2 = 0,
    avg = 0, peak = FLOOR,
    level = 0, energy = 0, strength = 0,
    since = 1, armed = true, open = 0, warm = false,
    env = 0, smooth = 0, slow = 0, side = 0, depth = 0, flip_rate = 0, wobble = 0,
    wobble_sensitivity = opts.wobble_sensitivity or 1,
    wave = {}, tail = {}, tail_at = 0, wave_peak = 0.05, hist = {}, hist_clock = 0,
  }, Beat)
end

--- The kick must be this many times the recent average bass. Sensitivity 1 is 1.9.
function Beat:ratio()
  return 1 + 0.9 / max(self.sensitivity, 0.05)
end

--- Seconds for the envelope to fall by 1/e: a third of the gap between kicks, within limits.
function Beat:tau()
  if not self.interval then return self.decay end
  return math.max(0.06, math.min(0.45, self.interval * 0.3))
end

--- The kick rate in beats per minute, or nil until two kicks were heard.
function Beat:bpm()
  return self.interval and 60 / self.interval or nil
end

function Beat:pace()
  return math.max(0.4, math.min(2.5, REF_TAU / self:tau()))
end

local function median(list)
  local copy = {}
  for i, v in ipairs(list) do copy[i] = v end
  table.sort(copy)
  return copy[math.floor((#copy + 1) / 2)]
end

-- A kick came `gap` seconds after the last one.
local function note_gap(self, gap)
  if gap < 0.2 or gap > 2.0 then return end
  local gaps = self.gaps
  gaps[#gaps + 1] = gap
  if #gaps > 6 then table.remove(gaps, 1) end
  if #gaps >= 2 then self.interval = median(gaps) end
end

-- keep the last stretch of the audio, rescaled so a quiet input still draws a visible wave
local function remember_wave(self, samples, count)
  local tail, at = self.tail, self.tail_at
  local peak = 0
  for i = 1, count do
    at = at % 512 + 1
    local v = samples[i]
    tail[at] = v
    if v > peak then peak = v elseif -v > peak then peak = -v end
  end
  self.tail_at = at
  self.wave_peak = math.max(peak, self.wave_peak * 0.995, 0.02)
  local wave, n = self.wave, Beat.WAVE
  local scale = 1 / self.wave_peak
  for i = 1, n do
    local index = (at - (n - i) * 4 - 1) % 512 + 1       -- every fourth sample of the last 512
    local v = (tail[index] or 0) * scale
    wave[i] = v > 1 and 1 or (v < -1 and -1 or v)
  end
end

-- the kick envelope, sampled 30 times a second into a list that scrolls
local function remember_history(self, dt, energy)
  self.hist_clock = self.hist_clock + dt
  local hist = self.hist
  local step = 1 / HIST_RATE
  while self.hist_clock >= step do
    self.hist_clock = self.hist_clock - step
    for i = 1, Beat.HIST - 1 do hist[i] = hist[i + 1] or 0 end
    hist[Beat.HIST] = energy
  end
  for i = 1, Beat.HIST do hist[i] = hist[i] or 0 end
end

function Beat:set_sensitivity(value) self.sensitivity = value end

--- How readily wobbles and grinds count: higher finds shallower, slower ones (default 1).
function Beat:set_wobble_sensitivity(value) self.wobble_sensitivity = value end

--- Feed `count` samples (default #samples) recorded at `rate` Hz.
function Beat:feed(samples, count, rate)
  count = count or #samples
  rate = rate or 44100
  local out = self.out or {}
  self.out = out
  out.beat = false
  out.wave, out.hist = self.wave, self.hist
  if count <= 0 then
    out.level, out.energy, out.strength = self.level, self.energy, self.strength
    out.interval, out.pace, out.wobble, out.bpm = self.interval, self:pace(), self.wobble, self:bpm()
    return out
  end
  local a = 1 - exp(-2 * pi * self.cutoff / rate)
  local y1, y2, sum = self.y1, self.y2, 0
  -- the bass loudness as a fast envelope (peak hold, then a 15 Hz smoothing), and its slow average
  local env, smooth, slow, side = self.env, self.smooth, self.slow, self.side
  local fall = exp(-1 / (rate * 0.008))
  local follow = 1 - exp(-2 * pi * 15 / rate)
  local trend = 1 - exp(-1 / (rate * 0.15))
  local flips, deviation = 0, 0
  for i = 1, count do
    y1 = y1 + a * (samples[i] - y1)
    y2 = y2 + a * (y1 - y2)
    sum = sum + y2 * y2
    local level = y2 < 0 and -y2 or y2
    env = level > env and level or env * fall
    smooth = smooth + follow * (env - smooth)
    slow = slow + trend * (smooth - slow)
    local swing = smooth - slow
    local margin = 0.08 * slow
    if side >= 0 and swing < -margin then side, flips = -1, flips + 1
    elseif side <= 0 and swing > margin then side, flips = 1, flips + 1 end
    deviation = deviation + (swing < 0 and -swing or swing)
  end
  self.y1, self.y2 = y1, y2
  remember_wave(self, samples, count)
  self.env, self.smooth, self.slow, self.side = env, smooth, slow, side
  local rms = sqrt(sum / count)
  local dt = count / rate

  if not self.warm then self.warm, self.avg = true, rms end   -- no kick on the first chunk
  self.peak = max(rms, self.peak * exp(-dt / 4), FLOOR)
  self.avg = self.avg + (rms - self.avg) * (1 - exp(-dt / 1.0))
  self.level = min(rms / self.peak, 1)
  self.since = self.since + dt

  -- wobble: deep swings, crossing the average many times a second, while there is bass at all
  local dt_ = dt
  self.depth = self.depth + (deviation / count / max(slow, 1e-6) - self.depth) * (1 - exp(-dt_ / 0.3))
  self.flip_rate = self.flip_rate * exp(-dt_ / 0.5) + flips / 0.5
  local s = max(self.wobble_sensitivity, 0.05)
  local rate_part = min(1, max(0, (self.flip_rate * s ^ 0.5 - 6) / 8))
  local depth_part = min(1, max(0, (self.depth * s - 0.08) / 0.25))
  local target = (rms > GATE and self.level > 0.2) and rate_part * depth_part or 0
  local k = target > self.wobble and 0.1 or 0.25
  self.wobble = self.wobble + (target - self.wobble) * (1 - exp(-dt_ / k))

  local threshold = self.avg * self:ratio()
  if not self.armed and rms < threshold then self.armed = true end
  if self.armed and self.since >= self.min_interval and rms > threshold and rms > GATE and rms > self.peak * 0.25 then
    note_gap(self, self.since)
    self.armed, self.since, self.open = false, 0, self.window
    self.strength = 0
    out.beat = true
  end
  if self.open > 0 then
    self.open = self.open - dt
    self.strength = max(self.strength, self.level ^ 1.5)
    self.energy = max(self.energy, self.strength)
  else
    self.energy = self.energy * exp(-dt / self:tau())
  end
  if self.since > 2.5 then self.gaps, self.interval = {}, nil end   -- the beat stopped
  remember_history(self, dt, self.energy)
  out.level, out.energy, out.strength = self.level, self.energy, self.strength
  out.interval, out.pace, out.wobble, out.bpm = self.interval, self:pace(), self.wobble, self:bpm()
  return out
end

return Beat
