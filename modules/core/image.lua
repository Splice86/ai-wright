-- Images: a backend handle, a fit rule, and a rect.
--
-- The toolkit does not decode PNGs; the host does. `backend.new_image(path)` returns a handle
-- (or nil, for a path the host cannot read), and everything above it treats a picture as an
-- opaque value with a size. A port with a different decoder changes one function.

local rect = require("modules.core.rect")

local image = {}

local cache = setmetatable({}, { __mode = "k" })

--- Load once per backend and path. A missing file returns nil, never an error: a missing
--- avatar is a placeholder, not a crash.
function image.load(ui, path)
  if not path or path == "" then return nil end
  local backend = ui.backend
  if not backend.new_image then return nil end
  local bucket = cache[backend]
  if not bucket then
    bucket = {}
    cache[backend] = bucket
  end
  if bucket[path] ~= nil then return bucket[path] or nil end
  local ok, handle = pcall(backend.new_image, path)
  bucket[path] = (ok and handle) or false
  return bucket[path] or nil
end

--- The rectangle a picture occupies inside `box` under a fit rule.
---   "contain" (default) letterboxes, "cover" fills and crops, "stretch" distorts.
function image.fit(box, width, height, mode)
  if not width or not height or width <= 0 or height <= 0 then return box end
  if mode == "stretch" then return rect.copy(box) end
  local sx, sy = box.w / width, box.h / height
  local scale = mode == "cover" and math.max(sx, sy) or math.min(sx, sy)
  local w, h = width * scale, height * scale
  return rect.new(box.x + (box.w - w) / 2, box.y + (box.h - h) / 2, w, h)
end

--- Draw a picture, centred and fitted. `o.image` is a handle from `image.load` (or the
--- backend directly); `o.path` is a convenience that loads it.
---   id, rect, image|path, fit, tint, alt, padding
function image.widget(ui, o)
  local handle = o.image or image.load(ui, o.path)
  local box = o.padding and rect.inset(o.rect, o.padding) or o.rect
  local drawn = nil

  if handle then
    local width, height = ui.backend.image_size(handle)
    drawn = image.fit(box, width, height, o.fit)
    if o.fit == "cover" then
      local clip = rect.intersect(box, drawn)
      if clip then
        ui.backend.push_clip(clip.x, clip.y, clip.w, clip.h)
        ui.backend.draw_image(handle, drawn.x, drawn.y, drawn.w, drawn.h, o.tint)
        ui.backend.pop_clip()
      end
    else
      ui.backend.draw_image(handle, drawn.x, drawn.y, drawn.w, drawn.h, o.tint)
    end
  elseif o.placeholder then
    -- A placeholder the theme can draw: initials, a tone, a border.
    local t = ui.theme
    local size = math.min(box.w, box.h)
    local square = rect.align(box, size, size, 0.5, 0.5)
    ui.backend.set_color(t.alpha(o.tone or t.color.mute, 0.18))
    ui.backend.rect("fill", square.x, square.y, square.w, square.h, t.radius)
    if o.placeholder ~= "" then
      ui.backend.set_font(t.font.title)
      local tw = t.font.title:getWidth(o.placeholder)
      local th = t.font.title:getHeight()
      ui.backend.set_color(o.tone or t.color.mute)
      ui.backend.print(o.placeholder, square.x + (square.w - tw) / 2,
        square.y + (square.h - th) / 2)
    end
    drawn = square
  end

  ui:zone({ id = o.id, rect = o.rect, role = "image", label = o.alt })
  return drawn
end

return image
