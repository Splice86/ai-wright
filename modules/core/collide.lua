-- Collision tests for boxes, circles and segments, and a move that slides along walls.
--
-- Boxes are axis-aligned and written x, y, w, h (top-left corner and size). Everything is
-- numbers in and numbers out, so nothing here allocates except `move`'s list of hits.
--
--   local collide = require("modules.core.collide")
--   if collide.overlap(ax, ay, aw, ah, bx, by, bw, bh) then ... end
--   local dx, dy = collide.push_out(ax, ay, aw, ah, bx, by, bw, bh)   -- shortest way apart
--   local t, nx, ny = collide.ray(x1, y1, x2, y2, bx, by, bw, bh)     -- where a shot lands
--
--   -- Move a body by (dx, dy) through solid boxes; it stops at walls and slides along them.
--   local x, y, hits = collide.move(body.x, body.y, body.w, body.h, vx * dt, vy * dt, solids)
--   for _, hit in ipairs(hits) do if hit.ny == -1 then on_ground = true end end
--
-- This is the arcade model: boxes, no rotation, no stacking physics, and it is exact and
-- repeatable. When a program needs rotation, joints, friction or piles of bodies, use LÖVE's
-- built-in `love.physics` (Box2D) behind an adapter instead of growing this module; it is
-- compiled, tested and already there. Do not mix the two for the same bodies.
--
-- Boundaries: pure functions, no love.*, no state. It knows shapes, not entities: get the
-- candidate boxes from the world (`modules.core.spatial` narrows them down) and pass them in.
local collide = {}

local min, max, abs, huge = math.min, math.max, math.abs, math.huge

--- Do two boxes overlap? Boxes that only touch along an edge do not.
function collide.overlap(ax, ay, aw, ah, bx, by, bw, bh)
  return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
end

--- Is the point (px, py) in the box? The right and bottom edges count as outside.
function collide.contains(x, y, w, h, px, py)
  return px >= x and py >= y and px < x + w and py < y + h
end

--- The shortest move that takes box A out of box B: dx, dy. nil when they do not overlap.
function collide.push_out(ax, ay, aw, ah, bx, by, bw, bh)
  if not collide.overlap(ax, ay, aw, ah, bx, by, bw, bh) then return nil end
  local left, right = (ax + aw) - bx, (bx + bw) - ax
  local up, down = (ay + ah) - by, (by + bh) - ay
  local dx = left < right and -left or right
  local dy = up < down and -up or down
  if abs(dx) < abs(dy) then return dx, 0 end
  return 0, dy
end

--- Do two circles overlap? Touching does not count.
function collide.circles(x1, y1, r1, x2, y2, r2)
  local r = r1 + r2
  return (x2 - x1) ^ 2 + (y2 - y1) ^ 2 < r * r
end

--- Does a circle overlap a box?
function collide.circle_box(cx, cy, r, x, y, w, h)
  local nx, ny = max(x, min(cx, x + w)), max(y, min(cy, y + h))
  return (cx - nx) ^ 2 + (cy - ny) ^ 2 < r * r
end

--- Where the segment (x1, y1)-(x2, y2) first enters a box. Returns t (0 at the start, 1
--- at the end) and the normal of the face it hit, or nil when it misses. A segment that
--- starts inside the box returns 0, 0, 0.
function collide.ray(x1, y1, x2, y2, x, y, w, h)
  local dx, dy = x2 - x1, y2 - y1
  local t_enter, t_exit = 0, 1
  local nx, ny = 0, 0
  if dx == 0 then
    if x1 <= x or x1 >= x + w then return nil end
  else
    local t1, t2 = (x - x1) / dx, (x + w - x1) / dx
    local face = -1
    if t1 > t2 then t1, t2, face = t2, t1, 1 end
    if t1 >= t_enter then t_enter, nx, ny = t1, face, 0 end   -- >=: touching at the start is an entry
    if t2 < t_exit then t_exit = t2 end
    if t_enter >= t_exit then return nil end
  end
  if dy == 0 then
    if y1 <= y or y1 >= y + h then return nil end
  else
    local t1, t2 = (y - y1) / dy, (y + h - y1) / dy
    local face = -1
    if t1 > t2 then t1, t2, face = t2, t1, 1 end
    if t1 >= t_enter then t_enter, nx, ny = t1, 0, face end
    if t2 < t_exit then t_exit = t2 end
    if t_enter >= t_exit then return nil end
  end
  return t_enter, nx, ny
end

--- Sweep box A along (dx, dy) against a still box B. Returns t in [0, 1) (the fraction of
--- the move A completes before touching) and the normal of the face it hit, or nil when
--- the whole move is clear. Boxes already overlapping return nil: separate them with
--- `push_out` first.
function collide.sweep(ax, ay, aw, ah, dx, dy, bx, by, bw, bh)
  if dx == 0 and dy == 0 then return nil end
  if collide.overlap(ax, ay, aw, ah, bx, by, bw, bh) then return nil end
  -- Shrink A to a point and grow B by A's size: the box sweep becomes a ray test.
  local t, nx, ny = collide.ray(ax, ay, ax + dx, ay + dy, bx - aw, by - ah, bw + aw, bh + ah)
  if not t or t >= 1 then return nil end
  -- Sliding along a face it already touches is not a hit.
  if nx ~= 0 and dx * nx >= 0 then return nil end
  if ny ~= 0 and dy * ny >= 0 then return nil end
  if nx == 0 and ny == 0 then return nil end
  return t, nx, ny
end

--- Move a box by (dx, dy) through `solids`, stopping at what it hits and sliding along it.
--- `solids` is a list of boxes `{ x, y, w, h }` (other fields are yours: an id, a kind).
--- Returns the new x, y and the hits in order: { { solid, index, nx, ny } }. A normal of
--- (0, -1) means the box landed on top of something; (1, 0) means it hit a wall on its left.
--- opts.slide = false stops at the first hit instead of sliding.
--- opts.ignore(solid) -> true skips a box (a one-way platform from below, the mover itself).
function collide.move(x, y, w, h, dx, dy, solids, opts)
  local hits = {}
  local slide = not (opts and opts.slide == false)
  local ignore = opts and opts.ignore
  for _ = 1, 4 do                                  -- a corner needs two slides; four is plenty
    if dx == 0 and dy == 0 then break end
    local first_t, first_nx, first_ny, first_index = huge, 0, 0, nil
    for index = 1, #solids do
      local solid = solids[index]
      if not (ignore and ignore(solid)) then
        local t, nx, ny = collide.sweep(x, y, w, h, dx, dy, solid.x, solid.y, solid.w, solid.h)
        if t and t < first_t then first_t, first_nx, first_ny, first_index = t, nx, ny, index end
      end
    end
    if not first_index then
      x, y = x + dx, y + dy
      break
    end
    x, y = x + dx * first_t, y + dy * first_t
    hits[#hits + 1] = { solid = solids[first_index], index = first_index, nx = first_nx, ny = first_ny }
    if not slide then break end
    -- Keep what is left of the move, minus the part that pushes into the surface.
    local rest = 1 - first_t
    dx, dy = dx * rest, dy * rest
    if first_nx ~= 0 then dx = 0 else dy = 0 end
  end
  return x, y, hits
end

return collide
