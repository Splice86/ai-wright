local Synth = require("modules.sfx.synth")
local Mix = require("modules.sfx.mix")

local function peak(b) local m = 0; for i = 1, #b do m = math.max(m, math.abs(b[i])) end return m end

return function(t)
  t.test("every sound is audible, in range and the same each time", function()
    for _, name in ipairs(Synth.names) do
      local a, b = Synth.make(name), Synth.make(name)
      t.ok(peak(a) > 0.1 and peak(a) <= 1.3, name .. " peak " .. peak(a))
      t.eq(#a, #b); t.eq(a[math.floor(#a / 3)], b[math.floor(#b / 3)])
    end
  end)

  t.test("cues land at their time and the result is as long as asked", function()
    local mix = Mix.render({ { at = 0.5, sound = "beep" } }, 1)
    t.eq(#mix, Synth.RATE)
    for i = 1, Synth.RATE / 2 do if mix[i] ~= 0 then t.ok(false, "sound before its cue") break end end
    t.ok(peak(mix) > 0.3)
  end)

  t.test("a hum of any length repeats one loop with no jump at the seam", function()
    local loop = Synth.make("hum")
    t.near(loop[#loop], loop[1], 0.08)
    local mix = Mix.render({ { at = 0, sound = "hum", length = 12 } }, 12)
    t.near(mix[Synth.RATE * 10 + 101], mix[101], 1e-9)
  end)

  t.test("piling sounds up never leaves the range", function()
    local cues = {}
    for i = 1, 8 do cues[i] = { at = 0, sound = "beep" } end
    t.ok(peak(Mix.render(cues, 0.2)) <= 1)
  end)

  t.test("an unknown sound is reported", function()
    local mix, why = Mix.render({ { at = 0, sound = "kazoo" } }, 1)
    t.eq(mix, nil); t.contains(why, "kazoo")
  end)

  t.test("the wav has a header and two bytes a sample", function()
    local wav = Mix.wav({ rate = 48000, 0, 0.5, -0.5 })
    t.eq(wav:sub(1, 4), "RIFF"); t.eq(#wav, 44 + 6)
  end)
end
