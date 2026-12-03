-- Node types: what a kind of node is, as data. A registry of type definitions and port kinds.
--
-- A node type says what a node of that kind has: its input and output ports (each with a
-- name and a port kind), its parameters (name, type, default), a category for the add menu
-- and an optional width and colour. A port kind says what may plug into what, and the colour
-- its wires are drawn in. No type is named in code: a set of types is a folder of data files,
-- loaded and checked by `modules.core.content`.
--
--   local Types = require("modules.nodegraph.types")
--   local types = Types.new({ acyclic = true })
--   types:kind("flow", { color = { 0.43, 0.91, 0.72 } })
--   types:kind("text", { color = { 0.49, 0.70, 0.94 }, accepts = { "number" } })
--   types:add("fetch", {
--     title = "Fetch", category = "Data",
--     inputs = { { name = "in", kind = "flow" } },
--     outputs = { { name = "out", kind = "flow" }, { name = "body", kind = "text" } },
--     params = { { name = "url", type = "string", default = "" } },
--   })
--   types:load_dir("modules/program/content/node_types", fs)    -- one file per type
--   types:load_kinds("modules/program/content/port_kinds", fs)  -- one file per port kind
--   types:compatible("number", "text")  -> true      (text accepts number)
--
-- A type file:   return { title = "Fetch", category = "Data", inputs = {...}, outputs = {...},
--                         params = {...}, width = 180, color = { 0.3, 0.5, 0.9 } }
-- A port is      { name = "in", kind = "flow", multi = true? }  (multi: an input that takes
--                many wires; an input takes one by default, an output always many)
-- A param is     { name = "url", type = "string"|"number"|"boolean"|"choice", default = ...,
--                  choices = { ... } (choice), min = n?, max = n? (number), label = "URL"? }
-- A kind file:   return { color = { r, g, b }, accepts = { "other_kind", ... }? }
-- The kind "any" is built in: it plugs into, and accepts, everything.
--
-- `types:size(type_id)` is the card's size in world units, which the editor draws and the
-- layout spaces by, so both agree; `types:port(type_id, name)` finds a port and its side.
--
-- Boundaries: pure Lua, no love.*. Content files are data only (no functions). The registry
-- is the caller's value, not module state.
local Content = require("modules.core.content")

local Types = {}
Types.__index = Types

--: Card metrics in world units. The editor and the layout both read these.
Types.metrics = { width = 160, header = 26, row = 20, pad = 6 }

local PARAM_TYPES = { string = true, number = true, boolean = true, choice = true }

local function check_ports(list, side)
  local seen = {}
  for index, port in ipairs(list) do
    if type(port) ~= "table" then return false, side .. "[" .. index .. "] must be a table" end
    if type(port.name) ~= "string" or port.name == "" then
      return false, side .. "[" .. index .. "] needs a name"
    end
    if seen[port.name] then return false, side .. " has two ports named " .. port.name end
    seen[port.name] = true
    if port.kind ~= nil and type(port.kind) ~= "string" then
      return false, side .. "." .. port.name .. ".kind must be a string"
    end
  end
  return true
end

