-- fx.looks: a sequence of full-screen looks for fx.post that morph into one another. Guide: docs/FX.md.
--
--   local Looks = require("modules.fx.looks")
--   Looks.at(t, first)     -> params   t = seconds held; first = which look to start on (0-based, any integer)
--   Looks.at(t, first, mine) -> the same over your own list: { { zoom = 0.9, swirl = 1 }, { pixelate = 0.6 }, ... }
--   Looks.COUNT            number of built-in looks
--
-- params (all numbers, 0 = off): mirror (0 none, 1 left/right, 2 four-way, 3 kaleidoscope), zoom (radial punch), swirl,
-- ripple, tile (0 off, else repeats), invert (0..1 how much the beat-blink inverts), poster (colour levels, 0 off),
-- pixelate, chroma, glitch, scanlines, trails, hue (turns per second the colours spin), flash (white blink strength).
-- Each look lasts LENGTH seconds; the last MORPH seconds of it blend into the next look (smoothstep), so it keeps changing
-- without a jolt (the one discrete setting, mirror, switches at the middle of the blend).
--
-- Boundaries: pure Lua.
local Looks = {}

Looks.LENGTH, Looks.MORPH = 1.6, 0.7

local ZERO = { mirror = 0, zoom = 0, swirl = 0, ripple = 0, tile = 0, invert = 0, poster = 0, pixelate = 0, chroma = 0, glitch = 0,
  scanlines = 0, trails = 0, hue = 0, flash = 0.5 }

local LOOKS = {
  { mirror = 3, glitch = 0.5, chroma = 0.5, hue = 0.4, flash = 0.5 },                                        -- kaleidoscope
  { zoom = 0.9, swirl = 1.0, chroma = 0.7, trails = 0.5, flash = 0.35 },                                     -- fly into a vortex
  { mirror = 1, tile = 3, invert = 0.9, glitch = 0.3, flash = 0.3 },                                         -- tiled mirror, inverting on the beat
  { pixelate = 0.65, poster = 4, hue = 1.2, chroma = 0.3, flash = 0.45 },                                    -- chunky posterised colour spin
  { mirror = 2, ripple = 0.9, chroma = 0.9, scanlines = 0.3, flash = 0.4 },                                  -- four-way ripple
  { swirl = 2.6, zoom = 0.4, hue = 0.6, trails = 0.6, flash = 0.3 },                                         -- twisting whirlpool
  { glitch = 1.0, chroma = 1.0, scanlines = 0.6, invert = 0.7, flash = 0.6 },                                -- total glitch
  { tile = 5, zoom = -0.5, mirror = 2, poster = 6, hue = 0.8, flash = 0.35 },                                -- zooming-out tile wall
}
Looks.COUNT = #LOOKS

local function smooth(x) x = x < 0 and 0 or (x > 1 and 1 or x); return x * x * (3 - 2 * x) end

local function filled(look)
  local out = {}
  for k, v in pairs(ZERO) do out[k] = look[k] ~= nil and look[k] or v end
  return out
end

--- The params after `t` seconds held, starting at look `first`.
function Looks.at(t, first, looks)
  local LOOKS = looks or LOOKS
  local len, morph = Looks.LENGTH, Looks.MORPH
  local n = math.floor(t / len)
  local into = t - n * len
  local a = filled(LOOKS[((first or 0) + n) % #LOOKS + 1])
  local blend = smooth((into - (len - morph)) / morph)
  if blend <= 0 then return a end
  local b = filled(LOOKS[((first or 0) + n + 1) % #LOOKS + 1])
  local out = {}
  for k in pairs(ZERO) do out[k] = a[k] + (b[k] - a[k]) * blend end
  out.mirror = blend < 0.5 and a.mirror or b.mirror
  out.tile = (blend < 0.5 and a.tile or b.tile) > 0 and (blend < 0.5 and a.tile or b.tile) or 0
  return out
end

return Looks
