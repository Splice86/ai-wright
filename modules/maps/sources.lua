-- maps.sources: where tiles come from, and which of them to draw at a zoom. Pure.
--
-- A source is { url, max, credit, order, from?, covers? }:
--   url      with {z} {x} {y}
--   max      the finest level worth asking for
--   credit   the text the provider requires beside its imagery: show it whenever the imagery is on screen
--   order    lower is drawn first
--   from     the zoom at which it starts to fade in (nil: always there)
--   covers   { south, north, west, east } when it only has part of the world
-- Add your own to a copy of Sources.all, and read the provider's terms before you do: many forbid bulk download.
local Sources = {}

Sources.FADE = 1.0      -- zoom levels over which a finer source fades in

Sources.all = {
  sentinel = { order = 1, max = 14, url = "https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless_3857/default/g/{z}/{y}/{x}.jpg",
    credit = "Sentinel-2 cloudless - https://s2maps.eu by EOX IT Services GmbH (Contains modified Copernicus Sentinel data 2016 & 2017)" },
  usgs = { order = 2, max = 16, from = 11.5, covers = { south = 24.5, north = 49.4, west = -124.8, east = -66.9 },
    url = "https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}",
    credit = "Imagery: USGS The National Map" },
}

function Sources.covers(source, lat, lon)
  local box = source.covers
  if not box then return true end
  return lat > box.south and lat < box.north and lon > box.west and lon < box.east
end

--- The names of the sources that have imagery at a place, bottom first.
function Sources.pick(lat, lon, all)
  all = all or Sources.all
  local out = {}
  for name, source in pairs(all) do
    if Sources.covers(source, lat, lon) then out[#out + 1] = name end
  end
  table.sort(out, function(a, b)
    if all[a].order ~= all[b].order then return (all[a].order or 0) < (all[b].order or 0) end
    return a < b
  end)
  return out
end

--- The finest level any of these sources has.
function Sources.max_zoom(names, all)
  local most = 0
  for _, name in ipairs(names) do most = math.max(most, (all or Sources.all)[name].max) end
  return most
end

--- What to draw at this zoom, bottom first: { source, level, alpha }. Tiles are only ever shrunk: the level is the
--- zoom rounded up. Each new level and each finer source fades in over the one below.
function Sources.layers(names, zoom, all)
  all = all or Sources.all
  local out = {}
  for _, name in ipairs(names) do
    local source = all[name]
    local alpha = source.from and math.max(0, math.min(1, (zoom - source.from) / Sources.FADE)) or 1
    if alpha > 0 then
      local level = math.max(0, math.min(source.max, math.ceil(zoom - 1e-9)))
      local into = zoom - (level - 1)
      if level > 0 and into < 0.2 then
        out[#out + 1] = { source = name, level = level - 1, alpha = alpha }
        out[#out + 1] = { source = name, level = level, alpha = alpha * math.max(0, math.min(1, into / 0.2)) }
      else
        out[#out + 1] = { source = name, level = level, alpha = alpha }
      end
    end
  end
  return out
end

return Sources
