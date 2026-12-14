-- fx.palette: named colour ramps, as data and as a function. Guide: docs/FX.md.
--
--   local Palette = require("modules.fx.palette")
--   Palette.color("fire", t)       -> r, g, b  for t anywhere (it wraps round: t and t + 1 are the same colour)
--   Palette.params("fire")         -> { a = {r,g,b}, b = ..., c = ..., d = ... }  the same ramp for a shader
--   Palette.options                -> { { value = "neon", label = "Neon" }, ... } for a menu
--
-- Every `c` is a whole number, so t and t + 1 give the same colour. A ramp is a cosine palette: colour(t) = a + b * cos(2 pi (c t + d)), per channel. The same four
-- numbers drive the CPU functions here and the GLSL in the shaders, so they always agree.
--
-- Boundaries: pure Lua.
local Palette = {}

local RAMPS = {
  { "neon",    "Neon",    { 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5 }, { 1.0, 1.0, 1.0 }, { 0.00, 0.33, 0.67 } },
  { "fire",    "Fire",    { 0.5, 0.3, 0.1 }, { 0.5, 0.4, 0.2 }, { 1.0, 1.0, 1.0 }, { 0.00, 0.10, 0.20 } },
  { "ocean",   "Ocean",   { 0.1, 0.4, 0.6 }, { 0.2, 0.4, 0.4 }, { 1.0, 1.0, 1.0 }, { 0.50, 0.60, 0.70 } },
  { "acid",    "Acid",    { 0.5, 0.6, 0.2 }, { 0.5, 0.5, 0.5 }, { 1.0, 1.0, 2.0 }, { 0.80, 0.90, 0.30 } },
  { "ice",     "Ice",     { 0.6, 0.8, 0.9 }, { 0.3, 0.2, 0.1 }, { 1.0, 1.0, 1.0 }, { 0.00, 0.10, 0.20 } },
  { "sunset",  "Sunset",  { 0.6, 0.35, 0.45 }, { 0.5, 0.4, 0.4 }, { 1.0, 1.0, 1.0 }, { 0.00, 0.20, 0.55 } },
  { "toxic",   "Toxic",   { 0.2, 0.5, 0.2 }, { 0.3, 0.5, 0.3 }, { 1.0, 1.0, 1.0 }, { 0.30, 0.00, 0.50 } },
  { "mono",    "Mono",    { 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5 }, { 1.0, 1.0, 1.0 }, { 0.00, 0.00, 0.00 } },
  { "rainbow", "Rainbow", { 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5 }, { 1.0, 1.0, 1.0 }, { 0.00, 0.33, 0.67 } },
}

Palette.names, Palette.options, Palette.by_name = {}, {}, {}
for _, ramp in ipairs(RAMPS) do
  local entry = { a = ramp[3], b = ramp[4], c = ramp[5], d = ramp[6] }
  Palette.by_name[ramp[1]] = entry
  Palette.names[#Palette.names + 1] = ramp[1]
  Palette.options[#Palette.options + 1] = { value = ramp[1], label = ramp[2] }
end
-- "rainbow" turns the wheel once per unit of t, "neon" is the same ramp bent to cycle faster
Palette.by_name.rainbow = { a = { 0.5, 0.5, 0.5 }, b = { 0.5, 0.5, 0.5 }, c = { 1, 1, 1 }, d = { 0, 1 / 3, 2 / 3 } }
Palette.by_name.neon = { a = { 0.5, 0.5, 0.5 }, b = { 0.5, 0.5, 0.5 }, c = { 1, 1, 1 }, d = { 0.0, 0.1, 0.2 } }

function Palette.params(name) return Palette.by_name[name] or Palette.by_name.neon end

local cos, pi = math.cos, math.pi

function Palette.color(name, t)
  local p = Palette.params(name)
  local function channel(i)
    local v = p.a[i] + p.b[i] * cos(2 * pi * (p.c[i] * t + p.d[i]))
    return v < 0 and 0 or (v > 1 and 1 or v)
  end
  return channel(1), channel(2), channel(3)
end

return Palette
