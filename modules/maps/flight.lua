-- maps.flight: a camera move from far out down to a place, as a function of time. Pure.
--
--   local flight = Flight.new({ lat = 33.3943, lon = -104.523, duration = 9, to_zoom = 15.5 })
--   local zoom, cx, cy = flight:view(t)           -- the same t always gives the same view
--
-- It glides down to `near`, waits there (`lock_at` to `punch_at`), jumps the last `punch` zoom levels in hard
-- steps, then holds from `done_at`. punch = 0 is a plain glide. The centre closes on the target in step with the
-- scale, so the target never leaves the screen on the way down.
local Mercator = require("modules.maps.mercator")
local Sources = require("modules.maps.sources")

local Flight = {}
Flight.__index = Flight

local function smooth(x) x = x < 0 and 0 or (x > 1 and 1 or x); return x * x * (3 - 2 * x) end

--- opts: lat, lon, duration (seconds); from_zoom (3), to_zoom (15), from = {lat, lon} (where the camera starts),
--- punch (zoom levels jumped, 1.8), steps (3), step_time (0.17), lock (1.1), hold (2.2),
--- imagery (source names; default: what covers the place), sources (default Sources.all).
function Flight.new(opts)
  assert(type(opts.lat) == "number" and type(opts.lon) == "number", "a flight needs lat and lon")
  assert(type(opts.duration) == "number" and opts.duration > 0, "a flight needs a duration")
  local self = setmetatable({}, Flight)
  self.lat, self.lon, self.duration = opts.lat, opts.lon, opts.duration
  self.sources = opts.sources or Sources.all
  self.imagery = opts.imagery or Sources.pick(opts.lat, opts.lon, self.sources)
  assert(#self.imagery > 0, "no imagery covers this place")
  self.from = opts.from_zoom or 3
  self.to = math.min(opts.to_zoom or 15, Sources.max_zoom(self.imagery, self.sources))
  self.jump = math.max(0, math.min(opts.punch or 1.8, self.to - self.from))
  self.near = self.to - self.jump
  self.steps, self.step_time = opts.steps or 3, opts.step_time or 0.17
  local stepping = self.jump > 0 and self.steps * self.step_time or 0
  local lock, hold = opts.lock or 1.1, opts.hold or 2.2
  self.lock_at = math.max(0.1, self.duration - hold - lock - stepping)
  self.punch_at = self.lock_at + lock
  self.done_at = self.punch_at + stepping
  self.x, self.y = Mercator.project(self.lat, self.lon)
  if opts.from then self.start_x, self.start_y = Mercator.project(opts.from.lat, opts.from.lon)
  else self.start_x, self.start_y = self.x + 0.04, self.y + 0.02 end
  return self
end

--- Which jump has happened by time t (0 before the first), and seconds since it.
function Flight:step(t)
  if self.jump == 0 or t < self.punch_at then return 0, math.huge end
  local n = math.min(self.steps, math.floor((t - self.punch_at) / self.step_time + 1e-6) + 1)
  return n, t - self.punch_at - (n - 1) * self.step_time
end

--- zoom, centre x, centre y at time t.
function Flight:view(t)
  local from = self.from
  local zoom = from + (self.near - from) * smooth(t / self.lock_at) + self.jump * self:step(t) / self.steps
  local left = 0
  if self.near > from then
    local at = math.min(zoom, self.near)
    left = math.max(0, (2 ^ (from - at) - 2 ^ (from - self.near)) / (1 - 2 ^ (from - self.near)))
  end
  return zoom, self.x + (self.start_x - self.x) * left, self.y + (self.start_y - self.y) * left
end

--- Where the target is on screen at time t.
function Flight:target(t, w, h)
  local zoom, cx, cy = self:view(t)
  return Mercator.screen(self.x, self.y, zoom, cx, cy, w, h)
end

--- Every tile the flight asks for when drawn at `fps` in a w x h view, once each: { source, level, x, y, key }.
function Flight:needed(fps, w, h)
  local out, seen = {}, {}
  for frame = 0, math.ceil(self.duration * fps) do
    local zoom, cx, cy = self:view(frame / fps)
    for _, layer in ipairs(Sources.layers(self.imagery, zoom, self.sources)) do
      for _, tile in ipairs(Mercator.tiles(layer.level, zoom, cx, cy, w, h)) do
        local key = layer.source .. "/" .. tile.level .. "/" .. tile.x .. "-" .. tile.y
        if not seen[key] then
          seen[key] = true
          out[#out + 1] = { source = layer.source, level = tile.level, x = tile.x, y = tile.y, key = key }
        end
      end
    end
  end
  return out
end

--- The credit lines to show while this flight is on screen.
function Flight:credits()
  local out = {}
  for _, name in ipairs(self.imagery) do out[#out + 1] = self.sources[name].credit end
  return out
end

return Flight
