-- Auto layout: a layered (Sugiyama-style) placement of a node graph, left to right.
--
--   local Layout = require("modules.nodegraph.layout")
--   local result = Layout.layered(graph, types)                    -- every node
--   local result = Layout.layered(graph, types, { ids = { "a", "b" } })   -- only these
--   for _, p in ipairs(result.positions) do print(p.id, p.x, p.y) end
--   result.crossings, result.layers, result.reversed               -- what it did
--
-- The steps, each deterministic (the same graph gives the same positions, byte for byte):
--   1. cycles are broken by reversing back edges found by a depth-first walk in graph order;
--   2. each node is ranked by its longest path from a source (a source with successors is
--      pulled right to sit just before its nearest one, which shortens long wires);
--   3. a wire spanning several ranks gets a dummy point in each, so ordering sees it;
--   4. nodes are ordered within each rank by barycentre sweeps, down and up, keeping the
--      order with the fewest crossings found (`opts.sweeps`, default 12; 0 is graph order);
--   5. x is per rank (the widest card plus `gap_x`); y follows the neighbours' centres,
--      then is pushed apart so cards in a rank never overlap (`gap_y`).
--
-- With `opts.ids`, only those nodes are placed, as their own layered graph, at `opts.origin`;
-- without one, right of their placed upstream nodes, or where their bounding box already is.
-- Other nodes do not move, and are not avoided. Without `ids`, the whole graph is placed
-- from `opts.origin` (default 0, 0).
--
-- `Layout.crossings(graph, types, positions?)` counts crossing wires, drawn as straight
-- segments port to port, so two layouts can be compared.
--
-- Boundaries: pure Lua, no love.*. Card sizes come from `types:size`, the same numbers the
-- editor draws. It returns positions; the `tidy` command in `edits.lua` applies them.
local Graph = require("modules.nodegraph.graph")
local Types = require("modules.nodegraph.types")

local Layout = {}

local function sizes_of(graph, types)
  local out = {}
  for _, node in ipairs(graph.nodes) do
    local w, h = types:size(node.type)
    out[node.id] = { w = w, h = h }
  end
  return out
end

