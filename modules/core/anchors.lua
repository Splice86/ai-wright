-- anchors: where screen-space UI goes for points in the world. It never draws.
--
-- A name over a unit, a health bar, an objective marker: each belongs to a point in the
-- world but is drawn at a constant pixel size on the screen. Each frame the program hands over
-- the items and a view; it gets back one placement per item, as plain data:
--
--   local Anchors = require("modules.core.anchors")
--   local anchors = Anchors.new()
--   local placed = anchors:place(items, {
--     camera = camera,                 -- anything with to_screen: camera.lua or camera3d.lua
--     screen = { x = 0, y = 0, w = 1280, h = 720 },   -- what is on screen
--     safe = { x = 8, y = 8, w = 1264, h = 600 },     -- where edge indicators may go
--     obstructions = { minimap_rect, orders_rect },    -- HUD panels: a point under one is "covered"
--   })
--   for _, p in ipairs(placed) do ... p.x, p.y, p.bx, p.by, p.w, p.h, p.edge, p.angle ... end
--
-- An item is { id =, x =, y =, z = (world point) | sx =, sy = (already on screen),
-- w =, h = (its box in pixels), priority = (higher keeps its place), ox =, oy = (the box's
-- top-left relative to the point; default centred), edge_w =, edge_h = (the box when shown
-- as an edge indicator; default w, h) }. An item may also give `behind = true` with sx, sy
-- when it was projected by the program and lies behind the eye: sx, sy then only say which way.
--
-- A placement is { id, item, state, edge, x, y, bx, by, w, h, row, side, dx, dy, angle,
-- crowded }:
--   state    "onscreen" | "offscreen" | "behind" | "covered"
--   edge     false on screen; true for the other three, which are shown on the safe rect's border
--   x, y     on screen: the projected point. As an edge indicator: the point on the border
--            of the safe rect toward the target (where an arrow's tip goes)
--   bx, by   the top-left of the item's box, after decluttering; w, h its size. On screen the
--            box is kept inside the safe rect: near its border the box moves, not the point
--   row      on screen: the row the box moved to (0 as given, 1 a line down, -1 a line up, ...)
--   side     edge only: "top" | "bottom" | "left" | "right"
--   dx, dy   edge only: the unit direction from the safe rect's centre toward the target;
--            angle is atan2(dy, dx) in radians (0 is right, pi/2 is down)
--   crowded  true when no free place was found; the box is where it would have gone
--
-- Decluttering: items are placed in order of priority (higher first), then id, then input
-- order, so the same input always gives the same answer. A box on screen is first moved
-- inside the safe rect, then tries its row, a line down, a line up, two down, two up (`rows`,
-- default 2) for the first that stays inside the safe rect and overlaps nothing placed and no
-- obstruction. An edge indicator's box sits flush inside the safe rect
-- on its side, and slides along that edge past whatever it overlaps, forward then back.
--
-- The returned list and its tables belong to `anchors` and are reused by the next `place`:
-- read them this frame, do not keep them.

local Anchors = {}
Anchors.__index = Anchors

local abs, min, max, sqrt = math.abs, math.min, math.max, math.sqrt
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

function Anchors.new()
  return setmetatable({ placements = {}, boxes = {}, count = 0 }, Anchors)
end

--- A camera3d point as sx, sy, behind. In front: the pixel, as `to_screen`. Behind the eye:
--- a point whose direction from the viewport's centre is the way to turn toward it, and
--- true. Straight behind gives the centre itself (an indicator then points down).
function Anchors.project3d(camera, x, y, z)
  local sx, sy = camera:to_screen(x, y, z)
  if sx then return sx, sy, false end
  local m = camera:view_projection()
  local cx = m[1] * x + m[5] * y + m[9] * z + m[13]
  local cy = m[2] * x + m[6] * y + m[10] * z + m[14]
  local cw = abs(m[4] * x + m[8] * y + m[12] * z + m[16])
  if cw < 1e-6 then cw = 1e-6 end
  local w, h = camera.width, camera.height
  return (camera.viewport_x or 0) + w / 2 + cx / cw * w / 2, (camera.viewport_y or 0) + h / 2 - cy / cw * h / 2, true
end

local function project(view, item)
  if item.sx then return item.sx, item.sy, item.behind == true end
  if view.project then
    local sx, sy, behind = view.project(item)
    return sx, sy, behind == true or sx == nil
  end
  local camera = view.camera
  if camera.view_projection then return Anchors.project3d(camera, item.x, item.y, item.z or 0) end
  local sx, sy = camera:to_screen(item.x, item.y, item.z)
  return sx, sy, sx == nil
end

local function inside(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function type_rank(v) return type(v) == "number" and 0 or 1 end

local function before(a, b)
  if a.priority ~= b.priority then return a.priority > b.priority end
  local ia, ib = a.id, b.id
  if ia ~= ib and ia ~= nil and ib ~= nil then
    local ra, rb = type_rank(ia), type_rank(ib)
    if ra ~= rb then return ra < rb end
    if ra == 0 then return ia < ib end
    local sa, sb = tostring(ia), tostring(ib)
    if sa ~= sb then return sa < sb end
  end
  return a.index < b.index
end

-- The first rect the box overlaps, with `gap` kept between them: an obstruction (each
-- { x, y, w, h }) or one of the first n boxes placed this frame.
local function hits(obstructions, boxes, n, x, y, w, h, gap)
  for i = 1, #obstructions do
    local b = obstructions[i]
    if x < b.x + b.w + gap and b.x < x + w + gap and y < b.y + b.h + gap and b.y < y + h + gap then return b end
  end
  for i = 1, n do
    local b = boxes[i]
    if x < b.x + b.w + gap and b.x < x + w + gap and y < b.y + b.h + gap and b.y < y + h + gap then return b end
  end
  return nil
end

-- Slide a box along an edge from `u` (its start on that axis) past every blocker it meets.
-- Returns the new start and whether the box stayed within lo..hi.
local function slide(obstructions, boxes, n, horizontal, u, v, len, thick, gap, dir, lo, hi)
  for _ = 1, n + #obstructions + 1 do
    local x, y, w, h
    if horizontal then x, y, w, h = u, v, len, thick else x, y, w, h = v, u, thick, len end
    local b = hits(obstructions, boxes, n, x, y, w, h, gap)
    if not b then return u, u >= lo and u + len <= hi end
    local b_lo, b_len = horizontal and b.x or b.y, horizontal and b.w or b.h
    if dir > 0 then u = b_lo + b_len + gap else u = b_lo - gap - len end
  end
  return u, false
end

-- Where the ray from the safe rect's centre along (dx, dy) leaves it: x, y, side.
local function border(safe, dx, dy)
  local cx, cy = safe.x + safe.w / 2, safe.y + safe.h / 2
  local tx = dx > 0 and (safe.w / 2) / dx or dx < 0 and (-safe.w / 2) / dx or math.huge
  local ty = dy > 0 and (safe.h / 2) / dy or dy < 0 and (-safe.h / 2) / dy or math.huge
  if ty <= tx then return cx + dx * ty, cy + dy * ty, dy > 0 and "bottom" or "top" end
  return cx + dx * tx, cy + dy * tx, dx > 0 and "right" or "left"
end

--- One placement per item, in placement order (highest priority first). `view` has a
--- `camera` (with `to_screen`) or a `project(item) -> sx, sy, behind` function (either can
--- be left out when every item gives sx, sy), a `screen` rect and/or a `safe` rect (each
--- defaults to the other), optional `obstructions` (a list of rects), `gap` (pixels kept
--- between boxes, default 2) and `rows` (how many lines up and down a label may move,
--- default 2).
function Anchors:place(items, view)
  local screen = view.screen or view.safe
  local safe = view.safe or screen
  local obstructions = view.obstructions or {}
  local gap = view.gap or 2
  local rows = view.rows or 2
  local placements, boxes = self.placements, self.boxes
  local n = #items

  for i = 1, n do
    local item = items[i]
    local p = placements[i]
    if not p then p = {}; placements[i] = p end
    p.item, p.id, p.index, p.priority = item, item.id, i, item.priority or 0
  end
  for i = n + 1, self.count do placements[i] = nil end
  self.count = n
  table.sort(placements, before)

  -- The obstructions block labels as well as hiding points; `boxes` are this frame's placed boxes.
  local nb = 0

  local scx, scy = safe.x + safe.w / 2, safe.y + safe.h / 2
  for i = 1, n do
    local p = placements[i]
    local item = p.item
    local sx, sy, behind = project(view, item)
    local state
    if behind then state = "behind"
    elseif not inside(screen, sx, sy) then state = "offscreen"
    else
      state = "onscreen"
      for k = 1, #obstructions do
        if inside(obstructions[k], sx, sy) then state = "covered"; break end
      end
    end
    p.state, p.crowded = state, false

    if state == "onscreen" then
      local w, h = item.w or 0, item.h or 0
      -- The box stays inside the safe rect (the point does not move); a row that would leave it
      -- is not a free place.
      local bx = max(safe.x, min(safe.x + safe.w - w, sx + (item.ox or -w / 2)))
      local by = max(safe.y, min(safe.y + safe.h - h, sy + (item.oy or -h / 2)))
      local row = 0
      if hits(obstructions, boxes, nb, bx, by, w, h, gap) then
        p.crowded = true
        for k = 1, rows * 2 do
          local r = (k % 2 == 1) and (k + 1) / 2 or -k / 2
          local ry = by + r * (h + gap)
          if ry >= safe.y and ry + h <= safe.y + safe.h
            and not hits(obstructions, boxes, nb, bx, ry, w, h, gap) then
            row, p.crowded = r, false
            break
          end
        end
      end
      p.edge, p.x, p.y, p.w, p.h = false, sx, sy, w, h
      p.bx, p.by, p.row = bx, by + row * (h + gap), row
      p.side, p.dx, p.dy, p.angle = nil, nil, nil, nil
    else
      local dx, dy = 0, 1
      if sx then dx, dy = sx - scx, sy - scy end
      local length = sqrt(dx * dx + dy * dy)
      if length < 1e-9 then dx, dy = 0, 1 else dx, dy = dx / length, dy / length end
      local ex, ey, side = border(safe, dx, dy)
      local w, h = item.edge_w or item.w or 0, item.edge_h or item.h or 0
      local horizontal = side == "top" or side == "bottom"
      local len, thick, along, lo, hi, v
      if horizontal then
        len, thick, along, lo, hi = w, h, ex, safe.x, safe.x + safe.w
        v = side == "top" and safe.y or safe.y + safe.h - h
      else
        len, thick, along, lo, hi = h, w, ey, safe.y, safe.y + safe.h
        v = side == "left" and safe.x or safe.x + safe.w - w
      end
      local start = max(lo, min(hi - len, along - len / 2))
      local u, ok = slide(obstructions, boxes, nb, horizontal, start, v, len, thick, gap, 1, lo, hi)
      if not ok then
        u, ok = slide(obstructions, boxes, nb, horizontal, start, v, len, thick, gap, -1, lo, hi)
        if not ok then u, p.crowded = start, true end
      end
      along = max(lo, min(hi, along + (u - start)))
      if horizontal then ex, p.bx, p.by = along, u, v else ey, p.bx, p.by = along, v, u end
      p.edge, p.x, p.y, p.w, p.h, p.row = true, ex, ey, w, h, 0
      p.side, p.dx, p.dy, p.angle = side, dx, dy, atan2(dy, dx)
    end

    -- A crowded box is not a blocker: the next item should not move for one that did not fit.
    if not p.crowded then
      nb = nb + 1
      local b = boxes[nb]
      if not b then b = {}; boxes[nb] = b end
      b.x, b.y, b.w, b.h = p.bx, p.by, p.w, p.h
    end
  end
  return placements
end

return Anchors
