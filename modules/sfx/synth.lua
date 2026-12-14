-- sfx.synth: makes each sound as a list of samples (-1..1). Pure and repeatable: the same name and options always
-- give the same samples.
--
--   local buffer = Synth.make("beep", { freq = 880, length = 0.12 })     -- buffer[i], buffer.rate
local Synth = {}

Synth.RATE = 48000
Synth.LOOP = 10          -- seconds after which a looping sound repeats exactly
Synth.LOOPS = { hum = true }

local sin, pi, floor, min, max, exp = math.sin, math.pi, math.floor, math.min, math.max, math.exp
local TAU = 2 * pi

-- white noise in -1..1 from a small generator of our own, so it repeats
local function noise(seed)
  local state = (seed or 1) % 2147483647
  if state <= 0 then state = state + 2147483646 end
  return function()
    state = (state * 48271) % 2147483647
    return state / 1073741823.5 - 1
  end
end

local function render(length, fn)
  local rate = Synth.RATE
  local out = { rate = rate }
  for i = 1, max(1, floor(length * rate + 0.5)) do out[i] = fn((i - 1) / rate, (i - 1) / max(1, length * rate - 1)) end
  return out
end

-- short rise and fall, so nothing clicks
local function edges(t, length, attack, release)
  return min(1, t / attack, max(0, length - t) / release)
end

local make = {}

function make.blip(o)
  local f, length = o.freq or 1600, o.length or 0.025
  return render(length, function(t) return sin(TAU * f * t) * edges(t, length, 0.002, 0.012) end)
end

function make.beep(o)
  local f, length = o.freq or 880, o.length or 0.12
  return render(length, function(t)
    return (sin(TAU * f * t) + 0.25 * sin(TAU * f * 2 * t)) * 0.8 * edges(t, length, 0.005, 0.03)
  end)
end

function make.boop(o)
  local f, length = o.freq or 330, o.length or 0.18
  local phase = 0
  return render(length, function(t, k)
    phase = phase + TAU * f * (1 - 0.35 * k) / Synth.RATE
    return sin(phase) * edges(t, length, 0.008, 0.08)
  end)
end

-- a run of tiny tones at random pitches: machinery thinking
function make.chatter(o)
  local length, speed = o.length or 0.6, o.speed or 28
  local random = noise(o.seed or 5)
  local slot, f, on = -1, 0, false
  return render(length, function(t)
    local now = floor(t * speed)
    if now ~= slot then slot, f, on = now, 900 + (random() + 1) * 1100, random() > -0.4 end
    local into = t * speed - now
    if not on or into > 0.55 then return 0 end
    return sin(TAU * f * t) * 0.6 * min(1, into / 0.08, (0.55 - into) / 0.15)
  end)
end

-- two quick notes then a held one: something has locked on
function make.lock(o)
  local f, length = o.freq or 740, o.length or 0.42
  return render(length, function(t)
    local note, start, dur = f, 0, 0.07
    if t >= 0.18 then note, start, dur = f * 1.5, 0.18, length - 0.18
    elseif t >= 0.09 then start = 0.09 end
    local into = t - start
    if into > dur then return 0 end
    return (sin(TAU * note * t) + 0.3 * sin(TAU * note * 3 * t)) * 0.7 * edges(into, dur, 0.004, 0.05)
  end)
end

-- a rising three-note chord: granted, confirmed
function make.confirm(o)
  local f, length = o.freq or 523.25, o.length or 0.7
  local notes = { { f, 0 }, { f * 1.26, 0.07 }, { f * 1.5, 0.14 }, { f * 2, 0.21 } }
  return render(length, function(t)
    local v = 0
    for _, n in ipairs(notes) do
      local into = t - n[2]
      if into > 0 then v = v + sin(TAU * n[1] * into) * exp(-into * 6) * min(1, into / 0.004) end
    end
    return v * 0.35 * min(1, (length - t) / 0.05)
  end)
