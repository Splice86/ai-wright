-- Behaviour trees: what an AI does, written as data.
--
-- A tree says how a creature decides: try this, else that; do these in order; wait; repeat.
-- The tree is content (it lives in the creature's data file, or its own). The actions and
-- conditions it names are small functions a system registers once. A new creature with a
-- new mind is then a new data file, and no code names a particular creature.
--
--   -- modules/program/content/behaviors/guard.lua
--   return { type = "selector", children = {
--     { type = "sequence", children = {
--       { type = "condition", name = "sees_player" },
--       { type = "action", name = "chase", params = { speed = 90 } },
--     } },
--     { type = "sequence", children = {
--       { type = "action", name = "walk_to_post" },
--       { type = "wait", seconds = 2 },
--     } },
--   } }
--
--   local Behavior = require("modules.core.behavior")
--   local ai = Behavior.new()
--   ai:condition("sees_player", function(ctx) return ctx.world:can_see(ctx.id, ctx.player) end)
--   ai:action("chase", function(ctx, params, dt) ... return "running" end)       -- "success" | "failure" | "running"
--   local ok, errors = ai:check(tree)            -- at content load: unknown names, bad shapes
--
--   -- per entity, per step: `memory` is a plain table kept in the entity's state
--   local status = ai:tick(tree, entity.ai_memory, ctx, dt)
--
-- Nodes: `sequence` (all, in order), `selector` (first that works), `parallel` (all at
-- once; `success = "all" | "any"`), `invert`, `succeed`, `repeat` (`times`, or forever),
-- `cooldown` (`seconds` between runs of its child), `wait` (`seconds`), `condition`,
-- `action`. A node that is still `running` is resumed where it left off next tick.
--
-- Boundaries: pure Lua, no love.*. The tree holds no functions and the memory holds no
-- references, so both save with the program and replay exactly. `ctx` is whatever the system
-- passes: the module never looks inside it.
local Behavior = {}
Behavior.__index = Behavior

local COMPOSITES = { sequence = true, selector = true, parallel = true }
local DECORATORS = { invert = true, succeed = true, ["repeat"] = true, cooldown = true }
local LEAVES = { condition = true, action = true, wait = true }

function Behavior.new()
  return setmetatable({ actions = {}, conditions = {} }, Behavior)
end

--- Register an action: fn(ctx, params, dt, memory) -> "success" | "failure" | "running".
--- `memory` is this node's own plain table, kept while it runs and cleared when it ends.
function Behavior:action(name, fn)
  assert(type(name) == "string" and type(fn) == "function", "Behavior:action needs a name and a function")
  self.actions[name] = fn
  return self
end

--- Register a condition: fn(ctx, params) -> true | false.
function Behavior:condition(name, fn)
  assert(type(name) == "string" and type(fn) == "function", "Behavior:condition needs a name and a function")
  self.conditions[name] = fn
  return self
end

--- Is this a tree this instance can run? Returns true, or false and a list of
--- { path, error }. Call it when content loads.
function Behavior:check(tree)
  local errors = {}
  local function walk(node, path)
    if type(node) ~= "table" or type(node.type) ~= "string" then
      errors[#errors + 1] = { path = path, error = "a node needs a type" }
      return
    end
    local kind = node.type
    if COMPOSITES[kind] then
      if type(node.children) ~= "table" or #node.children == 0 then
        errors[#errors + 1] = { path = path, error = kind .. " needs children" }
      else
        for index, child in ipairs(node.children) do walk(child, path .. "." .. index) end
      end
    elseif DECORATORS[kind] then
      if type(node.child) ~= "table" then errors[#errors + 1] = { path = path, error = kind .. " needs a child" }
      else walk(node.child, path .. ".1") end
      if kind == "cooldown" and type(node.seconds) ~= "number" then errors[#errors + 1] = { path = path, error = "cooldown needs seconds" } end
    elseif kind == "action" then
      if not self.actions[node.name] then errors[#errors + 1] = { path = path, error = "no action named " .. tostring(node.name) } end
    elseif kind == "condition" then
      if not self.conditions[node.name] then errors[#errors + 1] = { path = path, error = "no condition named " .. tostring(node.name) } end
    elseif kind == "wait" then
      if type(node.seconds) ~= "number" then errors[#errors + 1] = { path = path, error = "wait needs seconds" } end
    elseif not LEAVES[kind] then
      errors[#errors + 1] = { path = path, error = "unknown node type " .. kind }
    end
  end
  walk(tree, "root")
  return #errors == 0, errors
end

local run

--- Forget everything remembered under a path: a branch that was abandoned must start
--- fresh the next time it is entered.
local function forget(memory, path)
  local prefix = path .. "."
  for key in pairs(memory) do
    if key == path or key:sub(1, #prefix) == prefix then memory[key] = nil end
  end
end

local function composite(self, node, memory, ctx, dt, path)
  local kind = node.type
  if kind == "parallel" then
    local succeeded, failed, running = 0, 0, 0
    for index, child in ipairs(node.children) do
      local status = run(self, child, memory, ctx, dt, path .. "." .. index)
      if status == "success" then succeeded = succeeded + 1 elseif status == "failure" then failed = failed + 1 else running = running + 1 end
    end
    local need_all = node.success ~= "any"
    if need_all and failed > 0 then forget(memory, path) return "failure" end
    if not need_all and succeeded > 0 then forget(memory, path) return "success" end
    if running > 0 then return "running" end
    forget(memory, path)
    return need_all and "success" or "failure"
  end
  local stop_on = kind == "sequence" and "failure" or "success"
  local start = memory[path] or 1
  for index = start, #node.children do
    local status = run(self, node.children[index], memory, ctx, dt, path .. "." .. index)
    if status == "running" then
      memory[path] = index                               -- resume here next tick
      return "running"
    end
    if status == stop_on then
      forget(memory, path)
      return status
    end
  end
  forget(memory, path)
  return kind == "sequence" and "success" or "failure"
end

run = function(self, node, memory, ctx, dt, path)
  local kind = node.type
  if COMPOSITES[kind] then
    return composite(self, node, memory, ctx, dt, path)
  elseif kind == "condition" then
    return self.conditions[node.name](ctx, node.params or {}) and "success" or "failure"
  elseif kind == "action" then
    local own = memory[path] or {}
    memory[path] = own
    local status = self.actions[node.name](ctx, node.params or {}, dt, own) or "success"
    if status ~= "running" then memory[path] = nil end
    return status
  elseif kind == "wait" then
    local left = (memory[path] or node.seconds) - dt
    if left > 0 then memory[path] = left return "running" end
    memory[path] = nil
    return "success"
  elseif kind == "invert" then
    local status = run(self, node.child, memory, ctx, dt, path .. ".1")
    if status == "running" then return status end
    return status == "success" and "failure" or "success"
  elseif kind == "succeed" then
    local status = run(self, node.child, memory, ctx, dt, path .. ".1")
    return status == "running" and "running" or "success"
  elseif kind == "repeat" then
    local status = run(self, node.child, memory, ctx, dt, path .. ".1")
    if status == "running" then return "running" end
    if status == "failure" then memory[path] = nil return "failure" end
    if not node.times then return "running" end          -- forever: one pass per tick
    local done = (memory[path] or 0) + 1
    if done >= node.times then memory[path] = nil return "success" end
    memory[path] = done
    return "running"
  elseif kind == "cooldown" then
    -- Kept under its own key, so a parent finishing (and forgetting its branch) does not
    -- reset the cooldown, and measured against the tree's clock, so it runs down whether
    -- or not this node is visited.
    local key = "@cooldown:" .. path
    local now = memory["@time"] or 0
    if memory[key] and now < memory[key] then return "failure" end
    local status = run(self, node.child, memory, ctx, dt, path .. ".1")
    if status ~= "running" then memory[key] = now + node.seconds end
    return status
  end
  error("behavior: unknown node type " .. tostring(kind))
end

--- Run the tree for one step. `memory` is a plain table you keep per entity (start with
--- `{}`). Returns "success", "failure" or "running".
function Behavior:tick(tree, memory, ctx, dt)
  dt = dt or 0
  memory["@time"] = (memory["@time"] or 0) + dt
  return run(self, tree, memory, ctx, dt, "root")
end

return Behavior
