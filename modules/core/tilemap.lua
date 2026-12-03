-- Tilemap: read a map made in the Tiled editor into grids and objects.
--
-- Tiled (mapeditor.org) exports a map as JSON or as a Lua table. This turns either into the
-- toolkit's own shapes, so the rest of the program never sees Tiled's format:
--
--   local Tilemap = require("modules.core.tilemap")
--   local map, why = Tilemap.from_tiled(json.decode(fs.read("modules/program/content/maps/level01.json")))
--
--   map.layers.ground                     -- a modules.core.grid of tile ids (0 = empty)
--   map.layer_order                       -- { "ground", "walls", "decor" }, bottom first
--   map.objects                           -- { { id, name, class, x, y, w, h, properties, layer } }
--   map.tilesets                          -- { { name, image, first, count, columns, tile_width, tile_height } }
--
--   local solid = Tilemap.solid_grid(map, "walls")           -- 0 / 1, for pathfind
--   local boxes = Tilemap.solids(map, "walls")               -- merged { x, y, w, h }, for collide.move
--   local sheet, frame, flip_x, flip_y = Tilemap.tile(map, map.layers.ground:get(3, 4))   -- for drawlist
--   for _, spawn in ipairs(Tilemap.objects_of(map, "spawn")) do ... end
--
-- A map file is content: it lives in `modules/program/content/maps/`, an object's `class`
-- names a kind of entity, and its properties are data. The tile images are assets, found
-- by the tileset's name.
--
-- Supported: orthogonal maps; tile layers stored as plain arrays (in Tiled, set the layer
-- format to CSV); object layers; group layers (flattened); custom properties; flipped
-- tiles. Not supported, and refused with the reason: isometric and hexagonal maps,
-- base64 or compressed layer data, infinite maps.
--
-- Boundaries: pure Lua, no love.*, no files: it takes a decoded table. It reads structure
-- and nothing else; what tile 37 means is the program's content.
local Grid = require("modules.core.grid")

local Tilemap = {}

local FLIP_X, FLIP_Y, FLIP_D = 2147483648, 1073741824, 536870912      -- the top three bits of a tile id

--- Split a raw tile id into the id itself and its flip flags.
function Tilemap.split_gid(raw)
  local flip_x = raw >= FLIP_X
  if flip_x then raw = raw - FLIP_X end
  local flip_y = raw >= FLIP_Y
  if flip_y then raw = raw - FLIP_Y end
  local flip_d = raw >= FLIP_D
  if flip_d then raw = raw - FLIP_D end
  return raw, flip_x, flip_y, flip_d
end

local function properties_of(source)
  local out = {}
  if type(source) ~= "table" then return out end
  if #source > 0 then                                   -- JSON: a list of { name, type, value }
    for _, property in ipairs(source) do out[property.name] = property.value end
  else                                                  -- Lua export: a plain map
    for name, value in pairs(source) do out[name] = value end
  end
  return out
end

