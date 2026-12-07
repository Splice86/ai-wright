-- Marquee: a press, a drag and a release turned into a selection rectangle.
--
-- It is the rubber band an RTS, an editor canvas or a file view draws to select many things at
-- once, minus the drawing and minus the things: this module only knows points. It tells a
-- click from a drag by a threshold, and hands back a normalised rect (x, y, w, h with w, h >= 0)
-- while dragging and on release. What is inside the rect is the caller's question.
--
--   local box = Marquee.new({ threshold = 8 })            -- left button by default
--   for _, event in ipairs(ui:unclaimed_pointer()) do      -- presses the UI did not take
--     local done = box:feed(event)
--     if done and done.kind == "click" then select_at(done.x, done.y) end
--     if done and done.kind == "box" then select_in(done.rect, done.mods) end
--   end
--   box:move(ui:pointer_at())                              -- every frame while held
--   local r = box:rect()                                   -- nil until it is a drag
--
-- Pure: no LÖVE, no Ui. `feed` takes ai-wright's normalised pointer events, so it works on the
-- UI's unclaimed events, a replay or a test alike. It can also be driven by press/move/release.

local Marquee = {}
Marquee.__index = Marquee

--- The rect between two corners, whichever way it was dragged: { x, y, w, h }, the same
--- shape as `modules.core.rect`.
function Marquee.normalise(x1, y1, x2, y2)
  return { x = math.min(x1, x2), y = math.min(y1, y2), w = math.abs(x2 - x1), h = math.abs(y2 - y1) }
end

--- opts: threshold (pixels on either axis before a press is a drag, default 8),
---       button (which button draws the box, default 1).
function Marquee.new(opts)
  opts = opts or {}
  return setmetatable({
    threshold = opts.threshold or 8,
    button = opts.button or 1,
    start = nil,      -- { x, y, mods } while held
    x = 0, y = 0,     -- the pointer while held
    is_drag = false,  -- latched: once past the threshold, it stays a box
  }, Marquee)
end

function Marquee:press(x, y, mods)
  self.start = { x = x, y = y, mods = mods }
  self.x, self.y = x, y
  self.is_drag = false
end

--- Follow the pointer. Ignored while nothing is held.
function Marquee:move(x, y)
  if not self.start or x == nil or y == nil then return end
  self.x, self.y = x, y
  if not self.is_drag and (math.abs(x - self.start.x) > self.threshold
    or math.abs(y - self.start.y) > self.threshold) then
    self.is_drag = true
  end
end

--- End the gesture. Returns { kind = "click", x, y, mods } or { kind = "box", rect, mods },
--- or nil when nothing was held. `mods` are the press's (shift-to-add is decided on press).
function Marquee:release(x, y)
  if not self.start then return nil end
  self:move(x or self.x, y or self.y)
  local start = self.start
  self.start = nil
  local was_drag = self.is_drag
  self.is_drag = false
  if was_drag then
    return { kind = "box", rect = Marquee.normalise(start.x, start.y, self.x, self.y),
      mods = start.mods }
  end
  return { kind = "click", x = start.x, y = start.y, mods = start.mods }
end

function Marquee:cancel()
  self.start = nil
  self.is_drag = false
end

--- Is a press held?
function Marquee:active()
  return self.start ~= nil
end

--- Has the held press become a drag?
function Marquee:dragging()
  return self.start ~= nil and self.is_drag
end

--- The normalised rect while dragging, or nil (no press, or still within the threshold).
function Marquee:rect()
  if not self:dragging() then return nil end
  return Marquee.normalise(self.start.x, self.start.y, self.x, self.y)
end

--- Take one normalised pointer event. Returns the release result (see `release`) or nil.
--- Other buttons are ignored; "pointer_cancel" abandons the box.
function Marquee:feed(event)
  local kind = event.type
  if kind == "pointer_move" then
    self:move(event.x, event.y)
    return nil
  end
  if (event.button or 1) ~= self.button then return nil end
  if kind == "pointer_down" then
    self:press(event.x, event.y, event.mods)
  elseif kind == "pointer_up" then
    return self:release(event.x, event.y)
  elseif kind == "pointer_cancel" then
    self:cancel()
  end
  return nil
end

return Marquee
