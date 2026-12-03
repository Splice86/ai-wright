-- The conversation: what was said, and one request at a time to the default provider. No love.*: the kit's
-- client does its work on a worker thread (or, in a test, against a fake transport) and this polls it.
--
--   local chat = Chat.new({ kit = kit })        -- kit from LLM.setup
--   chat:send("Hello")                          -- true, or false and why
--   chat:update()                               -- every frame
--   chat.lines                                  -- { { who = "you" | "model" | "error", text } ... }
local LLM = require("modules.llm")

local Chat = {}
Chat.__index = Chat

function Chat.new(opts)
  return setmetatable({ kit = assert(opts.kit, "Chat.new needs a kit"), history = {}, lines = {},
    input = "", handle = nil, client = nil }, Chat)
end

function Chat:busy() return self.handle ~= nil end

--- Ask the default provider. Returns true, or false and why (nothing typed, still waiting, no provider).
function Chat:send(text)
  if self.handle then return false, "still waiting for the last reply" end
  if type(text) ~= "string" or text:match("^%s*$") then return false, "nothing to send" end
  local client, why = self.kit:client()
  if not client then return false, why end
  self.history[#self.history + 1] = LLM.Message.user(text)
  self.lines[#self.lines + 1] = { who = "you", text = text }
  local reply = { who = "model", text = "" }
  self.lines[#self.lines + 1] = reply
  self.client, self.reply = client, reply
  self.handle = client:chat({ messages = self.history, stream = true,
    on_delta = function(delta) if delta.type == "text" then reply.text = reply.text .. delta.text end end })
  return true
end

--- Collect what the worker produced. A finished reply joins the history; a failure is shown, not raised.
function Chat:update()
  if not self.handle then return end
  self.client:update()
  local handle = self.handle
  if not handle.done then return end
  self.handle = nil
  if handle.ok then
    self.reply.text = LLM.Message.text_of(handle.response.message)
    self.history[#self.history + 1] = handle.response.message
  else
    self.reply.who, self.reply.text = "error", tostring(handle.error and handle.error.message)
    table.remove(self.history)              -- the question goes unanswered: it can be asked again
  end
end

return Chat
