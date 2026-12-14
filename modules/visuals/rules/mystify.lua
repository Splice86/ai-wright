-- mystify: polygons bouncing around the screen, each leaving a trail of its earlier shapes.
--
--   local m = Mystify.new({ rng = rng, shapes = 2, corners = 4, trail = 24 })
--   m:update(dt, energy, pace)   -- pace: the kick rate against 128 bpm (1), from rules.beat
--   for each shape: shape.trail is a list (newest last) of { x1, y1, x2, y2, ... } in 0..1
--
-- The corners move at a speed that follows the kick, and a new outline is left behind every
-- `STEP` of distance travelled, so a hard kick sweeps out a long fan and silence leaves the
-- trail growing only slowly.
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Mystify = {}
Mystify.__index = Mystify

Mystify.STEP = 0.012          -- distance a corner travels between outlines
Mystify.IDLE, Mystify.RUSH = 0.06, 1.6  -- screen widths per second at energy 0 (a slow drift) and 1

function Mystify.new(opts)
  local rng = assert(opts.rng)
  local self = setmetatable({ rng = rng, trail_length = opts.trail or 24, shapes = {} }, Mystify)
  for s = 1, opts.shapes or 2 do
    local shape = { corners = {}, trail = {}, travelled = 0, hue = (s - 1) / (opts.shapes or 2) }
    for c = 1, opts.corners or 4 do
      local angle = rng:angle()
      shape.corners[c] = { x = rng:range(0.1, 0.9), y = rng:range(0.1, 0.9), dx = math.cos(angle), dy = math.sin(angle) }
    end
    self.shapes[s] = shape
  end
  return self
end

function Mystify.speed(energy, pace)
  local e = math.max(0, math.min(1, energy or 0))
  return Mystify.IDLE + Mystify.RUSH * e * e * (pace or 1)
end

local function outline(shape)
  local points = {}
  for _, corner in ipairs(shape.corners) do points[#points + 1] = corner.x; points[#points + 1] = corner.y end
  return points
end

function Mystify:update(dt, energy, pace)
  local distance = Mystify.speed(energy, pace) * dt
  if distance <= 0 then return end
  for _, shape in ipairs(self.shapes) do
    for _, corner in ipairs(shape.corners) do
      corner.x, corner.y = corner.x + corner.dx * distance, corner.y + corner.dy * distance
      if corner.x < 0 then corner.x, corner.dx = -corner.x, -corner.dx end
      if corner.x > 1 then corner.x, corner.dx = 2 - corner.x, -corner.dx end
      if corner.y < 0 then corner.y, corner.dy = -corner.y, -corner.dy end
      if corner.y > 1 then corner.y, corner.dy = 2 - corner.y, -corner.dy end
    end
    shape.travelled = shape.travelled + distance
    while shape.travelled >= Mystify.STEP do
      shape.travelled = shape.travelled - Mystify.STEP
      shape.trail[#shape.trail + 1] = outline(shape)
      if #shape.trail > self.trail_length then table.remove(shape.trail, 1) end
    end
  end
end

return Mystify
