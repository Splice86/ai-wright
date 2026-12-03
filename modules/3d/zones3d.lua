-- zones3d: places that notice who comes and goes. Triggers.
--
-- A zone is a box or a sphere with a name. Each tick you say where the things you care
-- about are, and it tells you who entered and who left which zone. A door that opens when
-- the player is near, a trap, a checkpoint, the mouth of a cave that starts the music, a
-- lift's call area: all the same thing.
--
--   local Zones3D = require("modules.3d.zones3d")
--   local zones = Zones3D.new()
--   zones:box("door", 4, 0, 9, 6, 3, 11, { opens = "door_1" })       -- id, min corner, max corner, anything to remember
--   zones:sphere("campfire", 20, 0, 5, 6)
--
--   -- each tick: the things, in a fixed order
--   for _, event in ipairs(zones:update(things)) do                   -- things = { { id = "p1", x =, y =, z = }, ... }
--     -- event = { kind = "enter" | "leave", zone = "door", thing = "p1", data = { opens = "door_1" } }
--   end
--   zones:inside("door")          -- { "p1" }: who is in it now
--   zones:at(x, y, z)             -- { "door" }: which zones hold a point
--
-- What a zone *does* is the game's: it reads the events and dispatches commands. This only
-- knows geometry.
--
-- Boundaries: pure Lua, no LÖVE, deterministic (zones in the order they were added, things
-- in the order given). `snapshot`/`restore` carry the zones and who is inside.
local Zones3D = {}
Zones3D.__index = Zones3D

function Zones3D.new()
  return setmetatable({ zones = {}, order = {}, events = {} }, Zones3D)
end

local function add(self, id, zone)
  assert(id ~= nil, "a zone needs an id")
  if not self.zones[id] then self.order[#self.order + 1] = id end
  zone.id, zone.inside = id, {}
  self.zones[id] = zone
  return self
end

--- A box zone from its min and max corners. `data` is returned with its events.
function Zones3D:box(id, x0, y0, z0, x1, y1, z1, data)
  return add(self, id, { shape = "box", x0 = x0, y0 = y0, z0 = z0, x1 = x1, y1 = y1, z1 = z1, data = data })
end

--- A sphere zone: centre and radius.
function Zones3D:sphere(id, x, y, z, radius, data)
  return add(self, id, { shape = "sphere", x = x, y = y, z = z, radius = radius, data = data })
end

--- Take a zone away. Returns false when there is none by that id.
function Zones3D:remove(id)
  if not self.zones[id] then return false end
  self.zones[id] = nil
  for index, other in ipairs(self.order) do
    if other == id then table.remove(self.order, index) break end
  end
  return true
end

local function holds(zone, x, y, z)
  if zone.shape == "box" then
    return x >= zone.x0 and x <= zone.x1 and y >= zone.y0 and y <= zone.y1 and z >= zone.z0 and z <= zone.z1
  end
  local dx, dy, dz = x - zone.x, y - zone.y, z - zone.z
  return dx * dx + dy * dy + dz * dz <= zone.radius * zone.radius
end

--- Say where the things are now: a list of { id, x, y, z }. Returns this tick's events (a
--- list that is reused: read it before the next update). A thing missing from the list
--- leaves every zone it was in.
function Zones3D:update(things)
  local events = self.events
  for index = #events, 1, -1 do events[index] = nil end
  for _, id in ipairs(self.order) do
    local zone = self.zones[id]
    local now = {}
    for _, thing in ipairs(things) do
      if holds(zone, thing.x, thing.y, thing.z) then
        now[thing.id] = true
        if not zone.inside[thing.id] then events[#events + 1] = { kind = "enter", zone = id, thing = thing.id, data = zone.data } end
      end
    end
    local left = {}
    for thing in pairs(zone.inside) do if not now[thing] then left[#left + 1] = thing end end
    table.sort(left, function(a, b) return tostring(a) < tostring(b) end)
    for _, thing in ipairs(left) do events[#events + 1] = { kind = "leave", zone = id, thing = thing, data = zone.data } end
    zone.inside = now
  end
  return events
end

--- The ids of the things in a zone now, sorted.
function Zones3D:inside(id)
  local out = {}
  for thing in pairs(self.zones[id] and self.zones[id].inside or {}) do out[#out + 1] = thing end
  table.sort(out, function(a, b) return tostring(a) < tostring(b) end)
  return out
end

--- The zones that hold a point, in the order they were added.
function Zones3D:at(x, y, z)
  local out = {}
  for _, id in ipairs(self.order) do
    if holds(self.zones[id], x, y, z) then out[#out + 1] = id end
  end
  return out
end

--- Plain data: the zones and who is in each.
function Zones3D:snapshot()
  local list = {}
  for index, id in ipairs(self.order) do
    local zone, copy = self.zones[id], {}
    for key, value in pairs(zone) do copy[key] = value end
    copy.inside = self:inside(id)
    list[index] = copy
  end
  return { version = 1, zones = list }
end

--- A new set of zones from `snapshot`'s data.
function Zones3D.restore(data)
  local self = Zones3D.new()
  for _, zone in ipairs(data.zones) do
    local inside = zone.inside
    add(self, zone.id, zone)
    for _, thing in ipairs(inside or {}) do self.zones[zone.id].inside[thing] = true end
  end
  return self
end

return Zones3D
