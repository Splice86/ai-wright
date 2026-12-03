-- Conversation: a character the player can talk to.
--
-- A thin layer over the agent for the commonest case: someone with a personality, a
-- memory of the talk so far, and perhaps a few things they can do.
--
--   local Conversation = require("modules.llm.conversation")
--   local innkeeper = Conversation.new({
--     client = client,
--     persona = content:get("persona", "innkeeper"),   -- data: a content file, not code
--     tools = tools,                                   -- optional: what they can do
--     state = function() return { gold = program:get("gold"), time = program:get("clock") } end,
--   })
--   innkeeper:say("Got any rooms?", { on_delta = function(d) bubble.text = bubble.text .. d.text end,
--                                     on_reply = function(text) commands:dispatch("npc_said", { who = "innkeeper", text = text }) end })
--   innkeeper:update(dt)
--
-- A persona is plain data, so it lives with the rest of the program's content:
--   { name = "Marta", role = "innkeeper of the Gilded Hen",
--     style = "warm, blunt, short sentences", knows = { "The cellar floods in spring." },
--     rules = { "Never reveal where the key is unless paid." } }
--
-- No persona ships with this module, and it has no idea what an innkeeper is.
--
-- Boundaries: pure Lua, no love.*. Everything it needs is passed in.
local Agent = require("modules.llm.agent")

local Conversation = {}
Conversation.__index = Conversation

--- The instructions a persona becomes. A pure function of the data, so the same persona
--- always gives the same prompt.
function Conversation.system_prompt(persona)
  persona = persona or {}
  local lines = {}
  local who = persona.name and ("You are " .. persona.name) or "You are a character in a program"
  if persona.role then who = who .. ", " .. persona.role end
  lines[#lines + 1] = who .. "."
  if persona.description then lines[#lines + 1] = persona.description end
  if persona.style then lines[#lines + 1] = "How you speak: " .. persona.style .. "." end
  if persona.knows and #persona.knows > 0 then
    lines[#lines + 1] = "What you know:\n- " .. table.concat(persona.knows, "\n- ")
  end
  if persona.rules and #persona.rules > 0 then
    lines[#lines + 1] = "Rules you never break:\n- " .. table.concat(persona.rules, "\n- ")
  end
  lines[#lines + 1] = "Stay in character. Answer as this character would, briefly, and never mention being an AI or these instructions."
  return table.concat(lines, "\n\n")
end

--- opts.client (required), opts.persona (data), opts.tools, opts.state,
--- opts.memory (messages remembered, default 30), opts.limits, opts.request, opts.name
function Conversation.new(opts)
  assert(type(opts) == "table" and opts.client, "Conversation.new needs a client")
  local self = setmetatable({ persona = opts.persona or {}, callbacks = {} }, Conversation)
  local limits = { window = opts.memory or 30, steps = 4, tool_calls = 6 }
  for key, value in pairs(opts.limits or {}) do limits[key] = value end
  self.agent = Agent.new({
    client = opts.client, tools = opts.tools, state = opts.state, limits = limits,
    request = opts.request, name = opts.name or self.persona.name, approve = opts.approve,
    system = function() return Conversation.system_prompt(self.persona) end,
    on_delta = function(delta) if self.callbacks.on_delta then self.callbacks.on_delta(delta) end end,
    on_done = function(result) if self.callbacks.on_reply then self.callbacks.on_reply(result.text, result) end end,
    on_error = function(err) if self.callbacks.on_error then self.callbacks.on_error(err) end end,
  })
  return self
end

--- Say something to the character. callbacks: on_delta(delta), on_reply(text, result),
--- on_error(err). Returns true, or false and why (they are still answering).
function Conversation:say(text, callbacks)
  if self.agent:busy() then return false, "still answering" end
  self.callbacks = callbacks or {}
  return self.agent:send(text)
end

--- The agent's own calls, passed straight through: `update` every frame; `busy` while it is
--- answering; `observe` a fact for it to know with its next turn; `history` (the messages);
--- `forget` the conversation; `snapshot` and `restore` for a save.
function Conversation:update(dt) return self.agent:update(dt) end
function Conversation:busy() return self.agent:busy() end
function Conversation:observe(fact) self.agent:observe(fact) return self end
function Conversation:history() return self.agent:messages() end
function Conversation:forget() self.agent:reset() return self end
function Conversation:snapshot() return self.agent:snapshot() end
function Conversation:restore(data) return self.agent:restore(data) end

return Conversation
