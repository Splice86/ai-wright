-- The node graph editor: a widget that draws a graph and turns a person's input into commands.
--
--   local View = require("modules.nodegraph.view")
--   program.view = program.view or View.new_state()            -- program state: viewport and selection
--   View.draw(ui, { id = "ng", rect = r, graph = program.graph, types = types,
--                   commands = commands, state = program.view })
--
-- What a person can do, and the command it becomes (prefix "nodegraph", `o.prefix`):
--   left-drag a node          move it (and the rest of the selection)  -> move_nodes on release
--   click / shift-click node  select it / add or remove it from the selection
--   left-drag on empty canvas a marquee box selects what it touches (shift adds)
--   drag a port to a port     connect (output to input or back); a live wire follows the
--                             pointer, compatible ports light up, a kind mismatch is refused
--   click a wire              select it; Delete / Backspace removes it    -> disconnect
--   Delete / Backspace        remove the selected nodes and their wires  -> remove_node
--   right-click the canvas    a menu of node types, grouped by category; adds one there -> add_node
--   double-click a title      rename it in a field (Enter keeps, Escape cancels) -> rename
--   middle-drag, or a finger  pan; the wheel zooms at the cursor; F frames every node
--
-- Input API that any gesture source can drive (a pinch, a test, an agent):
--   View.pan(state, dx, dy)                 move the view by screen pixels
--   View.zoom_at(state, sx, sy, factor)     zoom by `factor` keeping screen point sx, sy still
--   View.fit(state, graph, types, rect?)    frame every node (or `ids`)
--   View.to_world(state, sx, sy) / View.to_screen(state, wx, wy)
--   View.selected(state) -> { ids }         View.select(state, ids, wire?)
-- A pinch from a gesture module is, per frame: View.zoom_at(state, focal_x, focal_y,
-- scale_this_frame) and View.pan(state, focal_dx, focal_dy).
--
-- Every node, port and wire registers a zone (`<id>:node:<node>`, `<id>:port:<node>:<port>`,
-- `<id>:wire:<wire>`, and the canvas `<id>:canvas`) with role, label and value, so a test,
-- the bot or an agent reads and drives the graph by id. Only nodes in view are drawn and
-- registered: a 1,000-node graph costs what is on screen.
--
-- State: `state` is the program's plain table ({ view = {x, y, zoom}, selection = { nodes =
-- { [id] = true }, wire }, gesture, rename, rect }); it survives a reload. Hover and the
-- marquee's press live in `ui:state`.
--
-- Boundaries: draws through the ai-wright backend (no love.*). Changes to the graph happen only
-- through commands; the view never writes the graph.
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local menu = require("modules.core.menu")
local field = require("modules.core.field")
local Camera = require("modules.core.camera")
local Marquee = require("modules.core.marquee")
local Graph = require("modules.nodegraph.graph")
local Types = require("modules.nodegraph.types")
local Build = require("modules.nodegraph.build")

local View = {}

--: Zoom limits, and how much one wheel notch zooms.
View.min_zoom, View.max_zoom, View.wheel_step = 0.1, 3, 1.15
--: Below this zoom, cards are drawn without text.
View.text_zoom = 0.4

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

--- A fresh view state: centred on the origin at zoom 1, nothing selected.
function View.new_state()
  return { view = { x = 0, y = 0, zoom = 1 }, selection = { nodes = {}, wire = nil } }
end

local function ensure(state)
  state.view = state.view or { x = 0, y = 0, zoom = 1 }
  state.view.zoom = state.view.zoom or 1
  state.selection = state.selection or {}
  state.selection.nodes = state.selection.nodes or {}
  return state
end

local function camera_of(state)
  local r = state.rect or { x = 0, y = 0, w = 0, h = 0 }
  return Camera.new({ x = state.view.x, y = state.view.y, zoom = state.view.zoom,
    width = r.w, height = r.h, min_zoom = state.min_zoom or View.min_zoom,
    max_zoom = state.max_zoom or View.max_zoom }), r
end

