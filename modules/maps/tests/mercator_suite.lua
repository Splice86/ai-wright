local Mercator = require("modules.maps.mercator")
local Sources = require("modules.maps.sources")

return function(t)
  t.test("projection round trips, with the origin in the middle and north up", function()
    local x, y = Mercator.project(0, 0)
    t.near(x, 0.5, 1e-9); t.near(y, 0.5, 1e-9)
    local lat, lon = Mercator.unproject(Mercator.project(33.3943, -104.523))
    t.near(lat, 33.3943, 1e-6); t.near(lon, -104.523, 1e-6)
    t.ok(select(2, Mercator.project(40, 0)) < 0.5)
  end)

  t.test("tiles cover the whole view", function()
    local left, top, right, bottom = 1e9, 1e9, -1e9, -1e9
    for _, tile in ipairs(Mercator.tiles(5, 4.5, 0.2, 0.4, 1920, 1080)) do
      left, top = math.min(left, tile.left), math.min(top, tile.top)
      right, bottom = math.max(right, tile.left + tile.size), math.max(bottom, tile.top + tile.size)
    end
    t.ok(left <= 0 and top <= 0 and right >= 1920 and bottom >= 1080)
  end)

  t.test("a regional source is picked only where it has imagery", function()
    t.eq(#Sources.pick(51.5, -0.1), 1)
    local both = Sources.pick(33.4, -104.5)
    t.eq(both[1], "sentinel"); t.eq(both[2], "usgs")
  end)

  t.test("the level drawn on top is never stretched below the finest", function()
    for i = 0, 130 do
      local zoom = 1 + i * 0.1
      local layers = Sources.layers({ "sentinel" }, zoom)
      local top = layers[#layers]
      if zoom <= Sources.all.sentinel.max then t.ok(top.level >= zoom - 1e-6, "stretched at " .. zoom) end
    end
  end)
end
