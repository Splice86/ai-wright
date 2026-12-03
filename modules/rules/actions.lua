-- Actions: the registry of what a flow's step may do. It is the allow-list: a step whose
-- `do` is not registered here fails validation and never runs. Nothing is registered by
-- default; the program registers the actions it wants, from the standard library
-- (`modules.rules.library`) or its own.
--
--   local Actions = require("modules.rules.actions")
--   local registry = Actions.new({ commands = commands })
--
--   -- synchronous: run returns the output (any value), or nil and why
--   registry:define("dice.roll", { description = "Roll a die.",
--     inputs = { sides = { type = "number", description = "faces, default 6" } },
--     outputs = { value = "the roll" },
--     run = function(input, ctx) return { value = rng:int(1, input.sides or 6) } end })
--
--   -- asynchronous: start returns a handle the runner polls once a frame
--   registry:define("wait", { async = true, inputs = { seconds = { type = "number", required = true } },
--     start = function(input, ctx)
--       local h = Actions.handle()
--       local due = ctx.now + input.seconds
--       function h:poll(now) if now >= due then self:finish({ waited = input.seconds }) end end
--       return h
--     end })
--
--   -- a program command as a step (dispatched with source = "system")
--   registry:command("door.lock", { description = "Lock the main door." })
--
--   -- a step the program cannot offer here, so a flow that uses it says why
--   registry:unavailable("camera.snapshot", "modules/video is not installed")
--
-- A handle is { done, ok, result, error = { code, message }, progress } with optional
-- `poll(handle, now)` (called once a frame until done) and `cancel(handle)`. `finish(result)`
-- and `fail(code, message)` set it done. ctx is { now, flow, run, step, emit(progress),
-- registry }; `emit` sets the step's live progress (streamed text, a percentage).
--
-- An action spec may also have `observe(fact)` (it is shown every fact fed to the engine:
-- an MQTT reply waiting to be matched) and `update(now)` (called once a frame: pump a client).
--
-- Boundaries: pure Lua, no love.*. The registry holds functions the program gave it; flows hold
-- only names.
local Actions = {}
Actions.__index = Actions

-- -- handles ---------------------------------------------------------------------

local Handle = {}
Handle.__index = Handle

function Handle:finish(result)
  if self.done then return false end
  self.done, self.ok, self.result = true, true, result
  return true
end

function Handle:fail(code, message)
  if self.done then return false end
  if message == nil then code, message = "failed", code end
  self.done, self.ok, self.error = true, false, { code = tostring(code), message = tostring(message) }
  return true
end

--- A new pending handle (see the header). `fields` are copied onto it.
function Actions.handle(fields)
  local h = setmetatable({ done = false, ok = false }, Handle)
  for key, value in pairs(fields or {}) do h[key] = value end
  return h
end

--- A handle that is already finished with `result`.
function Actions.done(result)
  local h = Actions.handle()
  h:finish(result)
  return h
end

--- A handle that has already failed.
function Actions.failed(code, message)
  local h = Actions.handle()
  h:fail(code, message)
  return h
end

-- -- the registry -------------------------------------------------------------------

--- opts.commands (a modules.core.commands, for `command`), opts.services (anything an
--- action wants from ctx.registry.services).
function Actions.new(opts)
  opts = opts or {}
  return setmetatable({ commands = opts.commands, services = opts.services or {}, specs = {},
    order = {}, missing_reasons = {} }, Actions)
end

