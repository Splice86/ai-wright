-- Gestures: fingers in, tap / double tap / long press / pan / pinch / swipe out.
--
-- For the parts of a screen the UI does not own: a map, a node graph, a zoomable canvas.
-- Feed it the touches the UI did not claim, once per frame, then ask for this frame's
-- gestures:
--
--   local Gesture = require("modules.core.gesture")
--   local g = Gesture.new()                                  -- keep it in the view's state
--   for _, e in ipairs(ui:unclaimed_touches()) do g:feed(e, ui.time) end
--   for _, ev in ipairs(g:update(ui.time)) do
--     if ev.type == "pinch" then                             -- two fingers, every frame
--       camera:move(-ev.dx / camera.zoom, -ev.dy / camera.zoom)     -- two-finger pan
--       camera:set_zoom(camera.zoom * ev.scale, ev.x, ev.y)          -- zoom about the fingers
--     elseif ev.type == "pan" then                           -- one finger dragging
--       camera:move(-ev.dx / camera.zoom, -ev.dy / camera.zoom)
--     elseif ev.type == "tap" then select_at(camera:to_world(ev.x, ev.y))
--     elseif ev.type == "long_press" then open_menu_at(ev.x, ev.y) end
--   end
--
-- (`Gesture.drive_camera(camera, events)` is exactly the pan and pinch lines above.)
--
-- Events, all in screen pixels, at most one pan or pinch per `update`:
--   { type = "tap", x, y, count }              a short touch that did not move; count 2 on
--   { type = "double_tap", x, y }              a second tap close in time and place (after
--                                              the tap event of the same touch)
--   { type = "long_press", x, y }              one finger held still `long_press` seconds
--   { type = "pan_start", x, y }   { type = "pan", dx, dy, x, y }
--   { type = "pan_end", x, y, vx, vy }         vx, vy: release velocity, px/s (a fling)
--   { type = "swipe", direction, vx, vy, speed }  a pan released at >= `swipe_speed`;
--                                              direction "left"|"right"|"up"|"down"
--   { type = "pinch_start", x, y }
--   { type = "pinch", scale, x, y, dx, dy, rotation }
--                                              scale: distance now / last frame (multiply
--                                              a zoom by it); x, y: the fingers' centre;
--                                              dx, dy: the centre's move (two-finger pan);
--                                              rotation: the turn since last frame, radians
--                                              (clockwise on screen is positive)
--   { type = "pinch_end", x, y }
--   { type = "cancel" }                        the host cancelled a touch (a finger left the
--                                              window), `g:cancel()`, or one finger more than
--                                              `max_fingers` landed; nothing counts again
--                                              until every finger is up
--
-- Pure: no LÖVE, no Ui. Time is passed in (`ui.time`, which is dt-driven), so a recorded
-- run of touches gives the same gestures every time.

local Gesture = {}
Gesture.__index = Gesture

--- opts: slop (px before a touch is a pan, default 10), tap_time (longest tap, s, 0.35),
--- double_tap (s between taps, 0.3), double_slop (px between taps, 24),
--- long_press (hold time, s, 0.55), swipe_speed (alias fling_speed: the least release
--- speed that is a swipe, px/s, 500), velocity_window (s, 0.1), max_fingers (2: one more
--- finger cancels the gesture until every finger has lifted).
function Gesture.new(opts)
  opts = opts or {}
  return setmetatable({
    max_fingers = opts.max_fingers or 2,
    slop = opts.slop or 10,
    tap_time = opts.tap_time or 0.35,
    double_tap = opts.double_tap or 0.3,
    double_slop = opts.double_slop or 24,
    long_press = opts.long_press or 0.55,
    swipe_speed = opts.swipe_speed or opts.fling_speed or 500,
    velocity_window = opts.velocity_window or 0.1,
    fingers = {},
    order = {},
    out = {},
    now = 0,
    samples = {},
    last_tap = nil,
  }, Gesture)
end

