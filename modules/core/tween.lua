-- Tweens: move numbers on a table towards targets over time, with easing.
--
--   local Tween = require("modules.core.tween")
--   local tweens = Tween.new()
--   tweens:to(panel, 0.25, { x = 0, alpha = 1 }, { ease = "quad_out" })
--   tweens:to(coin, 0.6, { y = coin.y - 40 }, { ease = "back_out", delay = 0.1,
--     on_complete = function() coin.done = true end })
--   tweens:update(dt)
--
--   local eased = Tween.ease.cubic_in_out(0.3)      -- the curves alone, 0..1 -> 0..1
--
-- A new tween on a field takes that field over from any older tween on the same table, so
-- "slide in" followed at once by "slide out" does what it says.
--
-- Boundaries: pure Lua, no love.*, driven only by the `dt` it is given. One manager per
-- owner (a scene, a HUD), so the owner's teardown is `tweens:clear()`. This is a
-- presentation tool: tween what is drawn, not the rules. Simulation values that must replay
-- exactly belong to systems stepped by `modules.core.time`.
local Tween = {}
Tween.__index = Tween

local sin, cos, pi, pow, sqrt = math.sin, math.cos, math.pi, math.pow, math.sqrt

local function bounce_out(t)
  if t < 1 / 2.75 then return 7.5625 * t * t end
  if t < 2 / 2.75 then t = t - 1.5 / 2.75; return 7.5625 * t * t + 0.75 end
  if t < 2.5 / 2.75 then t = t - 2.25 / 2.75; return 7.5625 * t * t + 0.9375 end
  t = t - 2.625 / 2.75
  return 7.5625 * t * t + 0.984375
end

--- Easing curves. Each maps 0..1 to 0..1 (back and elastic overshoot on purpose).
Tween.ease = {
  linear = function(t) return t end,
  quad_in = function(t) return t * t end,
  quad_out = function(t) return t * (2 - t) end,
  quad_in_out = function(t) if t < 0.5 then return 2 * t * t end return 1 - 2 * (1 - t) * (1 - t) end,
  cubic_in = function(t) return t * t * t end,
  cubic_out = function(t) local u = 1 - t; return 1 - u * u * u end,
  cubic_in_out = function(t) if t < 0.5 then return 4 * t * t * t end local u = 1 - t; return 1 - 4 * u * u * u end,
  sine_in = function(t) return 1 - cos(t * pi / 2) end,
  sine_out = function(t) return sin(t * pi / 2) end,
  sine_in_out = function(t) return 0.5 - cos(t * pi) / 2 end,
  expo_in = function(t) if t == 0 then return 0 end return pow(2, 10 * (t - 1)) end,
  expo_out = function(t) if t == 1 then return 1 end return 1 - pow(2, -10 * t) end,
  circ_out = function(t) local u = t - 1; return sqrt(1 - u * u) end,
  back_in = function(t) return t * t * (2.70158 * t - 1.70158) end,
  back_out = function(t) local u = t - 1; return 1 + u * u * (2.70158 * u + 1.70158) end,
  elastic_out = function(t)
    if t == 0 or t == 1 then return t end
    return pow(2, -10 * t) * sin((t - 0.075) * (2 * pi) / 0.3) + 1
  end,
  bounce_out = bounce_out,
  bounce_in = function(t) return 1 - bounce_out(1 - t) end,
}

--- One eased value between two numbers, with no manager: Tween.value(0, 100, 0.5, "quad_out").
function Tween.value(from, to, t, ease)
  local curve = type(ease) == "function" and ease or Tween.ease[ease or "linear"]
  assert(curve, "unknown ease: " .. tostring(ease))
  if t <= 0 then return from end
  if t >= 1 then return to end
  return from + (to - from) * curve(t)
end

function Tween.new()
  return setmetatable({ list = {}, next_id = 0 }, Tween)
end