--- Register an action. spec = { description?, inputs? = { name = { type?, required?,
--- description? } }, open_inputs? (any input name is allowed), outputs? = { name = text },
--- run(input, ctx) | async = true and start(input, ctx), observe?(fact), update?(now) }.
function Actions:define(name, spec)
  assert(type(name) == "string" and name:match("^[%w_%.%-]+$"), "an action name is letters, digits, _ . -")
  assert(type(spec) == "table", "Actions:define needs a spec")
  if spec.async then
    assert(type(spec.start) == "function", "async action " .. name .. " needs start(input, ctx)")
  else
    assert(type(spec.run) == "function", "action " .. name .. " needs run(input, ctx) (or async = true and start)")
  end
  if not self.specs[name] then self.order[#self.order + 1] = name end
  self.specs[name] = spec
  self.missing_reasons[name] = nil
  return self
end

--- Register a program command as a synchronous step: its output is the command's result.
--- spec may carry description, inputs, outputs.
function Actions:command(name, spec)
  spec = spec or {}
  local registry = self
  local def = {}
  for key, value in pairs(spec) do def[key] = value end
  if def.inputs == nil then def.open_inputs = true end
  def.run = function(input, ctx)
    local commands = registry.commands
    if not commands then return nil, "no commands to dispatch " .. name end
    local result, err = commands:dispatch(name, input, { source = "system", now = ctx.now })
    if result == nil then return nil, err or "refused" end
    return result
  end
  return self:define(name, def)
end

--- Record that an action is not offered, and why (a missing package, no camera configured).
--- A flow that uses it gets this reason in its validation problem.
function Actions:unavailable(name, why)
  if not self.specs[name] then self.missing_reasons[name] = tostring(why) end
  return self
end

function Actions:remove(name)
  if not self.specs[name] then return false end
  self.specs[name] = nil
  for index, existing in ipairs(self.order) do
    if existing == name then table.remove(self.order, index) break end
  end
  return true
end

function Actions:spec(name) return self.specs[name] end
function Actions:has(name) return self.specs[name] ~= nil end
function Actions:missing(name) return self.missing_reasons[name] end

--- The registered names, sorted.
function Actions:names()
  local out = {}
  for _, name in ipairs(self.order) do out[#out + 1] = name end
  table.sort(out)
  return out
end

--- Show a fact to every action that watches facts (in registration order).
function Actions:observe(fact)
  for _, name in ipairs(self.order) do
    local spec = self.specs[name]
    if spec and spec.observe then spec.observe(fact) end
  end
end

--- Once a frame: every action's `update(now)`, in registration order. A service shared by
--- several actions (one LLM client) is updated once.
function Actions:update(now)
  local seen = {}
  for _, name in ipairs(self.order) do
    local spec = self.specs[name]
    if spec and spec.update and not seen[spec.update] then
      seen[spec.update] = true
      spec.update(now)
    end
  end
end

--- What each action does, as text for an agent: name, description, inputs, outputs; then
--- the actions that are not available and why.
function Actions:describe()
  local lines = {}
  for _, name in ipairs(self:names()) do
    local spec = self.specs[name]
    lines[#lines + 1] = name .. (spec.async and " (async)" or "") .. (spec.description and (": " .. spec.description) or "")
    local inputs = {}
    local keys = {}
    for key in pairs(spec.inputs or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
      local input = spec.inputs[key]
      inputs[#inputs + 1] = key .. (type(input) == "table" and input.required and "*" or "")
        .. (type(input) == "table" and input.description and (" (" .. input.description .. ")") or "")
    end
    if #inputs > 0 then lines[#lines + 1] = "  with: " .. table.concat(inputs, "; ") end
    if spec.open_inputs and #inputs == 0 then lines[#lines + 1] = "  with: any fields (passed to the command)" end
    local outputs = {}
    keys = {}
    for key in pairs(spec.outputs or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do outputs[#outputs + 1] = key .. " (" .. tostring(spec.outputs[key]) .. ")" end
    if #outputs > 0 then lines[#lines + 1] = "  gives: " .. table.concat(outputs, "; ") end
  end
  local missing = {}
  for name in pairs(self.missing_reasons) do missing[#missing + 1] = name end
  table.sort(missing)
  for _, name in ipairs(missing) do lines[#lines + 1] = name .. ": not available: " .. self.missing_reasons[name] end
  return table.concat(lines, "\n")
end

return Actions
