-- A 2D camera as pure arithmetic: where the view is, and how world and screen map.
--
--   local Camera = require("modules.core.camera")
--   local cam = Camera.new({ width = 960, height = 600, bounds = { x = 0, y = 0, w = 4096, h = 4096 } })
--   cam:follow(player.x, player.y, dt, { damping = 8, deadzone_w = 80, deadzone_h = 50 })
--   cam:update(dt)                                    -- advances the shake
--   local wx, wy = cam:to_world(mouse_x, mouse_y)     -- a click becomes a world position
--   local sx, sy = cam:to_screen(unit.x, unit.y)
--   local vx, vy, vw, vh = cam:visible()              -- cull with this; query `spatial` with it
--
-- The camera never draws. The presentation layer either converts points with `to_screen`,
-- or asks for the transform and hands it to LÖVE, which then does the work on the GPU:
--
--   local tx, ty, scale = cam:transform()
--   love.graphics.push(); love.graphics.translate(tx, ty); love.graphics.scale(scale)
--   -- draw the world in world coordinates
--   love.graphics.pop()
--
-- Inside a Ui frame on a batching backend, draw the world in `ui:raw(function() ... end)`
-- (or call `backend.flush()` first), so it does not slide under widgets drawn before it.
--
-- Boundaries: pure Lua, no love.*, no input. The camera is presentation state: the
-- simulation never reads it, so the same world plays the same with any camera or none.
-- `x, y` is the world point at the centre of the view. There is no rotation.
local Camera = {}
Camera.__index = Camera

--- opts.x, opts.y, opts.zoom, opts.width, opts.height (the viewport, in screen units),
--- opts.bounds = { x, y, w, h } (world rect the view must stay inside),
--- opts.min_zoom, opts.max_zoom
function Camera.new(opts)
  opts = opts or {}
  local self = setmetatable({
    x = opts.x or 0, y = opts.y or 0, zoom = opts.zoom or 1,
    width = opts.width or 960, height = opts.height or 600,
    bounds = opts.bounds, min_zoom = opts.min_zoom or 0.1, max_zoom = opts.max_zoom or 10,
    shake_x = 0, shake_y = 0, shake_amount = 0, shake_left = 0, shake_total = 0, shake_time = 0,
  }, Camera)
  self:clamp()
  return self
end

--- Keep the view inside the bounds. A world smaller than the view is centred.
function Camera:clamp()
  local b = self.bounds
  if not b then return self end
  local half_w, half_h = self.width / self.zoom / 2, self.height / self.zoom / 2
  if b.w <= half_w * 2 then self.x = b.x + b.w / 2
  else self.x = math.max(b.x + half_w, math.min(self.x, b.x + b.w - half_w)) end
  if b.h <= half_h * 2 then self.y = b.y + b.h / 2
  else self.y = math.max(b.y + half_h, math.min(self.y, b.y + b.h - half_h)) end
  return self
end

--- The size of the area of screen it draws into, in pixels.
function Camera:set_viewport(width, height)
  self.width, self.height = width, height
  return self:clamp()
end

--- Keep the view inside a rectangle of the world. With no arguments, there is no limit.
function Camera:set_bounds(x, y, w, h)
  self.bounds = x and { x = x, y = y, w = w, h = h } or nil
  return self:clamp()
end

--- Put a world position at the middle of the view (within the bounds, if any).
function Camera:look_at(x, y)
  self.x, self.y = x, y
  return self:clamp()
end

--- Shift the view by an offset in world units.
function Camera:move(dx, dy)
  self.x, self.y = self.x + dx, self.y + dy
  return self:clamp()
end

--- Set the zoom. With a screen point, that point stays over the same world position
--- (zoom towards the mouse).
function Camera:set_zoom(zoom, screen_x, screen_y)
  zoom = math.max(self.min_zoom, math.min(zoom, self.max_zoom))
  if screen_x then
    local wx, wy = self:to_world(screen_x, screen_y)
    self.zoom = zoom
    local nx, ny = self:to_world(screen_x, screen_y)
    self.x, self.y = self.x + (wx - nx), self.y + (wy - ny)
  else
    self.zoom = zoom
  end
  return self:clamp()
