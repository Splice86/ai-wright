-- modules/kiosk/admin.lua -- the way out of a locked kiosk: a tap gesture in a corner, then a PIN.
--
-- Pure; time is passed in.
--
--   local admin = Admin.new({ corner = "top_right", taps = 5, within = 3, pin = "2468" })
--   admin:tap(x, y, width, height, now)     -- every press; returns "pin" when the gesture completes
--   admin:submit("2468", now)               -- -> true: unlocked; false, why
--   admin:may_quit()                        -- the quit filter asks this
--
-- States: "locked" (the normal state), "pin" (the gesture was made; the PIN is being typed), "unlocked" (the
-- PIN was right: the kiosk may exit). `pin = false` makes the gesture alone unlock, for a panel behind a locked
-- door. After `attempts` wrong PINs the PIN is refused for `lockout` seconds; a PIN entry left alone for
-- `pin_timeout` seconds closes.
local Admin = {}
Admin.__index = Admin

Admin.CORNERS = { top_left = true, top_right = true, bottom_left = true, bottom_right = true }

Admin.DEFAULTS = { corner = "top_left", size = 96, taps = 5, within = 3, attempts = 3, lockout = 60, pin_timeout = 30 }

--- opts: corner, size (px of the square), taps, within (seconds for all of them), pin (a string of digits, or
--- false), attempts, lockout, pin_timeout (see DEFAULTS).
function Admin.new(opts)
  opts = opts or {}
  local self = setmetatable({}, Admin)
  for key, value in pairs(Admin.DEFAULTS) do
    if opts[key] ~= nil then self[key] = opts[key] else self[key] = value end
  end
  assert(Admin.CORNERS[self.corner], "kiosk.admin: corner is top_left, top_right, bottom_left or bottom_right")
  if opts.pin == nil then error("kiosk.admin: give a pin (a string of digits), or pin = false", 2) end
  assert(opts.pin == false or (type(opts.pin) == "string" and #opts.pin > 0), "kiosk.admin: pin is a string or false")
  self.pin = opts.pin
  self.current = "locked"
  self.times = {}
  self.failures = 0
  self.locked_until = -math.huge
  self.opened_at = nil
  self.message = nil
  return self
end

function Admin:state() return self.current end

--- Is (x, y) in the corner square of a `width` x `height` screen?
function Admin:in_corner(x, y, width, height)
  local s = self.size
  local left = self.corner == "top_left" or self.corner == "bottom_left"
  local top = self.corner == "top_left" or self.corner == "top_right"
  local in_x = left and x < s or (not left and x >= width - s)
  local in_y = top and y < s or (not top and y >= height - s)
  return in_x and in_y
end

--- A press at (x, y). Returns "pin" or "unlocked" on the tap that completes the gesture, else nil.
function Admin:tap(x, y, width, height, now)
  if self.current ~= "locked" then return nil end
  if not self:in_corner(x, y, width, height) then
    self.times = {}
    return nil
  end
  local times = self.times
  times[#times + 1] = now
  while #times > 0 and now - times[1] > self.within do table.remove(times, 1) end
  if #times < self.taps then return nil end
  self.times = {}
  if self.pin == false then
    self.current = "unlocked"
  else
    self.current = "pin"
    self.opened_at = now
    self.message = nil
  end
  return self.current
end

--- Seconds the PIN is still refused for, or 0.
function Admin:lockout_left(now)
  return math.max(0, self.locked_until - now)
end

--- The typed PIN. Returns true (unlocked), or false and why ("locked out", "wrong pin", "not asked").
function Admin:submit(pin, now)
  if self.current ~= "pin" then return false, "not asked" end
  self.opened_at = now
  if self:lockout_left(now) > 0 then
    self.message = string.format("Too many wrong PINs. Try again in %d s.", math.ceil(self:lockout_left(now)))
    return false, "locked out"
  end
  if pin == self.pin then
    self.current = "unlocked"
    self.failures = 0
    self.message = nil
    return true
  end
  self.failures = self.failures + 1
  if self.failures >= self.attempts then
    self.failures = 0
    self.locked_until = now + self.lockout
    self.message = string.format("Too many wrong PINs. Try again in %d s.", self.lockout)
    return false, "locked out"
  end
  self.message = "Wrong PIN."
  return false, "wrong pin"
end

--- Close the PIN entry without unlocking.
function Admin:cancel()
  if self.current == "pin" then self.current = "locked" end
  self.message = nil
end

--- Lock again (after an unlock that did not exit, or by the program).
function Admin:lock()
  self.current = "locked"
  self.times = {}
end

--- Close a PIN entry nobody is typing in. Returns true when it closed.
function Admin:update(now)
  if self.current == "pin" and self.opened_at and now - self.opened_at >= self.pin_timeout then
    self:cancel()
    return true
  end
  return false
end

--- Something was typed into the PIN entry: it is not abandoned.
function Admin:touched(now)
  if self.current == "pin" then self.opened_at = now end
end

function Admin:may_quit() return self.current == "unlocked" end

return Admin
