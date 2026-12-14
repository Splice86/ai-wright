local Timeline = require("modules.film.timeline")
local Framing = require("modules.film.framing")
local Ffmpeg = require("modules.film.ffmpeg")

local SCENES = { { duration = 2 }, { duration = 3, transition = "scan", transition_time = 0.5 }, { duration = 1, transition = "cut" } }

return function(t)
  t.test("transitions overlap, cuts do not", function()
    local tl = Timeline.build(SCENES)
    t.near(tl.entries[2].start, 1.5, 1e-9); t.near(tl.duration, 5.5, 1e-9); t.eq(Timeline.frames(tl, 30), 165)
    local at = Timeline.at(tl, 1.75)
    t.eq(at.current.index, 2); t.eq(at.before.index, 1); t.near(at.progress, 0.5, 1e-9)
    t.eq(Timeline.at(tl, 1).before, nil); t.near(Timeline.at(tl, 99).time, 1, 1e-9)
  end)

  t.test("a picture is not enlarged however far the spec asks, unless it says so", function()
    for i = 0, 40 do
      t.ok(Framing.view({ focus = { x = 0.9, y = 0.1, zoom = 50 } }, i / 10, 3840, 2160, 1920, 1080) <= 1 + 1e-9)
    end
    t.eq(Framing.view({}, 0, 400, 300, 1920, 1080), 1)
    t.ok(Framing.view({ enlarge = true }, 0, 400, 300, 1920, 1080) > 3)
  end)

  t.test("a long page scrolls from its top to its end", function()
    local spec = { scroll = true, duration = 8 }
    local _, _, top = Framing.view(spec, 0, 2200, 6000, 1920, 1080)
    local _, _, bottom = Framing.view(spec, 8, 2200, 6000, 1920, 1080)
    t.ok(top < 1000 and bottom > 5000)
  end)

  t.test("commands quote every word and delay each sound", function()
    t.eq(Ffmpeg.shell({ "a b", "it's" }), [['a b' 'it'\''s']])
    local filter = Ffmpeg.mix_filter({ { length = 2, at = 1.6 }, { length = 1, at = 4 } })
    t.contains(filter, "adelay=1600"); t.contains(filter, "amix=inputs=2")
    local argv = Ffmpeg.encode({ path = "o.mp4", width = 64, height = 36, fps = 30, codec = "h264_nvenc" })
    t.contains(table.concat(argv, " "), "-cq 18")
  end)
end
