-- fx.backdrop: the background colour, flashing and changing hue with the bass.
--
--   local Backdrop = require("modules.fx.backdrop")
--   local backdrop = Backdrop.new(rng)
--   backdrop:update(dt, heard, { flash = 1, hue_shift = 0.5, flicker = 0.7 })
--   backdrop.color            { r, g, b }, each 0..1
--
-- `heard` is what beat.detector reports: { beat, strength, energy, wobble }.
--   brightness  rests dark and rises with the kick envelope (`energy`): a harder kick flashes brighter.
--               `flash` scales that: 0 keeps the background dark, 2 flashes twice as bright.
--   colour      jumps round the colour wheel on every kick, by `hue_shift` times a step that grows with
--               the kick's strength. 0 never changes colour.
--   wobble      while the bass wobbles or grinds the background flickers (30 times a second it dips or
--               strobes at random) and the colour jumps about. `flicker` scales that, 0 for none.
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Backdrop = {}
Backdrop.__index = Backdrop

Backdrop.REST = 0.035       -- brightness with no bass
Backdrop.PEAK = 0.5         -- brightness at the hardest kick with flash 1
Backdrop.SATURATION = 0.85
Backdrop.RATE = 30          -- wobble flicker re-rolls per second

--- hsv (all 0..1) to r, g, b.
function Backdrop.hsv(h, s, v)
  h = (h % 1) * 6
  local i = math.floor(h)
  local f = h - i
  local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
  if i == 0 then return v, t, p
  elseif i == 1 then return q, v, p
  elseif i == 2 then return p, v, t
  elseif i == 3 then return p, q, v
  elseif i == 4 then return t, p, v
  end
  return v, p, q
end

function Backdrop.new(rng)
  local self = setmetatable({ rng = assert(rng), hue = rng:float(), clock = 0, dip = 1, strobe = 0, color = { 0, 0, 0 } }, Backdrop)
  self:paint(0)
  return self
end

function Backdrop:paint(level)
  local v = math.min(0.9, Backdrop.REST + (Backdrop.PEAK - Backdrop.REST) * level)
  self.color[1], self.color[2], self.color[3] = Backdrop.hsv(self.hue, Backdrop.SATURATION, v)
end

function Backdrop:update(dt, heard, opts)
  local flash, hue_shift, flicker = opts.flash or 1, opts.hue_shift or 0, opts.flicker or 0
  heard = heard or {}
  local rng = self.rng
  if heard.beat then
    self.hue = (self.hue + hue_shift * (0.08 + 0.3 * (heard.strength or 0))) % 1
  end
  -- the wobble flicker: a dip in brightness or a strobe flash, re-rolled 30 times a second
  local wobble = math.max(0, math.min(1, heard.wobble or 0)) * flicker
  self.clock = self.clock + dt
  local period = 1 / Backdrop.RATE
  if self.clock >= period then
    self.clock = self.clock % period
    if wobble > 0.02 then
      self.dip = 1 - wobble * rng:range(0, 0.9)
      self.strobe = rng:chance(0.4 * wobble) and wobble or 0
      if hue_shift > 0 and rng:chance(0.5 * wobble) then self.hue = (self.hue + rng:range(-0.12, 0.12) * hue_shift) % 1 end
    else
      self.dip, self.strobe = 1, 0
    end
  end
  local level = (heard.energy or 0) * flash * self.dip
  self:paint(math.max(level, self.strobe * 0.5 * flash))
  return self
end

return Backdrop
