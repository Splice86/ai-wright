-- Messages: what is said to a model and what it says back, as plain data.
--
-- One neutral shape for every provider. A dialect turns it into a wire format and back, so
-- nothing else in a program ever sees an API's own layout.
--
--   local Message = require("modules.llm.message")
--   local history = {
--     Message.system("You are the innkeeper. Answer in one sentence."),
--     Message.user("What is on the menu?"),
--     Message.user("What is this?", Message.image("image/png", base64_png)),   -- text and a picture
--   }
--
-- A message is `{ role, content = { part, ... } }` with role "system" | "user" |
-- "assistant" | "tool". A part is one of:
--   { type = "text", text }
--   { type = "image", mime, data }          base64 bytes;  or { type = "image", url }
--   { type = "tool_call", id, name, arguments }       the model asks for a tool
--   { type = "tool_result", id, name, result, is_error }   the answer it gets back
--
-- Everything is numbers, strings, booleans and tables of those, so a conversation saves
-- with the program and replays in a test. Reading an image file or the screen needs a host,
-- and lives in `modules.llm.media`.
--
-- Boundaries: pure Lua, no love.*, no I/O, no provider knowledge.
local Message = {}

local ROLES = { system = true, user = true, assistant = true, tool = true }

--- A part of a message that is text.
function Message.text(text) return { type = "text", text = tostring(text) } end

--- An image from base64 data. `mime` is "image/png", "image/jpeg", "image/webp" or "image/gif".
function Message.image(mime, base64) return { type = "image", mime = mime, data = base64 } end

--- An image the provider fetches itself. Remote models only; a LAN server usually cannot.
function Message.image_url(url) return { type = "image", url = url } end

--- A part in which the model asks for a tool to be run. `id` ties it to its result.
function Message.tool_call(id, name, arguments)
  return { type = "tool_call", id = id, name = name, arguments = arguments or {} }
end

--- A part that answers a tool call: what the tool returned, or its error when `is_error`.
function Message.tool_result(id, name, result, is_error)
  return { type = "tool_result", id = id, name = name, result = result, is_error = is_error == true }
end

local function build(role, ...)
  local content = {}
  for index = 1, select("#", ...) do
    local item = select(index, ...)
    if type(item) == "string" then content[#content + 1] = Message.text(item)
    elseif type(item) == "table" and item.type then content[#content + 1] = item
    elseif type(item) == "table" then for _, part in ipairs(item) do content[#content + 1] = part end
    end
  end
  return { role = role, content = content }
end

--- Build a message from strings and parts, in order: Message.user("look", Message.image(...)).
function Message.system(...) return build("system", ...) end
function Message.user(...) return build("user", ...) end
function Message.assistant(...) return build("assistant", ...) end

--- The message that answers tool calls: one `tool_result` part per call.
function Message.tool(results) return { role = "tool", content = results } end

--- All the text in a message, joined.
function Message.text_of(message)
  local out = {}
  for _, part in ipairs(message and message.content or {}) do
    if part.type == "text" then out[#out + 1] = part.text end
  end
  return table.concat(out)
end

--- The tool calls a message asks for, in order.
function Message.tool_calls(message)
  local out = {}
  for _, part in ipairs(message and message.content or {}) do
    if part.type == "tool_call" then out[#out + 1] = part end
  end
  return out
end

--- Does a message carry an image?
function Message.has_image(message)
  for _, part in ipairs(message and message.content or {}) do
    if part.type == "image" then return true end
  end
  return false
end

--- Is this a well-formed message? Returns true, or false and why.
function Message.check(message)
  if type(message) ~= "table" then return false, "a message must be a table" end
  if not ROLES[message.role] then return false, "unknown role: " .. tostring(message.role) end
  if type(message.content) ~= "table" then return false, "content must be a list of parts" end
  for index, part in ipairs(message.content) do
    local kind = type(part) == "table" and part.type
    if kind == "text" then
      if type(part.text) ~= "string" then return false, "part " .. index .. ": text must be a string" end
    elseif kind == "image" then
      if not part.url and not (type(part.data) == "string" and type(part.mime) == "string") then
        return false, "part " .. index .. ": an image needs a url, or mime and base64 data"
      end
    elseif kind == "tool_call" then
      if type(part.name) ~= "string" then return false, "part " .. index .. ": a tool call needs a name" end
    elseif kind == "tool_result" then
      if part.id == nil and part.name == nil then return false, "part " .. index .. ": a tool result needs the call's id" end
    else
      return false, "part " .. index .. ": unknown part type " .. tostring(kind)
    end
  end
  return true
end

--- The mime type for an image file name, or nil when it is not an image a model accepts.
function Message.mime_for(path)
  local extension = tostring(path):lower():match("%.([%w]+)$")
  return ({ png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", webp = "image/webp", gif = "image/gif" })[extension]
end

--- A deep copy with image data replaced by its length: for logs, context packets and
--- anything a person or an agent reads. Megabytes of base64 help nobody.
function Message.summary(message)
  local content = {}
  for index, part in ipairs(message.content or {}) do
    if part.type == "image" then
      content[index] = { type = "image", mime = part.mime, url = part.url, bytes = part.data and #part.data or nil }
    else
      local copy = {}
      for key, value in pairs(part) do copy[key] = value end
      content[index] = copy
    end
  end
  return { role = message.role, content = content }
end

return Message
