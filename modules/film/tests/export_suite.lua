local Clip = require("modules.film.clip")
local Export = require("modules.film.export")

return function(t)
  t.test("a clip's frames are kept by file, part and rate", function()
    local clip = Clip.new({ file = "assets/video/a b.mp4", from = 1.5, length = 4, fps = 30 })
    t.eq(clip.folder, "assets/prepared/a_b_mp4-1500-4000-30")
    t.eq(Clip.new({ file = "x.mp4", length = 1, fps = 24, dir = "c" }).folder, "c/x_mp4-0-1000-24")
  end)

  t.test("an export says what it is missing", function()
    local ok, why = pcall(Export.new, { path = "a.mp4", width = 2, height = 2, fps = 30 })
    t.eq(ok, false); t.contains(why, "frames")
  end)
end
