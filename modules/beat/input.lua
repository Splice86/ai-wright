-- beat.input: the host adapter for the sound a program listens to. Guide: docs/BEAT.md.
--
--   local Input = require("modules.beat.input")
--   local names = Input.devices()                      -- recording devices LÖVE can see
--   local name = Input.prefer(names, { "Monitor of" }) -- the first name containing a wanted text, else the first
--   local input, why = Input.open(name)                -- nil, why  when nothing can be opened
--   local samples, count, rate = input:poll()          -- what arrived since the last poll
--   input:close()
--
--   local input = Input.synth(128)                     -- no microphone: 4 s of 128 bpm kicks, 4 s of wub, repeating
--
-- On a PipeWire or PulseAudio machine the "Monitor of ..." inputs carry what an output is
-- playing, so a program can follow a mixer or the speakers without a cable. On macOS the program needs
-- microphone permission; elsewhere the system may need it too.
--
-- Boundaries: an adapter. It calls love.audio (or `opts.audio`) and hands the rest of the program plain floats.
-- Main thread only.
local Input = {}

local RATE = 44100

local function recording_devices(opts)
  local audio = (opts and opts.audio) or love.audio
  return audio.getRecordingDevices()
end

--- The names of the recording devices, the system default first. opts.audio stands in for love.audio.
function Input.devices(opts)
  local names = {}
  for index, device in ipairs(recording_devices(opts)) do names[index] = device:getName() end
  return names
end

--- The first name containing one of `patterns` (plain text, tried in order), else the first name, else "".
function Input.prefer(names, patterns)
  for _, pattern in ipairs(patterns or {}) do
    for _, name in ipairs(names) do
      if name:find(pattern, 1, true) then return name end
    end
  end
  return names[1] or ""
end

local Device = {}
Device.__index = Device

--- Open the input called `name`. A name that is not there any more (a device that was unplugged, or a settings
--- file from another computer) falls back to the system's default recording device, the first one LÖVE lists.
--- `input.name` is the one actually opened.
function Input.open(name, opts)
  local devices = recording_devices(opts)
  local device = devices[1]
  for _, candidate in ipairs(devices) do
    if candidate:getName() == name then device = candidate end
  end
  if not device then return nil, "no recording device" end
  local opened = device:getName()
  if not device:start(1024, RATE, 16, 1) then return nil, "could not start " .. opened end
  return setmetatable({ name = opened, device = device, samples = {}, rate = device:getSampleRate() }, Device)
end

--- samples, count, rate. The same table is filled again each time: only the first `count` entries are new.
function Device:poll()
  local data = self.device:getData()
  if not data then return self.samples, 0, self.rate end
  local count, samples = data:getSampleCount(), self.samples
  for i = 1, count do samples[i] = data:getSample(i - 1) end
  return samples, count, self.rate
end

function Device:close() self.device:stop() end

local Synth = {}
Synth.__index = Synth

--- A fake source: a kick on every beat at `bpm`, one in four twice as hard as the rest, for four seconds; then four
--- seconds of wobbling bass; and round again. opts.clock() returns seconds (default love.timer.getTime).
function Input.synth(bpm, opts)
  local clock = (opts and opts.clock) or love.timer.getTime
  bpm = bpm or 128
  return setmetatable({ name = ("synth %d bpm"):format(bpm), bpm = bpm, clock = clock, samples = {},
    index = 0, started = clock(), done = 0 }, Synth)
end

function Synth:poll()
  local want = math.floor((self.clock() - self.started) * RATE) - self.done
  want = math.max(0, math.min(want, 8192))
  local samples, period = self.samples, 60 / self.bpm
  for i = 1, want do
    local time = self.index / RATE
    if time % 8 >= 4 then
      -- every other four seconds: a dubstep-style wub instead of kicks
      samples[i] = 0.7 * (0.6 + 0.4 * math.sin(2 * math.pi * 8 * time)) * math.sin(2 * math.pi * 55 * time)
    else
      local beat = math.floor(time / period)
      local amp = (beat % 4 == 0) and 0.8 or 0.4
      samples[i] = amp * math.exp(-(time % period) / 0.1) * math.sin(2 * math.pi * 60 * time)
    end
    self.index = self.index + 1
  end
  self.done = self.done + want
  return samples, want, RATE
end

function Synth:close() end

return Input
