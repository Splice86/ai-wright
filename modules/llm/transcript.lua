-- Transcripts: record what a model said, and play it back with no model at all.
--
-- A test of an agent must not need a network, and must give the same answer every run. So
-- an exchange is recorded once and replayed: `transcript:client()` is a stand-in for a
-- real client that answers each `chat` with the next recorded reply.
--
--   local Transcript = require("modules.llm.transcript")
--   local Message = require("modules.llm.message")
--
--   local script = Transcript.new()
--   script:reply({ Message.tool_call("c1", "give_item", { item = "potion" }) })   -- the model asks for a tool
--   script:reply("Here you go.")                                                 -- then answers
--   local agent = Agent.new({ client = script:client(), tools = tools })
--
--   -- or record a real session once, save it, and replay it forever:
--   local recording = Transcript.new()
--   local client = recording:record(real_client)
--   ...
--   Persist.write(path, recording:to_table())
--
-- Boundaries: pure Lua, no love.*. A transcript holds neutral replies (`modules.llm.message`
-- shapes), never a wire format and never a key, so it is safe to commit beside a test.
local Message = require("modules.llm.message")

local Transcript = {}
Transcript.__index = Transcript

function Transcript.new()
  return setmetatable({ entries = {} }, Transcript)
end

--- Script the next reply: a string, a list of parts, or a full `{ message, finish, usage }`.
function Transcript:reply(reply, usage)
  local response
  if type(reply) == "string" then
    response = { message = Message.assistant(reply), finish = "stop" }
  elseif type(reply) == "table" and reply.message then
    response = reply
  else
    local message = { role = "assistant", content = reply }
    response = { message = message, finish = #Message.tool_calls(message) > 0 and "tool_calls" or "stop" }
  end
  response.usage = response.usage or usage or { input = 0, output = 0 }
  self.entries[#self.entries + 1] = { response = response }
  return self
end

--- Script a failure: the next `chat` ends with this error.
function Transcript:fail(code, message)
  self.entries[#self.entries + 1] = { error = { code = code, message = message } }
  return self
end

--- A client that answers from this transcript, in order. It has the interface of
--- `modules.llm.client`: `chat(request)` returns a handle, `update()` completes it, and
--- text is delivered to `request.on_delta` word by word, as a stream would.
--- `client.requests` records what was asked. Running past the end is an error reply.
function Transcript:client()
  local transcript = self
  local client = { requests = {}, pending = {}, at = 0, totals = { input = 0, output = 0, requests = 0 } }

  function client:chat(request)
    self.at = self.at + 1
    self.requests[#self.requests + 1] = request
    local handle = { done = false, ok = false, text = "", entry = transcript.entries[self.at], request = request }
    self.pending[#self.pending + 1] = handle
    return handle
  end

  function client:update()
    local pending = self.pending
    self.pending = {}
    for _, handle in ipairs(pending) do
      if not handle.cancelled then
        local entry = handle.entry
        handle.done = true
        if not entry then
          handle.error = { code = "transcript_end", message = "the transcript has no reply " .. #self.requests }
        elseif entry.error then
          handle.error = entry.error
        else
          local text = Message.text_of(entry.response.message)
          if handle.request.on_delta then
            for word in text:gmatch("%s*%S+%s*") do handle.request.on_delta({ type = "text", text = word }) end
          end
          handle.text, handle.ok, handle.response = text, true, entry.response
          local usage = entry.response.usage or {}
          self.totals.input = self.totals.input + (usage.input or 0)
          self.totals.output = self.totals.output + (usage.output or 0)
        end
        self.totals.requests = self.totals.requests + 1
      end
    end
    return #pending
  end

  function client:cancel(handle)
    if handle.done then return false end
    handle.cancelled, handle.done, handle.error = true, true, { code = "cancelled", message = "cancelled" }
    return true
  end

  function client:usage() return self.totals end
  return client
end

--- Wrap a real client so that every finished exchange is appended to this transcript.
--- Returns a client with the same interface.
function Transcript:record(client)
  local transcript = self
  local wrapper = { handles = {} }
  function wrapper:chat(request)
    local handle = client:chat(request)
    self.handles[#self.handles + 1] = handle
    return handle
  end
  function wrapper:update(dt)
    local count = client:update(dt)
    local open = {}
    for _, handle in ipairs(self.handles) do
      if handle.done then
        if handle.ok then transcript.entries[#transcript.entries + 1] = { response = handle.response }
        else transcript.entries[#transcript.entries + 1] = { error = handle.error } end
      else
        open[#open + 1] = handle
      end
    end
    self.handles = open
    return count
  end
  function wrapper:cancel(handle) return client:cancel(handle) end
  function wrapper:usage() return client:usage() end
  return wrapper
end

--- JSON-safe. Image data in replies is kept; a transcript of text and tool calls is small.
function Transcript:to_table()
  local entries = {}
  for index, entry in ipairs(self.entries) do entries[index] = { response = entry.response, error = entry.error } end
  return { version = 1, entries = entries }
end

--- A transcript from `to_table`'s data, to replay. Returns nil and a reason when it is not one.
function Transcript.from_table(data)
  if type(data) ~= "table" or type(data.entries) ~= "table" then return nil, "not a transcript" end
  local transcript = Transcript.new()
  for index, entry in ipairs(data.entries) do transcript.entries[index] = entry end
  return transcript
end

return Transcript
