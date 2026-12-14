local Input = require("modules.beat.input")
local Detector = require("modules.beat.detector")

local function device(name, starts)
  return {
    getName = function() return name end,
    start = function() return starts ~= false end,
    stop = function(self) self.stopped = true end,
    getSampleRate = function() return 44100 end,
    getData = function() return nil end,
  }
end

local function audio(...)
  local list = { ... }
  return { getRecordingDevices = function() return list end }
end

return function(t)
  t.test("devices are listed, and prefer picks by pattern order", function()
    local names = Input.devices({ audio = audio(device("Mic"), device("Monitor of Speakers")) })
    t.eq(#names, 2)
    t.eq(Input.prefer(names, { "Monitor of", "Mic" }), "Monitor of Speakers")
    t.eq(Input.prefer(names, { "nothing" }), "Mic")
    t.eq(Input.prefer({}, { "Mic" }), "")
  end)

  t.test("a missing name falls back to the default device", function()
    local input = Input.open("Unplugged", { audio = audio(device("Mic"), device("Other")) })
    t.eq(input.name, "Mic")
    local samples, count, rate = input:poll()
    t.eq(type(samples), "table"); t.eq(count, 0); t.eq(rate, 44100)
    input:close()
    t.eq(input.device.stopped, true)
  end)

  t.test("no device, or one that will not start, is nil and a reason", function()
    local input, why = Input.open("Mic", { audio = audio() })
    t.eq(input, nil); t.contains(why, "no recording device")
    input, why = Input.open("Mic", { audio = audio(device("Mic", false)) })
    t.eq(input, nil); t.contains(why, "could not start")
  end)

  t.test("the synth is heard as kicks at its tempo, then as a wobble", function()
    local now = 0
    local input, detector = Input.synth(120, { clock = function() return now end }), Detector.new()
    local kicks, wobble, bpm = 0, 0, nil
    for frame = 1, 8 * 60 do
      now = frame / 60
      local samples, count, rate = input:poll()
      local heard = detector:feed(samples, count, rate)
      if frame < 4 * 60 then
        if heard.beat then kicks = kicks + 1 end
        bpm = heard.bpm
      elseif frame > 5 * 60 then
        wobble = math.max(wobble, heard.wobble)
      end
    end
    -- the detector takes about two seconds to settle after a loud start; from then on, one per beat
    t.ok(kicks >= 3 and kicks <= 8, "kicks: " .. kicks)
    t.near(bpm, 120, 8)
    t.ok(wobble > 0.5, "wobble: " .. wobble)
  end)
end
