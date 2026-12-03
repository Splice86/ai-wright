-- Build and describe: a node graph from a short description, and a graph as text.
--
-- This is the half an agent uses. It writes what it wants in a few lines; `build` turns that
-- into a validated, laid-out graph; `describe` reads any graph back as text for its context.
--
--   local graph, problems = Build.build({
--     types = types,
--     nodes = {
--       { id = "tick",  type = "schedule", title = "Every hour", params = { every = 3600 } },
--       { id = "fetch", type = "http_get", params = { url = "https://example.com/prices" } },
--       { id = "parse", type = "parse_json" },
--     },
--     wires = { "tick -> fetch", "fetch.body -> parse.text" },
--   })
--   print(Build.describe(graph, types))
--
-- A wire is "node.port -> node.port". A port may be left out ("tick -> fetch"): the output
-- is the first one with a compatible free input on the other node, and the input is the first
-- such input (a same-kind one before an `any`). A wire may also be a table
-- { from = "a.out", to = "b.in" } or { from = { node, port }, to = { node, port } }.
-- `nodes` may be a list or a map id -> spec. A node without x, y is placed by the layered
-- layout; `layout = false` skips it (missing positions are then 0, 0), `layout = {...}`
-- passes options to `Layout.layered`.
--
-- `build` returns the graph and nil when it is sound, or the graph (holding everything that
-- could be added) and a list of problems ({ code, message }) when not.
--
-- Boundaries: pure Lua, no love.*. A built graph is a value: load it into an editor by
-- assigning it, or add it to a live one through the `nodegraph.patch` command.
local Graph = require("modules.nodegraph.graph")
local Layout = require("modules.nodegraph.layout")
local Edits = require("modules.nodegraph.edits")
local Types = require("modules.nodegraph.types")

local Build = {}

local function trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end

local function split_end(text)
  text = trim(text)
  local node, port = text:match("^([^%.]+)%.(.+)$")
  if node then return trim(node), trim(port) end
  return text, nil
end

--- Parse one wire description into from = {node, port?}, to = {node, port?}, or nil and why.
function Build.parse_wire(spec)
  if type(spec) == "string" then
    local left, right = spec:match("^(.-)%-+>(.*)$")
    if not left then return nil, "a wire is \"a.out -> b.in\", got " .. string.format("%q", spec) end
    local fn, fp = split_end(left)
    local tn, tp = split_end(right)
    if fn == "" or tn == "" then return nil, "a wire needs a node on each side: " .. spec end
    return { node = fn, port = fp }, { node = tn, port = tp }
  end
  if type(spec) == "table" then
    local function side(value)
      if type(value) == "string" then
        local node, port = split_end(value)
        return { node = node, port = port }
      end
      if type(value) == "table" then return { node = value.node, port = value.port } end
      return nil
    end
    local from, to = side(spec.from), side(spec.to)
    if from and to then return from, to end
  end
  return nil, "a wire is a string \"a.out -> b.in\" or { from = ..., to = ... }"
end