local function emit(self, event)
  self.out[#self.out + 1] = event
end

local function centre(self)
  local x, y, n = 0, 0, #self.order
  for _, id in ipairs(self.order) do
    local f = self.fingers[id]
    x, y = x + f.x, y + f.y
  end
  if n == 0 then return 0, 0 end
  return x / n, y / n
end

local function spread(self)
  local a, b = self.fingers[self.order[1]], self.fingers[self.order[2]]
  if not a or not b then return 0 end
  local dx, dy = b.x - a.x, b.y - a.y
  return math.sqrt(dx * dx + dy * dy)
end

local function angle(self)
  local a, b = self.fingers[self.order[1]], self.fingers[self.order[2]]
  if not a or not b then return 0 end
  return math.atan2(b.y - a.y, b.x - a.x)
end

local function wrap(radians)
  while radians > math.pi do radians = radians - 2 * math.pi end
  while radians < -math.pi do radians = radians + 2 * math.pi end
  return radians
end

local function sample(self, x, y, now)
  local samples = self.samples
  samples[#samples + 1] = { t = now, x = x, y = y }
  while #samples > 2 and samples[1].t < now - self.velocity_window do table.remove(samples, 1) end
end

local function velocity(self)
  local samples = self.samples
  if #samples < 2 then return 0, 0 end
  local first, last = samples[1], samples[#samples]
  local span = last.t - first.t
  if span <= 0 then return 0, 0 end
  return (last.x - first.x) / span, (last.y - first.y) / span
end

--- How many fingers are down.
function Gesture:count()
  return #self.order
end

--- Is a gesture in progress (a pan or a pinch)?
function Gesture:active()
  return self.panning or self.pinching
end

--- Abandon whatever is in progress: a finger left the window, focus was lost, the view went
--- away. Emits "cancel" if a gesture was under way; fingers still down are ignored until
--- they lift.
function Gesture:cancel()
  if self.panning or self.pinching then emit(self, { type = "cancel" }) end
  self.panning, self.pinching = false, false
  self.cancelled = #self.order > 0
end

--- Take one touch event: { type = "touch_down"|"touch_move"|"touch_up"|"touch_cancel",
--- id, x, y }. `now` is the frame time (seconds).
function Gesture:feed(event, now)
  now = now or self.now
  self.now = now
  local kind, id = event.type, event.id or 0
  if self.cancelled then
    -- After a cancel nothing counts until every finger is up.
    if kind == "touch_down" and not self.fingers[id] then
      self.fingers[id] = { x = event.x, y = event.y, sx = event.x, sy = event.y, at = now }
      self.order[#self.order + 1] = id
    elseif kind == "touch_up" or kind == "touch_cancel" then
      self.fingers[id] = nil
      for index, other in ipairs(self.order) do
        if other == id then table.remove(self.order, index) break end
      end
      if #self.order == 0 then self.cancelled = false end
    end
    return
  end
  if kind == "touch_down" then
    if self.fingers[id] then return end
    if #self.order >= self.max_fingers then
      -- One finger too many (a palm, a third finger): this is not a gesture we know.
      self.fingers[id] = { x = event.x, y = event.y, sx = event.x, sy = event.y, at = now }
      self.order[#self.order + 1] = id
      if self.panning or self.pinching then emit(self, { type = "cancel" }) end
      self.panning, self.pinching = false, false
      self.cancelled = true
      return
    end
    self.fingers[id] = { x = event.x, y = event.y, sx = event.x, sy = event.y, at = now }
    self.order[#self.order + 1] = id
    if #self.order == 1 then
      self.moved, self.panning, self.pinching, self.multi, self.long_fired = false, false, false, false, false
      self.samples = {}
    else
      self.multi = true
    end
    self.rebase = true
  elseif kind == "touch_move" then
    local f = self.fingers[id]
    if f then f.x, f.y = event.x, event.y end
  elseif kind == "touch_up" or kind == "touch_cancel" then
    local f = self.fingers[id]
    if not f then return end
    f.x, f.y = event.x or f.x, event.y or f.y
    if kind == "touch_cancel" then
      self:cancel()
      self.fingers[id] = nil
      for index, other in ipairs(self.order) do
        if other == id then table.remove(self.order, index) break end
      end
      if #self.order == 0 then self.cancelled = false end
      return
    end
    local count = #self.order
    if count == 1 then
      local travelled = math.abs(f.x - f.sx) + math.abs(f.y - f.sy)
      if travelled > self.slop then self.moved = true end
      if self.panning then
        -- The lift arrives a frame after the last move; it is not a stop. Only a new
        -- position is a new sample.
        local last = self.samples[#self.samples]
        if not last or last.x ~= f.x or last.y ~= f.y then sample(self, f.x, f.y, now) end
        local vx, vy = velocity(self)
        emit(self, { type = "pan_end", x = f.x, y = f.y, vx = vx, vy = vy })
        local speed = math.sqrt(vx * vx + vy * vy)
        if speed >= self.swipe_speed and not self.multi then
          local direction
          if math.abs(vx) >= math.abs(vy) then direction = vx > 0 and "right" or "left"
          else direction = vy > 0 and "down" or "up" end
          emit(self, { type = "swipe", direction = direction, vx = vx, vy = vy, speed = speed })
        end
      elseif not self.moved and not self.multi and not self.long_fired
        and now - f.at <= self.tap_time then
        local last = self.last_tap
        local tap_count = 1
        if last and now - last.at <= self.double_tap
          and math.abs(last.x - f.sx) <= self.double_slop and math.abs(last.y - f.sy) <= self.double_slop then
          tap_count = last.count + 1
        end
        emit(self, { type = "tap", x = f.sx, y = f.sy, count = tap_count })
        if tap_count == 2 then emit(self, { type = "double_tap", x = f.sx, y = f.sy }) end
        self.last_tap = { at = now, x = f.sx, y = f.sy, count = tap_count }
      end
    elseif count == 2 and self.pinching then
      local cx, cy = centre(self)
      emit(self, { type = "pinch_end", x = cx, y = cy })
      self.pinching = false
      -- The finger left behind carries on as a pan, from where it is now.
      self.panning = true
      self.moved = true
    end
    self.fingers[id] = nil
    for index, other in ipairs(self.order) do
      if other == id then table.remove(self.order, index) break end
    end
    self.rebase = true
    self.samples = {}
  end
end

--- This frame's gestures (and clear them). Call once per frame, after feeding.
function Gesture:update(now)
  now = now or self.now
  self.now = now
  local n = #self.order
  if n > 0 and not self.cancelled then
    local cx, cy = centre(self)
    local d = spread(self)
    local a = angle(self)
    if self.rebase then
      self.rebase = false
      self.prev_x, self.prev_y, self.prev_d, self.prev_a = cx, cy, d, a
      if n == 1 and not self.panning then
        local f = self.fingers[self.order[1]]
        self.prev_x, self.prev_y = f.sx, f.sy
      end
    end
    if n == 1 then
      local f = self.fingers[self.order[1]]
      if not self.moved and math.abs(f.x - f.sx) + math.abs(f.y - f.sy) > self.slop then
        self.moved = true
      end
      if self.moved and not self.panning and not self.long_fired then
        self.panning = true
        emit(self, { type = "pan_start", x = f.sx, y = f.sy })
      end
      if self.panning then
        local dx, dy = cx - self.prev_x, cy - self.prev_y
        if dx ~= 0 or dy ~= 0 then emit(self, { type = "pan", dx = dx, dy = dy, x = cx, y = cy }) end
        sample(self, cx, cy, now)
      elseif not self.long_fired and not self.multi and now - f.at >= self.long_press then
        self.long_fired = true
        emit(self, { type = "long_press", x = f.sx, y = f.sy })
      end
    else
      if not self.pinching then
        self.pinching = true
        if self.panning then
          self.panning = false
          emit(self, { type = "pan_end", x = cx, y = cy, vx = 0, vy = 0 })
        end
        emit(self, { type = "pinch_start", x = cx, y = cy })
        self.prev_x, self.prev_y, self.prev_d, self.prev_a = cx, cy, d, a
      end
      local scale = (self.prev_d and self.prev_d > 0 and d > 0) and d / self.prev_d or 1
      local dx, dy = cx - self.prev_x, cy - self.prev_y
      local rotation = wrap(a - (self.prev_a or a))
      if scale ~= 1 or dx ~= 0 or dy ~= 0 or rotation ~= 0 then
        emit(self, { type = "pinch", scale = scale, x = cx, y = cy, dx = dx, dy = dy, rotation = rotation })
      end
    end
    self.prev_x, self.prev_y, self.prev_d, self.prev_a = cx, cy, d, a
  else
    if self.panning then self.panning = false end
  end
  local out = self.out
  self.out = {}
  return out
end

--- Apply a frame's pan and pinch events to a `modules.core.camera` (or anything with
--- `zoom`, `move(dx, dy)` in world units and `set_zoom(z, screen_x, screen_y)`): a finger
--- drags the world under it, two fingers pan and zoom about their centre. Returns true if
--- the camera moved. `screen_x/y` must be in the camera's own screen space: subtract the
--- view's top-left first if it is not drawn at (0, 0).
function Gesture.drive_camera(camera, events, origin_x, origin_y)
  local moved = false
  origin_x, origin_y = origin_x or 0, origin_y or 0
  for _, ev in ipairs(events) do
    if ev.type == "pan" or ev.type == "pinch" then
      camera:move(-ev.dx / camera.zoom, -ev.dy / camera.zoom)
      moved = true
    end
    if ev.type == "pinch" and ev.scale ~= 1 then
      camera:set_zoom(camera.zoom * ev.scale, ev.x - origin_x, ev.y - origin_y)
    end
  end
  return moved
end

return Gesture
