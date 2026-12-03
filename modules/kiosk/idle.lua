-- modules/kiosk/idle.lua -- when an unattended panel dims, when it blanks, and which input wakes it.
--
-- A pure state machine. Time is passed in (`now`, seconds on any monotonic clock; `clock`, seconds since
-- local midnight, for the schedule), so the same inputs give the same states in a test or a replay.
--
--   local idle = Idle.new({ dim_after = 120, blank_after = 600 })
--   local state, changed = idle:update(now, clock)          -- "awake" | "dim" | "blank"
--   if idle:input("press", "mouse", now, clock) then program_gets_it() end
--   overlay alpha: idle:overlay()                            -- 0 awake, dim_alpha dimmed, 1 blank
--
-- The rule the panel lives by: **the input that wakes the screen does nothing else.** A finger that lands on
-- a dark panel must not also press the button under it. So, from a dimmed or blank screen:
--   * the waking event is swallowed, and so is the rest of that finger, button or key (its moves, its
--     release, the text a waking key types), until it lifts;
--   * presses that begin within `wake_guard` seconds of the wake are swallowed the same way. Many Linux touch
--     panels report themselves as a mouse, and LÖVE turns one touch into a touch *and* an emulated mouse
--     press; a wake by the move that precedes the press must not let the press through.
--
-- The schedule is data: a list of `{ from = "22:00", to = "07:00", dim_after = 30, blank_after = 300,
-- dimmed = true }`. Inside a window (it may wrap midnight) its fields override the defaults; `dimmed = true`
-- draws the awake screen at the dim level too (a panel that is dim all night but still works). The first
-- entry that contains `clock` wins.
local Idle = {}
Idle.__index = Idle

Idle.DEFAULTS = {
  dim_after = 120,      -- seconds without input before dimming (false: never dim)
  blank_after = 600,    -- seconds without input before blanking (false: never blank)
  dim_alpha = 0.65,     -- the dim overlay's opacity (black)
  wake_guard = 0.4,     -- seconds after a wake during which new presses are swallowed too
}

--- "HH:MM" or "HH:MM:SS" -> seconds since midnight. Raises on anything else: a schedule is data, and a typo in
--- it should fail when it is loaded, not at ten at night.
function Idle.parse_time(text)
  if type(text) == "number" then return text end
  local h, m, s = tostring(text):match("^(%d%d?):(%d%d):?(%d?%d?)$")
  h, m, s = tonumber(h), tonumber(m), tonumber(s) or 0
  assert(h and m and h < 24 and m < 60 and s < 60, "kiosk.idle: a time is \"HH:MM\", not " .. tostring(text))
  return h * 3600 + m * 60 + s
end

--- `os.date("*t")` (or any table with hour, min, sec) -> seconds since midnight. For the adapter.
function Idle.clock_of(t)
  return (t.hour or 0) * 3600 + (t.min or 0) * 60 + (t.sec or 0)
end

local function contains(window, clock)
  if window.from <= window.to then return clock >= window.from and clock < window.to end
  return clock >= window.from or clock < window.to          -- wraps midnight
end

--- opts: dim_after, blank_after, dim_alpha, wake_guard (see DEFAULTS), schedule (above), now (start time).
function Idle.new(opts)
  opts = opts or {}
  local self = setmetatable({}, Idle)
  for key, value in pairs(Idle.DEFAULTS) do
    if opts[key] ~= nil then self[key] = opts[key] else self[key] = value end
  end
  self.schedule = {}
  for index, entry in ipairs(opts.schedule or {}) do
    assert(entry.from and entry.to, "kiosk.idle: schedule entry " .. index .. " needs from and to")
    self.schedule[index] = { from = Idle.parse_time(entry.from), to = Idle.parse_time(entry.to),
      dim_after = entry.dim_after, blank_after = entry.blank_after, dimmed = entry.dimmed == true }
  end
  if self.dim_after and self.blank_after then
    assert(self.blank_after >= self.dim_after, "kiosk.idle: blank_after must not be before dim_after")
  end
  self.last = opts.now or 0
  self.current = "awake"
  self.guard_until = -math.huge
  self.held = {}               -- pointer/key -> true: swallowed from its press to its release
  return self
end

--- The settings in force at `clock` (the schedule entry over the defaults).
function Idle:rules(clock)
  local rules = { dim_after = self.dim_after, blank_after = self.blank_after, dimmed = false }
  if clock == nil then return rules end
  for _, entry in ipairs(self.schedule) do
    if contains(entry, clock) then
      if entry.dim_after ~= nil then rules.dim_after = entry.dim_after end
      if entry.blank_after ~= nil then rules.blank_after = entry.blank_after end
      rules.dimmed = entry.dimmed
      return rules, entry
    end
  end
  return rules
end

--- The state that `now` calls for, from the time since the last input.
function Idle:target(now, clock)
  local rules = self:rules(clock)
  local quiet = now - self.last
  if rules.blank_after and quiet >= rules.blank_after then return "blank" end
  if rules.dim_after and quiet >= rules.dim_after then return "dim" end
  return "awake"
end

--- Advance to `now`. Returns the state and whether it changed.
function Idle:update(now, clock)
  self.clock = clock
  local target = self:target(now, clock)
  local changed = target ~= self.current
  self.current = target
  return target, changed
end

function Idle:state() return self.current end

--- Seconds until the next transition, or nil when nothing is due (for an on-demand loop's wake-up).
function Idle:next_change(now, clock)
  local rules = self:rules(clock)
  local quiet = now - self.last
  local best = nil
  for _, limit in ipairs({ rules.dim_after or false, rules.blank_after or false }) do
    if limit and quiet < limit and (best == nil or limit - quiet < best) then best = limit - quiet end
  end
  return best
end

--- The black overlay's opacity: 0 awake, `dim_alpha` dim (or awake in a `dimmed` window), 1 blank.
function Idle:overlay()
  if self.current == "blank" then return 1 end
  if self.current == "dim" or self:rules(self.clock).dimmed then return self.dim_alpha end
  return 0
end

--- Any input, from a person or an agent, that should keep the screen awake without being a press.
function Idle:activity(now)
  self.last = now
  self.current = "awake"
end

--- One input event. `kind`: "press", "move", "release" (pointers and keys alike), "wheel", "text".
--- `source`: what pressed: "mouse", a touch id, "key:a". Returns true when the program should get the event,
--- false when it is swallowed (it woke the screen, or belongs to a press that did).
function Idle:input(kind, source, now, clock)
  if clock ~= nil then self.clock = clock end
  local was = self.current
  self.last = now
  self.current = "awake"
  if was ~= "awake" then
    self.guard_until = now + (self.wake_guard or 0)
    if kind == "press" and source ~= nil then self.held[source] = true end
    return false
  end
  if kind == "press" then
    if now < self.guard_until then
      if source ~= nil then self.held[source] = true end
      return false
    end
    return true
  end
  if kind == "release" then
    if source ~= nil and self.held[source] then
      self.held[source] = nil
      return false
    end
    return true
  end
  if kind == "move" then return not (source ~= nil and self.held[source]) end
  if kind == "text" then
    -- A waking key's character arrives between its press and its release.
    for held in pairs(self.held) do
      if type(held) == "string" and held:sub(1, 4) == "key:" then return false end
    end
    return true
  end
  return true
end

--- True while some press that woke the screen has not lifted.
function Idle:swallowing()
  return next(self.held) ~= nil
end

--- Plain data, for `program_state` and the log.
function Idle:snapshot(now)
  return { state = self.current, quiet = now and (now - self.last) or nil, overlay = self:overlay(),
    swallowing = self:swallowing() }
end

return Idle
