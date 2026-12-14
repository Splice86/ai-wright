-- The bass detector against synthetic audio: kicks, silence, treble, and a hard kick against a soft one.
local Beat = require("modules.beat.detector")

local RATE, CHUNK = 44100, 735

-- `seconds` of audio as chunks. kick(t) -> amplitude of a 60 Hz thump at time t, hat(t) -> amplitude of 9 kHz.
local function render(seconds, kick, hat)
  local chunks, n = {}, math.floor(seconds * RATE / CHUNK)
  local index = 0
  for c = 1, n do
    local chunk = {}
    for i = 1, CHUNK do
      local time = index / RATE
      chunk[i] = (kick and kick(time) or 0) * math.sin(2 * math.pi * 60 * time)
        + (hat and hat(time) or 0) * math.sin(2 * math.pi * 9000 * time)
      index = index + 1
    end
    chunks[c] = chunk
  end
  return chunks
end

local function run(beat, chunks)
  local beats, peak_energy, times = 0, 0, {}
  local at = 0
  for _, chunk in ipairs(chunks) do
    local out = beat:feed(chunk, #chunk, RATE)
    at = at + #chunk / RATE
    if out.beat then beats = beats + 1; times[#times + 1] = at end
    peak_energy = math.max(peak_energy, out.energy)
  end
  return beats, peak_energy, times
end

-- A kick every `period` seconds: a fast attack and a 100 ms decay.
local function kicks(period, amplitude)
  return function(time)
    local since = time % period
    return amplitude * math.exp(-since / 0.1)
  end
end

return function(t)
  t.test("a kick every half second is found once each", function()
    local beats = run(Beat.new(), render(8, kicks(0.5, 0.8)))
    t.ok(beats >= 14 and beats <= 17, "expected about 16 beats in 8 seconds, got " .. beats)
  end)

  t.test("silence and a steady hum make no beats", function()
    t.eq(run(Beat.new(), render(3, nil, nil)), 0)
    t.eq(run(Beat.new(), render(5, function() return 0.5 end)), 0, "a constant bass tone is not a beat")
  end)

  t.test("treble alone is not bass", function()
    local beats, energy = run(Beat.new(), render(4, nil, kicks(0.25, 0.8)))
    t.eq(beats, 0)
    t.ok(energy < 0.05, "treble leaked into the envelope: " .. energy)
  end)

  t.test("a harder kick gives a bigger envelope than a soft one", function()
    local function energy_after(amplitude)
      local beat = Beat.new()
      -- a loud passage first, so the soft one is soft against something
      run(beat, render(4, kicks(0.5, 0.8)))
      local _, peak = run(beat, render(2, kicks(0.5, amplitude)))
      return peak
    end
    local hard, soft = energy_after(0.8), energy_after(0.2)
    t.ok(hard > soft + 0.2, ("hard %.2f should clearly beat soft %.2f"):format(hard, soft))
  end)

  t.test("the envelope dies away between kicks", function()
    local beat = Beat.new()
    run(beat, render(3, kicks(10, 0.8)))                    -- one kick, then quiet
    local silent = render(1, nil)
    run(beat, silent)
    t.ok(beat.energy < 0.05, "still " .. beat.energy .. " a second after the kick")
  end)

  t.test("higher sensitivity finds a kick that a lower one misses", function()
    -- a modest kick riding on a loud sustained bass line
    local function pattern(time) return 0.3 + 0.35 * math.exp(-(time % 0.5) / 0.1) end
    local chunks = render(6, pattern)
    local low = run(Beat.new({ sensitivity = 0.3 }), chunks)
    local high = run(Beat.new({ sensitivity = 2 }), chunks)
    t.ok(high > low, ("sensitivity 2 found %d, sensitivity 0.3 found %d"):format(high, low))
  end)
  t.test("it measures the gap between kicks", function()
    local beat = Beat.new()
    run(beat, render(6, kicks(0.5, 0.8)))
    t.near(beat.interval, 0.5, 0.05)
    local beat2 = Beat.new()
    run(beat2, render(6, kicks(0.35, 0.8)))
    t.near(beat2.interval, 0.35, 0.05)
  end)

  t.test("kicks on every beat flash quickly, half-time swells slowly", function()
    local function after(period)
      local beat = Beat.new()
      run(beat, render(8, kicks(period, 0.8)))
      return beat:tau(), beat:pace()
    end
    local fast_tau, fast_pace = after(0.25)
    local normal_tau, normal_pace = after(0.47)
    local slow_tau, slow_pace = after(0.94)
    t.ok(fast_tau < normal_tau and normal_tau < slow_tau, "the envelope should lengthen as the kicks thin out")
    t.near(normal_pace, 1, 0.15)
    t.ok(fast_pace > normal_pace * 1.5, "kicks twice as often should be about twice the pace")
    t.ok(slow_pace < normal_pace * 0.65, "half-time should be about half the pace")
  end)

  t.test("the tempo is forgotten when the beat stops", function()
    local beat = Beat.new()
    run(beat, render(6, kicks(0.5, 0.8)))
    t.ok(beat.interval)
    run(beat, render(4, nil))
    t.eq(beat.interval, nil)
  end)
  -- the largest wobble the detector reports over a stretch of audio
  local function wobble_of(chunks)
    local beat, most = Beat.new(), 0
    for i, chunk in ipairs(chunks) do
      local out = beat:feed(chunk, #chunk, RATE)
      if i > #chunks / 3 then most = math.max(most, out.wobble) end   -- give it a moment to settle
    end
    return most
  end

  t.test("a dubstep wub (bass loudness swinging 8 times a second) is a wobble", function()
    local wub = render(4, function(time) return 0.6 + 0.4 * math.sin(2 * math.pi * 8 * time) end)
    t.ok(wobble_of(wub) > 0.5, "wub gave " .. wobble_of(wub))
  end)

  t.test("a grinding bass (two detuned notes beating 14 times a second) is a wobble", function()
    local chunks, index = {}, 0
    for c = 1, math.floor(4 * RATE / CHUNK) do
      local chunk = {}
      for i = 1, CHUNK do
        local time = index / RATE
        chunk[i] = 0.4 * math.sin(2 * math.pi * 50 * time) + 0.4 * math.sin(2 * math.pi * 64 * time)
        index = index + 1
      end
      chunks[c] = chunk
    end
    t.ok(wobble_of(chunks) > 0.4, "grind gave " .. wobble_of(chunks))
  end)

  t.test("kicks, a steady bass and silence are not a wobble", function()
    t.ok(wobble_of(render(8, kicks(0.5, 0.8))) < 0.15, "128 bpm kicks")
    t.ok(wobble_of(render(8, kicks(0.35, 0.8))) < 0.15, "170 bpm kicks")
    t.ok(wobble_of(render(4, function() return 0.5 end)) < 0.05, "steady bass")
    t.eq(wobble_of(render(3, nil)), 0)
  end)
  t.test("wobble sensitivity decides whether a shallow wobble counts", function()
    -- bass loudness swinging only a little (0.12 of its level) 9 times a second
    local shallow = render(5, function(time) return 0.5 + 0.06 * math.sin(2 * math.pi * 9 * time) end)
    local function with(sensitivity)
      local beat, most = Beat.new({ wobble_sensitivity = sensitivity }), 0
      for i, chunk in ipairs(shallow) do
        local out = beat:feed(chunk, #chunk, RATE)
        if i > #shallow / 3 then most = math.max(most, out.wobble) end
      end
      return most
    end
    t.ok(with(3) > with(1) + 0.2, ("sensitivity 3 gave %.2f, 1 gave %.2f"):format(with(3), with(1)))
    t.ok(with(0.3) < 0.1, "a low sensitivity should ignore it: " .. with(0.3))
  end)
  t.test("it reports the kick rate in beats per minute", function()
    local beat = Beat.new()
    t.eq(beat:bpm(), nil)
    local out
    for _, chunk in ipairs(render(8, kicks(0.5, 0.8))) do out = beat:feed(chunk, #chunk, RATE) end
    t.near(out.bpm, 120, 8)
    local slow = Beat.new()
    for _, chunk in ipairs(render(10, kicks(0.75, 0.8))) do out = slow:feed(chunk, #chunk, RATE) end
    t.near(out.bpm, 80, 6)
  end)
  t.test("the wave is the audio itself, scaled to fill -1..1, oldest first", function()
    local beat = Beat.new()
    local out
    for _, chunk in ipairs(render(1, function() return 0.1 end)) do out = beat:feed(chunk, #chunk, RATE) end
    t.eq(#out.wave, Beat.WAVE)
    local lo, hi = 9, -9
    for _, v in ipairs(out.wave) do lo, hi = math.min(lo, v), math.max(hi, v); t.ok(v >= -1 and v <= 1) end
    t.ok(hi > 0.7 and lo < -0.7, ("a quiet input should still fill the wave: %.2f..%.2f"):format(lo, hi))
  end)

  t.test("the history scrolls: a kick enters at the end and moves back", function()
    local beat = Beat.new()
    local silent = render(1, nil)
    for _, chunk in ipairs(silent) do beat:feed(chunk, #chunk, RATE) end
    local kick = render(0.2, kicks(10, 0.8))
    local out
    for _, chunk in ipairs(kick) do out = beat:feed(chunk, #chunk, RATE) end
    t.eq(#out.hist, Beat.HIST)
    t.ok(out.hist[Beat.HIST] > 0.2, "the newest value should be the kick")
    for _, chunk in ipairs(render(1, nil)) do out = beat:feed(chunk, #chunk, RATE) end
    local at, best = 0, 0
    for i, v in ipairs(out.hist) do if v > best then at, best = i, v end end
    t.ok(at < Beat.HIST - 20 and best > 0.2, "the kick should have scrolled back: at " .. at)
  end)
end
