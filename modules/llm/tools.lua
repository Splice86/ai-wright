-- Tools: the things a model is allowed to do, each with a name, a schema and a handler.
--
-- A model cannot touch the program. It can only ask for a tool by name with JSON arguments;
-- this registry checks the arguments against the tool's schema and runs the handler. The
-- usual handler dispatches one of the program's own commands, so a model acts through exactly
-- the path the player, a test and a replay use:
--
--   local Tools = require("modules.llm.tools")
--   local tools = Tools.from_commands(commands, {
--     give_item = {
--       description = "Give the player an item from the shop's stock.",
--       parameters = { type = "object", required = { "item" },
--         properties = { item = { type = "string" }, count = { type = "integer", minimum = 1 } } },
--     },
--   })
--   tools:add({ name = "roll", description = "Roll a die.",
--     parameters = { type = "object", properties = { sides = { type = "integer" } } },
--     handler = function(args) return { value = rng:int(1, args.sides or 6) } end })
--
--   local result, why = tools:call("give_item", { item = "potion" })
--
-- Nothing is exposed by default. `from_commands` takes an allow-list: only the commands
-- named in it become tools, and each must be described, because the description and the
-- schema are all the model knows.
--
-- Boundaries: pure Lua, no love.*. A handler returns plain data, or `nil, reason`; a
-- handler that raises is caught and reported as a failed call, never as a crash.
local Tools = {}
Tools.__index = Tools

--- An empty set of tools.
function Tools.new()
  return setmetatable({ tools = {} }, Tools)
end

local function type_ok(value, wanted)
  if wanted == "integer" then return type(value) == "number" and value == math.floor(value) end
  if wanted == "number" then return type(value) == "number" end
  if wanted == "string" then return type(value) == "string" end
  if wanted == "boolean" then return type(value) == "boolean" end
  if wanted == "array" or wanted == "object" then return type(value) == "table" end
  return true
end

--- Check `value` against a JSON-schema subset: type, required, properties, enum, items,
--- minimum, maximum. Returns true, or false and the first problem, naming the argument.
function Tools.check(value, schema, path)
  path = path or "arguments"
  if type(schema) ~= "table" then return true end
  if schema.type and not type_ok(value, schema.type) then
    return false, path .. ": expected " .. schema.type .. ", got " .. type(value)
  end
  if schema.enum then
    local found = false
    for _, allowed in ipairs(schema.enum) do if allowed == value then found = true end end
    if not found then return false, path .. ": must be one of " .. table.concat(schema.enum, ", ") end
  end
  if type(value) == "number" then
    if schema.minimum and value < schema.minimum then return false, path .. ": must be at least " .. schema.minimum end
    if schema.maximum and value > schema.maximum then return false, path .. ": must be at most " .. schema.maximum end
  end
  if schema.type == "object" and type(value) == "table" then
    for _, name in ipairs(schema.required or {}) do
      if value[name] == nil then return false, path .. "." .. name .. ": required" end
    end
    for name, sub in pairs(schema.properties or {}) do
      if value[name] ~= nil then
        local ok, why = Tools.check(value[name], sub, path .. "." .. name)
        if not ok then return false, why end
      end
    end
  elseif schema.type == "array" and type(value) == "table" and schema.items then
    for index, item in ipairs(value) do
      local ok, why = Tools.check(item, schema.items, path .. "[" .. index .. "]")
      if not ok then return false, why end
    end
  end
  return true
end

--- Add a tool: { name, description, parameters (JSON schema), handler(args, ctx) }.
function Tools:add(tool)
  assert(type(tool) == "table" and type(tool.name) == "string" and tool.name ~= "", "a tool needs a name")
  assert(type(tool.handler) == "function", "tool " .. tool.name .. " needs a handler")
  assert(tool.name:match("^[%w_%-]+$"), "tool names use letters, digits, _ and - only: " .. tool.name)
  self.tools[tool.name] = {
    name = tool.name, description = tool.description or "",
    parameters = tool.parameters, handler = tool.handler,
  }
  return self
end

--- Take a tool away; and ask whether one is there.
function Tools:remove(name) self.tools[name] = nil return self end
function Tools:has(name) return self.tools[name] ~= nil end

--- The names of the tools, sorted.
function Tools:names()
  local names = {}
  for name in pairs(self.tools) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- What the model is told: { { name, description, parameters } }, sorted by name.
function Tools:specs()
  local out = {}
  for index, name in ipairs(self:names()) do
    local tool = self.tools[name]
    out[index] = { name = tool.name, description = tool.description, parameters = tool.parameters }
  end
  return out
end

--- Copy every tool of another registry into this one.
function Tools:merge(other)
  for name, tool in pairs(other.tools) do self.tools[name] = tool end
  return self
end

--- Run a tool. Returns its result (true when the handler returned nothing), or nil and
--- why: an unknown tool, arguments that fail the schema, a refusal, or an error.
function Tools:call(name, arguments, ctx)
  local tool = self.tools[name]
  if not tool then return nil, "unknown tool: " .. tostring(name) end
  arguments = arguments or {}
  local ok, why = Tools.check(arguments, tool.parameters)
  if not ok then return nil, why end
  local called, result, reason = pcall(tool.handler, arguments, ctx)
  if not called then return nil, "tool " .. name .. " failed: " .. tostring(result) end
  if result == nil then
    if reason ~= nil then return nil, tostring(reason) end
    return true
  end
  return result
end

--- Tools that dispatch `modules.core.commands` commands. `allow` maps a command name to
--- { description, parameters }; only those commands are exposed. `opts.source` is recorded
--- on each command (default "agent"); `opts.tick` is a function giving the current tick.
function Tools.from_commands(commands, allow, opts)
  opts = opts or {}
  local tools = Tools.new()
  local names = {}
  for name in pairs(allow or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local spec = allow[name]
    assert(type(spec) == "table" and type(spec.description) == "string",
      "command " .. tostring(name) .. " needs a description to be offered as a tool")
    assert(commands:get(name), "no such command: " .. tostring(name))
    tools:add({
      name = name, description = spec.description, parameters = spec.parameters,
      handler = function(arguments)
        return commands:dispatch(name, arguments, {
          source = opts.source or "agent", tick = opts.tick and opts.tick() or nil,
        })
      end,
    })
  end
  return tools
end

return Tools
