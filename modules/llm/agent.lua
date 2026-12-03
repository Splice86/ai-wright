-- Agent: the loop that lets a model work towards something, one frame at a time.
--
-- A model answers once. An agent keeps going: it asks the model, runs the tools the model
-- asks for, shows it the results and asks again, until the model answers in words or a
-- limit stops it. A game master, a shopkeeper who can actually hand over goods, a director
-- that watches the battle and sends reinforcements: each is this loop with different
-- instructions and different tools.
--
--   local Agent = require("modules.llm.agent")
--   local agent = Agent.new({
--     client = client,                               -- modules.llm.client, or a transcript's
--     system = "You are the game master of a dungeon crawl. Keep it fair.",
--     tools = Tools.from_commands(commands, allowed), -- what it may do: the program's own commands
--     state = function() return program:snapshot() end,  -- what it may know, as data
--     limits = { steps = 6, tool_calls = 12, seconds = 60 },
--     on_delta = function(delta) hud.line = hud.line .. delta.text end,
--     on_done = function(result) commands:dispatch("narrate", { text = result.text }) end,
--   })
--   agent:watch(bus, { "enemy_killed", "door_opened" })   -- facts become observations
--   agent:send("The party enters the crypt.")
--   -- every frame
--   agent:update(dt)
--
-- It never blocks: `update` polls the client and does a bounded amount of work. It never
-- touches the program directly: a tool is the only way out, and a tool is a command. It always
-- stops: steps, tool calls, seconds and output tokens are all limited, and running into a
-- limit is reported, not hidden.
--
-- Boundaries: pure Lua, no love.*. The client, the tools, the event bus and the state
-- provider are passed in; the agent knows nothing about any program. `snapshot`/`restore`
-- are JSON-safe, so a conversation saves with the program.
local json = require("modules.core.json")
local Message = require("modules.llm.message")

local Agent = {}
Agent.__index = Agent

local DEFAULT_LIMITS = { steps = 8, tool_calls = 16, seconds = 120, window = 40 }

--- opts.client (required), opts.system (a string, or a function returning one),
--- opts.tools (a `modules.llm.tools` registry), opts.state (function() -> table),
--- opts.limits = { steps, tool_calls, seconds, output_tokens, window (messages kept) },
--- opts.approve(call) -> true | false, reason: a gate before a tool runs,
--- opts.summarize(messages) -> text: called with the messages a full window drops,
--- opts.stream (default true), opts.request (extra fields for every request: model,
--- temperature, max_tokens), opts.name,
--- callbacks: on_delta(delta), on_message(message), on_tool_call(call),
--- on_tool_result(call, result, err), on_done(result), on_error(err)
function Agent.new(opts)
  assert(type(opts) == "table" and opts.client, "Agent.new needs a client")
  local limits = {}
  for key, value in pairs(DEFAULT_LIMITS) do limits[key] = value end
  for key, value in pairs(opts.limits or {}) do limits[key] = value end
  local self = setmetatable({
    name = opts.name or "agent",
    client = opts.client, system = opts.system, tools = opts.tools, state_fn = opts.state,
    limits = limits, approve = opts.approve, summarize = opts.summarize,
    stream = opts.stream ~= false, request = opts.request or {},
    on_delta = opts.on_delta, on_message = opts.on_message, on_tool_call = opts.on_tool_call,
    on_tool_result = opts.on_tool_result, on_done = opts.on_done, on_error = opts.on_error,
    history = {}, summary = nil, observations = {}, watches = {},
    phase = "idle", handle = nil, steps = 0, tool_calls = 0, seconds = 0, output_tokens = 0,
    last_result = nil, last_error = nil,
  }, Agent)
  return self
end

--- "idle" | "waiting" (for the model) | "done" | "error". Tools run inside `update`.
function Agent:status() return self.phase end
function Agent:busy() return self.phase == "waiting" end