end

--- Move towards a target. opts.damping: how fast the gap closes per second (default 8;
--- 0 or nil dt snaps). opts.deadzone_w/h: a box around the centre, in screen units, the
--- target may roam without moving the camera.
function Camera:follow(tx, ty, dt, opts)
  opts = opts or {}
  local goal_x, goal_y = tx, ty
  local dead_w = (opts.deadzone_w or 0) / self.zoom / 2
  local dead_h = (opts.deadzone_h or 0) / self.zoom / 2
  if dead_w > 0 then goal_x = self.x + math.max(0, math.abs(tx - self.x) - dead_w) * (tx < self.x and -1 or 1) end
  if dead_h > 0 then goal_y = self.y + math.max(0, math.abs(ty - self.y) - dead_h) * (ty < self.y and -1 or 1) end
  local damping = opts.damping or 8
  if not dt or dt <= 0 or damping <= 0 then
    self.x, self.y = goal_x, goal_y
  else
    local keep = math.exp(-damping * dt)      -- the same motion at any frame rate
    self.x = goal_x + (self.x - goal_x) * keep
    self.y = goal_y + (self.y - goal_y) * keep
  end
  return self:clamp()
end

--- Shake by up to `amount` screen units, fading out over `seconds`.
function Camera:shake(amount, seconds)
  self.shake_amount = math.max(self.shake_amount * (self.shake_total > 0 and self.shake_left / self.shake_total or 0), amount)
  self.shake_left = seconds or 0.3
  self.shake_total = self.shake_left
  return self
end

--- Advance time-based effects. The shake is a fixed function of time, so it replays.
function Camera:update(dt)
  if self.shake_left > 0 then
    self.shake_left = math.max(0, self.shake_left - dt)
    self.shake_time = self.shake_time + dt
    local strength = self.shake_amount * (self.shake_left / self.shake_total)
    self.shake_x = strength * math.sin(self.shake_time * 71.3)
    self.shake_y = strength * math.sin(self.shake_time * 53.9 + 1.7)
    if self.shake_left == 0 then self.shake_x, self.shake_y, self.shake_amount = 0, 0, 0 end
  end
  return self
end

--- The translation and scale that draw the world: tx, ty, scale. Translate, then scale.
function Camera:transform()
  return self.width / 2 - self.x * self.zoom + self.shake_x, self.height / 2 - self.y * self.zoom + self.shake_y, self.zoom
end

function Camera:to_screen(wx, wy)
  local tx, ty, scale = self:transform()
  return wx * scale + tx, wy * scale + ty
end

--- A screen point as a world position. The shake is left out, so a click does not jitter.
function Camera:to_world(sx, sy)
  return (sx - self.width / 2) / self.zoom + self.x, (sy - self.height / 2) / self.zoom + self.y
end

--- The world rectangle on screen: x, y, w, h. `margin` (world units) grows it, for
--- culling things that are only partly visible.
function Camera:visible(margin)
  margin = margin or 0
  local w, h = self.width / self.zoom, self.height / self.zoom
  return self.x - w / 2 - margin, self.y - h / 2 - margin, w + margin * 2, h + margin * 2
end

--- Plain data, for a save or a reload.
function Camera:to_table()
  return { x = self.x, y = self.y, zoom = self.zoom, width = self.width, height = self.height, bounds = self.bounds }
end

--- Take the values `to_table` gave. Returns true, or false and why not.
function Camera:from_table(data)
  if type(data) ~= "table" then return false, "not a camera table" end
  self.x, self.y = tonumber(data.x) or self.x, tonumber(data.y) or self.y
  self.zoom = tonumber(data.zoom) or self.zoom
  self.width, self.height = tonumber(data.width) or self.width, tonumber(data.height) or self.height
  self.bounds = data.bounds or self.bounds
  self:clamp()
  return true
end

return Camera
