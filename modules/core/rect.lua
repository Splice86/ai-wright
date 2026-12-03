-- Rects: the only geometry the library has.
--
-- A widget takes a rect and returns one. There is no constraint solver, no flexbox, no
-- relayout pass: a layout is arithmetic you can read. Everything here is pure -- a function
-- returns a new table and mutates nothing, so a rect can be handed to two callers safely.

local rect = {}

local floor = math.floor

function rect.new(x, y, w, h)
  return { x = x or 0, y = y or 0, w = w or 0, h = h or 0 }
end

function rect.copy(r)
  return { x = r.x, y = r.y, w = r.w, h = r.h }
end

--- Right and bottom edges. `x + w` is exclusive; a 1px hairline at x..x+1 has r = x + 1.
function rect.right(r) return r.x + r.w end
function rect.bottom(r) return r.y + r.h end
function rect.center(r) return r.x + r.w / 2, r.y + r.h / 2 end

function rect.contains(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

function rect.overlaps(a, b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

--- The intersection, or nil. A widget that computes an empty clip should stop drawing, not
--- draw a zero-size scissor and hope the backend is forgiving.
function rect.intersect(a, b)
  local x = math.max(a.x, b.x)
  local y = math.max(a.y, b.y)
  local right = math.min(a.x + a.w, b.x + b.w)
  local bottom = math.min(a.y + a.h, b.y + b.h)
  if right <= x or bottom <= y then return nil end
  return { x = x, y = y, w = right - x, h = bottom - y }
end

function rect.union(a, b)
  local x = math.min(a.x, b.x)
  local y = math.min(a.y, b.y)
  return { x = x, y = y,
    w = math.max(a.x + a.w, b.x + b.w) - x,
    h = math.max(a.y + a.h, b.y + b.h) - y }
end

--- Inset by up to four edges. `rect.inset(r, 8)` is the common case; a panel with a
--- different title height passes `(r, l, t, r, b)`.
function rect.inset(r, l, t, rr, b)
  l = l or 0
  t = t or l
  rr = rr or l
  b = b or t
  return { x = r.x + l, y = r.y + t, w = r.w - l - rr, h = r.h - t - b }
end

function rect.outset(r, n)
  n = n or 0
  return { x = r.x - n, y = r.y - n, w = r.w + n * 2, h = r.h + n * 2 }
end

function rect.offset(r, dx, dy)
  return { x = r.x + (dx or 0), y = r.y + (dy or 0), w = r.w, h = r.h }
end

--- Move a rect to a new origin, keeping its size.
function rect.at(r, x, y)
  return { x = x, y = y, w = r.w, h = r.h }
end

function rect.resize(r, w, h)
  return { x = r.x, y = r.y, w = w or r.w, h = h or r.h }
end

--- Clamp to a minimum size, anchored at the top-left.
function rect.min(r, w, h)
  return { x = r.x, y = r.y, w = math.max(r.w, w or 0), h = math.max(r.h, h or 0) }
end

--- Integer-snap. Only the origin is snapped: snapping a size too makes adjacent blocks
--- overlap by a pixel on some scales, which is the classic "seam" bug.
function rect.snap(r)
  return { x = floor(r.x), y = floor(r.y), w = r.w, h = r.h }
end

function rect.round(r)
  return { x = floor(r.x + 0.5), y = floor(r.y + 0.5),
    w = floor(r.w + 0.5), h = floor(r.h + 0.5) }
end

--- A horizontal split. `size` is a fraction (0..1) of the width, or a pixel count when > 1.
--- Returns left, right, and the gutter between them (nil when `gap` is 0).
function rect.split_x(r, size, gap)
  gap = gap or 0
  local usable = r.w - gap
  local w = size <= 1 and floor(usable * size) or size
  w = math.max(0, math.min(w, usable))
  local left = { x = r.x, y = r.y, w = w, h = r.h }
  local right = { x = r.x + w + gap, y = r.y, w = usable - w, h = r.h }
  local gutter = gap > 0 and { x = r.x + w, y = r.y, w = gap, h = r.h } or nil
  return left, right, gutter
end

function rect.split_y(r, size, gap)
  gap = gap or 0
  local usable = r.h - gap
  local h = size <= 1 and floor(usable * size) or size
  h = math.max(0, math.min(h, usable))
  local top = { x = r.x, y = r.y, w = r.w, h = h }
  local bottom = { x = r.x, y = r.y + h + gap, w = r.w, h = usable - h }
  local gutter = gap > 0 and { x = r.x, y = r.y + h, w = r.w, h = gap } or nil
  return top, bottom, gutter
end

--- Fixed-height rows from the top, each followed by `gap`. Returns a list.
function rect.rows(r, count, height, gap)
  gap = gap or 0
  local out = {}
  local y = r.y
  for index = 1, count do
    out[index] = { x = r.x, y = y, w = r.w, h = height }
    y = y + height + gap
  end
  return out
end

--- Columns, by fraction or by pixel width, with a gap between them. The remainder is
--- absorbed by the last column so the block never leaves a 1px seam.
function rect.cols(r, specs, gap)
  gap = gap or 0
  local out = {}
  local usable = r.w - gap * (#specs - 1)
  local fixed = 0
  local flex = 0
  for _, spec in ipairs(specs) do
    if spec <= 1 then flex = flex + spec else fixed = fixed + spec end
  end
  local free = math.max(0, usable - fixed)
  local x = r.x
  for index, spec in ipairs(specs) do
    local w = spec <= 1 and floor(free * spec) or spec
    if index == #specs then w = math.max(0, r.x + r.w - x) end
    out[index] = { x = x, y = r.y, w = w, h = r.h }
    x = x + w + gap
  end
  return out
end

--- Place a w x h box inside r. `ax`/`ay` are 0 (start), 0.5 (centre), 1 (end).
function rect.align(r, w, h, ax, ay)
  ax = ax or 0.5
  ay = ay or 0.5
  return {
    x = r.x + (r.w - w) * ax,
    y = r.y + (r.h - h) * ay,
    w = w,
    h = h,
  }
end

--: Named anchors as `rect.align` fractions: {ax, ay}.
rect.anchors = {
  top_left = { 0, 0 }, top = { 0.5, 0 }, top_right = { 1, 0 },
  left = { 0, 0.5 }, center = { 0.5, 0.5 }, right = { 1, 0.5 },
  bottom_left = { 0, 1 }, bottom = { 0.5, 1 }, bottom_right = { 1, 1 },
}

--- Place a w x h box at a named anchor of r ("top_left" .. "bottom_right", see
--- `rect.anchors`), `mx`/`my` pixels in from the edges it touches (`my` defaults to `mx`; a
--- centred axis ignores its margin). Safe-area insets are `rect.inset(r, ...)` first. The
--- origin is floored to a whole pixel so a centred HUD panel never lands on a half pixel.
function rect.anchor(r, w, h, where, mx, my)
  local a = rect.anchors[where or "center"]
  assert(a, "rect.anchor: unknown anchor " .. tostring(where))
  mx = mx or 0
  my = my or mx
  local x, iw = r.x + mx, r.w - mx * 2
  local y, ih = r.y + my, r.h - my * 2
  if a[1] == 0.5 then x, iw = r.x, r.w end
  if a[2] == 0.5 then y, ih = r.y, r.h end
  return { x = floor(x + (iw - w) * a[1]), y = floor(y + (ih - h) * a[2]), w = w, h = h }
end

--- Lay boxes one after another from an edge of r, `gap` apart, and return their rects.
--- `sizes` is a list of {w, h} (or {w=, h=}); `direction` is "down" (from the top edge),
--- "up" (from the bottom), "right" (from the left) or "left" (from the right). The first
--- size is nearest that edge. `align` (0..1, default 0) places each box across the other
--- axis: 1 on a "down" stack lines boxes up on r's right edge. Nothing is clipped: a stack
--- longer than r runs past it.
function rect.stack(r, sizes, direction, gap, align)
  direction = direction or "down"
  gap = gap or 0
  align = align or 0
  local out = {}
  local cursor = 0
  for index, size in ipairs(sizes) do
    local w = size.w or size[1] or 0
    local h = size.h or size[2] or 0
    local x, y
    if direction == "down" or direction == "up" then
      x = r.x + (r.w - w) * align
      y = direction == "down" and r.y + cursor or r.y + r.h - cursor - h
      cursor = cursor + h + gap
    elseif direction == "right" or direction == "left" then
      y = r.y + (r.h - h) * align
      x = direction == "right" and r.x + cursor or r.x + r.w - cursor - w
      cursor = cursor + w + gap
    else
      error("rect.stack: unknown direction " .. tostring(direction))
    end
    out[index] = { x = floor(x), y = floor(y), w = w, h = h }
  end
  return out
end

--- Shift a rect so its bottom-right never passes the container's. Used by menus that would
--- otherwise open off-screen.
function rect.clamp_inside(r, bounds)
  local x = math.max(bounds.x, math.min(r.x, bounds.x + bounds.w - r.w))
  local y = math.max(bounds.y, math.min(r.y, bounds.y + bounds.h - r.h))
  return { x = x, y = y, w = r.w, h = r.h }
end

--- A hit area of at least `size` either way, centred on `r`: a small glyph (a close cross, a
--- twisty, a one-letter link) stays drawn as it is and is pressed on a target a finger can find.
--- With `bounds` (the row or tab it belongs to) the area is shifted, then cut, to stay inside
--- them, so it never reaches a neighbour's.
function rect.grow_to(r, size, bounds)
  local w, h = math.max(r.w, size), math.max(r.h, size)
  local out = { x = floor(r.x - (w - r.w) / 2), y = floor(r.y - (h - r.h) / 2), w = w, h = h }
  if bounds then
    out = rect.intersect(rect.clamp_inside(out, bounds), bounds) or rect.copy(r)
  end
  return out
end

function rect.empty(r)
  return r.w <= 0 or r.h <= 0
end

return rect
