-- modules/kiosk/cursor.lua -- whether the mouse cursor should show on a touch panel.
--
-- Pure: the adapter tells it what happened and applies the answer with `love.mouse.setVisible`.
--
--   local cursor = Cursor.new({ mode = "auto" })
--   local visible, changed = cursor:touch()            -- a finger: hide it
--   local visible, changed = cursor:mouse(dx, dy)      -- a real mouse moved (not a touch LÖVE emulated)
--
-- Modes: "auto" starts hidden (a panel is assumed touch-only until a mouse proves otherwise), hides on a touch
-- and shows again once a real mouse has travelled `show_after` pixels since the last touch -- so the one
-- synthetic move SDL sends when the window opens under the pointer does not bring it back. "hide" and "show"
-- never change.
local Cursor = {}
Cursor.__index = Cursor

--- opts: mode ("auto" | "hide" | "show"), show_after (px of real mouse travel, default 8),
--- start ("hidden" | "shown", auto only; default "hidden").
function Cursor.new(opts)
  opts = opts or {}
  local mode = opts.mode or "auto"
  assert(mode == "auto" or mode == "hide" or mode == "show", "kiosk.cursor: mode is auto, hide or show")
  local self = setmetatable({ mode = mode, show_after = opts.show_after or 8, travel = 0 }, Cursor)
  if mode == "show" then self.shown = true
  elseif mode == "hide" then self.shown = false
  else self.shown = opts.start == "shown" end
  return self
end

function Cursor:visible() return self.shown end

local function set(self, shown)
  if self.mode ~= "auto" or shown == self.shown then return self.shown, false end
  self.shown = shown
  return shown, true
end

--- A finger touched the screen (a touch event, or a mouse event LÖVE marked `istouch`).
function Cursor:touch()
  self.travel = 0
  return set(self, false)
end

--- A real mouse moved by `dx, dy`. Returns visible, changed.
function Cursor:mouse(dx, dy)
  if self.shown then return self.shown, false end
  self.travel = self.travel + math.abs(dx or 0) + math.abs(dy or 0)
  if self.travel < self.show_after then return self.shown, false end
  return set(self, true)
end

--- A real mouse button: a person with a mouse, whatever it travelled.
function Cursor:click()
  return set(self, true)
end

return Cursor
