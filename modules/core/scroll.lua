-- Scrolling: a position, a target, and a thumb you can drag.
--
-- The state is per-widget and lives in `ui:state(id).scroll`, so a list keeps its place
-- across frames without the program remembering anything. Scrolling is smooth because the target
-- is the truth and the offset chases it with a time constant; `dt` is the only clock.
--
-- Delta convention: a positive `dy` (wheel up) scrolls toward the top. Every backend adapts
-- its own sign to this once, in its event adapter.

local rect = require("modules.core.rect")

local Scroll = {}
Scroll.__index = Scroll

local SMOOTH = 22

function Scroll.new()
  return setmetatable({ offset = 0, target = 0, max = 0 }, Scroll)
end

function Scroll:clamp(content, view)
  self.max = math.max(0, (content or 0) - (view or 0))
  self.target = math.max(0, math.min(self.target or 0, self.max))
  self.offset = math.max(0, math.min(self.offset or 0, self.max))
  return self
end

function Scroll:update(dt)
  local delta = self.target - self.offset
  if math.abs(delta) < 0.5 then
    self.offset = self.target
    return self
  end
  self.offset = self.offset + delta * (1 - math.exp(-SMOOTH * (dt or 0)))
  return self
end

function Scroll:wheel(dy, step)
  self.target = self.target - (dy or 0) * (step or 48)
  return self
end

function Scroll:to(value)
  self.target = value or 0
  return self
end

function Scroll:scroll_by(pixels)
  self.target = self.target + (pixels or 0)
  return self
end

--- Scroll the least amount that puts [top, top + height] fully inside the viewport.
function Scroll:into_view(top, height, view)
  local low = top
  local high = top + height
  if low < self.target then
    self.target = low
  elseif high > self.target + view then
    self.target = high - view
  end
  return self
end

-- -- kinetic scrolling ---------------------------------------------------
--
-- A finger that lets go while moving keeps the view moving, slowing down. It is a velocity
-- and an exponential decay, both functions of `dt` only, so a replay lands on the same pixel.

local FLING_DECAY = 3.2     -- per second: v *= exp(-FLING_DECAY * dt)
local FLING_MIN = 40        -- px/s: slower than this is a stop, and too slow to start one

--- Start coasting at `velocity` pixels per second (positive moves toward the end).
function Scroll:fling(velocity)
  if math.abs(velocity or 0) < FLING_MIN then
    self.velocity = nil
  else
    self.velocity = velocity
  end
  return self
end

function Scroll:stop()
  self.velocity = nil
  return self
end

function Scroll:coasting()
  return self.velocity ~= nil
end

--- Advance a fling by `dt`. Stops at either end and once it is slow. Returns true while moving.
function Scroll:coast(dt)
  if not self.velocity then return false end
  dt = dt or 0
  self.target = self.target + self.velocity * dt
  local max = self.max or 0
  if self.target <= 0 or self.target >= max then
    self.target = math.max(0, math.min(self.target, max))
    self.velocity = nil
  else
    self.velocity = self.velocity * math.exp(-FLING_DECAY * dt)
    if math.abs(self.velocity) < FLING_MIN then self.velocity = nil end
  end
  self.offset = self.target
  return self.velocity ~= nil
end

--- Follow a finger's pan for one frame (`pan` pixels moved by the finger this frame, so the
--- view moves the other way) and keep a smoothed velocity for the fling at release.
function Scroll:track(pan, dt)
  self.velocity = nil
  self.target = self.target - pan
  self.offset = self.target
  if dt and dt > 0 then
    local v = -pan / dt
    self.track_v = (self.track_v or 0) * 0.35 + v * 0.65
  end
  return self
end

--- The finger lifted: coast at the tracked velocity.
function Scroll:release()
  local v = self.track_v or 0
  self.track_v = 0
  return self:fling(v)
end

