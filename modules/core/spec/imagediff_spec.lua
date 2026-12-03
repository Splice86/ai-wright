local ImageDiff = require("modules.core.imagediff")
local helpers = require("modules.core.spec.helpers")

--- A width x height image as RGBA bytes, one colour, with optional painted pixels.
local function image(width, height, paint)
  local rows = {}
  for y = 0, height - 1 do
    local row = {}
    for x = 0, width - 1 do
      local c = paint and paint(x, y) or { 10, 20, 30, 255 }
      row[#row + 1] = string.char(c[1], c[2], c[3], c[4] or 255)
    end
    rows[#rows + 1] = table.concat(row)
  end
  return table.concat(rows)
end

return function(t)
  t.test("identical images are the same; a changed block is counted and boxed", function()
    local a = image(20, 10)
    t.eq(ImageDiff.bytes(a, image(20, 10), 20, 10).same, true)
    local b = image(20, 10, function(x, y) if x >= 5 and x < 9 and y >= 2 and y < 4 then return { 200, 0, 0 } end end)
    local result = ImageDiff.bytes(a, b, 20, 10)
    t.eq(result.same, false); t.eq(result.changed, 8)
    t.near(result.ratio, 8 / 200, 1e-12)
    t.eq(result.box.x, 5); t.eq(result.box.y, 2); t.eq(result.box.w, 4); t.eq(result.box.h, 2)
  end)

  t.test("tolerance absorbs small differences and ignore leaves a region out", function()
    local a = image(8, 8)
    local b = image(8, 8, function(x, y)
      if x == 1 and y == 1 then return { 13, 20, 30 } end           -- 3 units off: anti-aliasing
      if x == 6 and y == 6 then return { 255, 255, 255 } end        -- a blinking caret
    end)
    t.eq(ImageDiff.bytes(a, b, 8, 8).changed, 2)
    t.eq(ImageDiff.bytes(a, b, 8, 8, { tolerance = 4 }).changed, 1)
    t.eq(ImageDiff.bytes(a, b, 8, 8, { tolerance = 4, ignore = { { x = 6, y = 6, w = 1, h = 1 } } }).same, true)
  end)

  t.test("real image files are compared through love.image, on a worker when asked", function()
    if not pcall(require, "love.image") or not (love and love.image) then t.skip("needs love.image") end
    local function save(name, paint)
      local data = love.image.newImageData(32, 16)
      data:mapPixel(function(x, y) local c = paint(x, y) return c[1], c[2], c[3], 1 end)
      local path = helpers.tmp_path(name)
      local file = assert(io.open(path, "wb"))
      file:write(data:encode("png"):getString())
      file:close()
      return path
    end
    local base = save("diff-a.png", function() return { 0.2, 0.2, 0.2 } end)
    local same = save("diff-b.png", function() return { 0.2, 0.2, 0.2 } end)
    local moved = save("diff-c.png", function(x, y) return (x >= 10 and x < 14 and y == 3) and { 1, 0, 0 } or { 0.2, 0.2, 0.2 } end)
    t.eq(ImageDiff.files(base, same).same, true)
    local result = ImageDiff.files(base, moved)
    t.eq(result.changed, 4); t.eq(result.box.x, 10); t.eq(result.box.y, 3)
    local missing, why = ImageDiff.files(base, "/nowhere/at/all.png")
    t.eq(missing, nil); t.contains(why, "cannot read")
    local Jobs = require("modules.core.jobs")
    local jobs = Jobs.new({ threads = 1 })
    local job = jobs:run("modules.core.imagediff", "job", { a = base, b = moved })
    jobs:wait(job, 10)
    t.eq(job.ok, true, job.error); t.eq(job.result.changed, 4)
    jobs:shutdown()
    os.remove(base); os.remove(same); os.remove(moved)
  end)

  t.test("images of different sizes are a difference in themselves", function()
    if not pcall(require, "love.image") or not (love and love.image) then t.skip("needs love.image") end
    local result = ImageDiff.images(love.image.newImageData(4, 4), love.image.newImageData(8, 4))
    t.eq(result.same, false); t.eq(result.size_mismatch, true); t.eq(result.b.w, 8)
  end)
end
