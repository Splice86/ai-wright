-- Machine-readable index of modules.maps, in the shape of modules/core/manifest.lua.
--- kind: "pure" (no love.*, no I/O), "adapter" (the host edge: LÖVE, files)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "maps"

Manifest.modules = {
  { name = "maps", path = "modules/maps/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the map pieces.", entry = "Maps.Mercator / Sources / Flight / Tiles",
    dependencies = { "none" }, tests = "modules/maps/tests/flight_suite.lua" },
  { name = "maps.mercator", path = "modules/maps/mercator.lua", kind = "pure", deterministic = true,
    summary = "Web Mercator: project, place on screen, which tiles cover a view, ground width.",
    entry = "project(lat, lon); unproject(x, y); screen(...); tiles(level, zoom, cx, cy, w, h); width_km; format",
    dependencies = { "none" }, tests = "modules/maps/tests/mercator_suite.lua" },
  { name = "maps.sources", path = "modules/maps/sources.lua", kind = "pure", deterministic = true,
    summary = "Tile sources with their required credit, coverage, and which level to draw at a zoom.",
    entry = "Sources.all; covers; pick(lat, lon); max_zoom(names); layers(names, zoom)",
    dependencies = { "none" }, tests = "modules/maps/tests/mercator_suite.lua" },
  { name = "maps.flight", path = "modules/maps/flight.lua", kind = "pure", deterministic = true,
    summary = "A camera move down to a place: glide, pause, hard zoom steps; and the tiles it will need.",
    entry = "Flight.new(opts); view(t); step(t); target(t, w, h); needed(fps, w, h); credits()",
    dependencies = { "maps.mercator", "maps.sources" }, tests = "modules/maps/tests/flight_suite.lua" },
  { name = "maps.tiles", path = "modules/maps/tiles.lua", kind = "adapter", deterministic = false,
    summary = "Downloads tiles once, keeps them as files, draws a view from them.",
    entry = "Tiles.new(opts); missing(needed); fetch(needed); draw(imagery, zoom, cx, cy, w, h); release()",
    dependencies = { "love.filesystem", "love.graphics", "modules.proc and curl" }, tests = "modules/maps/tests/tiles_suite.lua" },
}

return Manifest
