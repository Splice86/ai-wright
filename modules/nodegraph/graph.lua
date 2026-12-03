-- The graph model: a node graph as a plain, JSON-safe table, and every question about it.
--
--   {
--     version = 1,                 -- the format version; `Graph.deserialize` migrates older ones
--     next_id = 7,                 -- the counter new ids are made from
--     nodes = { { id = "fetch", type = "http_get", x = 40, y = 80, title = "Fetch prices",
--                 params = { url = "https://..." } }, ... },
--     wires = { { id = "w3", from = { node = "fetch", port = "body" },
--                 to = { node = "parse", port = "text" } }, ... },
--   }
--
-- Nodes and wires are arrays, so the order is stable and the JSON is a diff. `x, y` is the
-- top-left of the node's card in world units; `title` is optional (the type's title is
-- shown); `params` holds only values. What a node *is* comes from its type (`types.lua`).
--
--   local Graph = require("modules.nodegraph.graph")
--   local g = Graph.new()
--   local problems = Graph.validate(g, types)      -- {} when sound; else { {code, message, ...} }
--   Graph.node(g, "fetch"); Graph.wires_of(g, "fetch"); Graph.inputs(g, "parse")
--   Graph.upstream(g, "parse"); Graph.downstream(g, "fetch")
--   local order, cyclic = Graph.topo_order(g)
--   local text = Graph.serialize(g); local g2 = Graph.deserialize(text, { migrations = m })
--   print(Graph.diff(before, after))               -- "+ node ...", "- wire ...", sorted lines
--
-- The edit primitives (`insert_node`, `delete_node`, `insert_wire`, `delete_wire`) change the
-- table directly and validate nothing: they are what the commands in `edits.lua` apply after
-- validating. Programs, tests and agents change a live graph through those commands.
--
-- Boundaries: pure Lua, no love.*. JSON through `modules.core.json`. No evaluation: a graph is
-- a description; running one is a separate module with its own decisions.
local json = require("modules.core.json")

local Graph = {}

--: The current format version.
Graph.VERSION = 1

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = copy(item) end
  return out
end
Graph.copy = copy

--- An empty graph, or one around the given nodes and wires (copied).
function Graph.new(opts)
  opts = opts or {}
  return {
    version = Graph.VERSION,
    next_id = opts.next_id or 1,
    nodes = copy(opts.nodes or {}),
    wires = copy(opts.wires or {}),
  }
end

-- -- lookups ------------------------------------------------------------------

--- The node with this id and its index, or nil.
function Graph.node(g, id)
  for index, node in ipairs(g.nodes) do
    if node.id == id then return node, index end
  end
  return nil
end

--- The wire with this id and its index, or nil.
function Graph.wire(g, id)
  for index, wire in ipairs(g.wires) do
    if wire.id == id then return wire, index end
  end
  return nil
end

--- id -> node for every node: build it once when asking many questions.
function Graph.index(g)
  local out = {}
  for _, node in ipairs(g.nodes) do out[node.id] = node end
  return out
end

--- A fresh id: `prefix .. n`, unique among nodes and wires. Advances `g.next_id`.
function Graph.fresh_id(g, prefix)
  prefix = prefix or "n"
  while true do
    local id = prefix .. tostring(g.next_id or 1)
    g.next_id = (g.next_id or 1) + 1
    if not Graph.node(g, id) and not Graph.wire(g, id) then return id end
  end
end

