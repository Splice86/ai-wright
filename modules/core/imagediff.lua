-- Image diff: has the picture changed, how much, and where?
--
-- A screenshot is the expensive kind of evidence, because something has to look at it.
-- Comparing it to the last known-good picture first means a model only looks when the
-- pixels actually moved, and then only at the part that did.
--
--   local ImageDiff = require("modules.core.imagediff")
--   local result = ImageDiff.files("/abs/baseline/hud.png", "/abs/now/hud.png", { tolerance = 8 })
--   -- result = { same, changed, ratio, width, height, box = { x, y, w, h } }
--   if not result.same then look_at(result.box) end
--
--   -- off the main thread (a 1080p pair is about two million pixels):
--   local job = jobs:run("modules.core.imagediff", "job", { a = baseline, b = shot, tolerance = 8 })
--
-- `tolerance` is how far a colour channel (0 to 255) may differ before a pixel counts as
-- changed; a few units absorbs anti-aliasing and driver differences. `ignore` is a list of
-- rectangles to leave out: a clock, a caret, an animated spinner.
--
-- A baseline is only as good as the moment it was taken. Keep baselines beside the tests,
-- replace one deliberately when the look is *meant* to change, and say so in the report.
--
-- Boundaries: an adapter over `love.image` for reading files; the comparison itself
-- (`ImageDiff.bytes`) is plain Lua over two strings of RGBA bytes and is what the specs
-- test. It reports; it never decides whether a change is acceptable.
local ImageDiff = {}

local function ignored(ignore, x, y)
  for index = 1, #ignore do
    local r = ignore[index]
    if x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h then return true end
  end
  return false
end

--- Compare two images given as strings of RGBA bytes (4 per pixel, row by row).
--- opts.tolerance (per channel, default 0), opts.ignore = { { x, y, w, h } } (0-based pixels).
--- Returns { same, changed, ratio, width, height, box }: `box` bounds every changed pixel.
function ImageDiff.bytes(a, b, width, height, opts)
  opts = opts or {}
  local tolerance = opts.tolerance or 0
  local ignore = opts.ignore or {}
  local result = { same = true, changed = 0, ratio = 0, width = width, height = height }
  if a == b then return result end                       -- one comparison in C settles the common case
  local row_bytes = width * 4
  local min_x, min_y, max_x, max_y = width, height, -1, -1
  for y = 0, height - 1 do
    local from = y * row_bytes + 1
    -- Whole rows that match are skipped without looking at a single pixel.
    if a:sub(from, from + row_bytes - 1) ~= b:sub(from, from + row_bytes - 1) then
      for x = 0, width - 1 do
        local at = from + x * 4
        local r1, g1, b1, a1 = a:byte(at, at + 3)
        local r2, g2, b2, a2 = b:byte(at, at + 3)
        if r1 ~= r2 or g1 ~= g2 or b1 ~= b2 or a1 ~= a2 then
          local d = math.max(math.abs(r1 - r2), math.abs(g1 - g2), math.abs(b1 - b2), math.abs(a1 - a2))
          if d > tolerance and not ignored(ignore, x, y) then
            result.changed = result.changed + 1
            if x < min_x then min_x = x end
            if x > max_x then max_x = x end
            if y < min_y then min_y = y end
            if y > max_y then max_y = y end
          end
        end
      end
    end
  end
  if result.changed > 0 then
    result.same = false
    result.ratio = result.changed / (width * height)
    result.box = { x = min_x, y = min_y, w = max_x - min_x + 1, h = max_y - min_y + 1 }
  end
  return result
end

--- Compare two `love.image` ImageData objects. Different sizes are a difference in
--- themselves: { same = false, size_mismatch = true, a = { w, h }, b = { w, h } }.
function ImageDiff.images(image_a, image_b, opts)
  local wa, ha = image_a:getDimensions()
  local wb, hb = image_b:getDimensions()
  if wa ~= wb or ha ~= hb then
    return { same = false, size_mismatch = true, changed = math.max(wa * ha, wb * hb), ratio = 1,
      width = wa, height = ha, a = { w = wa, h = ha }, b = { w = wb, h = hb } }
  end
  return ImageDiff.bytes(image_a:getString(), image_b:getString(), wa, ha, opts)
end

local function load_image(path)
  if not (love and love.image) then pcall(require, "love.image") end
  if not (love and love.image and love.filesystem) then return nil, "love.image is not available" end
  local file = io.open(path, "rb")
  if not file then return nil, "cannot read " .. tostring(path) end
  local bytes = file:read("*a")
  file:close()
  local ok, image = pcall(function() return love.image.newImageData(love.filesystem.newFileData(bytes, path)) end)
  if not ok then return nil, "not an image: " .. tostring(path) end
  return image
end

--- Compare two image files by absolute path. Returns the result, or nil and why.
function ImageDiff.files(path_a, path_b, opts)
  local image_a, why_a = load_image(path_a)
  if not image_a then return nil, why_a end
  local image_b, why_b = load_image(path_b)
  if not image_b then return nil, why_b end
  return ImageDiff.images(image_a, image_b, opts)
end

--- The same, as a `modules.core.jobs` function: args = { a, b, tolerance, ignore }.
--- Returns the result, with `error` set instead when a file could not be read.
function ImageDiff.job(args)
  local result, why = ImageDiff.files(args.a, args.b, { tolerance = args.tolerance, ignore = args.ignore })
  if not result then return { same = false, error = why } end
  return result
end

return ImageDiff
