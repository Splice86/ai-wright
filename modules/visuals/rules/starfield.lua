-- starfield: stars flying towards you, faster when the bass hits harder.
--
--   local field = Starfield.new({ rng = rng, count = 400 })
--   field:update(dt, energy, pace)    -- energy 0..1 and pace (kick rate against 128 bpm = 1) from rules.beat
--   for each star: x, y in -1..1, z in (0, 1] (1 far, 0 at the eye), pz the z it had a moment ago
--
-- A star that reaches the eye comes back far away at a new place. Between kicks the field
-- drifts slowly; a kick throws it forward (the speed goes with the square of the energy).
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Starfield = {}
Starfield.__index = Starfield

Starfield.DRIFT = 0.07     -- field depths per second with no kick: a slow glide
Starfield.WARP = 2.4       -- extra field depths per second at energy 1

function Starfield.new(opts)
  local self = setmetatable({ rng = assert(opts.rng), stars = {} }, Starfield)
  for i = 1, opts.count or 400 do
    local star = {}
    self:place(star, true)
    self.stars[i] = star
  end
  return self
end

function Starfield:place(star, anywhere)
  local rng = self.rng
  star.x, star.y = rng:range(-1, 1), rng:range(-1, 1)
  star.z = anywhere and rng:range(0.05, 1) or 1
  star.pz = star.z
  star.tone = rng:float()
end

function Starfield.speed(energy, pace)
  local e = math.max(0, math.min(1, energy or 0))
  return Starfield.DRIFT + Starfield.WARP * e * e * (pace or 1)
end

function Starfield:update(dt, energy, pace)
  local step = Starfield.speed(energy, pace) * dt
  for _, star in ipairs(self.stars) do
    star.pz = star.z
    star.z = star.z - step
    if star.z <= 0.02 then self:place(star, false) end
  end
end

return Starfield
