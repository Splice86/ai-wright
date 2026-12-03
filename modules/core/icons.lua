-- Vector icons. A toolkit cannot depend on the font having a glyph for "settings"; every
-- icon here is lines, circles and polygons on a unit square, so it renders the same on every
-- backend and at every scale.
--
--   icons.draw(ui, "gear", rect, color, weight)
--   if icons.button(ui, { id = "add", rect = r, icon = "plus", label = "Add row" }) then ... end

local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

local icons = {}

-- A **polyline**: every point connects to the next, so {a, b, c} is two strokes that meet at
-- b. Use this for a check, a chevron, a caret. Do not use it for two independent strokes:
-- a plus would gain a diagonal joining the end of the horizontal to the start of the vertical.
local function stroke(ui, color, weight, points)
  ui.backend.set_color(color or ui._icon_color)
  for index = 1, #points - 2, 2 do
    ui.backend.line(points[index], points[index + 1], points[index + 2], points[index + 3])
  end
  return weight
end

-- **Disjoint segments**: each pair is one line and nothing joins them. Use this for a plus,
-- a close, or any glyph made of separate strokes.
local function segments(ui, color, points)
  ui.backend.set_color(color or ui._icon_color)
  -- Step 4, not 2: each pair of coordinates is a whole segment, and the next pair is a new one.
  for index = 1, #points - 3, 4 do
    ui.backend.line(points[index], points[index + 1], points[index + 2], points[index + 3])
  end
  return #points / 4
end

local DRAW = {}

function DRAW.check(ui, x, y, s)
  return stroke(ui, nil, nil, {
    x + s * 0.18, y + s * 0.52,
    x + s * 0.42, y + s * 0.76,
    x + s * 0.84, y + s * 0.24,
  })
end

function DRAW.close(ui, x, y, s)
  return segments(ui, nil, {
    x + s * 0.25, y + s * 0.25, x + s * 0.75, y + s * 0.75,
    x + s * 0.75, y + s * 0.25, x + s * 0.25, y + s * 0.75,
  })
end

function DRAW.plus(ui, x, y, s)
  return segments(ui, nil, {
    x + s * 0.2, y + s * 0.5, x + s * 0.8, y + s * 0.5,
    x + s * 0.5, y + s * 0.2, x + s * 0.5, y + s * 0.8,
  })
end

function DRAW.minus(ui, x, y, s)
  return stroke(ui, nil, nil, { x + s * 0.2, y + s * 0.5, x + s * 0.8, y + s * 0.5 })
end

DRAW["chevron-down"] = function(ui, x, y, s)
  return stroke(ui, nil, nil, {
    x + s * 0.25, y + s * 0.4, x + s * 0.5, y + s * 0.65, x + s * 0.75, y + s * 0.4,
  })
end

DRAW["chevron-up"] = function(ui, x, y, s)
  return stroke(ui, nil, nil, {
    x + s * 0.25, y + s * 0.6, x + s * 0.5, y + s * 0.35, x + s * 0.75, y + s * 0.6,
  })
end

DRAW["chevron-right"] = function(ui, x, y, s)
  return stroke(ui, nil, nil, {
    x + s * 0.4, y + s * 0.25, x + s * 0.65, y + s * 0.5, x + s * 0.4, y + s * 0.75,
  })
end

DRAW["chevron-left"] = function(ui, x, y, s)
  return stroke(ui, nil, nil, {
    x + s * 0.6, y + s * 0.25, x + s * 0.35, y + s * 0.5, x + s * 0.6, y + s * 0.75,
  })
end

function DRAW.search(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.circle("line", x + s * 0.44, y + s * 0.44, s * 0.24)
  return stroke(ui, nil, nil, { x + s * 0.62, y + s * 0.62, x + s * 0.82, y + s * 0.82 })
end

function DRAW.folder(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.polygon("line", {
    x + s * 0.15, y + s * 0.72,
    x + s * 0.15, y + s * 0.3,
    x + s * 0.42, y + s * 0.3,
    x + s * 0.5, y + s * 0.42,
    x + s * 0.85, y + s * 0.42,
    x + s * 0.85, y + s * 0.72,
  })
end

function DRAW.file(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.polygon("line", {
    x + s * 0.3, y + s * 0.15,
    x + s * 0.62, y + s * 0.15,
    x + s * 0.78, y + s * 0.33,
    x + s * 0.78, y + s * 0.85,
    x + s * 0.3, y + s * 0.85,
  })
  return stroke(ui, nil, nil, { x + s * 0.62, y + s * 0.15, x + s * 0.62, y + s * 0.33,
    x + s * 0.78, y + s * 0.33 })
end

function DRAW.gear(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.circle("line", x + s * 0.5, y + s * 0.5, s * 0.16)
  for index = 0, 7 do
    local angle = index * math.pi / 4
    local inner, outer = s * 0.3, s * 0.4
    ui.backend.line(
      x + s * 0.5 + math.cos(angle) * inner, y + s * 0.5 + math.sin(angle) * inner,
      x + s * 0.5 + math.cos(angle) * outer, y + s * 0.5 + math.sin(angle) * outer)
  end
end

function DRAW.play(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.polygon("fill", {
    x + s * 0.35, y + s * 0.22,
    x + s * 0.78, y + s * 0.5,
    x + s * 0.35, y + s * 0.78,
  })
end

function DRAW.stop(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.rect("fill", x + s * 0.3, y + s * 0.3, s * 0.4, s * 0.4, 1)
end

function DRAW.warning(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.polygon("line", {
    x + s * 0.5, y + s * 0.14,
    x + s * 0.9, y + s * 0.84,
    x + s * 0.1, y + s * 0.84,
  })
  return stroke(ui, nil, nil, { x + s * 0.5, y + s * 0.38, x + s * 0.5, y + s * 0.6 })
end

function DRAW.info(ui, x, y, s)
  ui.backend.set_color(ui._icon_color)
  ui.backend.circle("line", x + s * 0.5, y + s * 0.5, s * 0.36)
  ui.backend.circle("fill", x + s * 0.5, y + s * 0.3, s * 0.05)
  return stroke(ui, nil, nil, { x + s * 0.5, y + s * 0.44, x + s * 0.5, y + s * 0.7 })
end

icons.names = {
  "check", "close", "plus", "minus", "chevron-down", "chevron-up", "chevron-right",
  "chevron-left", "search", "folder", "file", "gear", "play", "stop", "warning", "info",
}

--- Draw `name` inside `box`, centred and square. Returns false for an unknown name.
function icons.draw(ui, name, box, color, weight)
  local painter = DRAW[name]
  if not painter then return false end
  local size = math.min(box.w, box.h)
  local x = box.x + (box.w - size) / 2
  local y = box.y + (box.h - size) / 2
  ui._icon_color = color or ui.theme.color.ink_dim
  painter(ui, x, y, size)
  return true
end

--- A button that is only an icon. `label` is the accessibility name and the tooltip.
function icons.button(ui, o)
  local clicked = widgets.button(ui, {
    id = o.id, rect = o.rect, label = "", zone_label = o.label or o.icon,
    kind = o.kind or "ghost", enabled = o.enabled,
  })
  local size = math.min(o.rect.w, o.rect.h) * 0.62
  icons.draw(ui, o.icon, rect.align(o.rect, size, size, 0.5, 0.5),
    o.color or (o.enabled == false and ui.theme.color.faint or ui.theme.color.ink),
    o.weight)
  return clicked
end

return icons
