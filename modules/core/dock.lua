-- Dock: a resizable split tree -- the layout a docking desktop is built from.
--
-- The tree is data the program owns and keeps across frames: `dock.split` and `dock.pane` build it,
-- `dock.widget` turns it into rects once per frame. Exactly one number lives in the tree, each
-- split's `ratio`, and a drag writes it back in place. Everything else is derived, so a layout
-- can be built in a few lines, saved, or built differently by a second screen without any
-- relayout pass to keep in sync.
--
--   local layout = dock.split({
--     axis = "x", ratio = 0.25,
--     a = dock.pane("side"),
--     b = dock.split({ axis = "y", ratio = 0.6, a = dock.pane("editor"), b = dock.pane("console") }),
--   })
--   local panes = dock.widget(ui, { id = "main", rect = area, layout = layout, min = 90, gap = 8 })
--   -- panes.side / panes.editor / panes.console are rects; layout.ratio follows the drag
--
-- Gutters are named after their path of `a`/`b` components, so a gutter keeps its identity
-- when a ratio changes or the tree is rebuilt with the same shape -- that is what lets a test
-- (or a recorded input sequence) address `dock:main:split:b.a` and mean one specific divider.

local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

local dock = {}

local floor = math.floor

--- A ratio outside this window leaves a side too thin to grab, so a split is never created --
--- or dragged -- into a state the person cannot undo.
local FLOOR_RATIO, CEIL_RATIO = 0.05, 0.95

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

-- -- the tree ---------------------------------------------------------------

--- A leaf. Its id is the key its rect comes back under, so two panes in one tree cannot share
--- one: a duplicate would silently give one pane the other's geometry.
function dock.pane(id)
  assert(type(id) == "string" and id ~= "", "dock.pane: an id string is required")
  return { type = "pane", id = id }
end

--- An interior node: `a` is the left/top side, `b` the right/bottom one.
---
--- `ratio` is normalised into (0, 1) here rather than at drag time: a split built at 0 would
--- have no gutter to grab, so there would be no way back.
function dock.split(o)
  o = o or {}
  assert(o.a and o.b, "dock.split: needs both an a and a b child")
  local axis = o.axis or "x"
  assert(axis == "x" or axis == "y", "dock.split: axis is \"x\" or \"y\"")
  return {
    type = "split",
    axis = axis,
    ratio = clamp(o.ratio or 0.5, FLOOR_RATIO, CEIL_RATIO),
    a = o.a,
    b = o.b,
  }
end

-- -- identity ---------------------------------------------------------------

local function path_join(path, side)
  if path == "" then return side end
  return path .. "." .. side
end

--- Every split is named after the path to its own `a` slot: the root's path is empty, so its
--- gutter is `...:split:a`; a split sitting in the root's `b` side is at path `b`, and its
--- gutter is `...:split:b.a`. Unique, stable, and independent of nesting depth.
local function gutter_id(id, path)
  return "dock:" .. id .. ":split:" .. path_join(path, "a")
end

-- -- geometry ---------------------------------------------------------------

--- The ratio window for one split. Both sides keep `min` pixels when the container can afford
--- it; when it cannot, the ratio is pulled into 5%..95% instead, so a cramped split still has
--- a divider somewhere in the middle rather than two zero-width panes.
local function ratio_window(usable, min)
  if usable <= 0 then return 0.5, 0.5 end
  if usable >= min * 2 then return min / usable, 1 - min / usable end
  return FLOOR_RATIO, CEIL_RATIO
end

