-- Render: draw a `modules.core.drawlist` with LÖVE.
--
-- The one place the program's world meets `love.graphics`. It turns asset ids into Images,
-- frame numbers into Quads, and a camera into a transform, and it draws the sorted list.
--
--   local Render = require("modules.core.render")
--   local renderer = Render.new({ assets = assets, sheets = {
--     tiles = { frame_w = 32, frame_h = 32 },                 -- a grid sheet: frame 1 is top-left
--     grunt = { frame_w = 32, frame_h = 32, margin = 1, spacing = 2 },
--   } })
--   function love.draw()
--     renderer:draw(list, camera)        -- camera: modules.core.camera, or nil for screen space
--   end
--
-- Sheets are data and belong with the content that names the frames. A sprite whose image
-- is not loaded, or is not declared, is drawn as an outlined box the size of its `w`/`h`,
-- so gray-box play and a missing file both stay visible instead of crashing or vanishing.
--
-- LÖVE batches consecutive draws of the same texture by itself, so sprites that share a
-- sheet and sit together in the sorted list cost one draw call; keep one sheet per layer
-- where you can. `renderer.stats` says how many items and texture switches a frame had.
--
-- Boundaries: an adapter. Main thread only (`love.graphics`). It reads the list and never
-- changes it, and it knows nothing about what the items mean.
local Sheet = require("modules.core.sheet")

-- A batching UI backend holds the frame's widget draws until a flush; the world drawn here
-- must not slide under widgets drawn before it. Only a loaded LÖVE backend can be holding any.
local function flush_ui()
  local host = package.loaded["modules.core.backend.love"]
  if host and host.flush then host.flush() end
end

local Render = {}
Render.__index = Render

--- opts.assets (a `modules.core.assets`), opts.sheets = { [image id] = { frame_w, frame_h,
--- margin, spacing } }, opts.graphics (default `love.graphics`; a test passes a recorder),
--- opts.flush (called before each draw; default: flush a batching LÖVE UI backend)
function Render.new(opts)
  opts = opts or {}
  return setmetatable({
    flush = opts.flush or flush_ui,
    assets = opts.assets, sheets = opts.sheets or {}, graphics = opts.graphics or (love and love.graphics),
    quads = {}, stats = { items = 0, switches = 0, missing = 0 },
  }, Render)
end

--- The Quad for a frame of a sheet, cached. Frames count from 1, left to right, top down.
function Render:quad(image_id, frame, image)
  local sheet = self.sheets[image_id]
  if not sheet or not frame then return nil end
  local cache = self.quads[image_id]
  if not cache then cache = {}; self.quads[image_id] = cache end
  local quad = cache[frame]
  if quad then return quad end
  local width, height = image:getDimensions()
  local x, y, w, h = Sheet.rect(sheet, frame, width, height)       -- the same rule render3d uses
  quad = self.graphics.newQuad(x, y, w, h, width, height)
  cache[frame] = quad
  return quad
end

--- Forget cached Quads: call it when assets are released or sheets change.
function Render:release()
  self.quads = {}
  return self
end

local function set_color(g, color)
  if color then g.setColor(color[1] or 1, color[2] or 1, color[3] or 1, color[4] or 1) else g.setColor(1, 1, 1, 1) end
end

--- Draw the list. With a camera, items are in world coordinates and only what the camera
--- sees is drawn; without one they are in screen coordinates.
function Render:draw(list, camera)
  local g = self.graphics
  local stats = self.stats
  self.flush()
  stats.items, stats.switches, stats.missing = 0, 0, 0
  local items
  if camera then
    local tx, ty, scale = camera:transform()
    g.push()
    g.translate(tx, ty)
    g.scale(scale)
    items = list:visible(camera:visible())
  else
    items = list:sorted()
  end
  local last_image = nil
  for index = 1, #items do
    local item = items[index]
    stats.items = stats.items + 1
    set_color(g, item.color)
    if item.kind == "sprite" then
      local image = self.assets and self.assets:get("image", item.image)
      if type(image) == "table" and image.placeholder then image = nil end       -- a headless descriptor
      if image then
        if image ~= last_image then stats.switches = stats.switches + 1; last_image = image end
        local sx = (item.scale_x or 1) * (item.flip_x and -1 or 1)
        local sy = (item.scale_y or item.scale_x or 1) * (item.flip_y and -1 or 1)
        local quad = self:quad(item.image, item.frame, image)
        if quad then
          g.draw(image, quad, item.x, item.y, item.rotation or 0, sx, sy, item.origin_x or 0, item.origin_y or 0)
        else
          g.draw(image, item.x, item.y, item.rotation or 0, sx, sy, item.origin_x or 0, item.origin_y or 0)
        end
      else
        stats.missing = stats.missing + 1
        local sheet = self.sheets[item.image]
        local w, h = item.w or (sheet and sheet.frame_w) or 16, item.h or (sheet and sheet.frame_h) or 16
        g.rectangle("line", item.x - (item.origin_x or 0), item.y - (item.origin_y or 0), w, h)
      end
    elseif item.kind == "rect" then
      g.rectangle(item.mode or "fill", item.x, item.y, item.w, item.h)
    elseif item.kind == "circle" then
      g.circle(item.mode or "fill", item.x, item.y, item.radius)
    elseif item.kind == "line" then
      if item.width then g.setLineWidth(item.width) end
      g.line(item.x1, item.y1, item.x2, item.y2)
      if item.width then g.setLineWidth(1) end
    elseif item.kind == "text" then
      local font = item.font and self.assets and self.assets:get("font", item.font)
      if font and not (type(font) == "table" and font.placeholder) then g.setFont(font) end
      if item.width then g.printf(item.text, item.x, item.y, item.width, item.align or "left")
      else g.print(item.text, item.x, item.y) end
    end
  end
  g.setColor(1, 1, 1, 1)
  if camera then g.pop() end
  return stats
end

return Render