end

-- air rushing past: noise through a band that sweeps up and back
function make.whoosh(o)
  local length = o.length or 0.7
  local random = noise(o.seed or 11)
  local low, high = 0, 0
  local top = o.top or 5200
  return render(length, function(_, k)
    local arc = sin(pi * k)
    local cutoff = 180 + (top - 180) * arc * arc
    local a = 1 - exp(-TAU * cutoff / Synth.RATE)
    local b = 1 - exp(-TAU * cutoff * 0.25 / Synth.RATE)
    local n = random()
    high = high + a * (n - high)
    low = low + b * (n - low)
    return max(-1, min(1, (high - low) * 2.2)) * arc * arc
  end)
end

-- a tone climbing toward something
function make.riser(o)
  local length, from, to = o.length or 1.2, o.from or 110, o.to or 880
  local phase = 0
  return render(length, function(t, k)
    phase = phase + TAU * from * (to / from) ^ k / Synth.RATE
    return (sin(phase) + 0.3 * sin(phase * 2.01)) * 0.7 * k * min(1, (length - t) / 0.02)
  end)
end

-- a low hit
function make.thump(o)
  local f, length = o.freq or 110, o.length or 0.45
  local random = noise(o.seed or 3)
  local phase = 0
  return render(length, function(t)
    phase = phase + TAU * (f * 0.35 + f * 0.65 * exp(-t * 18)) / Synth.RATE
    local click = t < 0.006 and random() * 0.5 or 0
    return (sin(phase) * 0.8 * exp(-t * 9) + click * 0.35) * min(1, (length - t) / 0.03)
  end)
end

-- a hard jump: a falling electric chirp over a small hit
function make.zap(o)
  local f, length = o.freq or 2400, o.length or 0.16
  local phase, low = 0, 0
  return render(length, function(t)
    phase = phase + TAU * (260 + f * exp(-t * 38)) / Synth.RATE
    low = low + TAU * 95 / Synth.RATE
    local square = sin(phase) >= 0 and 1 or -1
    return (square * 0.35 * exp(-t * 20) + sin(low) * 0.7 * exp(-t * 14)) * min(1, (length - t) / 0.02)
  end)
end

-- broken signal
function make.static(o)
  local length = o.length or 0.35
  local random = noise(o.seed or 19)
  local hold, value, gate, step = 0, 0, 1, 0
  return render(length, function(t)
    if t >= step then step = step + 0.035; gate = random() > -0.2 and 1 or 0; hold = 1 + floor((random() + 1) * 12) end
    if floor(t * Synth.RATE) % hold == 0 then value = random() end
    return value * gate * 0.7 * edges(t, length, 0.004, 0.05)
  end)
end

-- a room of running equipment; meant to lie under everything. Every tone and swell fits a whole number of times
-- into LOOP seconds, so the mixer can repeat one loop for as long as it likes.
function make.hum(o)
  local length = o.length or Synth.LOOP
  local f = floor((o.freq or 55) * Synth.LOOP + 0.5) / Synth.LOOP
  local random = noise(o.seed or 23)
  local air = 0
  return render(length, function(t)
    local swell = 0.82 + 0.18 * sin(TAU * 0.1 * t)
    air = air + 0.02 * (random() - air)
    return (sin(TAU * f * t) * 0.5 + sin(TAU * (2 * f + 0.2) * t) * 0.25 + sin(TAU * (3 * f + 0.5) * t) * 0.1
      + sin(TAU * 8 * f * t) * 0.025 * (1 + sin(TAU * 0.3 * t)) + air * 0.9) * swell
  end)
end

Synth.names = {}
for name in pairs(make) do Synth.names[#Synth.names + 1] = name end
table.sort(Synth.names)

function Synth.make(name, opts)
  local fn = make[name]
  if not fn then return nil, "unknown sound " .. tostring(name) end
  return fn(opts or {})
end

return Synth
