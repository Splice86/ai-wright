local Flight = require("modules.maps.flight")
local Mercator = require("modules.maps.mercator")

local OPTS = { lat = 33.3943, lon = -104.523, duration = 8, to_zoom = 15, punch = 1.8, from = { lat = 39.5, lon = -98.35 } }

return function(t)
  t.test("it glides, waits, then jumps in hard steps to the final zoom", function()
    local f = Flight.new(OPTS)
    t.near(f:view(0), 3, 1e-9); t.near(f:view(f.lock_at), 13.2, 1e-9); t.near(f:view(f.punch_at - 0.01), 13.2, 1e-9)
    t.near(f:view(f.punch_at), 13.8, 1e-9); t.near(f:view(f.punch_at + f.step_time), 14.4, 1e-9)
    t.near(f:view(f.done_at), 15, 1e-9)
  end)

  t.test("the target stays on screen and ends in the middle", function()
    local f = Flight.new(OPTS)
    for i = 0, 240 do
      local x, y = f:target(i / 30, 1920, 1080)
      t.ok(x > 0 and x < 1920 and y > 0 and y < 1080, "frame " .. i)
    end
    local x, y = f:target(8, 1920, 1080)
    t.near(x, 960, 1e-6); t.near(y, 540, 1e-6)
  end)

  t.test("needed tiles are listed once each and cover every frame", function()
    local f = Flight.new(OPTS)
    local seen = {}
    for _, tile in ipairs(f:needed(10, 1920, 1080)) do t.ok(not seen[tile.key]); seen[tile.key] = true end
    local zoom, cx, cy = f:view(8)
    for _, tile in ipairs(Mercator.tiles(15, zoom, cx, cy, 1920, 1080)) do
      t.ok(seen["usgs/15/" .. tile.x .. "-" .. tile.y])
    end
  end)

  t.test("zoom is held to what the imagery has", function()
    local f = Flight.new({ lat = 51.5, lon = -0.1, duration = 5, to_zoom = 19 })
    t.eq(f.to, 14); t.eq(#f:credits(), 1)
  end)
end