--- The thumb's geometry inside a track of `track` pixels.
function Scroll:thumb(track, view, content)
  if content <= view or content <= 0 then return nil end
  local ratio = view / content
  local length = math.max(24, math.floor(track * ratio))
  local travel = track - length
  local at = self.max > 0 and (self.offset / self.max) * travel or 0
  return at, length
end

-- -- the widget ----------------------------------------------------------

local scroll = { Scroll = Scroll }

function scroll.new()
  return Scroll.new()
end

--- The scroll state for an id, created on first use.
function scroll.of(ui, id)
  local state = ui:state(id)
  if not state.scroll then state.scroll = Scroll.new() end
  return state.scroll
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

--- A viewport: clips, scrolls, draws a bar, and returns the content rect.
---   id, rect, content_height, focusable (default false), step
--- Content is drawn by the caller at `content.y - state.offset`; the clip is already on.
function scroll.area(ui, o)
  local t = ui.theme
  local state = scroll.of(ui, o.id)
  local view = o.rect.h
  local content = o.content_height or 0
  local step = o.step or 48

  state:update(ui.dt)
  state:clamp(content, view)

  -- The offset chases the target smoothly. While it is still catching up the view is
  -- animating, and an animation is a reason to wake: an idle window that freezes the chase
  -- mid-flight makes the list lurch the next time something (a mouse move) wakes it.
  if math.abs(state.target - state.offset) >= 0.5 then
    ui:request_frame(1 / 60)
  end

  if ui:touch_zone() == o.id then
    -- A finger on the view: it follows the finger, and a coast in progress stops.
    -- The view scrolls vertically, so only vertical travel moves it; sideways travel is ignored.
    local _, pan_y = ui:touch_pan()
    -- A lift that arrives a frame after the last move is not a stop: it keeps the velocity.
    if pan_y ~= 0 or ui:touch_lifted() ~= o.id then state:track(pan_y, ui.dt) end
    if ui:touch_lifted() == o.id then
      state:clamp(content, view)
      state:release()
    end
  elseif state.velocity then
    state:clamp(content, view)
    if state:coast(ui.dt) then ui:request_frame(1 / 60) end
  end

  local dx, dy = ui:wheel_delta(o.id)
  if dy ~= 0 then
    ui:state(o.id).scrolled = true
    state:stop()
    state:wheel(dy, step)
  end
  -- `dx` (a sideways wheel or touchpad swipe) is not this view's axis: a vertical view ignores it.

  if o.focusable ~= false and ui:has_keyboard(o.id) then
    local page = math.max(1, math.floor(view / (o.row or 24)) - 1)
    local moved = false
    if ui:take_key("up") then state:scroll_by(-step) moved = true end
    if ui:take_key("down") then state:scroll_by(step) moved = true end
    if ui:take_key("pageup") then state:scroll_by(-step * page) moved = true end
    if ui:take_key("pagedown") then state:scroll_by(step * page) moved = true end
    if ui:take_key("home") then state:to(0) moved = true end
    if ui:take_key("end") then state:to(state.max) moved = true end
    if moved then ui:state(o.id).scrolled = true end
  end

  -- Holding a payload near an edge scrolls the viewport. Without this a drag cannot reach a
  -- row that is one page away, which is the difference between a demo and a file manager.
  if ui:is_dragging_payload() then
    local px, py = ui:pointer_at()
    local edge = o.auto_scroll_edge or 28
    local speed = o.auto_scroll_speed or 420
    if px >= o.rect.x and px <= o.rect.x + o.rect.w
      and py >= o.rect.y and py <= o.rect.y + o.rect.h then
      if py < o.rect.y + edge then
        state.target = state.target - speed * ui.dt * (1 - (py - o.rect.y) / edge)
      elseif py > o.rect.y + o.rect.h - edge then
        state.target = state.target + speed * ui.dt
          * (1 - (o.rect.y + o.rect.h - py) / edge)
      end
    end
  end

  -- An on-screen keyboard came up over the focused field inside this view: scroll the least
  -- that puts the field above it. Once per (field, keyboard), so the person can scroll away.
  local cover = ui.keyboard_cover and ui:keyboard_cover()
  local focused = cover and ui.focus ~= nil and ui:find_zone(ui.focus)
  if focused and focused.rect.y >= o.rect.y and focused.rect.y < o.rect.y + o.rect.h
    and focused.rect.x >= o.rect.x and focused.rect.x < o.rect.x + o.rect.w then
    local key = tostring(ui.focus) .. "@" .. cover.y
    if state.keyboard_key ~= key then
      state.keyboard_key = key
      local visible_bottom = math.min(o.rect.y + o.rect.h, cover.y) - t.space.sm
      local bottom = focused.rect.y + focused.rect.h
      if bottom > visible_bottom then state:scroll_by(bottom - visible_bottom) end
    end
  elseif not cover then
    state.keyboard_key = nil
  end

  state:clamp(content, view)

  local bare = rect.new(o.rect.x, o.rect.y, o.rect.w, o.rect.h)
  local has_bar = content > view
  if has_bar then bare.w = bare.w - 9 end

  -- Clip to the whole viewport, not `bare`: the scrollbar lives in the 9px `bare.w` excludes,
  -- and clipping to `bare.w` would draw the track and thumb outside the clip (invisible).
  ui.backend.push_clip(bare.x, bare.y, o.rect.w, bare.h)
  local content_rect = rect.new(bare.x, bare.y - state.offset, bare.w, content)

  if has_bar then
    local track = rect.new(o.rect.x + o.rect.w - 8, o.rect.y, 8, o.rect.h)
    ui.backend.set_color(t.alpha(t.color.line, 0.55))
    ui.backend.rect("fill", track.x + 3, track.y, 2, track.h, 1)
    local at, length = state:thumb(track.h, view, content)
    if at then
      local thumb = rect.new(track.x + 1, track.y + at, 6, length)
      local id = tostring(o.id) .. ":thumb"
      local hot = ui:is_hovered(id)
      local active = ui:is_active(id)
      ui.backend.set_color(active and t.color.accent or (hot and t.color.mute or t.color.line_strong))
      ui.backend.rect("fill", thumb.x, thumb.y, thumb.w, thumb.h, 3)
      ui:zone({ id = id, rect = track, draggable = true, role = "scrollbar" })
      if ui:is_pressed(id) then
        state.grab = select(2, ui:pointer_at()) - thumb.y
      end
      if ui:is_active(id) and state.grab then
        local py = select(2, ui:pointer_at())
        local travel = math.max(1, track.h - length)
        local ratio = clamp((py - state.grab - track.y) / travel, 0, 1)
        state.target = ratio * state.max
        state.offset = state.target
      end
    end
  end

  if o.zone ~= false then
    ui:zone({ id = o.id, rect = bare, scrollable = true,
      focusable = o.focusable == true, role = o.role or "scrollarea",
      label = o.label or "scroll area" })
  end

  return content_rect, state
end

--- A popup whose content is taller than its rect (a long menu, a dropdown): registers a
--- `pannable` zone over `rect` -- call it before the rows' own zones, so they stay on top --
--- and returns the offset moved by a finger drag (with momentum) and the wheel, clamped to
--- [0, content - rect.h]. A tap on a row is still a tap.
---   id, rect, content (height), offset (last frame's), step (wheel pixels, default 48)
function scroll.pan_zone(ui, o)
  ui:zone({ id = o.id, rect = o.rect, pannable = true, scrollable = true })
  local _, dy = ui:pan(o.id, { mouse = o.mouse })
  local _, wheel = ui:wheel_delta(o.id)
  local offset = (o.offset or 0) - dy - wheel * (o.step or 48)
  return clamp(offset, 0, math.max(0, (o.content or 0) - o.rect.h))
end

function scroll.end_area(ui)
  ui.backend.pop_clip()
end

return scroll
