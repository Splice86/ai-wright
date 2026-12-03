local Camera = require("modules.core.camera")
local DrawList = require("modules.core.drawlist")
local Render = require("modules.core.render")

--- A stand-in for love.graphics that writes down what it was asked to draw.
local function recorder()
  local calls = {}
  local g = setmetatable({ calls = calls }, { __index = function(_, name)
    return function(...) calls[#calls + 1] = { name = name, ... } end
  end })
  g.newQuad = function(x, y, w, h) return { quad = true, x = x, y = y, w = w, h = h } end
  return g
end

local function names(g, wanted)
  local out = {}
  for _, call in ipairs(g.calls) do if not wanted or wanted[call.name] then out[#out + 1] = call.name end end
  return table.concat(out, " ")
end

return function(t)
  t.test("items sort by layer, then z, then the order they were added", function()
    local list = DrawList.new({ layers = { "ground", "units", "overlay" } })
    list:rect({ x = 0, y = 0, w = 10, h = 10, layer = "overlay", id = "bar" })
    list:sprite({ image = "hero", x = 0, y = 50, layer = "units", z = 50, id = "front" })
    list:sprite({ image = "hero", x = 0, y = 20, layer = "units", z = 20, id = "back" })
    list:sprite({ image = "hero", x = 5, y = 20, layer = "units", z = 20, id = "back2" })
    list:sprite({ image = "tiles", frame = 3, x = 0, y = 0, id = "floor" })
    local order = {}
    for index, item in ipairs(list:sorted()) do order[index] = item.id end
    t.eq(table.concat(order, ","), "floor,back,back2,front,bar")
    t.eq(list:stats().items, 5); t.eq(list:stats().layers.units, 3)
    local ok, why = pcall(list.sprite, list, { image = "x", x = 0, y = 0, layer = "unitz" })
    t.eq(ok, false); t.contains(why, "unknown layer unitz")
  end)

  t.test("clear reuses its tables, and culling keeps only what a box touches", function()
    local list = DrawList.new()
    local first = list:rect({ x = 0, y = 0, w = 10, h = 10, color = { 1, 0, 0 } })
    list:clear()
    local again = list:circle({ x = 500, y = 500, radius = 5 })
    t.eq(again, first, "the same table is reused")
    t.eq(again.color, nil, "with nothing left over from last frame")
    list:rect({ x = 0, y = 0, w = 10, h = 10 })
    list:sprite({ image = "a", x = 105, y = 100, w = 20, h = 20, origin_x = 10, origin_y = 10 })
    list:text({ text = "always", x = 9999, y = 9999 })
    local seen = list:visible(0, 0, 100, 100)
    t.eq(#seen, 3, "the rect, the sprite whose box reaches in, and the sizeless text")
    t.eq(#list:visible(200, 200, 50, 50), 1)
  end)

  t.test("the renderer draws sheets by quad, missing art as a box, and counts texture switches", function()
    local g = recorder()
    local images = { tiles = { getDimensions = function() return 64, 32 end }, hero = { getDimensions = function() return 32, 32 end } }
    local assets = { get = function(_, kind, id) return kind == "image" and images[id] or nil end }
    local renderer = Render.new({ assets = assets, graphics = g, sheets = { tiles = { frame_w = 32, frame_h = 32 }, ghost = { frame_w = 12, frame_h = 20 } } })
    local list = DrawList.new({ layers = { "ground", "units" } })
    list:sprite({ image = "tiles", frame = 2, x = 32, y = 0 })
    list:sprite({ image = "tiles", frame = 1, x = 0, y = 0 })
    list:sprite({ image = "hero", x = 10, y = 10, layer = "units", flip_x = true })
    list:sprite({ image = "ghost", x = 50, y = 50, layer = "units" })
    list:rect({ x = 1, y = 2, w = 3, h = 4, layer = "units", color = { 1, 0, 0, 0.5 } })
    local stats = renderer:draw(list)
    t.eq(stats.items, 5); t.eq(stats.switches, 2); t.eq(stats.missing, 1)
    t.eq(names(g, { draw = true, rectangle = true }), "draw draw draw rectangle rectangle")
    local quad_draw = g.calls[2]
    t.eq(quad_draw[2].x, 32, "frame 2 of a 32-wide grid starts at x = 32")
    local box
    for _, call in ipairs(g.calls) do if call.name == "rectangle" and call[1] == "line" then box = call end end
    t.eq(box[4], 12, "the placeholder takes the sheet's frame size")
    t.eq(renderer:quad("tiles", 2, images.tiles), quad_draw[2], "quads are cached")
  end)

  t.test("with a camera the world is transformed and what is off screen is not drawn", function()
    local g = recorder()
    local renderer = Render.new({ graphics = g })
    local list = DrawList.new()
    list:rect({ x = 0, y = 0, w = 10, h = 10 })
    list:rect({ x = 5000, y = 5000, w = 10, h = 10 })
    local camera = Camera.new({ width = 200, height = 100, x = 0, y = 0, zoom = 2 })
    local stats = renderer:draw(list, camera)
    t.eq(stats.items, 1)
    t.eq(names(g, { push = true, translate = true, scale = true, pop = true }), "push translate scale pop")
  end)
end
