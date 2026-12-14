-- maps.mercator: Web Mercator arithmetic, as map tiles use it. Pure.
--
-- x and y run 0..1 across the world, x east from 180° W, y south from the top. At zoom z the world is 256 * 2^z
-- screen pixels wide; z may be fractional.
local Mercator = {}

local floor, pi, log, tan, cos = math.floor, math.pi, math.log, math.tan, math.cos

Mercator.TILE = 256
local EQUATOR_KM = 40075

function Mercator.project(lat, lon)
  local r = math.rad(math.max(-85, math.min(85, lat)))
  return (lon + 180) / 360, (1 - log(tan(r) + 1 / cos(r)) / pi) / 2
end

function Mercator.unproject(x, y)
  local n = pi * (1 - 2 * y)
  return math.deg(math.atan((math.exp(n) - math.exp(-n)) / 2)), x * 360 - 180
end

--- Screen position of a world point in a w x h view centred on cx, cy.
function Mercator.screen(x, y, zoom, cx, cy, w, h)
  local world = Mercator.TILE * 2 ^ zoom
  return w / 2 + (x - cx) * world, h / 2 + (y - cy) * world
end

--- The tiles of `level` that cover a w x h view: { x, y, level, left, top, size } in screen pixels. x wraps
--- round the world; rows above and below it are left out.
function Mercator.tiles(level, zoom, cx, cy, w, h)
  local n = 2 ^ level
  local world = Mercator.TILE * 2 ^ zoom
  local size = world / n
  local left, top = cx * world - w / 2, cy * world - h / 2
  local out = {}
  for ty = math.max(0, floor(top / size)), math.min(n - 1, floor((top + h) / size)) do
    for tx = floor(left / size), floor((left + w) / size) do
      out[#out + 1] = { x = tx % n, y = ty, level = level, left = tx * size - left, top = ty * size - top, size = size }
    end
  end
  return out
end

--- How many kilometres of ground are across a view `w` pixels wide at this latitude and zoom.
function Mercator.width_km(lat, zoom, w)
  return EQUATOR_KM * cos(math.rad(lat)) * w / (Mercator.TILE * 2 ^ zoom)
end

function Mercator.format(lat, lon)
  return ("%.4f° %s   %.4f° %s"):format(math.abs(lat), lat >= 0 and "N" or "S", math.abs(lon), lon >= 0 and "E" or "W")
end

return Mercator