--- Move the view by a screen-pixel offset (content follows the pointer). Returns state.
function View.pan(state, dx, dy)
  ensure(state)
  local v = state.view
  v.x = v.x - (dx or 0) / v.zoom
  v.y = v.y - (dy or 0) / v.zoom
  return state
end

--- Zoom by `factor` (2 doubles), keeping the world point under screen point (sx, sy) where
--- it is. Without a point, about the centre. The zoom is clamped to [min_zoom, max_zoom]
--- (state.min_zoom / state.max_zoom, else View's). Returns state.
function View.zoom_at(state, sx, sy, factor)
  ensure(state)
  local cam, r = camera_of(state)
  local zoom = cam.zoom * (factor or 1)
  if sx and sy then cam:set_zoom(zoom, sx - r.x, sy - r.y) else cam:set_zoom(zoom) end
  state.view.x, state.view.y, state.view.zoom = cam.x, cam.y, cam.zoom
  return state
end

--- A screen point as world coordinates, through the last drawn rect.
function View.to_world(state, sx, sy)
  ensure(state)
  local cam, r = camera_of(state)
  return cam:to_world(sx - r.x, sy - r.y)
end

--- A world point on screen, through the last drawn rect.
function View.to_screen(state, wx, wy)
  ensure(state)
  local cam, r = camera_of(state)
  local x, y = cam:to_screen(wx, wy)
  return x + r.x, y + r.y
end

--- Frame the nodes (`ids`, else every node) in `rect` (else the last drawn one), with a
--- margin, at a zoom no larger than 1. Returns state.
function View.fit(state, graph, types, r, ids)
  ensure(state)
  if r then state.rect = { x = r.x, y = r.y, w = r.w, h = r.h } end
  r = state.rect
  if not r or r.w <= 0 then return state end
  local want
  if ids then want = {} for _, id in ipairs(ids) do want[id] = true end end
  local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
  for _, node in ipairs(graph.nodes) do
    if not want or want[node.id] then
      local w, h = types:size(node.type)
      x1, y1 = math.min(x1, node.x), math.min(y1, node.y)
      x2, y2 = math.max(x2, node.x + w), math.max(y2, node.y + h)
    end
  end
  if x1 == math.huge then
    state.view.x, state.view.y, state.view.zoom = 0, 0, 1
    return state
  end
  local margin = 40
  local zoom = math.min(r.w / (x2 - x1 + margin * 2), r.h / (y2 - y1 + margin * 2), 1)
  state.view.zoom = clamp(zoom, state.min_zoom or View.min_zoom, state.max_zoom or View.max_zoom)
  state.view.x, state.view.y = (x1 + x2) / 2, (y1 + y2) / 2
  return state
end

--- The selected node ids, in graph order when `graph` is given (else sorted).
function View.selected(state, graph)
  ensure(state)
  local out = {}
  if graph then
    for _, node in ipairs(graph.nodes) do
      if state.selection.nodes[node.id] then out[#out + 1] = node.id end
    end
  else
    for id in pairs(state.selection.nodes) do out[#out + 1] = id end
    table.sort(out)
  end
  return out
end

--- Replace the selection: these node ids, and optionally one wire. Returns state.
function View.select(state, ids, wire)
  ensure(state)
  state.selection.nodes = {}
  for _, id in ipairs(ids or {}) do state.selection.nodes[id] = true end
  state.selection.wire = wire
  return state
end

-- -- geometry -------------------------------------------------------------------

local M = Types.metrics

-- Cubic bezier from an output (going right) to an input (coming from the left), sampled
-- into `out` as flat points. Returns the point count.
local function bezier(out, x1, y1, x2, y2, segments)
  local d = math.max(40, math.abs(x2 - x1) * 0.5)
  local cx1, cy1, cx2, cy2 = x1 + d, y1, x2 - d, y2
  local n = 0
  for i = 0, segments do
    local s = i / segments
    local u = 1 - s
    local a, b, c, e = u * u * u, 3 * u * u * s, 3 * u * s * s, s * s * s
    out[n + 1] = a * x1 + b * cx1 + c * cx2 + e * x2
    out[n + 2] = a * y1 + b * cy1 + c * cy2 + e * y2
    n = n + 2
  end
  for i = n + 1, #out do out[i] = nil end
  return n
end

local function port_y(y, index) return y + M.header + (index - 0.5) * M.row end

-- Distance from a point to a sampled polyline.
local function distance_to(points, px, py)
  local best = math.huge
  for i = 1, #points - 3, 2 do
    local ax, ay, bx, by = points[i], points[i + 1], points[i + 2], points[i + 3]
    local dx, dy = bx - ax, by - ay
    local len = dx * dx + dy * dy
    local s = len > 0 and clamp(((px - ax) * dx + (py - ay) * dy) / len, 0, 1) or 0
    local qx, qy = ax + dx * s - px, ay + dy * s - py
    best = math.min(best, math.sqrt(qx * qx + qy * qy))
  end
  return best
end

-- -- drawing helpers -----------------------------------------------------------

local function set(b, c, a)
  if a then b.set_color({ c[1], c[2], c[3], (c[4] or 1) * a }) else b.set_color(c) end
end

local function card_text(ui, b, s, font, x, y, w, color, align)
  s = text.ellipsize(s, font, w)
  local scale = ui.scale or 1
  if scale ~= 1 then
    b.push_transform(x, y, 1 / scale, 1 / scale)
    text.draw(b, s, 0, 0, { font = font, color = color, align = align, width = w * scale })
    b.pop_transform()
  else
    text.draw(b, s, x, y, { font = font, color = color, align = align, width = w })
  end
end

-- Dark or light text, whichever reads on a header of this colour.
local INK_DARK, INK_LIGHT = { 0.06, 0.08, 0.1, 1 }, { 0.97, 0.98, 1, 1 }
local function ink_on(color)
  local luminance = 0.2126 * color[1] + 0.7152 * color[2] + 0.0722 * color[3]
  return luminance > 0.55 and INK_DARK or INK_LIGHT
end

local function value_text(v)
  if type(v) == "string" then return v end
  if type(v) == "number" then return string.format("%g", v) end
  return tostring(v)
end

-- -- the widget ----------------------------------------------------------------

--- Draw the editor and handle its input. o: id (default "ng"), rect, graph, types, commands,
--- state (the program's; `View.new_state()`), prefix (command prefix, default "nodegraph"),
--- label (the canvas's accessible name). Returns state.
function View.draw(ui, o)
  local t, b = ui.theme, ui.backend
  local g, types, state = o.graph, o.types, ensure(o.state or {})
  local commands = o.commands
  local prefix = (o.prefix or "nodegraph") .. "."
  local vid = o.id or "ng"
  local canvas_id = vid .. ":canvas"
  local r = o.rect
  state.rect = { x = r.x, y = r.y, w = r.w, h = r.h }
  local scratch = ui:state(canvas_id)
  scratch.marquee = scratch.marquee or Marquee.new({ threshold = 4 })
  local box = scratch.marquee
  local px, py = ui:pointer_at()
  local function dispatch(name, payload)
    if not commands then return nil, "no commands" end
    return commands:dispatch(prefix .. name, payload)
  end

  -- Ids, made once per node and port and kept in interaction state.
  scratch.ids = scratch.ids or {}
  local ids = scratch.ids
  local function zid(kind, a, c)
    local key = kind .. "\0" .. a .. (c and ("\0" .. c) or "")
    local id = ids[key]
    if not id then
      id = vid .. ":" .. kind .. ":" .. a .. (c and (":" .. c) or "")
      ids[key] = id
    end
    return id
  end

  -- Viewport input first, so this frame draws where the pointer left it.
  local _, wheel = ui:wheel_delta(canvas_id)
  if wheel ~= 0 then View.zoom_at(state, px, py, View.wheel_step ^ wheel) end
  -- Fingers: one drags the view, two pan by their centre and pinch-zoom about it (a `pannable`,
  -- `zoomable` zone, docs/TOUCH.md). Cards and ports keep their own drag; a mouse still draws a marquee.
  local pdx, pdy = ui:pan(canvas_id)
  if pdx ~= 0 or pdy ~= 0 then View.pan(state, pdx, pdy) end
  local pinch, fx, fy = ui:zoom(canvas_id)
  if fx then View.zoom_at(state, fx, fy, pinch) end
  -- A gesture this view did not see last frame (it was not drawn) is abandoned, not finished.
  if state.gesture and state.gesture.seen ~= ui.frame - 1 and state.gesture.seen ~= ui.frame then
    state.gesture = nil
  end
  local gesture = state.gesture
  if not gesture and ui:is_active(canvas_id, 3) then
    gesture = { kind = "pan", button = 3, lx = px, ly = py }
    state.gesture = gesture
  end
  if gesture and gesture.kind == "pan" then
    if gesture.button == 3 and not ui:is_active(gesture.zone or canvas_id, 3) then
      state.gesture, gesture = nil, nil
    else
      View.pan(state, px - gesture.lx, py - gesture.ly)
      gesture.lx, gesture.ly = px, py
    end
  end

  local cam = camera_of(state)
  local zoom = cam.zoom
  local tx, ty = cam:transform()
  tx, ty = tx + r.x, ty + r.y
  local function sx_of(wx) return wx * zoom + tx end
  local function sy_of(wy) return wy * zoom + ty end
  local vx, vy, vw, vh = cam:visible(20)

  -- Geometry of every node (cheap arithmetic), with a move in progress applied.
  local by, geo = {}, {}
  local move_dx, move_dy = 0, 0
  if gesture and gesture.kind == "move" then
    move_dx, move_dy = (px - gesture.sx) / zoom, (py - gesture.sy) / zoom
  end
  local sel = state.selection.nodes
  for index, node in ipairs(g.nodes) do
    local def = types:get(node.type)
    local w, h = types:size(node.type)
    local x, y = node.x, node.y
    if gesture and gesture.kind == "move" and gesture.moving[node.id] then
      x, y = x + move_dx, y + move_dy
    end
    local entry = { node = node, def = def, x = x, y = y, w = w, h = h, index = index }
    by[node.id] = entry
    geo[index] = entry
  end
  for id in pairs(sel) do if not by[id] then sel[id] = nil end end
  if state.selection.wire and not Graph.wire(g, state.selection.wire) then state.selection.wire = nil end

  local function port_point(entry, name, side)
    local list = side == "output" and (entry.def and entry.def.outputs) or (entry.def and entry.def.inputs)
    for index, port in ipairs(list or {}) do
      if port.name == name then
        return side == "output" and entry.x + entry.w or entry.x, port_y(entry.y, index), port
      end
    end
    return entry.x, entry.y, nil
  end

  -- -- gestures that end this frame -----------------------------------------------
  if gesture and gesture.kind == "move" and not ui:is_dragging(gesture.zone) then
    state.gesture = nil
    local moved = math.abs(px - gesture.sx) + math.abs(py - gesture.sy) > 2
    if moved then
      local list = {}
      for _, entry in ipairs(geo) do if gesture.moving[entry.node.id] then list[#list + 1] = entry.node.id end end
      if #list > 0 then dispatch("move_nodes", { ids = list, dx = move_dx, dy = move_dy }) end
      for _, entry in ipairs(geo) do
        if gesture.moving[entry.node.id] then entry.x, entry.y = entry.node.x, entry.node.y end
      end
    elseif ui:clicked(gesture.zone) then
      local entry = by[gesture.node]
      if entry and ui:clicks() >= 2 and (py - sy_of(entry.y)) <= M.header * zoom then
        state.rename = { node = gesture.node, text = Build.title(entry.node, types), fresh = true }
      elseif entry and not gesture.shift and gesture.was_selected then
        View.select(state, { gesture.node })
      end
    end
    gesture = nil
    move_dx, move_dy = 0, 0
  end
  if gesture and gesture.kind == "connect" and not ui:is_dragging(gesture.zone) then
    state.gesture = nil
    local target = ui:hit(px, py, function(z) return z.ng_view == vid and z.ng_side ~= nil end)
    if target and target.ng_side ~= gesture.side then
      local from = { node = gesture.node, port = gesture.port }
      local to = { node = target.ng_node, port = target.ng_port }
      if gesture.side == "input" then from, to = to, from end
      dispatch("connect", { from = from, to = to, replace = true })
    end
    gesture = nil
  end
  if gesture and gesture.kind == "marquee" and not ui:is_dragging(canvas_id) then
    state.gesture = nil
    local done = box:release(px, py)
    gesture = nil
    if done and done.kind == "box" then
      local add = done.mods and done.mods.shift
      if not add then View.select(state, {}) end
      local wx1, wy1 = cam:to_world(done.rect.x - r.x, done.rect.y - r.y)
      local wx2, wy2 = cam:to_world(done.rect.x + done.rect.w - r.x, done.rect.y + done.rect.h - r.y)
      for _, entry in ipairs(geo) do
        if entry.x < wx2 and wx1 < entry.x + entry.w and entry.y < wy2 and wy1 < entry.y + entry.h then
          state.selection.nodes[entry.node.id] = true
        end
      end
    elseif done then
      -- A click on the canvas: the wire under it, or nothing.
      local wx, wy = cam:to_world(done.x - r.x, done.y - r.y)
      local best, best_d = nil, 6 / zoom
      local points = {}
      for _, wire in ipairs(g.wires) do
        local a, c = by[wire.from.node], by[wire.to.node]
        if a and c then
          local x1, y1 = port_point(a, wire.from.port, "output")
          local x2, y2 = port_point(c, wire.to.port, "input")
          bezier(points, x1, y1, x2, y2, 16)
          local d = distance_to(points, wx, wy)
          if d < best_d then best, best_d = wire.id, d end
        end
      end
      if not (done.mods and done.mods.shift) then View.select(state, {}, best)
      else state.selection.wire = best end
    end
  end
  if gesture and gesture.kind == "marquee" then box:move(px, py) end

  -- -- keys -------------------------------------------------------------------------
  if ui:has_keyboard(canvas_id) then
    local plain = function(event)
      local m = event.mods or {}
      return not (m.ctrl or m.alt or m.cmd)
    end
    if ui:take_key(function(e) return (e.key == "delete" or e.key == "backspace") and plain(e) end) then
      if state.selection.wire then
        dispatch("disconnect", { id = state.selection.wire })
        state.selection.wire = nil
      else
        local list = View.selected(state, g)
        if #list > 0 then dispatch("remove_node", { ids = list }) end
        View.select(state, {})
      end
    end
    if ui:take_key(function(e) return e.key == "f" and plain(e) end) then View.fit(state, g, types) end
    if ui:take_key("esc") then
      if state.gesture and state.gesture.kind == "connect" then state.gesture = nil
      else View.select(state, {}) end
    end
    cam = camera_of(state)
    zoom = cam.zoom
    tx, ty = cam:transform()
    tx, ty = tx + r.x, ty + r.y
    vx, vy, vw, vh = cam:visible(20)
  end
  gesture = state.gesture

  -- -- drawing -----------------------------------------------------------------------
  local c = t.color
  set(b, c.sunk)
  b.rect("fill", r.x, r.y, r.w, r.h)
  ui:zone({ id = canvas_id, rect = rect.copy(r), focusable = true, draggable = true, scrollable = true,
    pannable = true, zoomable = true,
    role = "canvas", label = o.label or "Node graph",
    value = string.format("%d nodes, %d wires, %d selected, zoom %.2f", #g.nodes, #g.wires,
      #View.selected(state), zoom),
    actions = { "press" } })
  b.push_clip(r.x, r.y, r.w, r.h)
  b.push_transform(tx, ty, zoom, zoom)
  local hair = 1 / zoom

  -- Grid: a line every 32 world units, coarser when they would crowd.
  local step = 32
  while step * zoom < 14 do step = step * 4 end
  set(b, c.line, 0.45)
  local gx = math.floor(vx / step) * step
  while gx <= vx + vw do b.line(gx, vy, gx, vy + vh, hair); gx = gx + step end
  local gy = math.floor(vy / step) * step
  while gy <= vy + vh do b.line(vx, gy, vx + vw, gy, hair); gy = gy + step end

  local function visible_box(x1, y1, x2, y2)
    return x2 >= vx and x1 <= vx + vw and y2 >= vy and y1 <= vy + vh
  end

  -- Wires, under the cards.
  local points = scratch.points or {}
  scratch.points = points
  local selected_wire = state.selection.wire
  for _, wire in ipairs(g.wires) do
    local a, e = by[wire.from.node], by[wire.to.node]
    if a and e then
      local x1, y1, out_port = port_point(a, wire.from.port, "output")
      local x2, y2 = port_point(e, wire.to.port, "input")
      local bend = math.max(40, math.abs(x2 - x1) * 0.5)
      if visible_box(math.min(x1, x2) - bend, math.min(y1, y2), math.max(x1, x2) + bend, math.max(y1, y2)) then
        local length = (math.abs(x2 - x1) + math.abs(y2 - y1) + bend) * zoom
        local n = bezier(points, x1, y1, x2, y2, clamp(math.floor(length / 14), 6, 28))
        local is_sel = wire.id == selected_wire
        local color = types:kind_color(out_port and out_port.kind)
        if is_sel then
          set(b, c.ink)
          for i = 1, n - 3, 2 do b.line(points[i], points[i + 1], points[i + 2], points[i + 3], 5 / zoom) end
        end
        set(b, color)
        local width = 2 / zoom
        for i = 1, n - 3, 2 do b.line(points[i], points[i + 1], points[i + 2], points[i + 3], width) end
        -- The wire's handle: a small target at its middle, for a click or the bot.
        local mid = math.floor(n / 4) * 2 + 1
        local mx, my = points[mid], points[mid + 1]
        local hs = ui:px(14)
        local hit = rect.intersect({ x = sx_of(mx) - hs / 2, y = sy_of(my) - hs / 2, w = hs, h = hs }, r)
        if hit then
          local wz = zid("wire", wire.id)
          ui:zone({ id = wz, rect = hit, role = "wire", label = Graph.wire_text(wire),
            value = is_sel and "selected" or nil, focus_target = canvas_id, actions = { "press" },
            ng_view = vid, ng_wire = wire.id })
          if ui:clicked(wz) then View.select(state, {}, wire.id) end
        end
      end
    end
  end

  -- Cards, then their ports above them.
  local show_text = zoom >= View.text_zoom
  local title_font, small_font = t.font.small, t.font.tiny or t.font.small
  local connecting = gesture and gesture.kind == "connect" and gesture or nil
  local hover_port = connecting and ui:hit(px, py, function(z) return z.ng_view == vid and z.ng_side ~= nil end)
  -- Port targets: wide enough for a finger, and as tall as a row so neighbours never overlap.
  local port_hit_w = math.max(ui:px(24), M.row * zoom)
  local port_hit_h = math.max(ui:px(8), M.row * zoom)
  for _, entry in ipairs(geo) do
    local node, def = entry.node, entry.def
    local x, y, w, h = entry.x, entry.y, entry.w, entry.h
    if visible_box(x - 12, y, x + w + 12, y + h) then
      local is_sel = sel[node.id] == true
      local title = Build.title(node, types)
      set(b, c.shadow)
      b.rect("fill", x + 2 * hair, y + 3 * hair, w, h, 6)
      set(b, c.raised)
      b.rect("fill", x, y, w, h, 6)
      set(b, (def and def.color) or c.panel2, def and def.color and 0.85 or nil)
      b.rect("fill", x, y, w, M.header, 6)
      b.rect("fill", x, y + M.header - 6, w, 6)
      if is_sel then set(b, c.accent) b.rect("line", x, y, w, h, 6, 2.5 / zoom)
      else set(b, c.line_strong) b.rect("line", x, y, w, h, 6, hair) end
      if not def then set(b, c.bad) b.rect("line", x - 2, y - 2, w + 4, h + 4, 7, 2 / zoom) end
      if show_text then
        card_text(ui, b, title, title_font, x + M.pad + 2, y + (M.header - text.line_height(title_font) / (ui.scale or 1)) / 2,
          w - M.pad * 2 - 4, def and def.color and ink_on(def.color) or c.ink)
      end
      local inputs = def and def.inputs or {}
      local outputs = def and def.outputs or {}
      local rows = math.max(#inputs, #outputs, 1)
      if show_text and def then
        for index, param in ipairs(def.params) do
          local ry = y + M.header + (rows + index - 1) * M.row + (M.row - text.line_height(small_font) / (ui.scale or 1)) / 2
          local value = (node.params or {})[param.name]
          card_text(ui, b, (param.label or param.name) .. ": " .. value_text(value), small_font,
            x + M.pad + 2, ry, w - M.pad * 2 - 4, c.mute)
        end
      end

      -- The card's zone, under its ports' zones.
      local sx, sy = sx_of(x), sy_of(y)
      local nz = zid("node", node.id)
      local card = rect.intersect({ x = sx, y = sy, w = w * zoom, h = h * zoom }, r)
      if card then
        ui:zone({ id = nz, rect = card, draggable = true, role = "node", label = title,
          value = string.format("%s at %g,%g%s", tostring(node.type), node.x, node.y, is_sel and ", selected" or ""),
          focus_target = canvas_id, actions = { "press" }, ng_view = vid, ng_node = node.id })
        -- A finger carries a card as the mouse does: the core gives draggable zones a real drag.
        if not state.gesture and ui:is_dragging(nz) then
          local shift = ui:mods().shift
          local was = sel[node.id] == true
          if shift then
            sel[node.id] = (not was) or nil
          elseif not was then
            View.select(state, { node.id })
          end
          state.selection.wire = nil
          local moving = {}
          for id in pairs(state.selection.nodes) do moving[id] = true end
          state.gesture = { kind = "move", zone = nz, node = node.id, sx = px, sy = py, moving = moving,
            shift = shift, was_selected = was }
        elseif not state.gesture and ui:is_active(nz, 3) then
          state.gesture = { kind = "pan", button = 3, zone = nz, lx = px, ly = py }
        end
      end

      for side_index = 1, 2 do
        local side = side_index == 1 and "input" or "output"
        local list = side_index == 1 and inputs or outputs
        for index, port in ipairs(list) do
          local ppx = side == "output" and x + w or x
          local ppy = port_y(y, index)
          local color = types:kind_color(port.kind)
          local pz = zid("port", node.id, port.name)
          local ok_target = true
          if connecting then
            ok_target = connecting.side ~= side and connecting.node ~= node.id
            if ok_target then
              ok_target = side == "input" and types:compatible(connecting.port_kind, port.kind)
                or side == "output" and types:compatible(port.kind, connecting.port_kind)
            end
          end
          local hovered = hover_port and hover_port.id == pz
          if connecting and ok_target then
            set(b, c.accent, hovered and 0.9 or 0.45)
            b.circle("fill", ppx, ppy, hovered and 9 or 7)
          end
          set(b, c.raised)
          b.circle("fill", ppx, ppy, 5.5)
          set(b, color, (connecting and not ok_target) and 0.3 or nil)
          b.circle("fill", ppx, ppy, 4)
          if show_text then
            local label_w = w / 2 - M.pad - 6
            local ly = ppy - text.line_height(small_font) / (ui.scale or 1) / 2
            if side == "input" then
              card_text(ui, b, port.label or port.name, small_font, x + M.pad + 4, ly, label_w, c.ink_dim)
            else
              card_text(ui, b, port.label or port.name, small_font, x + w / 2, ly, label_w, c.ink_dim, "right")
            end
          end
          local hit = rect.intersect({ x = sx_of(ppx) - port_hit_w / 2, y = sy_of(ppy) - port_hit_h / 2,
            w = port_hit_w, h = port_hit_h }, r)
          if hit then
            local wires = side == "input" and #Graph.inputs(g, node.id, port.name) or #Graph.outputs(g, node.id, port.name)
            ui:zone({ id = pz, rect = hit, draggable = true, role = "port",
              label = title .. "." .. port.name,
              value = string.format("%s %s, %d wire%s", side, tostring(port.kind or "any"), wires, wires == 1 and "" or "s"),
              focus_target = canvas_id, actions = { "press" }, cursor = "hand",
              ng_view = vid, ng_node = node.id, ng_port = port.name, ng_side = side })
            if not state.gesture and ui:is_dragging(pz) then
              state.gesture = { kind = "connect", zone = pz, node = node.id, port = port.name, side = side,
                port_kind = port.kind }
            end
          end
        end
      end
    end
  end

  -- The live wire of a connection in progress.
  if connecting then
    local entry = by[connecting.node]
    if entry then
      local ax, ay = port_point(entry, connecting.port, connecting.side)
      local bx, bys = cam:to_world(px - r.x, py - r.y)
      if hover_port and hover_port.ng_node and by[hover_port.ng_node] then
        bx, bys = port_point(by[hover_port.ng_node], hover_port.ng_port, hover_port.ng_side)
      end
      local x1, y1, x2, y2 = ax, ay, bx, bys
      if connecting.side == "input" then x1, y1, x2, y2 = bx, bys, ax, ay end
      local n = bezier(points, x1, y1, x2, y2, 20)
      set(b, types:kind_color(connecting.port_kind), 0.9)
      for i = 1, n - 3, 2 do b.line(points[i], points[i + 1], points[i + 2], points[i + 3], 2.5 / zoom) end
    end
  end

  b.pop_transform()

  -- The marquee, in screen space.
  local band = box:rect()
  if gesture and gesture.kind == "marquee" and band then
    set(b, c.sel)
    b.rect("fill", band.x, band.y, band.w, band.h)
    set(b, c.accent)
    b.rect("line", band.x + 0.5, band.y + 0.5, band.w, band.h)
  end
  b.pop_clip()

  -- A canvas press that is not on a node or port: a marquee (mouse), or a pan (finger).
  if not state.gesture and ui:is_dragging(canvas_id) then
    if ui:is_touch() then
      state.gesture = nil
    else
      box:press(px, py, ui:mods())
      state.gesture = { kind = "marquee", zone = canvas_id }
    end
  end

  -- The rename field, over the title it renames.
  local rename = state.rename
  if rename and by[rename.node] then
    local entry = by[rename.node]
    local fid = vid .. ":rename"
    local fr = { x = sx_of(entry.x), y = sy_of(entry.y), w = math.max(entry.w * zoom, ui:px(120)),
      h = math.max(M.header * zoom, t.control) }
    if rename.fresh then ui:focus_on(fid) end
    local value, _, submitted = field.widget(ui, { id = fid, rect = fr, value = rename.text })
    rename.text = value
    if submitted or ui:take_key("enter") then
      state.rename = nil
      dispatch("rename", { node = rename.node, title = value })
      ui:focus_on(canvas_id)
    elseif ui:has_keyboard(fid) and ui:take_key("esc") then
      state.rename = nil
      ui:focus_on(canvas_id)
    elseif not rename.fresh and not ui:is_focused(fid) then
      state.rename = nil
      dispatch("rename", { node = rename.node, title = value })
    end
    rename.fresh = nil
  elseif rename then
    state.rename = nil
  end

  -- The add-node menu: right-click the canvas.
  if ui:right_clicked(canvas_id) then
    local wx, wy = cam:to_world(px - r.x, py - r.y)
    state.menu_at = { x = wx, y = wy }
    local items = {}
    -- One flat list, a separator between categories: a context menu has no submenus.
    for index, cat in ipairs(types:categories()) do
      if index > 1 then items[#items + 1] = { separator = true } end
      for _, id in ipairs(cat.types) do
        local def = types:get(id)
        items[#items + 1] = { label = def.title or id, ng_type = id }
      end
    end
    menu.open_context(ui, canvas_id, px, py, items)
  end
  if state.gesture then state.gesture.seen = ui.frame end
  local chosen = menu.context(ui, canvas_id)
  if chosen and chosen.ng_type and state.menu_at then
    local id = dispatch("add_node", { type = chosen.ng_type, x = math.floor(state.menu_at.x), y = math.floor(state.menu_at.y) })
    if id then View.select(state, { id }) end
  end
  return state
end

return View
