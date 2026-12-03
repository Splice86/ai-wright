-- Draw list: what the world should look like this frame, as sorted data.
--
-- The presentation layer does not draw as it walks the state. It *describes* the frame:
-- which sprite, where, on which layer. Then one adapter draws the whole list. That gives
-- the world the same property the UI already has: a suite can assert what would be drawn
-- with no window, and nothing that draws can reach back into the rules.
--
--   local DrawList = require("modules.core.drawlist")
--   local list = DrawList.new({ layers = { "ground", "units", "effects", "overlay" } })
--
--   -- each frame, in modules/program/render/*.lua
--   list:clear()
--   list:sprite({ image = "tiles", frame = 12, x = 64, y = 32, layer = "ground" })
--   list:sprite({ image = def.sprite, frame = anim:frame(), x = unit.x, y = unit.y, layer = "units", z = unit.y,
--                 origin_x = 16, origin_y = 30, flip_x = unit.facing < 0 })
--   list:rect({ x = unit.x - 8, y = unit.y - 40, w = 16 * unit.hp / unit.max_hp, h = 3, layer = "overlay", color = { 0.4, 1, 0.5 } })
--   list:text({ text = "+5", x = 100, y = 80, layer = "effects", font = "small" })
--
--   renderer:draw(list, camera)                      -- modules.core.render, the LÖVE adapter
--
-- Items draw layer by layer in the order the layers were declared; inside a layer by `z`
-- (low first: use the y coordinate for a top-down world) and then in the order they were
-- added. Gray-box work needs no art at all: `rect`, `circle`, `line` and `text` are enough
-- to make a program playable, and a sprite whose image is missing is drawn as its box.
--
-- Boundaries: pure Lua, no love.*. A sprite names an image by asset id and a frame by
-- number; it holds no Image and no Quad. Positions are world coordinates; the camera is the
-- adapter's business.
local DrawList = {}
DrawList.__index = DrawList

--- opts.layers: layer names, drawn in this order (default: one layer, "default").
function DrawList.new(opts)
  opts = opts or {}
  local self = setmetatable({ items = {}, count = 0, layer_order = {}, layer_index = {}, sorted_cache = nil }, DrawList)
  self:layers(opts.layers or { "default" })
  return self
end

--- Declare the layers, first drawn first. An item on an undeclared layer is an error, so
--- a typo in a layer name does not silently hide a sprite.
function DrawList:layers(names)
  self.layer_order, self.layer_index = {}, {}
  for index, name in ipairs(names) do
    self.layer_order[index] = name
    self.layer_index[name] = index
  end
  return self
end

--- Empty the list for a new frame. The item tables are reused, so a steady frame allocates nothing.
function DrawList:clear()
  self.count = 0
  self.sorted_cache = nil
  return self
end

local function add(self, kind, spec)
  local layer = spec.layer or self.layer_order[1]
  local index = self.layer_index[layer]
  if not index then error("DrawList: unknown layer " .. tostring(layer), 3) end
  self.count = self.count + 1
  local item = self.items[self.count]
  if not item then
    item = {}
    self.items[self.count] = item
  else
    for key in pairs(item) do item[key] = nil end
  end
  for key, value in pairs(spec) do item[key] = value end
  item.kind, item.layer, item.layer_rank, item.z, item.order = kind, layer, index, spec.z or 0, self.count
  self.sorted_cache = nil
  return item
end

--- A sprite: { image (asset id), frame, x, y, layer, z, rotation, scale_x, scale_y,
--- origin_x, origin_y, flip_x, flip_y, color = { r, g, b, a }, w, h (its box, for culling
--- and for the placeholder drawn when the image is missing) }.
function DrawList:sprite(spec) return add(self, "sprite", spec) end

--- A rectangle: { x, y, w, h, mode = "fill" | "line", color, layer, z }.
function DrawList:rect(spec) return add(self, "rect", spec) end

--- A circle: { x, y, radius, mode, color, layer, z }.
function DrawList:circle(spec) return add(self, "circle", spec) end

--- A line: { x1, y1, x2, y2, width, color, layer, z }.
function DrawList:line(spec) return add(self, "line", spec) end

--- Text: { text, x, y, font (asset id), color, align, width, layer, z }.
function DrawList:text(spec) return add(self, "text", spec) end

local function before(a, b)
  if a.layer_rank ~= b.layer_rank then return a.layer_rank < b.layer_rank end
  if a.z ~= b.z then return a.z < b.z end
  return a.order < b.order
end

--- The items in the order they will be drawn. The list is valid until the next `clear`
--- or the next item added.
function DrawList:sorted()
  if self.sorted_cache then return self.sorted_cache end
  local out = {}
  for index = 1, self.count do out[index] = self.items[index] end
  table.sort(out, before)
  self.sorted_cache = out
  return out
end

--- The box an item covers: x, y, w, h in world units (approximate for rotated sprites).
function DrawList.bounds(item)
  if item.kind == "circle" then
    return item.x - item.radius, item.y - item.radius, item.radius * 2, item.radius * 2
  elseif item.kind == "line" then
    local x, y = math.min(item.x1, item.x2), math.min(item.y1, item.y2)
    return x, y, math.abs(item.x2 - item.x1), math.abs(item.y2 - item.y1)
  end
  local w, h = item.w or 0, item.h or 0
  local sx, sy = math.abs(item.scale_x or 1), math.abs(item.scale_y or item.scale_x or 1)
  return item.x - (item.origin_x or 0) * sx, item.y - (item.origin_y or 0) * sy, w * sx, h * sy
end

--- The sorted items whose box touches the rectangle: pass `camera:visible()` to skip what
--- is off screen. An item with no size (text, a sprite without w and h) is always kept.
function DrawList:visible(x, y, w, h)
  local out = {}
  for _, item in ipairs(self:sorted()) do
    local ix, iy, iw, ih = DrawList.bounds(item)
    if (iw == 0 and ih == 0) or (ix < x + w and x < ix + iw and iy < y + h and y < iy + ih) then
      out[#out + 1] = item
    end
  end
  return out
end

--- How many items are on each layer: a line for `program_state` or a test.
function DrawList:stats()
  local by_layer = {}
  for index = 1, self.count do
    local layer = self.items[index].layer
    by_layer[layer] = (by_layer[layer] or 0) + 1
  end
  return { items = self.count, layers = by_layer }
end

return DrawList