--- Tween `fields` of `target` to the given values over `duration` seconds.
--- opts.ease (name or function, default "quad_out"), opts.delay,
--- opts.on_update(target, t), opts.on_complete(target), opts.loop ("loop" | "pingpong")
--- Returns a handle for `cancel`. A zero duration applies the values at the next update.
function Tween:to(target, duration, fields, opts)
  assert(type(target) == "table", "Tween:to needs a target table")
  assert(type(fields) == "table", "Tween:to needs a table of fields")
  opts = opts or {}
  local curve = type(opts.ease) == "function" and opts.ease or Tween.ease[opts.ease or "quad_out"]
  assert(curve, "unknown ease: " .. tostring(opts.ease))
  -- Last writer wins: take these fields away from older tweens on the same target.
  for _, other in ipairs(self.list) do
    if other.live and other.target == target then
      for key in pairs(fields) do other.to[key] = nil; if other.from then other.from[key] = nil end end
    end
  end
  self.next_id = self.next_id + 1
  local to = {}
  for key, value in pairs(fields) do
    assert(type(value) == "number", "Tween:to: field " .. tostring(key) .. " must be a number")
    to[key] = value
  end
  local tween = {
    id = self.next_id, target = target, duration = math.max(0, duration or 0), to = to, from = nil,
    curve = curve, delay = math.max(0, opts.delay or 0), elapsed = 0, live = true,
    on_update = opts.on_update, on_complete = opts.on_complete, loop = opts.loop,
  }
  self.list[#self.list + 1] = tween
  return tween
end

--- Call `fn` after `seconds` of this manager's time. Returns a handle for `cancel`.
function Tween:after(seconds, fn)
  return self:to({}, seconds, {}, { on_complete = fn, ease = "linear" })
end

--- Stop one tween, given the handle that started it. Returns false if it had already ended.
function Tween:cancel(handle)
  if not handle or not handle.live then return false end
  handle.live = false
  return true
end

--- Cancel every tween on `target`. Returns how many.
function Tween:cancel_target(target)
  local count = 0
  for _, tween in ipairs(self.list) do
    if tween.live and tween.target == target then tween.live = false; count = count + 1 end
  end
  return count
end

function Tween:clear()
  for _, tween in ipairs(self.list) do tween.live = false end
  self.list = {}
  return self
end

--- How many tweens are running.
function Tween:count()
  local count = 0
  for _, tween in ipairs(self.list) do if tween.live then count = count + 1 end end
  return count
end

local function apply(tween, t)
  local eased = tween.curve(t)
  for key, to in pairs(tween.to) do
    local from = tween.from[key]
    if from ~= nil then tween.target[key] = from + (to - from) * eased end
  end
end

--- Advance every tween by `dt` seconds. Returns the number still running.
function Tween:update(dt)
  local list = self.list
  local kept = 0
  local count = #list
  for index = 1, count do
    local tween = list[index]
    if tween.live then
      local step = dt
      if tween.delay > 0 then
        tween.delay = tween.delay - step
        step = tween.delay < 0 and -tween.delay or 0
        if tween.delay < 0 then tween.delay = 0 end
      end
      if tween.delay == 0 then
        if not tween.from then
          -- Start values are read when the tween starts moving, not when it was created.
          tween.from = {}
          for key in pairs(tween.to) do tween.from[key] = tonumber(tween.target[key]) or 0 end
        end
        tween.elapsed = tween.elapsed + step
        local t = tween.duration > 0 and tween.elapsed / tween.duration or 1
        if t >= 1 then
          if tween.loop == "loop" then
            tween.elapsed = tween.duration > 0 and tween.elapsed % tween.duration or 0
            apply(tween, tween.duration > 0 and tween.elapsed / tween.duration or 0)
          elseif tween.loop == "pingpong" then
            tween.elapsed = tween.duration > 0 and tween.elapsed % tween.duration or 0
            tween.from, tween.to = tween.to, tween.from
            apply(tween, tween.duration > 0 and tween.elapsed / tween.duration or 0)
          else
            for key, to in pairs(tween.to) do tween.target[key] = to end
            tween.live = false
          end
        else
          apply(tween, t)
        end
        if tween.on_update then tween.on_update(tween.target, math.min(t, 1)) end
        if not tween.live and tween.on_complete then tween.on_complete(tween.target) end
      end
    end
    if tween.live then
      kept = kept + 1
      list[kept] = tween
    end
  end
  -- A callback may have started new tweens: they sit after the old end of the list and
  -- have not moved yet. Keep them, in order, behind the survivors.
  local total = #list
  for index = count + 1, total do
    kept = kept + 1
    list[kept] = list[index]
  end
  for index = kept + 1, total do list[index] = nil end
  return kept
end

return Tween
