local Tiles = require("modules.maps.tiles")

return function(t)
  t.test("tile files are kept by source, level and place", function()
    local tiles = Tiles.new({ dir = "cache" })
    t.eq(tiles:path("sentinel", 5, 6, 11), "cache/sentinel/5/6-11.jpg")
  end)

  t.test("a download that brings nothing is reported, and curl gets one url per tile", function()
    local seen
    local tiles = Tiles.new({ dir = "no-such-cache", root = "/nonexistent", run = function(o)
      local list = assert(io.open(o.argv[#o.argv]))
      seen = list:read("*a"); list:close()
      return { message = "exit 6" }
    end })
    local ok, why = tiles:fetch({ { source = "sentinel", level = 3, x = 1, y = 2 } })
    t.eq(ok, nil); t.contains(why, "1 of 1")
    t.contains(seen, "/g/3/2/1.jpg")
  end)
end