--- Build a map from a decoded Tiled export. Returns the map, or nil and why.
function Tilemap.from_tiled(data)
  if type(data) ~= "table" or type(data.layers) ~= "table" then return nil, "not a Tiled map: no layers" end
  if data.orientation and data.orientation ~= "orthogonal" then
    return nil, "only orthogonal maps are supported, not " .. tostring(data.orientation)
  end
  if data.infinite == true then return nil, "infinite maps are not supported: turn the option off in Tiled" end
  local width, height = tonumber(data.width), tonumber(data.height)
  if not width or not height then return nil, "the map has no width or height" end
  local map = {
    width = width, height = height, tile_width = data.tilewidth, tile_height = data.tileheight,
    layers = {}, layer_order = {}, flips = {}, objects = {}, tilesets = {},
    properties = properties_of(data.properties),
  }

  for _, set in ipairs(data.tilesets or {}) do
    if not set.firstgid then return nil, "a tileset has no firstgid" end
    if set.source and not set.image then
      return nil, "tileset " .. tostring(set.source) .. " is external: embed tilesets in the map when exporting"
    end
    map.tilesets[#map.tilesets + 1] = {
      name = set.name, image = set.image, first = set.firstgid, count = set.tilecount or 0,
      columns = set.columns, tile_width = set.tilewidth, tile_height = set.tileheight,
      margin = set.margin or 0, spacing = set.spacing or 0,
    }
  end
  table.sort(map.tilesets, function(a, b) return a.first < b.first end)

  local problem = nil
  local function read(layers, prefix)
    for _, layer in ipairs(layers) do
      local name = prefix .. tostring(layer.name)
      if layer.type == "group" then
        read(layer.layers or {}, name .. "/")
      elseif layer.type == "tilelayer" then
        if type(layer.data) ~= "table" then
          problem = "layer " .. name .. " is not stored as an array: set the tile layer format to CSV in Tiled"
          return
        end
        if #layer.data ~= width * height then
          problem = string.format("layer %s has %d tiles, expected %d", name, #layer.data, width * height)
          return
        end
        local grid = Grid.new(width, height, { default = 0, cell = data.tilewidth })
        local flips = {}
        for index = 1, width * height do
          local gid, flip_x, flip_y, flip_d = Tilemap.split_gid(layer.data[index])
          grid.cells[index] = gid
          if flip_x or flip_y or flip_d then flips[index] = { x = flip_x, y = flip_y, d = flip_d } end
        end
        map.layers[name], map.flips[name] = grid, flips
        map.layer_order[#map.layer_order + 1] = name
      elseif layer.type == "objectgroup" then
        for _, object in ipairs(layer.objects or {}) do
          map.objects[#map.objects + 1] = {
            id = object.id, name = object.name, class = object.class or object.type,
            x = object.x, y = object.y, w = object.width or 0, h = object.height or 0,
            rotation = object.rotation or 0, gid = object.gid, point = object.point == true,
            properties = properties_of(object.properties), layer = name,
          }
        end
      end
    end
  end
  read(data.layers, "")
  if problem then return nil, problem end
  table.sort(map.objects, function(a, b) return (a.id or 0) < (b.id or 0) end)
  return map
end

--- Which tileset a tile id belongs to, and its frame number in that sheet (from 1).
--- Returns the tileset's name, the frame, and the tileset; nil for 0 (empty) or an id no
--- tileset covers.
function Tilemap.tile(map, gid)
  if not gid or gid == 0 then return nil end
  local found = nil
  for _, set in ipairs(map.tilesets) do
    if gid >= set.first then found = set end
  end
  if not found or (found.count > 0 and gid >= found.first + found.count) then return nil end
  return found.name, gid - found.first + 1, found
end

--- The sheet specs `modules.core.render` wants, one per tileset, keyed by name.
function Tilemap.sheets(map)
  local sheets = {}
  for _, set in ipairs(map.tilesets) do
    sheets[set.name] = { frame_w = set.tile_width, frame_h = set.tile_height, margin = set.margin, spacing = set.spacing }
  end
  return sheets
end

--- A grid of 1 where the layer is solid and 0 elsewhere. With no `is_solid(gid, x, y)`,
--- any non-empty tile is solid.
function Tilemap.solid_grid(map, layer, is_solid)
  local source = assert(map.layers[layer], "no tile layer named " .. tostring(layer))
  local out = Grid.new(map.width, map.height, { default = 0, cell = map.tile_width })
  for y = 1, map.height do
    for x = 1, map.width do
      local gid = source.cells[(y - 1) * map.width + x]
      local solid
      if is_solid then solid = is_solid(gid, x, y) else solid = gid ~= 0 end
      if solid then out.cells[(y - 1) * map.width + x] = 1 end
    end
  end
  return out
end

--- The solid tiles of a layer as few boxes as possible, in world units: runs along each
--- row are joined, then equal runs on consecutive rows are stacked. A long wall is one
--- box, which is what keeps `collide.move` cheap and stops a body catching on tile seams.
function Tilemap.solids(map, layer, is_solid)
  local grid = Tilemap.solid_grid(map, layer, is_solid)
  local tw, th = map.tile_width, map.tile_height
  local boxes, open = {}, {}                          -- open: runs still growing downwards, keyed "x:w"
  for y = 1, map.height do
    local row = {}
    local x = 1
    while x <= map.width do
      if grid.cells[(y - 1) * map.width + x] == 1 then
        local start = x
        while x <= map.width and grid.cells[(y - 1) * map.width + x] == 1 do x = x + 1 end
        row[start .. ":" .. (x - start)] = true
      else
        x = x + 1
      end
    end
    for key, box in pairs(open) do
      if row[key] then box.h = box.h + th; row[key] = nil else open[key] = nil end
    end
    for key in pairs(row) do
      local start, length = key:match("^(%d+):(%d+)$")
      local box = { x = (tonumber(start) - 1) * tw, y = (y - 1) * th, w = tonumber(length) * tw, h = th }
      boxes[#boxes + 1] = box
      open[key] = box
    end
  end
  table.sort(boxes, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  return boxes
end

--- The objects of one class (or with one name), in id order.
function Tilemap.objects_of(map, class)
  local out = {}
  for _, object in ipairs(map.objects) do
    if object.class == class or object.name == class then out[#out + 1] = object end
  end
  return out
end

return Tilemap