-- Depth-first in graph order; an edge to a node on the current path is a back edge.
local function break_cycles(order, succ)
  local state, reversed = {}, {}
  for _, root in ipairs(order) do
    if not state[root] then
      local stack = { { id = root, i = 1 } }
      state[root] = "open"
      while #stack > 0 do
        local top = stack[#stack]
        local nexts = succ[top.id]
        local other = nexts[top.i]
        if other == nil then
          state[top.id] = "done"
          stack[#stack] = nil
        else
          top.i = top.i + 1
          if state[other] == "open" then
            reversed[top.id .. "\0" .. other] = true
          elseif not state[other] then
            state[other] = "open"
            stack[#stack + 1] = { id = other, i = 1 }
          end
        end
      end
    end
  end
  return reversed
end

-- Inversions between the edges of two adjacent ranks, given each vertex's position.
local function pair_crossings(edges, pos)
  local count = 0
  for i = 1, #edges do
    local a = edges[i]
    local a1, a2 = pos[a[1]], pos[a[2]]
    for j = i + 1, #edges do
      local b = edges[j]
      local b1, b2 = pos[b[1]], pos[b[2]]
      if (a1 < b1 and a2 > b2) or (a1 > b1 and a2 < b2) then count = count + 1 end
    end
  end
  return count
end

--- Lay out a graph (or `opts.ids` of it). opts: ids, origin = {x, y}, gap_x (default 80),
--- gap_y (default 28), sweeps (default 12). Returns { positions = { {id, x, y} } in graph
--- order, crossings, layers (count), reversed (back edges broken) }.
function Layout.layered(graph, types, opts)
  opts = opts or {}
  local gap_x, gap_y = opts.gap_x or 80, opts.gap_y or 28
  local sizes = sizes_of(graph, types)
  local chosen, order = {}, {}
  if opts.ids then
    for _, id in ipairs(opts.ids) do chosen[id] = true end
  end
  for _, node in ipairs(graph.nodes) do
    if not opts.ids or chosen[node.id] then
      chosen[node.id] = true
      order[#order + 1] = node.id
    end
  end
  if #order == 0 then return { positions = {}, crossings = 0, layers = 0, reversed = 0 } end
  local position = {}
  for index, id in ipairs(order) do position[id] = index end

  -- Edges among the chosen nodes, once per node pair, in graph order.
  local succ, seen_pair, edges = {}, {}, {}
  for _, id in ipairs(order) do succ[id] = {} end
  for _, wire in ipairs(graph.wires) do
    local a, b = wire.from.node, wire.to.node
    local key = tostring(a) .. "\0" .. tostring(b)
    if a ~= b and chosen[a] and chosen[b] and not seen_pair[key] then
      seen_pair[key] = true
      table.insert(succ[a], b)
      edges[#edges + 1] = { a, b }
    end
  end
  local back = break_cycles(order, succ)
  local reversed_count = 0
  local dag = {}
  for _, edge in ipairs(edges) do
    if back[edge[1] .. "\0" .. edge[2]] then
      reversed_count = reversed_count + 1
      dag[#dag + 1] = { edge[2], edge[1] }
    else
      dag[#dag + 1] = { edge[1], edge[2] }
    end
  end
  -- Drop a reversed edge that now duplicates a forward one.
  local unique, kept = {}, {}
  for _, edge in ipairs(dag) do
    local key = edge[1] .. "\0" .. edge[2]
    if not unique[key] then unique[key] = true kept[#kept + 1] = edge end
  end
  dag = kept

  -- Ranks: longest path from a source, over a topological order of the DAG.
  local preds, succs, indegree = {}, {}, {}
  for _, id in ipairs(order) do preds[id], succs[id], indegree[id] = {}, {}, 0 end
  for _, edge in ipairs(dag) do
    table.insert(succs[edge[1]], edge[2])
    table.insert(preds[edge[2]], edge[1])
    indegree[edge[2]] = indegree[edge[2]] + 1
  end
  local topo, ready = {}, {}
  for _, id in ipairs(order) do if indegree[id] == 0 then ready[#ready + 1] = id end end
  while #ready > 0 do
    table.sort(ready, function(a, b) return position[a] < position[b] end)
    local id = table.remove(ready, 1)
    topo[#topo + 1] = id
    for _, other in ipairs(succs[id]) do
      indegree[other] = indegree[other] - 1
      if indegree[other] == 0 then ready[#ready + 1] = other end
    end
  end
  local rank = {}
  for _, id in ipairs(topo) do
    local r = 0
    for _, p in ipairs(preds[id]) do r = math.max(r, rank[p] + 1) end
    rank[id] = r
  end
  for index = #topo, 1, -1 do
    local id = topo[index]
    if #preds[id] == 0 and #succs[id] > 0 then
      local nearest = math.huge
      for _, s in ipairs(succs[id]) do nearest = math.min(nearest, rank[s]) end
      rank[id] = nearest - 1
    end
  end
  local max_rank = 0
  for _, id in ipairs(order) do max_rank = math.max(max_rank, rank[id]) end

  -- Vertices per rank (real nodes and dummies), and the edges between adjacent ranks.
  local layers = {}
  for r = 0, max_rank do layers[r] = {} end
  local vertex = {}                     -- vertex id -> { id, real, w, h, rank }
  for _, id in ipairs(topo) do
    vertex[id] = { id = id, real = true, w = sizes[id].w, h = sizes[id].h, rank = rank[id] }
  end
  for _, id in ipairs(order) do        -- first placement: graph order within a rank
    table.insert(layers[rank[id]], id)
  end
  local up, down = {}, {}               -- vertex -> neighbours in the rank above / below
  local function link(a, b)
    down[a] = down[a] or {}
    up[b] = up[b] or {}
    table.insert(down[a], b)
    table.insert(up[b], a)
  end
  local dummy_count = 0
  for _, edge in ipairs(dag) do
    local a, b = edge[1], edge[2]
    local prev = a
    for r = rank[a] + 1, rank[b] - 1 do
      dummy_count = dummy_count + 1
      local d = "\1" .. dummy_count
      vertex[d] = { id = d, real = false, w = 0, h = 8, rank = r }
      table.insert(layers[r], d)
      link(prev, d)
      prev = d
    end
    link(prev, b)
  end
  local between = {}
  for r = 0, max_rank - 1 do
    between[r] = {}
    for _, v in ipairs(layers[r]) do
      for _, w in ipairs(down[v] or {}) do table.insert(between[r], { v, w }) end
    end
  end

  local pos = {}
  local function number(r) for index, v in ipairs(layers[r]) do pos[v] = index end end
  for r = 0, max_rank do number(r) end
  local function total()
    local count = 0
    for r = 0, max_rank - 1 do count = count + pair_crossings(between[r], pos) end
    return count
  end
  local function snapshot()
    local out = {}
    for r = 0, max_rank do
      out[r] = {}
      for index, v in ipairs(layers[r]) do out[r][index] = v end
    end
    return out
  end
  local function reorder(r, neighbours)
    local key = {}
    for _, v in ipairs(layers[r]) do
      local list = neighbours[v]
      if list and #list > 0 then
        local sum = 0
        for _, n in ipairs(list) do sum = sum + pos[n] end
        key[v] = sum / #list
      else
        key[v] = pos[v]
      end
    end
    table.sort(layers[r], function(a, b)
      if key[a] ~= key[b] then return key[a] < key[b] end
      return pos[a] < pos[b]
    end)
    number(r)
  end
  local best, best_order = total(), snapshot()
  for sweep = 1, opts.sweeps or 12 do
    if best == 0 then break end
    if sweep % 2 == 1 then
      for r = 1, max_rank do reorder(r, up) end
    else
      for r = max_rank - 1, 0, -1 do reorder(r, down) end
    end
    local now = total()
    if now < best then best, best_order = now, snapshot() end
  end
  layers = best_order
  for r = 0, max_rank do number(r) end

  -- x per rank.
  local layer_x, x = {}, 0
  for r = 0, max_rank do
    layer_x[r] = x
    local widest = 0
    for _, v in ipairs(layers[r]) do widest = math.max(widest, vertex[v].w) end
    x = x + widest + gap_x
  end

  -- y: follow the neighbours' centres, then keep cards apart; down, then up.
  local cy = {}
  local function place(r, neighbours)
    local list = layers[r]
    local desired = {}
    for index, v in ipairs(list) do
      local ns = neighbours and neighbours[v]
      local have = 0
      local sum = 0
      if ns then
        for _, n in ipairs(ns) do
          if cy[n] then sum = sum + cy[n]; have = have + 1 end
        end
      end
      if have > 0 then
        desired[index] = sum / have
        if cy[v] then desired[index] = (desired[index] + cy[v]) / 2 end
      else
        desired[index] = cy[v] or 0
      end
    end
    local top = {}
    for index, v in ipairs(list) do
      local h = vertex[v].h
      local want = desired[index] - h / 2
      if index > 1 then
        local prev = list[index - 1]
        want = math.max(want, top[index - 1] + vertex[prev].h + gap_y)
      end
      top[index] = want
    end
    local shift = 0
    for index, v in ipairs(list) do shift = shift + (desired[index] - (top[index] + vertex[v].h / 2)) end
    shift = #list > 0 and shift / #list or 0
    for index, v in ipairs(list) do cy[v] = top[index] + shift + vertex[v].h / 2 end
  end
  -- The first rank stacks from zero.
  do
    local y = 0
    for _, v in ipairs(layers[0]) do
      cy[v] = y + vertex[v].h / 2
      y = y + vertex[v].h + gap_y
    end
  end
  for r = 1, max_rank do place(r, up) end
  for r = max_rank - 1, 0, -1 do place(r, down) end
  for r = 1, max_rank do place(r, up) end

  -- Where the block goes.
  local origin = opts.origin
  if not origin then
    if opts.ids then
      local placed_right, placed_top
      local by = Graph.index(graph)
      for _, wire in ipairs(graph.wires) do
        local a, b = by[wire.from.node], by[wire.to.node]
        if a and b and chosen[b.id] and not chosen[a.id] then
          local right = a.x + sizes[a.id].w + gap_x
          placed_right = math.max(placed_right or right, right)
          placed_top = math.min(placed_top or a.y, a.y)
        end
      end
      if placed_right then
        origin = { x = placed_right, y = placed_top }
      else
        local min_x, min_y = math.huge, math.huge
        for _, id in ipairs(order) do
          local node = by[id]
          min_x, min_y = math.min(min_x, node.x), math.min(min_y, node.y)
        end
        origin = { x = min_x, y = min_y }
      end
    else
      origin = { x = 0, y = 0 }
    end
  end
  local min_top = math.huge
  for _, id in ipairs(order) do min_top = math.min(min_top, cy[id] - vertex[id].h / 2) end
  local positions = {}
  for _, id in ipairs(order) do
    local v = vertex[id]
    positions[#positions + 1] = {
      id = id,
      x = math.floor(origin.x + layer_x[v.rank] + 0.5),
      y = math.floor(origin.y + cy[id] - v.h / 2 - min_top + 0.5),
    }
  end
  return { positions = positions, crossings = best, layers = max_rank + 1, reversed = reversed_count }
end

local function segments_cross(ax, ay, bx, by, cx, cy, dx, dy)
  local function orient(px, py, qx, qy, rx, ry)
    local v = (qx - px) * (ry - py) - (qy - py) * (rx - px)
    if v > 1e-9 then return 1 elseif v < -1e-9 then return -1 end
    return 0
  end
  local o1, o2 = orient(ax, ay, bx, by, cx, cy), orient(ax, ay, bx, by, dx, dy)
  local o3, o4 = orient(cx, cy, dx, dy, ax, ay), orient(cx, cy, dx, dy, bx, by)
  return o1 * o2 < 0 and o3 * o4 < 0
end

--- Where a port sits on its card, in world units, for a node at (x, y): px, py.
function Layout.port_point(types, node, x, y, port_name, side)
  local m = Types.metrics
  local _, found_side, index = types:port(node.type, port_name, side)
  local w = types:size(node.type)
  local py = y + m.header + ((index or 1) - 0.5) * m.row
  if found_side == "output" then return x + w, py end
  return x, py
end

--- How many pairs of wires cross, each drawn straight from its output to its input.
--- `positions` ({ {id, x, y} } or id -> {x, y}) overrides the graph's own; nil uses them.
function Layout.crossings(graph, types, positions)
  local at = {}
  for _, node in ipairs(graph.nodes) do at[node.id] = { x = node.x, y = node.y } end
  for key, p in pairs(positions or {}) do
    if type(key) == "number" then at[p.id] = p else at[key] = p end
  end
  local by = Graph.index(graph)
  local segs = {}
  for _, wire in ipairs(graph.wires) do
    local a, b = by[wire.from.node], by[wire.to.node]
    if a and b then
      local ax, ay = Layout.port_point(types, a, at[a.id].x, at[a.id].y, wire.from.port, "output")
      local bx, by2 = Layout.port_point(types, b, at[b.id].x, at[b.id].y, wire.to.port, "input")
      segs[#segs + 1] = { ax, ay, bx, by2, a.id, b.id }
    end
  end
  local count = 0
  for i = 1, #segs do
    local s = segs[i]
    for j = i + 1, #segs do
      local u = segs[j]
      local shares = s[5] == u[5] or s[5] == u[6] or s[6] == u[5] or s[6] == u[6]
      if not shares and segments_cross(s[1], s[2], s[3], s[4], u[1], u[2], u[3], u[4]) then
        count = count + 1
      end
    end
  end
  return count
end

--- Do any two cards overlap at these positions (or the graph's own)? Returns the ids of the
--- first pair, or nil.
function Layout.overlap(graph, types, positions)
  local at = {}
  for _, node in ipairs(graph.nodes) do at[node.id] = { x = node.x, y = node.y } end
  for _, p in ipairs(positions or {}) do at[p.id] = p end
  local boxes = {}
  for _, node in ipairs(graph.nodes) do
    local w, h = types:size(node.type)
    boxes[#boxes + 1] = { id = node.id, x = at[node.id].x, y = at[node.id].y, w = w, h = h }
  end
  for i = 1, #boxes do
    local a = boxes[i]
    for j = i + 1, #boxes do
      local b = boxes[j]
      if a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h then
        return a.id, b.id
      end
    end
  end
  return nil
end

return Layout
