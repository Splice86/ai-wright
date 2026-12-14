-- fx.shape: read the shape in an image (its alpha) as data an effect can use. Guide: docs/FX.md.
--
--   local Shape = require("modules.fx.shape")
--   local points = Shape.points(data, rng, { count = 400 })    -- { {x, y}, ... } scattered over the shape
--   local grid   = Shape.grid(data, 96, 48)                    -- grid[row * cols + col + 1] = 0..1 coverage
--   local lines  = Shape.outline(data, { detail = 110 })       -- { {x1, y1, x2, y2, ...}, ... } along the edges
--   local sx, sy = Shape.place(x, y, cx, cy, height, rot, yaw) -- a shape point on screen
--
-- `data` is a love ImageData or anything with getDimensions() and getPixel(x, y) -> r, g, b, a: a logo, an icon,
-- rendered text, a silhouette. Points and outlines are in units of the image's height, centred on the image: y runs
-- -0.5..0.5 and x -aspect/2..aspect/2, so they scale by the height you want on screen.
--
-- These read pixels one by one: call them once when the image changes, not every frame.
-- Boundaries: pure Lua; all chance comes from the rng passed in.
local Shape = {}

local floor, max, min, cos, sin = math.floor, math.max, math.min, math.cos, math.sin

local function alpha(data, x, y)
  local _, _, _, a = data:getPixel(x, y)
  return a
end

--- Up to opts.count points where alpha > opts.threshold (0.5). Nil for an empty shape.
function Shape.points(data, rng, opts)
  opts = opts or {}
  local count, threshold = opts.count or 400, opts.threshold or 0.5
  local w, h = data:getDimensions()
  local points, tries = {}, 0
  while #points < count and tries < count * 90 do
    tries = tries + 1
    local px, py = floor(rng:range(0, w - 1)), floor(rng:range(0, h - 1))
    if alpha(data, px, py) > threshold then
      points[#points + 1] = { (px / w - 0.5) * w / h, py / h - 0.5 }
    end
  end
  return #points > 0 and points or nil
end

--- Coverage of the shape in a cols x rows grid, box-averaged, row-major from 1.
function Shape.grid(data, cols, rows)
  local w, h = data:getDimensions()
  local grid = {}
  for gy = 0, rows - 1 do
    local y0 = floor(gy * h / rows)
    local y1 = max(floor((gy + 1) * h / rows) - 1, y0)
    for gx = 0, cols - 1 do
      local x0 = floor(gx * w / cols)
      local x1 = max(floor((gx + 1) * w / cols) - 1, x0)
      local sum, n = 0, 0
      for y = y0, y1, 2 do
        for x = x0, x1, 2 do
          sum, n = sum + alpha(data, min(x, w - 1), min(y, h - 1)), n + 1
        end
      end
      grid[gy * cols + gx + 1] = sum / n
    end
  end
  return grid
end

--- The edges as polylines. opts.detail is about how many samples along the longer side.
function Shape.outline(data, opts)
  local detail = opts and opts.detail or 110
  local w, h = data:getDimensions()
  local step = max(1, floor(max(w, h) / detail))
  local gw, gh = floor(w / step), floor(h / step)
  local function solid(gx, gy)
    if gx < 0 or gy < 0 or gx >= gw or gy >= gh then return false end
    return alpha(data, min(w - 1, gx * step + floor(step / 2)), min(h - 1, gy * step + floor(step / 2))) > 0.5
  end
  local edge = {}
  for gy = 0, gh - 1 do
    for gx = 0, gw - 1 do
      if solid(gx, gy) and not (solid(gx - 1, gy) and solid(gx + 1, gy) and solid(gx, gy - 1) and solid(gx, gy + 1)) then
        edge[#edge + 1] = { gx, gy }
      end
    end
  end
  -- chain each edge sample to its nearest unused neighbour; a long jump starts a new line
  local lines, line, used, at = {}, nil, {}, 1
  for _ = 1, #edge do
    used[at] = true
    local p = edge[at]
    if not line then line = {}; lines[#lines + 1] = line end
    line[#line + 1] = (p[1] / gw - 0.5) * w / h
    line[#line + 1] = p[2] / gh - 0.5
    local best, nearest = nil, 1e9
    for j = 1, #edge do
      if not used[j] then
        local dx, dy = edge[j][1] - p[1], edge[j][2] - p[2]
        local d = dx * dx + dy * dy
        if d < nearest then nearest, best = d, j end
      end
    end
    if not best then break end
    if nearest > 8 then line = nil end
    at = best
  end
  for i = #lines, 1, -1 do
    if #lines[i] < 6 then table.remove(lines, i) end
  end
  return lines
end

--- A shape point (x, y) on screen: scaled to `height`, narrowed by the yaw swing (-1..1), turned `rot` radians,
--- centred on cx, cy. The same transform fx.post's lens applies.
function Shape.place(x, y, cx, cy, height, rot, yaw)
  local sx, sy = x * height * max(0.15, cos((yaw or 0) * 1.2)), y * height
  local c, s = cos(rot or 0), sin(rot or 0)
  return cx + sx * c - sy * s, cy + sx * s + sy * c
end

return Shape