--- Divide one rect into first, second, and the gutter between them, honoring `min`.
---
--- The first side is measured in whole pixels whenever the container is roomy. `rect.split_x`
--- takes a fraction and floors it, and floor(usable * min / usable) can land one pixel short
--- of `min` on a different container size -- so snap in pixels first and hand rect the pixel
--- count (it reads a size > 1 as pixels, see rect.split_x). The gap comes out of the split's
--- own extent, never the parent's: a gutter belongs to the split that owns it.
local function divide(r, axis, ratio, gap, min)
  local usable = (axis == "x" and r.w or r.h) - gap
  local low, high = ratio_window(usable, min)
  local used = clamp(ratio, low, high)

  local size = nil
  if usable >= min * 2 then
    size = clamp(floor(usable * used + 0.5), min, usable - min)
  end
  -- `rect` reads a size of 0 or 1 as a fraction, so only a roomy split passes pixels through.
  local spec = (size and size >= 2) and size or used

  local first, second, gutter
  if axis == "x" then
    first, second, gutter = rect.split_x(r, spec, gap)
  else
    first, second, gutter = rect.split_y(r, spec, gap)
  end
  return first, second, gutter
end

-- -- the walk ---------------------------------------------------------------

local function walk(ui, o, node, r, path, panes)
  local t = ui.theme
  local kind = node.type

  if kind == "pane" then
    assert(panes[node.id] == nil, "dock.widget: duplicate pane id \"" .. tostring(node.id) .. "\"")
    panes[node.id] = r
    return
  end
  assert(kind == "split", "dock: a layout node is a pane or a split, got " .. tostring(kind))

  local id = gutter_id(o.id, path)
  local axis = node.axis
  local span = axis == "x" and r.w or r.h
  local usable = span - o.gap
  local ratio = node.ratio or 0.5

  -- Drag, before the geometry is computed so the frame the pointer moves is the frame the
  -- divider moves. `ui:drag_delta` is measured from the press point, not from the previous
  -- frame, so the ratio at drag start is anchored in the state slot: without it every frame
  -- of a drag would add the same offset again and the divider would run away.
  local slot = ui:state(id)
  if ui:is_dragging(id) then
    if slot.press == nil then slot.press = ratio end
    local dx, dy = ui:drag_delta()
    local delta = axis == "x" and dx or dy
    local low, high = ratio_window(usable, o.min)
    ratio = clamp(slot.press + delta / math.max(1, usable), low, high)
    node.ratio = ratio
  else
    slot.press = nil
  end

  local first, second, gutter = divide(r, axis, ratio, o.gap, o.min)

  local hot = ui:is_hovered(id)
  local active = ui:is_dragging(id)
  local cursor = axis == "x" and "resize-h" or "resize-v"

  if gutter then
    -- One hue, three weights: an idle divider is barely there, hover brightens it, and a drag
    -- holds it bright so the pointer can leave the strip without the feedback flickering.
    local weight = active and 0.45 or (hot and 0.28 or 0.12)
    widgets.fill(ui, gutter, t.alpha(t.color.accent, weight), 0)
    if hot or active then ui:set_cursor(cursor) end
    -- A zero gap has no strip to hit, so there is nothing to register: the caller asked for a
    -- fixed split, and an invisible drag target would be a trap.
    ui:zone({ id = id, rect = gutter, draggable = true, role = "separator", cursor = cursor })
  end

  walk(ui, o, node.a, first, path_join(path, "a"), panes)
  walk(ui, o, node.b, second, path_join(path, "b"), panes)
end

--- Lay a dock tree out in `rect` and return this frame's pane rects, keyed by pane id.
---
---   id      stable identity for the gutter zones (`dock:<id>:split:<path>`)
---   rect    the area the whole tree may occupy; no pane leaves it
---   layout  a `dock.split` or `dock.pane` tree
---   min     the smallest a side may be dragged, in pixels (default 0)
---   gap     the divider width, inside each split (default the theme gutter)
function dock.widget(ui, o)
  assert(o and o.id, "dock.widget: an id is required")
  assert(o.rect, "dock.widget: a rect is required")
  assert(o.layout, "dock.widget: a layout tree is required")

  local panes = {}
  walk(ui, {
    id = o.id,
    min = math.max(0, o.min or 0),
    gap = math.max(0, o.gap or ui.theme.gutter),
  }, o.layout, o.rect, "", panes)
  return panes, o.layout
end

return dock
