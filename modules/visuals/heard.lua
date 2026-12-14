-- visuals.heard: what an effect is told each frame, filled in from whatever the program has. Guide: docs/VISUALS.md.
--
--   local Heard = require("modules.visuals.heard")
--   local state = Heard.new()
--   local heard = state:update(dt, from_detector_or_nil, { tempo = 100, tightness = 0.6 })
--
-- Give it a beat.detector result and it passes it on, adding `snap` (jumps on a kick, dies fast), `since` and `phase`.
-- Give it nil, or a few fields, and the rest is filled in. With `tempo` (bpm) and no input it makes its own gentle
-- kicks, so an effect stays alive with no sound at all. Any field the program sets itself wins.
--
-- The result is one table, reused every frame. Boundaries: pure Lua.
local Heard = {}
Heard.__index = Heard

local exp, max, min, sin, pi = math.exp, math.max, math.min, math.sin, math.pi

function Heard.new()
  local self = setmetatable({ out = {}, wave = {}, hist = {}, since = 9, snap = 0, env = 0, clock = 0, hist_clock = 0 }, Heard)
  for i = 1, 128 do self.wave[i] = 0 end
  for i = 1, 120 do self.hist[i] = 0 end
  return self
end

function Heard:update(dt, input, opts)
  opts = opts or {}
  local out = self.out
  for key in pairs(out) do out[key] = nil end
  local idle = input == nil and opts.tempo and opts.tempo > 0
  self.since = self.since + dt
  self.env = self.env * exp(-dt / 0.2)
  local beat, strength = false, 0
  if idle then
    local period = 60 / opts.tempo
    self.clock = self.clock + dt
    if self.clock >= period then
      self.clock = self.clock % period
      beat, strength, self.env = true, 0.6, 0.6
    end
    -- a slow ripple and a scrolling history, so things that graph them have something to graph
    local t = self.since
    for i = 1, 128 do self.wave[i] = self.env * sin(i / 128 * pi * 6 + t * 9) end
    self.hist_clock = self.hist_clock + dt
    while self.hist_clock >= 1 / 30 do
      self.hist_clock = self.hist_clock - 1 / 30
      for i = 1, 119 do self.hist[i] = self.hist[i + 1] end
      self.hist[120] = self.env
    end
  end
  out.beat, out.strength, out.energy, out.level, out.wobble = beat, strength, idle and self.env or 0, idle and self.env or 0, 0
  out.pace, out.wave, out.hist = 1, self.wave, self.hist
  if idle then out.bpm, out.interval = opts.tempo, 60 / opts.tempo end
  for key, value in pairs(input or {}) do out[key] = value end
  if out.beat then self.snap, self.since = max(0.5, out.strength or 0.5), 0 end
  self.snap = self.snap * exp(-dt / (0.30 - 0.22 * (opts.tightness or 0.6)))
  if not (input and input.snap) then out.snap = self.snap end
  if not (input and input.since) then out.since = self.since end
  if not (input and input.phase) then out.phase = out.interval and min(1, self.since / out.interval) or 0 end
  return out
end

return Heard
