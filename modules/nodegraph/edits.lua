-- Edits: every change to a node graph as a validated, undoable command.
--
-- The editor, a test and an agent all change a graph the same way: by dispatching these on a
-- `modules.core.commands` instance. With a `modules.core.history`, each is one undo step.
--
--   local Edits = require("modules.nodegraph.edits")
--   Edits.install({ commands = commands, history = history, types = types,
--                   graph = function() return program.graph end })   -- or graph = program.graph
--   commands:dispatch("nodegraph.add_node", { type = "fetch", x = 40, y = 80 })  -> "fetch1"
--   commands:dispatch("nodegraph.connect", { from = { node = "a", port = "out" },
--                                            to = { node = "b", port = "in" } })  -> "w2"
--   history:undo()
--
-- The commands (prefix "nodegraph", `opts.prefix` changes it), payload -> result:
--   add_node    { type, x, y, id?, title?, params? }             -> the node's id
--   remove_node { id } | { ids }   (and every wire touching them) -> true
--   move_nodes  { ids, dx, dy } | { positions = { {id, x, y} } }, merge? -> true
--               `merge` (any string) joins consecutive moves with the same key into one step
--   connect     { from = {node, port}, to = {node, port}, id?, replace? } -> the wire's id
--               refused: unknown node or port, wrong direction, kind mismatch, a duplicate,
--               a taken single input (unless `replace`, which removes the old wire), a cycle
--               when the types are acyclic
--   disconnect  { id } | { ids }                                 -> true
--   set_param   { node, name, value }  (merges per node and param, so a slider is one step)
--   rename      { node, title }        (title "" or nil goes back to the type's title)
--   tidy        { ids?, origin? }      auto layout of all nodes or `ids`, as one move
--   patch       { remove_wires, remove_nodes, add_nodes, add_wires, set }  the general edit
--               every other one is undone by; an agent may dispatch it for a bulk change
--
-- An id given in a payload is kept; one left out is made (`<type><n>`, `w<n>`) and written
-- into the payload, so a redo and a replay make the same id.
--
-- Boundaries: pure Lua, no love.*. The graph is reached through `opts.graph` (a table or a
-- function returning the current one), never through module state.
local Graph = require("modules.nodegraph.graph")
local Layout = require("modules.nodegraph.layout")

local Edits = {}

local copy = Graph.copy

local function list_of(p, one, many)
  if p[many] then return p[many] end
  if p[one] ~= nil then return { p[one] } end
  return {}
end

--- Check a wire against a graph and its types. Returns true, or false and why.
--- opts.replace: a taken single input is not a refusal.
function Edits.check_wire(g, types, from, to, opts)
  opts = opts or {}
  if type(from) ~= "table" or type(to) ~= "table" then return false, "a wire needs from and to" end
  local a, b = Graph.node(g, from.node), Graph.node(g, to.node)
  if not a then return false, "no node " .. tostring(from.node) end
  if not b then return false, "no node " .. tostring(to.node) end
  if a.id == b.id then return false, "a node cannot feed itself" end
  local out_port = types:port(a.type, from.port, "output")
  if not out_port then return false, a.id .. " has no output " .. tostring(from.port) end
  local in_port = types:port(b.type, to.port, "input")
  if not in_port then return false, b.id .. " has no input " .. tostring(to.port) end
  if not types:compatible(out_port.kind, in_port.kind) then
    return false, string.format("%s.%s is %s and %s.%s takes %s", a.id, from.port,
      tostring(out_port.kind or "any"), b.id, to.port, tostring(in_port.kind or "any"))
  end
  for _, wire in ipairs(g.wires) do
    if wire.to.node == b.id and wire.to.port == to.port then
      if wire.from.node == a.id and wire.from.port == from.port then
        return false, "already connected"
      end
      if not in_port.multi and not opts.replace then
        return false, b.id .. "." .. to.port .. " is taken"
      end
    end
  end
  if types.acyclic and Graph.would_cycle(g, a.id, b.id) then
    return false, "that wire would close a cycle"
  end
  return true
end

-- Apply a patch and return the patch that reverses it. Order: remove wires, remove nodes
-- (their wires go too), add nodes, add wires, set fields. Indices are kept for the reverse,
-- so an undo puts things back where they were.
local function apply_patch(g, patch)
  local undo = { add_nodes = {}, add_wires = {}, remove_nodes = {}, remove_wires = {}, set = {} }
  for _, id in ipairs(patch.remove_wires or {}) do
    local wire, index = Graph.delete_wire(g, id)
    if wire then table.insert(undo.add_wires, 1, { wire = wire, index = index }) end
  end
  for _, id in ipairs(patch.remove_nodes or {}) do
    local node, index, removed = Graph.delete_node(g, id)
    if node then
      table.insert(undo.add_nodes, 1, { node = node, index = index })
      for i = #removed, 1, -1 do table.insert(undo.add_wires, 1, removed[i]) end
    end
  end
  -- The reverse re-adds wires in the opposite order they went: the last node's wires first
  -- (ascending, as they were removed together), the explicitly removed ones last.
  for _, entry in ipairs(patch.add_nodes or {}) do
    local node = copy(entry.node or entry)
    Graph.insert_node(g, node, entry.index)
    undo.remove_nodes[#undo.remove_nodes + 1] = node.id
  end
  for _, entry in ipairs(patch.add_wires or {}) do
    local wire = copy(entry.wire or entry)
    Graph.insert_wire(g, wire, entry.index)
    table.insert(undo.remove_wires, 1, wire.id)
  end
  for _, change in ipairs(patch.set or {}) do
    local node = Graph.node(g, change.node)
    if node then
      local before
      if change.param then
        node.params = node.params or {}
        before = node.params[change.param]
        node.params[change.param] = copy(change.value)
      else
        before = node[change.field]
        node[change.field] = copy(change.value)
      end
      table.insert(undo.set, 1, { node = change.node, field = change.field, param = change.param,
        value = before })
    end
  end
  return undo
end

local function check_patch(g, types, patch)
  if type(patch) ~= "table" then return false, "a patch is a table" end
  local nodes, wires = Graph.index(g), {}
  for _, wire in ipairs(g.wires) do wires[wire.id] = wire end
  for _, id in ipairs(patch.remove_wires or {}) do
    if not wires[id] then return false, "no wire " .. tostring(id) end
    wires[id] = nil
  end
  for _, id in ipairs(patch.remove_nodes or {}) do
    if not nodes[id] then return false, "no node " .. tostring(id) end
    nodes[id] = nil
  end
  for _, entry in ipairs(patch.add_nodes or {}) do
    local node = entry.node or entry
    if type(node.id) ~= "string" or node.id == "" then return false, "an added node needs an id" end
    if nodes[node.id] or wires[node.id] then return false, "id " .. node.id .. " is taken" end
    if types and not types:has(node.type) then return false, "unknown node type " .. tostring(node.type) end
    if type(node.x) ~= "number" or type(node.y) ~= "number" then return false, node.id .. " needs x and y" end
    nodes[node.id] = node
  end
  for _, entry in ipairs(patch.add_wires or {}) do
    local wire = entry.wire or entry
    if type(wire.id) ~= "string" or wire.id == "" then return false, "an added wire needs an id" end
    if wires[wire.id] or nodes[wire.id] then return false, "id " .. wire.id .. " is taken" end
    if type(wire.from) ~= "table" or type(wire.to) ~= "table"
      or not nodes[wire.from.node] or not nodes[wire.to.node] then
      return false, "wire " .. wire.id .. " joins a node that does not exist"
    end
    wires[wire.id] = wire
  end
  for _, change in ipairs(patch.set or {}) do
    if not nodes[change.node] then return false, "no node " .. tostring(change.node) end
    if not change.param and not ({ x = true, y = true, title = true })[change.field] then
      return false, "set changes x, y, title or a param"
    end
  end
  return true
end

--- Define the graph commands. opts.commands (required), opts.history (optional: makes them
--- undoable), opts.types (required), opts.graph (a graph table, or function(state) -> graph),
--- opts.prefix (default "nodegraph"), opts.layout (options passed to `Layout.layered` by tidy).
--- Returns { names = { add_node = "nodegraph.add_node", ... }, prefix }.
function Edits.install(opts)
  local commands, history, types = opts.commands, opts.history, opts.types
  assert(commands and commands.define, "Edits.install needs opts.commands")
  assert(types and types.get, "Edits.install needs opts.types")
  local prefix = opts.prefix or "nodegraph"
  local source = opts.graph
  local function graph_of(state)
    if type(source) == "function" then return source(state) end
    return source
  end
  local names = {}
  local pending_undo = nil            -- the reverse of the last apply, for its `invert`

  local function define(short, spec)
    local name = prefix .. "." .. short
    names[short] = name
    spec.invert = function()
      local undo = pending_undo
      pending_undo = nil
      return names.patch, undo
    end
    if history then history:define(name, spec) else commands:define(name, spec) end
  end

  -- Every command below validates, builds a patch, and applies it here.
  local function run(state, patch)
    pending_undo = apply_patch(graph_of(state), patch)
  end

  define("patch", {
    label = "Edit graph",
    validate = function(state, p) return check_patch(graph_of(state), types, p) end,
    apply = function(state, p) run(state, p) end,
  })

  define("add_node", {
    label = function(p) return "Add " .. tostring(p.title or p.type) end,
    validate = function(state, p)
      local g = graph_of(state)
      if not types:has(p.type) then return false, "unknown node type " .. tostring(p.type) end
      if type(p.x) ~= "number" or type(p.y) ~= "number" then return false, "add_node needs x and y" end
      if p.id ~= nil and (type(p.id) ~= "string" or p.id == "" or Graph.node(g, p.id) or Graph.wire(g, p.id)) then
        return false, "id " .. tostring(p.id) .. " is taken or not a string"
      end
      local def = types:get(p.type)
      local known = {}
      for _, param in ipairs(def.params) do known[param.name] = true end
      for name in pairs(p.params or {}) do
        if not known[name] then return false, p.type .. " has no param " .. tostring(name) end
      end
      return true
    end,
    apply = function(state, p)
      local g = graph_of(state)
      p.id = p.id or Graph.fresh_id(g, p.type)
      local node = { id = p.id, type = p.type, x = p.x, y = p.y, title = p.title,
        params = types:defaults(p.type, p.params) }
      run(state, { add_nodes = { node } })
      return p.id
    end,
  })

  define("remove_node", {
    label = function(p) local ids = list_of(p, "id", "ids"); return #ids == 1 and ("Delete " .. tostring(ids[1])) or ("Delete " .. #ids .. " nodes") end,
    validate = function(state, p)
      local g = graph_of(state)
      local ids = list_of(p, "id", "ids")
      if #ids == 0 then return false, "remove_node needs id or ids" end
      for _, id in ipairs(ids) do
        if not Graph.node(g, id) then return false, "no node " .. tostring(id) end
      end
      return true
    end,
    apply = function(state, p) run(state, { remove_nodes = list_of(p, "id", "ids") }) end,
  })

  define("move_nodes", {
    label = "Move",
    merge = function(p) return p.merge and ("nodegraph.move:" .. tostring(p.merge)) or nil end,
    validate = function(state, p)
      local g = graph_of(state)
      if p.positions then
        for _, pos in ipairs(p.positions) do
          if not Graph.node(g, pos.id) then return false, "no node " .. tostring(pos.id) end
          if type(pos.x) ~= "number" or type(pos.y) ~= "number" then return false, "a position needs x and y" end
        end
        return true
      end
      if type(p.dx) ~= "number" or type(p.dy) ~= "number" then return false, "move_nodes needs dx and dy" end
      local ids = list_of(p, "id", "ids")
      if #ids == 0 then return false, "move_nodes needs ids" end
      for _, id in ipairs(ids) do
        if not Graph.node(g, id) then return false, "no node " .. tostring(id) end
      end
      return true
    end,
    apply = function(state, p)
      local g = graph_of(state)
      local set = {}
      if p.positions then
        for _, pos in ipairs(p.positions) do
          set[#set + 1] = { node = pos.id, field = "x", value = pos.x }
          set[#set + 1] = { node = pos.id, field = "y", value = pos.y }
        end
      else
        for _, id in ipairs(list_of(p, "id", "ids")) do
          local node = Graph.node(g, id)
          set[#set + 1] = { node = id, field = "x", value = node.x + p.dx }
          set[#set + 1] = { node = id, field = "y", value = node.y + p.dy }
        end
      end
      run(state, { set = set })
    end,
  })

  define("connect", {
    label = "Connect",
    validate = function(state, p)
      local g = graph_of(state)
      if p.id ~= nil and (type(p.id) ~= "string" or Graph.wire(g, p.id) or Graph.node(g, p.id)) then
        return false, "id " .. tostring(p.id) .. " is taken or not a string"
      end
      return Edits.check_wire(g, types, p.from, p.to, { replace = p.replace })
    end,
    apply = function(state, p)
      local g = graph_of(state)
      p.id = p.id or Graph.fresh_id(g, "w")
      local patch = { add_wires = { { id = p.id, from = { node = p.from.node, port = p.from.port },
        to = { node = p.to.node, port = p.to.port } } }, remove_wires = {} }
      local b = Graph.node(g, p.to.node)
      local in_port = types:port(b.type, p.to.port, "input")
      if not in_port.multi then
        for _, wire in ipairs(Graph.inputs(g, b.id, p.to.port)) do
          table.insert(patch.remove_wires, wire.id)
        end
      end
      run(state, patch)
      return p.id
    end,
  })

  define("disconnect", {
    label = "Disconnect",
    validate = function(state, p)
      local g = graph_of(state)
      local ids = list_of(p, "id", "ids")
      if #ids == 0 then return false, "disconnect needs id or ids" end
      for _, id in ipairs(ids) do
        if not Graph.wire(g, id) then return false, "no wire " .. tostring(id) end
      end
      return true
    end,
    apply = function(state, p) run(state, { remove_wires = list_of(p, "id", "ids") }) end,
  })

  define("set_param", {
    label = function(p) return "Set " .. tostring(p.name) end,
    merge = function(p) return "nodegraph.param:" .. tostring(p.node) .. ":" .. tostring(p.name) end,
    validate = function(state, p)
      local node = Graph.node(graph_of(state), p.node)
      if not node then return false, "no node " .. tostring(p.node) end
      local def = types:get(node.type)
      for _, param in ipairs(def.params) do
        if param.name == p.name then
          local kind = param.type or "string"
          if kind == "choice" then
            for _, choice in ipairs(param.choices) do if choice == p.value then return true end end
            return false, tostring(p.value) .. " is not one of " .. p.name .. "'s choices"
          end
          if type(p.value) ~= kind then return false, p.name .. " takes a " .. kind end
          if kind == "number" and ((param.min and p.value < param.min) or (param.max and p.value > param.max)) then
            return false, p.name .. " is out of range"
          end
          return true
        end
      end
      return false, node.type .. " has no param " .. tostring(p.name)
    end,
    apply = function(state, p) run(state, { set = { { node = p.node, param = p.name, value = p.value } } }) end,
  })

  define("rename", {
    label = "Rename",
    validate = function(state, p)
      if not Graph.node(graph_of(state), p.node) then return false, "no node " .. tostring(p.node) end
      if p.title ~= nil and type(p.title) ~= "string" then return false, "a title is a string" end
      return true
    end,
    apply = function(state, p)
      local title = p.title
      if title == "" then title = nil end
      run(state, { set = { { node = p.node, field = "title", value = title } } })
    end,
  })

  define("tidy", {
    label = "Tidy layout",
    validate = function(state, p)
      local g = graph_of(state)
      for _, id in ipairs(p.ids or {}) do
        if not Graph.node(g, id) then return false, "no node " .. tostring(id) end
      end
      return #g.nodes > 0, "nothing to lay out"
    end,
    apply = function(state, p)
      local g = graph_of(state)
      local layout_opts = {}
      for key, value in pairs(opts.layout or {}) do layout_opts[key] = value end
      layout_opts.ids, layout_opts.origin = p.ids, p.origin
      local result = Layout.layered(g, types, layout_opts)
      local set = {}
      for _, pos in ipairs(result.positions) do
        set[#set + 1] = { node = pos.id, field = "x", value = pos.x }
        set[#set + 1] = { node = pos.id, field = "y", value = pos.y }
      end
      run(state, { set = set })
      return { crossings = result.crossings, layers = result.layers }
    end,
  })

  return { names = names, prefix = prefix }
end

return Edits