--- Every wire touching a node (either end), in graph order.
function Graph.wires_of(g, id)
  local out = {}
  for _, wire in ipairs(g.wires) do
    if wire.from.node == id or wire.to.node == id then out[#out + 1] = wire end
  end
  return out
end

--- Wires arriving at a node; with `port`, only at that input.
function Graph.inputs(g, id, port)
  local out = {}
  for _, wire in ipairs(g.wires) do
    if wire.to.node == id and (port == nil or wire.to.port == port) then out[#out + 1] = wire end
  end
  return out
end

--- Wires leaving a node; with `port`, only from that output.
function Graph.outputs(g, id, port)
  local out = {}
  for _, wire in ipairs(g.wires) do
    if wire.from.node == id and (port == nil or wire.from.port == port) then out[#out + 1] = wire end
  end
  return out
end

local function walk(g, start, forward)
  local next_of = {}
  for _, wire in ipairs(g.wires) do
    local a, b = wire.from.node, wire.to.node
    if not forward then a, b = b, a end
    next_of[a] = next_of[a] or {}
    table.insert(next_of[a], b)
  end
  local seen, out, queue, head = { [start] = true }, {}, { start }, 1
  while head <= #queue do
    local id = queue[head]
    head = head + 1
    for _, other in ipairs(next_of[id] or {}) do
      if not seen[other] then
        seen[other] = true
        out[#out + 1] = other
        queue[#queue + 1] = other
      end
    end
  end
  return out
end

--- Every node a node depends on, nearest first (breadth-first), without itself.
function Graph.upstream(g, id) return walk(g, id, false) end
--- Every node that depends on a node, nearest first, without itself.
function Graph.downstream(g, id) return walk(g, id, true) end

--- Would a wire from node `from` to node `to` close a cycle?
function Graph.would_cycle(g, from, to)
  if from == to then return true end
  for _, id in ipairs(Graph.downstream(g, to)) do
    if id == from then return true end
  end
  return false
end

--- Node ids in dependency order (Kahn's algorithm; ties keep graph order). Returns the
--- order and `cyclic`: true when some nodes sit on a cycle (they come last, in graph order).
function Graph.topo_order(g)
  local indegree, next_of, position = {}, {}, {}
  for index, node in ipairs(g.nodes) do
    indegree[node.id] = 0
    position[node.id] = index
  end
  for _, wire in ipairs(g.wires) do
    local a, b = wire.from.node, wire.to.node
    if indegree[a] and indegree[b] and a ~= b then
      indegree[b] = indegree[b] + 1
      next_of[a] = next_of[a] or {}
      table.insert(next_of[a], b)
    end
  end
  local ready = {}
  for _, node in ipairs(g.nodes) do
    if indegree[node.id] == 0 then ready[#ready + 1] = node.id end
  end
  local order, placed = {}, {}
  while #ready > 0 do
    -- The ready node earliest in the graph goes first: the same graph, the same order.
    table.sort(ready, function(a, b) return position[a] < position[b] end)
    local id = table.remove(ready, 1)
    order[#order + 1] = id
    placed[id] = true
    for _, other in ipairs(next_of[id] or {}) do
      indegree[other] = indegree[other] - 1
      if indegree[other] == 0 then ready[#ready + 1] = other end
    end
  end
  local cyclic = #order < #g.nodes
  if cyclic then
    for _, node in ipairs(g.nodes) do
      if not placed[node.id] then order[#order + 1] = node.id end
    end
  end
  return order, cyclic
end

-- -- validation ---------------------------------------------------------------

--- Every problem with a graph against a set of types, as { code, message, node?, wire? }.
--- Codes: shape, duplicate_id, unknown_type, bad_position, unknown_param, missing_node,
--- bad_port, kind_mismatch, input_taken, duplicate_wire, cycle. An empty list means sound.
function Graph.validate(g, types)
  local problems = {}
  local function add(code, message, extra)
    local entry = { code = code, message = message }
    for key, value in pairs(extra or {}) do entry[key] = value end
    problems[#problems + 1] = entry
  end
  if type(g) ~= "table" or type(g.nodes) ~= "table" or type(g.wires) ~= "table" then
    add("shape", "a graph is { version, nodes = {...}, wires = {...} }")
    return problems
  end
  local ids = {}
  for index, node in ipairs(g.nodes) do
    if type(node) ~= "table" or type(node.id) ~= "string" or node.id == "" then
      add("shape", "node " .. index .. " needs a string id")
    else
      if ids[node.id] then add("duplicate_id", "two things are called " .. node.id, { node = node.id }) end
      ids[node.id] = node
      if type(node.x) ~= "number" or type(node.y) ~= "number" then
        add("bad_position", node.id .. " needs numeric x and y", { node = node.id })
      end
      if types and not types:has(node.type) then
        add("unknown_type", node.id .. " has unknown type " .. tostring(node.type), { node = node.id })
      elseif types then
        local def = types:get(node.type)
        local known = {}
        for _, param in ipairs(def.params) do known[param.name] = param end
        for name in pairs(node.params or {}) do
          if not known[name] then
            add("unknown_param", node.id .. " has no param " .. tostring(name), { node = node.id })
          end
        end
      end
    end
  end
  local wire_ids, pairs_seen, taken = {}, {}, {}
  for index, wire in ipairs(g.wires) do
    local ok_shape = type(wire) == "table" and type(wire.id) == "string" and type(wire.from) == "table"
      and type(wire.to) == "table"
    if not ok_shape then
      add("shape", "wire " .. index .. " needs an id, from = {node, port} and to = {node, port}")
    else
      if wire_ids[wire.id] or ids[wire.id] then
        add("duplicate_id", "two things are called " .. wire.id, { wire = wire.id })
      end
      wire_ids[wire.id] = true
      local a, b = ids[wire.from.node], ids[wire.to.node]
      if not a or not b then
        add("missing_node", wire.id .. " joins a node that does not exist", { wire = wire.id })
      elseif types and types:has(a.type) and types:has(b.type) then
        local out_port = types:port(a.type, wire.from.port, "output")
        local in_port = types:port(b.type, wire.to.port, "input")
        if not out_port then
          add("bad_port", a.id .. " has no output " .. tostring(wire.from.port), { wire = wire.id })
        end
        if not in_port then
          add("bad_port", b.id .. " has no input " .. tostring(wire.to.port), { wire = wire.id })
        end
        if out_port and in_port then
          if not types:compatible(out_port.kind, in_port.kind) then
            add("kind_mismatch", string.format("%s: %s.%s (%s) cannot feed %s.%s (%s)", wire.id,
              a.id, wire.from.port, tostring(out_port.kind or "any"), b.id, wire.to.port,
              tostring(in_port.kind or "any")), { wire = wire.id })
          end
          local slot = b.id .. "." .. wire.to.port
          if taken[slot] and not in_port.multi then
            add("input_taken", slot .. " takes one wire and has two", { wire = wire.id })
          end
          taken[slot] = true
        end
      end
      local key = tostring(wire.from.node) .. "." .. tostring(wire.from.port) .. ">"
        .. tostring(wire.to.node) .. "." .. tostring(wire.to.port)
      if pairs_seen[key] then add("duplicate_wire", wire.id .. " repeats " .. pairs_seen[key], { wire = wire.id }) end
      pairs_seen[key] = wire.id
    end
  end
  if types and types.acyclic and #problems == 0 then
    local _, cyclic = Graph.topo_order(g)
    if cyclic then add("cycle", "the graph has a cycle, and these types are acyclic") end
  end
  return problems
end

--- One line per problem, for a log, a test message or an agent.
function Graph.format_problems(problems)
  local lines = {}
  for index, problem in ipairs(problems or {}) do
    lines[index] = problem.code .. ": " .. problem.message
  end
  return table.concat(lines, "\n")
end

-- -- edit primitives (no validation: `edits.lua` validates first) ---------------

--- Append a node table (taken as is). Returns it.
function Graph.insert_node(g, node, at)
  if at and at <= #g.nodes then table.insert(g.nodes, at, node) else g.nodes[#g.nodes + 1] = node end
  return node
end

--- Remove a node and every wire touching it. Returns the node, its index and the removed
--- wires with their indices: { { wire = w, index = i }, ... } in ascending index order.
function Graph.delete_node(g, id)
  local node, index = Graph.node(g, id)
  if not node then return nil end
  table.remove(g.nodes, index)
  local removed, kept = {}, {}
  for wire_index, wire in ipairs(g.wires) do
    if wire.from.node == id or wire.to.node == id then
      removed[#removed + 1] = { wire = wire, index = wire_index }
    else
      kept[#kept + 1] = wire
    end
  end
  g.wires = kept
  return node, index, removed
end

--- Append (or insert at `at`) a wire table. Returns it.
function Graph.insert_wire(g, wire, at)
  if at and at <= #g.wires then table.insert(g.wires, at, wire) else g.wires[#g.wires + 1] = wire end
  return wire
end

--- Remove a wire. Returns it and its index, or nil.
function Graph.delete_wire(g, id)
  local wire, index = Graph.wire(g, id)
  if not wire then return nil end
  table.remove(g.wires, index)
  return wire, index
end

-- -- serialize, migrate, diff ---------------------------------------------------

local function json_safe(g)
  local out = copy(g)
  out.nodes = json.array(out.nodes)
  out.wires = json.array(out.wires)
  for _, node in ipairs(out.nodes) do node.params = json.object(node.params or {}) end
  return out
end

--- The graph as JSON text (keys sorted, so equal graphs give equal bytes).
function Graph.serialize(g)
  return json.encode(json_safe(g))
end

--- Bring a decoded graph up to `Graph.VERSION`. `migrations[n](g) -> g` takes version n to
--- n + 1. Returns the graph, or nil and why (a missing step, or a version from the future).
function Graph.migrate(g, migrations)
  migrations = migrations or {}
  local version = tonumber(g.version) or 0
  if version > Graph.VERSION then
    return nil, "graph version " .. version .. " is newer than this code (" .. Graph.VERSION .. ")"
  end
  while version < Graph.VERSION do
    local step = migrations[version]
    if not step then return nil, "no migration from graph version " .. version end
    g = step(g) or g
    version = version + 1
    g.version = version
  end
  return g
end

--- A graph from JSON text (or an already decoded table): decoded, migrated, and given any
--- missing arrays. opts.migrations as `Graph.migrate`. Returns the graph, or nil and why.
function Graph.deserialize(text, opts)
  opts = opts or {}
  local data = text
  if type(text) == "string" then
    local ok, decoded = pcall(json.decode, text)
    if not ok then return nil, "not JSON: " .. tostring(decoded) end
    data = decoded
  end
  if type(data) ~= "table" then return nil, "a graph is a JSON object" end
  local g, why = Graph.migrate(data, opts.migrations)
  if not g then return nil, why end
  g.nodes = g.nodes or {}
  g.wires = g.wires or {}
  g.next_id = tonumber(g.next_id) or (#g.nodes + #g.wires + 1)
  for _, node in ipairs(g.nodes) do
    node.params = node.params or {}
    setmetatable(node.params, nil)
  end
  setmetatable(g.nodes, nil)
  setmetatable(g.wires, nil)
  return g
end

local function show(value)
  if type(value) == "string" then return string.format("%q", value) end
  return tostring(value)
end

local function wire_text(wire)
  return string.format("%s.%s -> %s.%s", wire.from.node, wire.from.port, wire.to.node, wire.to.port)
end
Graph.wire_text = wire_text

--- The difference between two graphs as sorted text lines: what was added (+), removed (-)
--- and changed (~). Wires compare by their ends, not their ids. Equal graphs give "".
--- opts.positions = false leaves moves out.
function Graph.diff(a, b, opts)
  opts = opts or {}
  local lines = {}
  local left, right = Graph.index(a), Graph.index(b)
  for _, node in ipairs(a.nodes) do
    if not right[node.id] then lines[#lines + 1] = "- node " .. node.id .. " (" .. tostring(node.type) .. ")" end
  end
  for _, node in ipairs(b.nodes) do
    local old = left[node.id]
    if not old then
      lines[#lines + 1] = string.format("+ node %s (%s) at %g,%g", node.id, tostring(node.type), node.x, node.y)
    else
      if old.type ~= node.type then
        lines[#lines + 1] = "~ node " .. node.id .. ": type " .. tostring(old.type) .. " -> " .. tostring(node.type)
      end
      if old.title ~= node.title then
        lines[#lines + 1] = "~ node " .. node.id .. ": title " .. show(old.title) .. " -> " .. show(node.title)
      end
      if opts.positions ~= false and (old.x ~= node.x or old.y ~= node.y) then
        lines[#lines + 1] = string.format("~ node %s: moved %g,%g -> %g,%g", node.id, old.x, old.y, node.x, node.y)
      end
      local names, seen = {}, {}
      for name in pairs(old.params or {}) do if not seen[name] then seen[name] = true names[#names + 1] = name end end
      for name in pairs(node.params or {}) do if not seen[name] then seen[name] = true names[#names + 1] = name end end
      table.sort(names)
      for _, name in ipairs(names) do
        local before, after = (old.params or {})[name], (node.params or {})[name]
        if before ~= after then
          lines[#lines + 1] = "~ node " .. node.id .. ": " .. name .. " " .. show(before) .. " -> " .. show(after)
        end
      end
    end
  end
  local function ends(g)
    local out = {}
    for _, wire in ipairs(g.wires) do out[wire_text(wire)] = true end
    return out
  end
  local before, after = ends(a), ends(b)
  for key in pairs(before) do if not after[key] then lines[#lines + 1] = "- wire " .. key end end
  for key in pairs(after) do if not before[key] then lines[#lines + 1] = "+ wire " .. key end end
  table.sort(lines)
  return table.concat(lines, "\n")
end

return Graph