local function check_params(list)
  local seen = {}
  for index, param in ipairs(list) do
    if type(param) ~= "table" or type(param.name) ~= "string" or param.name == "" then
      return false, "params[" .. index .. "] needs a name"
    end
    if seen[param.name] then return false, "two params named " .. param.name end
    seen[param.name] = true
    local kind = param.type or "string"
    if not PARAM_TYPES[kind] then return false, "param " .. param.name .. ": unknown type " .. tostring(kind) end
    if kind == "choice" and (type(param.choices) ~= "table" or #param.choices == 0) then
      return false, "param " .. param.name .. ": a choice needs choices"
    end
    if param.default ~= nil then
      local want = (kind == "choice") and type(param.choices[1]) or kind
      if type(param.default) ~= want then
        return false, "param " .. param.name .. ": default must be a " .. want
      end
    end
  end
  return true
end

local function check_type(def)
  local ok, why = check_ports(def.inputs, "inputs")
  if not ok then return false, why end
  ok, why = check_ports(def.outputs, "outputs")
  if not ok then return false, why end
  return check_params(def.params)
end

--- opts.acyclic (refuse wires that close a cycle, default false), opts.kinds = { name = {color,
--- accepts} }, opts.types = { id = def }. Returns the registry.
function Types.new(opts)
  opts = opts or {}
  local content = Content.new()
  content:kind("node_type", {
    fields = {
      title = { type = "string", optional = true },
      category = { type = "string", default = "General" },
      description = { type = "string", optional = true },
      inputs = { type = "list", default = {} },
      outputs = { type = "list", default = {} },
      params = { type = "list", default = {} },
      width = { type = "number", optional = true, min = 40 },
      color = { type = "table", optional = true },
    },
    check = check_type,
  })
  content:kind("port_kind", {
    fields = {
      color = { type = "table", optional = true },
      accepts = { type = "list", of = "string", default = {} },
      label = { type = "string", optional = true },
    },
  })
  local self = setmetatable({ content = content, acyclic = opts.acyclic == true }, Types)
  self:kind("any", { color = { 0.6, 0.64, 0.7 } })
  for _, name in ipairs(Types.sorted_keys(opts.kinds or {})) do self:kind(name, opts.kinds[name]) end
  for _, id in ipairs(Types.sorted_keys(opts.types or {})) do self:add(id, opts.types[id]) end
  return self
end

--- The keys of a table, sorted as strings: the one iteration order everything here uses.
function Types.sorted_keys(map)
  local keys = {}
  for key in pairs(map) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

--- Declare a port kind. Returns the stored definition, or nil and the errors.
function Types:kind(name, def)
  return self.content:add("port_kind", name, def or {})
end

--- Add a node type. Returns the stored definition (defaults filled in), or nil and the errors.
function Types:add(id, def)
  return self.content:add("node_type", id, def)
end

--- Load every `*.lua` file under `dir` as a node type (the file name is the id). `fs` is
--- `require("modules.core.fs").love()` or `Fs.memory{...}`. Returns count, errors.
function Types:load_dir(dir, fs)
  return self.content:load_dir("node_type", dir, fs)
end

--- Load every `*.lua` file under `dir` as a port kind. Returns count, errors.
function Types:load_kinds(dir, fs)
  return self.content:load_dir("port_kind", dir, fs)
end

--- Every load and validation error so far, as `modules.core.content` reports them.
function Types:errors()
  return self.content:errors()
end

--- The type definition, or nil and why.
function Types:get(id)
  return self.content:get("node_type", id)
end

--- Is there a node type with this id?
function Types:has(id)
  return self.content:has("node_type", id)
end

--- Every node type id, sorted.
function Types:ids()
  return self.content:ids("node_type")
end

--- The port kind definition (unknown kinds read as "any"'s).
function Types:kind_def(name)
  return self.content:get("port_kind", name or "any") or self.content:get("port_kind", "any")
end

--- The colour wires and port dots of this kind are drawn in.
function Types:kind_color(name)
  local def = self:kind_def(name)
  return def.color or { 0.6, 0.64, 0.7 }
end

--- May an output of kind `from` plug into an input of kind `to`?
function Types:compatible(from, to)
  from, to = from or "any", to or "any"
  if from == to or from == "any" or to == "any" then return true end
  local def = self.content:get("port_kind", to)
  if def then
    for _, accepted in ipairs(def.accepts or {}) do
      if accepted == from then return true end
    end
  end
  return false
end

--- A port of a type by name: the port table, its side ("input"|"output") and its index.
--- `side` narrows the search. Returns nil when there is no such port.
function Types:port(type_id, name, side)
  local def = self:get(type_id)
  if not def then return nil end
  if side ~= "output" then
    for index, port in ipairs(def.inputs) do
      if port.name == name then return port, "input", index end
    end
  end
  if side ~= "input" then
    for index, port in ipairs(def.outputs) do
      if port.name == name then return port, "output", index end
    end
  end
  return nil
end

--- The parameter values of a new node of this type: every default, overridden by `given`.
function Types:defaults(type_id, given)
  local def = self:get(type_id)
  local out = {}
  if def then
    for _, param in ipairs(def.params) do
      if param.default ~= nil then
        out[param.name] = param.default
      elseif param.type == "number" then
        out[param.name] = 0
      elseif param.type == "boolean" then
        out[param.name] = false
      elseif param.type == "choice" then
        out[param.name] = param.choices[1]
      else
        out[param.name] = ""
      end
    end
  end
  for key, value in pairs(given or {}) do out[key] = value end
  return out
end

--- The card of a node of this type, in world units: width, height. Rows are the port rows
--- (the longer side) and one row per parameter.
function Types:size(type_id)
  local m = Types.metrics
  local def = self:get(type_id)
  if not def then return m.width, m.header + m.row + m.pad * 2 end
  local rows = math.max(#def.inputs, #def.outputs, 1) + #def.params
  return def.width or m.width, m.header + rows * m.row + m.pad
end

--- The categories and the type ids in each, sorted: what an add-node menu offers.
--- Returns { { name = "Data", types = { "fetch", ... } }, ... }.
function Types:categories()
  local by = {}
  for _, id in ipairs(self:ids()) do
    local category = self:get(id).category or "General"
    by[category] = by[category] or {}
    table.insert(by[category], id)
  end
  local out = {}
  for _, name in ipairs(Types.sorted_keys(by)) do out[#out + 1] = { name = name, types = by[name] } end
  return out
end

return Types
