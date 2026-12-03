-- Program time: fixed steps, pause/scale, and timers.
--
-- This is the simulation clock, not the UI's formatted countdown table (`clock.lua`).
-- It is pure Lua and takes real elapsed time from the host, so a replay can feed a fixed
-- dt and a test can advance it without a window.
--
--   local Time = require("modules.core.time")
--   local clock = Time.new({ step = 1/60, max_frame = 0.25 })
--   local steps = clock:advance(real_dt)
--   for _ = 1, steps do world:step(clock.step) end
--   local id = clock:after(2.5, function() spawn_wave() end)
--   clock:pause() / clock:resume() / clock:set_scale(2)
--
-- Timers run on program time and can be cancelled. `advance` clamps a long frame, records
-- dropped time, and never calls a timer twice in one tick.
--
-- `now` is counted, not summed: after k steps of the same size it is `origin + k * step`,
-- so it does not drift (ten steps of 0.1 are 1, not 0.9999999999999999), and a timer due
-- within a rounding error of `now` fires on that tick, not the next.
--
-- Boundaries: pure Lua, no love.*. The host passes real `dt` in; nothing here reads a
-- wall clock, which is what lets a test or a replay step time exactly. Timers hold
-- functions, so they are not part of `to_table`: after a restore, the owner of a timer
-- schedules it again.
local Time = {}
Time.__index = Time

--- opts.step (default 1/60), opts.max_frame (default 0.25), opts.scale, opts.paused,
--- opts.on_error
function Time.new(opts)
  opts = opts or {}
  return setmetatable({
    step = opts.step or (1 / 60),
    max_frame = opts.max_frame or 0.25,
    scale = opts.scale or 1,
    now = 0,
    ticks = 0,
    origin = 0, run = 0, run_step = nil, counted = 0,   -- now = origin + run * run_step (see move)
    accumulator = 0,
    dropped = 0,
    paused = opts.paused == true,
    timers = {},
    next_timer = 0,
    on_error = opts.on_error,
    error_entries = {},
  }, Time)
end

local Handle = {}
Handle.__index = Handle

--- `handle:cancel()` is the same as `clock:cancel(handle)`.
function Handle:cancel()
  if not self.live then return false end
  self.live = false
  return true
end

--- `pause`, `resume`, `toggle_pause`; `set_scale` (program seconds per real second, at least
--- 0; a non-number is 1); `set_step` (the fixed step, at least 0.0001; a non-number keeps
--- it); `elapsed` (program seconds so far); `alpha` (accumulator / step, at most 1: how far
--- into the next step, for interpolating a draw). The setters return the clock.
function Time:pause() self.paused = true; return self end
function Time:resume() self.paused = false; return self end
function Time:toggle_pause() self.paused = not self.paused; return self end
function Time:set_scale(scale) self.scale = math.max(0, tonumber(scale) or 1); return self end
function Time:set_step(step) self.step = math.max(0.0001, tonumber(step) or self.step); return self end
function Time:elapsed() return self.now end
function Time:alpha() return math.min(1, self.accumulator / self.step) end

