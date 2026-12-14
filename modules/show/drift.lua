-- show.drift: the settings of the scene on screen wander slowly around the saved values, so one scene keeps changing
-- over the minutes it is shown. Guide: docs/SHOW.md.
--
--   local Drift = require("modules.show.drift")
--   local drift = Drift.new({ rng = rng, rising = Drift.POST_RISING, skip = { "^input%." } })
--   local over = drift:update(dt, specs, base_of, { intensity = 0..1, amount = 0..1.5 })    -- id -> value, only for the ids that drift
--   drift:shake()                                                                          -- new directions (call on a drop)
--
-- specs: the setting specs of the current scene ({ id, type, min, max, step, ... }); base_of(id) is the saved value.
-- Each number setting follows its own slow wave (a period of 25 to 70 s, its own phase) up to about a quarter of its range
-- either side of the saved value, a little more when the music is intense. A number setting needs `min` and `max`.
-- Ids named in `rising` (id -> share of the headroom) only rise above their saved value, and only while the music is intense, so
-- a calm stretch stays clean (glitch, colour split and the like). Never drifting: whole-number steps, specs with
-- `drift = false`, and ids matching a Lua pattern in `skip`. Values stay inside min..max on the setting's step.
--
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Drift = {}
Drift.__index = Drift

local sin, floor, abs = math.sin, math.floor, math.abs

--- A `rising` table for programs whose fx.post settings use the ids "post.<name>".
Drift.POST_RISING = { ["post.chroma"] = 0.45, ["post.glitch"] = 0.4, ["post.pixelate"] = 0.35, ["post.scanlines"] = 0.4,
  ["post.trails"] = 0.5, ["post.hue"] = 0.5, ["post.flash"] = 0.25 }

function Drift.new(opts)
  return setmetatable({ rng = assert(opts.rng), rising = opts.rising or {}, skip = opts.skip or {},
    waves = {}, clock = 0, level = 0 }, Drift)
end

local function skipped(self, spec)
  if spec.type ~= "number" or spec.drift == false then return true end
  if not (spec.min and spec.max) then return true end
  if (spec.step or 0) >= 1 then return true end          -- counts and whole-number choices are left alone
  for _, pattern in ipairs(self.skip) do
    if spec.id:find(pattern) then return true end
  end
  return false
end

local function wave_of(self, id)
  local w = self.waves[id]
  if not w then
    w = { phase = self.rng:range(0, 6.283), period = self.rng:range(25, 70) }
    self.waves[id] = w
  end
  return w
end

function Drift:shake()
  for _, w in pairs(self.waves) do w.phase = self.rng:range(0, 6.283) end
end

local function snap_to(v, spec)
  local step = spec.step or 0
  if step > 0 then v = floor(v / step + 0.5) * step end
  if spec.min and v < spec.min then v = spec.min end
  if spec.max and v > spec.max then v = spec.max end
  return v
end

function Drift:update(dt, specs, base_of, o)
  o = o or {}
  self.clock = self.clock + dt
  local intensity, amount = o.intensity or 0, o.amount or 1
  self.level = self.level + (intensity - self.level) * (1 - math.exp(-dt / 4))     -- eased so effects do not jump
  local out = {}
  if amount <= 0 then return out end
  for _, spec in ipairs(specs) do
    if not skipped(self, spec) then
      local id = spec.id
      local base = base_of(id)
      if type(base) == "number" then
        local w = wave_of(self, id)
        local s = sin(w.phase + self.clock * 6.283 / w.period)
        local range = spec.max - spec.min
        local reach = self.rising[id]
        local v
        if reach then
          local gate = math.max(0, (self.level - 0.35) / 0.65)                      -- only while the music is intense
          v = base + (spec.max - base) * reach * amount * gate * (0.5 + 0.5 * s)
        else
          v = base + s * range * 0.25 * amount * (0.6 + 0.6 * self.level)
        end
        out[id] = snap_to(v, spec)
      end
    end
  end
  return out
end

return Drift