--- Note something the agent should know before it next speaks: a string, or a table that
--- is written as JSON. Observations are bounded (the oldest are dropped past 50).
function Agent:observe(fact)
  local text = type(fact) == "string" and fact or json.encode(fact)
  self.observations[#self.observations + 1] = text
  if #self.observations > 50 then table.remove(self.observations, 1) end
  return self
end

--- Turn facts on a `modules.core.events` bus into observations. `names` is the list of
--- facts to hear; `describe(name, payload) -> string | nil` words them (default: the name
--- and the payload as JSON; return nil to ignore one).
function Agent:watch(bus, names, describe)
  local scope = self            -- the agent itself: unique, and nothing to keep in a module
  for _, name in ipairs(names) do
    bus:on(name, function(payload)
      local text
      if describe then text = describe(name, payload) else text = name .. " " .. json.encode(json.object(payload)) end
      if text then self:observe(text) end
    end, { scope = scope })
  end
  self.watches[#self.watches + 1] = { bus = bus, scope = scope }
  return self
end

--- Stop hearing every bus this agent watches.
function Agent:unwatch()
  for _, watch in ipairs(self.watches) do watch.bus:clear(nil, watch.scope) end
  self.watches = {}
  return self
end

local function system_text(self)
  local system = self.system
  if type(system) == "function" then system = system() end
  local parts = {}
  if system and system ~= "" then parts[#parts + 1] = system end
  if self.summary then parts[#parts + 1] = "Earlier in this conversation: " .. self.summary end
  if self.state_fn then
    local ok, state = pcall(self.state_fn)
    if ok and state ~= nil then parts[#parts + 1] = "Current state (JSON): " .. json.encode(state) end
  end
  return table.concat(parts, "\n\n")
end

--- Keep the history inside the window without cutting a tool call from its result: drop
--- whole turns from the front, a turn starting at a user message.
local function trim(self)
  local window = self.limits.window
  if not window or #self.history <= window then return end
  local cut = #self.history - window
  while cut < #self.history and self.history[cut + 1].role ~= "user" do cut = cut + 1 end
  if cut >= #self.history then return end
  local dropped = {}
  for index = 1, cut do dropped[index] = self.history[index] end
  local kept = {}
  for index = cut + 1, #self.history do kept[#kept + 1] = self.history[index] end
  self.history = kept
  if self.summarize then
    local ok, text = pcall(self.summarize, dropped, self.summary)
    if ok and type(text) == "string" then self.summary = text end
  end
end

local function fail(self, code, message)
  self.phase, self.handle = "error", nil
  self.last_error = { code = code, message = message, steps = self.steps, tool_calls = self.tool_calls }
  if self.on_error then self.on_error(self.last_error) end
end

local function ask(self)
  if self.steps >= self.limits.steps then
    return fail(self, "step_limit", "stopped after " .. self.steps .. " steps without a final answer")
  end
  self.steps = self.steps + 1
  local messages = {}
  local system = system_text(self)
  if system ~= "" then messages[1] = Message.system(system) end
  for _, message in ipairs(self.history) do messages[#messages + 1] = message end
  local request = { messages = messages, stream = self.stream, on_delta = self.on_delta }
  if self.tools then
    local specs = self.tools:specs()
    if #specs > 0 then request.tools = specs end
  end
  for key, value in pairs(self.request) do request[key] = value end
  self.handle = self.client:chat(request)
  self.phase = "waiting"
end

--- Say something to the agent and start it working. `input` is a string, a message, or a
--- list of strings and parts (text and images). Pending observations go with it.
--- Returns true, or false and why (it is still working on the last thing).
function Agent:send(input)
  if self.phase == "waiting" then return false, "the agent is still working" end
  local message
  if type(input) == "table" and input.role then
    message = input
  elseif type(input) == "table" then
    message = Message.user(input)
  else
    message = Message.user(tostring(input))
  end
  if #self.observations > 0 then
    local note = "Since you last spoke:\n- " .. table.concat(self.observations, "\n- ")
    table.insert(message.content, 1, Message.text(note))
    self.observations = {}
  end
  self.history[#self.history + 1] = message
  trim(self)
  self.steps, self.tool_calls, self.seconds, self.output_tokens = 0, 0, 0, 0
  self.last_result, self.last_error = nil, nil
  ask(self)
  return true
end

local function run_tools(self, calls)
  local results = {}
  for _, call in ipairs(calls) do
    self.tool_calls = self.tool_calls + 1
    if self.on_tool_call then self.on_tool_call(call) end
    local result, why
    if self.tool_calls > self.limits.tool_calls then
      why = "tool call limit reached"
    else
      local allowed, reason = true, nil
      if self.approve then allowed, reason = self.approve(call) end
      if allowed == false then
        why = "not allowed: " .. tostring(reason or "refused")
      elseif not self.tools then
        why = "no tools are available"
      else
        result, why = self.tools:call(call.name, call.arguments, { agent = self, call = call })
      end
    end
    if self.on_tool_result then self.on_tool_result(call, result, why) end
    if result == nil then
      results[#results + 1] = Message.tool_result(call.id, call.name, { error = why }, true)
    else
      results[#results + 1] = Message.tool_result(call.id, call.name, result, false)
    end
  end
  return results
end

--- Advance the loop. Call once per frame, after `client:update`. Returns the status.
function Agent:update(dt)
  if self.phase ~= "waiting" then return self.phase end
  self.seconds = self.seconds + (dt or 0)
  local handle = self.handle
  if not handle.done then
    if self.seconds > self.limits.seconds then
      self.client:cancel(handle)
      fail(self, "time_limit", "stopped after " .. self.limits.seconds .. " seconds")
    end
    return self.phase
  end
  if not handle.ok then
    fail(self, handle.error.code, handle.error.message)
    return self.phase
  end

  local response = handle.response
  local message = response.message
  self.history[#self.history + 1] = message
  if self.on_message then self.on_message(message) end
  self.output_tokens = self.output_tokens + (response.usage and response.usage.output or 0)

  local calls = Message.tool_calls(message)
  if #calls == 0 then
    self.phase, self.handle = "done", nil
    self.last_result = { text = Message.text_of(message), message = message, finish = response.finish,
      steps = self.steps, tool_calls = self.tool_calls }
    if self.on_done then self.on_done(self.last_result) end
    return self.phase
  end

  local over = self.tool_calls + #calls > self.limits.tool_calls
  self.history[#self.history + 1] = Message.tool(run_tools(self, calls))
  if over then
    fail(self, "tool_call_limit", "stopped after " .. self.limits.tool_calls .. " tool calls")
  elseif self.limits.output_tokens and self.output_tokens > self.limits.output_tokens then
    fail(self, "token_limit", "stopped after " .. self.output_tokens .. " output tokens")
  else
    ask(self)
  end
  return self.phase
end

--- Stop the current turn. The history keeps what was said so far.
function Agent:cancel()
  if self.phase ~= "waiting" then return false end
  self.client:cancel(self.handle)
  fail(self, "cancelled", "cancelled")
  return true
end

--- Forget the conversation (not the instructions, tools or limits).
function Agent:reset()
  if self.phase == "waiting" then self.client:cancel(self.handle) end
  self.history, self.summary, self.observations = {}, nil, {}
  self.phase, self.handle, self.last_result, self.last_error = "idle", nil, nil, nil
  return self
end

--- The conversation so far (a list of messages); the last finished turn's result; and the
--- last error, if the last turn failed.
function Agent:messages() return self.history end
function Agent:result() return self.last_result end
function Agent:error() return self.last_error end

--- The conversation as data: messages, summary and pending observations. A turn in flight
--- is not saved; restore gives an agent that is idle.
function Agent:snapshot()
  local messages = {}
  local count = #self.history
  -- A turn cut off mid-way would leave a tool call without its result.
  while count > 0 and self.phase == "waiting" and self.history[count].role ~= "user" do count = count - 1 end
  if self.phase == "waiting" and count > 0 then count = count - 1 end
  for index = 1, count do messages[index] = self.history[index] end
  local observations = {}
  for index, text in ipairs(self.observations) do observations[index] = text end
  return { version = 1, name = self.name, messages = messages, summary = self.summary, observations = observations }
end

--- Take a conversation `snapshot` gave. A turn in flight is cancelled. Returns true, or false and why not.
function Agent:restore(data)
  if type(data) ~= "table" or type(data.messages) ~= "table" then return false, "not an agent snapshot" end
  for index, message in ipairs(data.messages) do
    local ok, why = Message.check(message)
    if not ok then return false, "message " .. index .. ": " .. why end
  end
  if self.phase == "waiting" then self.client:cancel(self.handle) end
  self.history = {}
  for index, message in ipairs(data.messages) do self.history[index] = message end
  self.summary = data.summary
  self.observations = {}
  for index, text in ipairs(data.observations or {}) do self.observations[index] = text end
  self.phase, self.handle = "idle", nil
  return true
end

return Agent
