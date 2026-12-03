local Tilemap = require("modules.core.tilemap")
local json = require("modules.core.json")

local FLIP_X = 2147483648

local function tiled(overrides)
  local map = {
    orientation = "orthogonal", width = 4, height = 3, tilewidth = 16, tileheight = 16,
    properties = { { name = "music", type = "string", value = "cave" } },
    tilesets = {
      { firstgid = 1, name = "ground", image = "ground.png", tilecount = 8, columns = 4, tilewidth = 16, tileheight = 16 },
      { firstgid = 9, name = "props", image = "props.png", tilecount = 4, columns = 2, tilewidth = 16, tileheight = 16, spacing = 1 },
    },
    layers = {
      { type = "tilelayer", name = "ground", data = { 1, 1, 2, 2, 1, 1, 2, 2, 3, 3, 3, 3 } },
      { type = "group", name = "solid", layers = {
        { type = "tilelayer", name = "walls", data = { 5, 5, 5, 5, 5, 0, 0, 5 + FLIP_X, 5, 0, 0, 10 } },
      } },
      { type = "objectgroup", name = "things", objects = {
        { id = 7, name = "exit", class = "door", x = 48, y = 16, width = 16, height = 16 },
        { id = 2, name = "start", type = "spawn", x = 20, y = 20, point = true, properties = { { name = "facing", type = "string", value = "east" } } },
      } },
    },
  }
  for key, value in pairs(overrides or {}) do map[key] = value end
  return map
end

return function(t)
  t.test("layers become grids, objects become data, properties become a map", function()
    local map = assert(Tilemap.from_tiled(json.decode(json.encode(tiled()))))
    t.eq(map.width, 4); t.eq(map.tile_width, 16)
    t.eq(table.concat(map.layer_order, ","), "ground,solid/walls")
    t.eq(map.layers.ground:get(3, 1), 2); t.eq(map.layers.ground:get(1, 3), 3)
    t.eq(map.properties.music, "cave")
    t.eq(#map.objects, 2)
    t.eq(map.objects[1].name, "start", "objects are in id order")
    t.eq(map.objects[1].class, "spawn"); t.eq(map.objects[1].properties.facing, "east"); t.eq(map.objects[1].point, true)
    t.eq(Tilemap.objects_of(map, "door")[1].x, 48)
    t.eq(#Tilemap.objects_of(map, "start"), 1)
  end)

  t.test("a tile id names its tileset and frame; flips are kept apart from the id", function()
    local map = assert(Tilemap.from_tiled(tiled()))
    local name, frame, set = Tilemap.tile(map, 5)
    t.eq(name, "ground"); t.eq(frame, 5); t.eq(set.columns, 4)
    name, frame = Tilemap.tile(map, 10)
    t.eq(name, "props"); t.eq(frame, 2)
    t.eq(Tilemap.tile(map, 0), nil); t.eq(Tilemap.tile(map, 99), nil)
    local walls = map.layers["solid/walls"]
    t.eq(walls:get(4, 2), 5, "the flip bit is not part of the id")
    t.eq(map.flips["solid/walls"][walls:index(4, 2)].x, true)
    t.eq(Tilemap.sheets(map).props.spacing, 1)
  end)

  t.test("solid tiles become a grid for path finding and few boxes for collision", function()
    local map = assert(Tilemap.from_tiled(tiled()))
    local solid = Tilemap.solid_grid(map, "solid/walls")
    t.eq(solid:get(2, 2), 0); t.eq(solid:get(1, 2), 1); t.eq(solid:count(1), 8)
    local boxes = Tilemap.solids(map, "solid/walls")
    t.eq(#boxes, 3, "eight solid tiles are three boxes: a top wall and two posts")
    t.eq(boxes[1].w, 64); t.eq(boxes[1].h, 16)
    t.eq(boxes[2].x, 0); t.eq(boxes[2].h, 32, "the left post is one box two tiles tall")
    t.eq(boxes[3].x, 48); t.eq(boxes[3].h, 32)
    local only_props = Tilemap.solids(map, "solid/walls", function(gid) return gid >= 9 end)
    t.eq(#only_props, 1); t.eq(only_props[1].y, 32)
  end)

  t.test("what is not supported is refused with what to change", function()
    local map, why = Tilemap.from_tiled(tiled({ orientation = "isometric" }))
    t.eq(map, nil); t.contains(why, "orthogonal")
    map, why = Tilemap.from_tiled(tiled({ layers = { { type = "tilelayer", name = "g", data = "eJzj...", encoding = "base64" } } }))
    t.contains(why, "CSV")
    map, why = Tilemap.from_tiled(tiled({ infinite = true }))
    t.contains(why, "infinite")
    map, why = Tilemap.from_tiled(tiled({ tilesets = { { firstgid = 1, source = "ground.tsx" } } }))
    t.contains(why, "embed")
    map, why = Tilemap.from_tiled(tiled({ layers = { { type = "tilelayer", name = "short", data = { 1, 2 } } } }))
    t.contains(why, "expected 12")
    map, why = Tilemap.from_tiled("not a map")
    t.contains(why, "no layers")
  end)
end