-- Fill in missing port names: the first output/input pair that may connect.
local function resolve(g, types, from, to)
  local a, b = Graph.node(g, from.node), Graph.node(g, to.node)
  if not a or not b or (from.port and to.port) then return from, to end
  local da, db = types:get(a.type), types:get(b.type)
  if not da or not db then return from, to end
  local function free(port)
    if port.multi then return true end
    return #Graph.inputs(g, b.id, port.name) == 0
  end
  local outs = {}
  for _, port in ipairs(da.outputs) do
    if not from.port or port.name == from.port then outs[#outs + 1] = port end
  end
  for pass = 1, 2 do
    for _, out_port in ipairs(outs) do
      for _, in_port in ipairs(db.inputs) do
        if (not to.port or in_port.name == to.port) and free(in_port) then
          local same = (out_port.kind or "any") == (in_port.kind or "any")
          if (pass == 1 and same) or (pass == 2 and types:compatible(out_port.kind, in_port.kind)) then
            return { node = from.node, port = out_port.name }, { node = to.node, port = in_port.name }
          end
        end
      end
    end
  end
  return from, to
end

--- Build a graph from a description (see the header). Returns graph, problems|nil.
function Build.build(spec)
  local types = assert(spec.types, "Build.build needs types")
  local g = Graph.new()
  local problems = {}
  local function problem(code, message) problems[#problems + 1] = { code = code, message = message } end

  local list = {}
  if spec.nodes and #spec.nodes == 0 and next(spec.nodes) ~= nil then
    for _, id in ipairs(Types.sorted_keys(spec.nodes)) do
      local node = Graph.copy(spec.nodes[id])
      node.id = node.id or id
      list[#list + 1] = node
    end
  else
    list = spec.nodes or {}
  end
  local unplaced = {}
  for _, node_spec in ipairs(list) do
    local id = node_spec.id
    if not types:has(node_spec.type) then
      problem("unknown_type", tostring(id or "?") .. " has unknown type " .. tostring(node_spec.type))
    elseif id ~= nil and (type(id) ~= "string" or id == "" or Graph.node(g, id)) then
      problem("duplicate_id", "node id " .. tostring(id) .. " is taken or not a string")
    else
      id = id or Graph.fresh_id(g, node_spec.type)
      local node = { id = id, type = node_spec.type, title = node_spec.title,
        x = node_spec.x or 0, y = node_spec.y or 0, params = types:defaults(node_spec.type, node_spec.params) }
      if node_spec.x == nil or node_spec.y == nil then unplaced[#unplaced + 1] = id end
      g.nodes[#g.nodes + 1] = node
    end
  end
  for _, wire_spec in ipairs(spec.wires or {}) do
    local from, to = Build.parse_wire(wire_spec)
    if not from then
      problem("bad_wire", to)
    else
      from, to = resolve(g, types, from, to)
      local label = tostring(from.node) .. "." .. tostring(from.port or "?") .. " -> "
        .. tostring(to.node) .. "." .. tostring(to.port or "?")
      if not from.port or not to.port then
        problem("bad_port", label .. ": no compatible free ports")
      else
        local ok, why = Edits.check_wire(g, types, from, to)
        if ok then
          g.wires[#g.wires + 1] = { id = Graph.fresh_id(g, "w"), from = from, to = to }
        else
          problem("bad_wire", label .. ": " .. tostring(why))
        end
      end
    end
  end
  if spec.layout ~= false and #unplaced > 0 then
    local opts = type(spec.layout) == "table" and Graph.copy(spec.layout) or {}
    if #unplaced < #g.nodes then opts.ids = unplaced end
    for _, pos in ipairs(Layout.layered(g, types, opts).positions) do
      local node = Graph.node(g, pos.id)
      node.x, node.y = pos.x, pos.y
    end
  end
  for _, p in ipairs(Graph.validate(g, types)) do problems[#problems + 1] = p end
  return g, (#problems > 0) and problems or nil
end

local function show(value)
  if type(value) == "string" then return string.format("%q", value) end
  return tostring(value)
end

--- A node's title: its own, or its type's, or its type id.
function Build.title(node, types)
  if node.title and node.title ~= "" then return node.title end
  local def = types and types:get(node.type)
  return (def and def.title) or tostring(node.type)
end

--- The graph as text, one line per node in dependency order: id, type, title, params,
--- inputs (port <- node.port) and outputs (port -> node.port), then any problems.
--- opts.positions = true adds each node's x, y.
function Build.describe(g, types, opts)
  opts = opts or {}
  local order, cyclic = Graph.topo_order(g)
  local by = Graph.index(g)
  local lines = {}
  lines[1] = string.format("%d nodes, %d wires%s", #g.nodes, #g.wires, cyclic and ", has a cycle" or "")
  for index, id in ipairs(order) do
    local node = by[id]
    local parts = { string.format("%d. %s [%s] %q", index, id, tostring(node.type), Build.title(node, types)) }
    if opts.positions then parts[#parts + 1] = string.format("at %g,%g", node.x, node.y) end
    local keys = Types.sorted_keys(node.params or {})
    if #keys > 0 then
      local kv = {}
      for _, key in ipairs(keys) do kv[#kv + 1] = key .. "=" .. show(node.params[key]) end
      parts[#parts + 1] = "{" .. table.concat(kv, ", ") .. "}"
    end
    local ins, outs = {}, {}
    for _, wire in ipairs(Graph.inputs(g, id)) do
      ins[#ins + 1] = wire.to.port .. "<-" .. wire.from.node .. "." .. wire.from.port
    end
    for _, wire in ipairs(Graph.outputs(g, id)) do
      outs[#outs + 1] = wire.from.port .. "->" .. wire.to.node .. "." .. wire.to.port
    end
    if #ins > 0 then parts[#parts + 1] = "in: " .. table.concat(ins, ", ") end
    if #outs > 0 then parts[#parts + 1] = "out: " .. table.concat(outs, ", ") end
    lines[#lines + 1] = table.concat(parts, " | ")
  end
  if types then
    local problems = Graph.validate(g, types)
    if #problems > 0 then
      lines[#lines + 1] = "problems:"
      for _, p in ipairs(problems) do lines[#lines + 1] = "  " .. p.code .. ": " .. p.message end
    end
  end
  return table.concat(lines, "\n")
end

return Build