--- Schedule `fn` after program seconds. Returns a handle with :cancel().
function Time:after(seconds, fn)
  assert(type(fn) == "function", "Time:after needs a function")
  self.next_timer = self.next_timer + 1
  local handle = setmetatable({
    id = self.next_timer,
    at = self.now + math.max(0, tonumber(seconds) or 0),
    fn = fn,
    repeat_every = nil,
    live = true,
  }, Handle)
  self.timers[#self.timers + 1] = handle
  return handle
end

--- Schedule a repeating callback. The callback receives the clock and the handle.
function Time:every(seconds, fn)
  local handle = self:after(seconds, fn)
  handle.repeat_every = math.max(0.0001, tonumber(seconds) or 0.0001)
  return handle
end

--- Stop a timer before it fires (or a repeating one from firing again). Returns false if
--- it was not live.
function Time:cancel(handle)
  if not handle or not handle.live then return false end
  handle.live = false
  return true
end

--- Move `now` on by one step of `dt` (see the header: counted, not summed).
local function move(self, dt)
  -- A new step size, or `now` set from outside (a restore, a test): start a new run from here.
  if dt ~= self.run_step or self.now ~= self.counted then
    self.origin, self.run, self.run_step = self.now, 0, dt
  end
  self.run = self.run + 1
  self.now = self.origin + self.run * dt
  self.counted = self.now
  self.ticks = self.ticks + 1
end

--- A timer due at `at` fires once `now` reaches it, give or take a rounding error.
local function due(self, at)
  return at <= self.now + 1e-9 * math.max(1, math.abs(self.now))
end

local function run_timers(self)
  local index = 1
  while index <= #self.timers do
    local handle = self.timers[index]
    if not handle.live then
      table.remove(self.timers, index)
    elseif due(self, handle.at) then
      local ok, err = pcall(handle.fn, self, handle)
      if not ok then
        -- A failing timer must leave a record even when nobody passed on_error.
        local errors = self.error_entries
        if #errors < 64 then errors[#errors + 1] = { timer = handle.id, at = self.now, error = tostring(err) } end
        if self.on_error then pcall(self.on_error, err, handle) end
      end
      if handle.repeat_every and handle.live then
        handle.at = handle.at + handle.repeat_every
        -- Do not catch up a burst after a long stall; one repeat per advance is enough.
        if due(self, handle.at) then handle.at = self.now + handle.repeat_every end
        index = index + 1
      else
        handle.live = false
        table.remove(self.timers, index)
      end
    else
      index = index + 1
    end
  end
end

--- Advance by real seconds. Returns the number of fixed steps the caller should simulate.
--- Paused: nothing moves and it returns 0. Otherwise `real_dt` is capped at `max_frame`
--- (the excess, scaled, is added to `dropped` and discarded), scaled, and added to the
--- accumulator; each whole step advances `now` and `ticks` and runs due timers. Past 1000
--- steps in one call the leftover accumulator is added to `dropped` and discarded.
--- `dropped` is in program seconds.
function Time:advance(real_dt)
  real_dt = math.max(0, tonumber(real_dt) or 0)
  if self.paused then return 0 end
  if real_dt > self.max_frame then
    self.dropped = self.dropped + (real_dt - self.max_frame) * self.scale
    real_dt = self.max_frame
  end
  real_dt = real_dt * self.scale
  self.accumulator = self.accumulator + real_dt
  local steps = 0
  while self.accumulator >= self.step do
    self.accumulator = self.accumulator - self.step
    move(self, self.step)
    steps = steps + 1
    run_timers(self)
    if steps >= 1000 then
      self.dropped = self.dropped + self.accumulator
      self.accumulator = 0
      break
    end
  end
  return steps
end

--- One explicit step, ignoring scale/pause. Useful for tests and paused inspection.
function Time:step_once(dt)
  dt = math.max(0, tonumber(dt) or self.step)
  move(self, dt)
  run_timers(self)
  return self
end

--- Errors raised by timer callbacks: { { timer, at, error } }, the first 64.
function Time:errors() return self.error_entries end
function Time:clear_errors() self.error_entries = {} return self end

--- Live timers, for a debug readout or a leak test.
function Time:timer_count()
  local count = 0
  for _, handle in ipairs(self.timers) do if handle.live then count = count + 1 end end
  return count
end

--- The clock as data: step, max_frame, scale, now, ticks, accumulator, paused, dropped.
--- Timers are not included.
function Time:to_table()
  return {
    step = self.step, max_frame = self.max_frame, scale = self.scale,
    now = self.now, ticks = self.ticks, accumulator = self.accumulator,
    paused = self.paused, dropped = self.dropped,
  }
end

--- Load a table from `to_table`; a missing number keeps the current step, max_frame,
--- scale, now and ticks, and resets accumulator and dropped to 0. Timers are untouched.
--- Returns false when `data` is not a table, else true.
function Time:from_table(data)
  if type(data) ~= "table" then return false end
  self.step = tonumber(data.step) or self.step
  self.max_frame = tonumber(data.max_frame) or self.max_frame
  self.scale = tonumber(data.scale) or self.scale
  self.now = tonumber(data.now) or self.now
  self.ticks = tonumber(data.ticks) or self.ticks
  self.accumulator = tonumber(data.accumulator) or 0
  self.paused = data.paused == true
  self.dropped = tonumber(data.dropped) or 0
  return true
end

return Time
