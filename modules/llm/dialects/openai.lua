-- The OpenAI chat-completions dialect.
--
-- The wire format spoken by OpenAI and by almost every server a program hosts itself:
-- llama.cpp's server, vLLM, Ollama, LM Studio, and by OpenRouter. This module is the only
-- place that format appears. It is pure functions over data: build a request, read a
-- response, fold a stream of chunks into one.
--
--   local wire = Dialect.request(provider, { messages = history, tools = specs, stream = true }, key)
--   -- wire = { method, path, headers, body }    body is a table; the client encodes it
--   local reply, err = Dialect.response(decoded_body)
--   -- reply = { message, finish = "stop" | "tool_calls" | "length", usage = { input, output } }
--
-- Boundaries: pure Lua, no love.*, no network. `provider.base_url` already ends where the
-- API begins (`http://host:8080/v1`); paths here are appended to it.
local json = require("modules.core.json")
local Message = require("modules.llm.message")

local Dialect = { name = "openai" }

local function content_of(message)
  local only_text = true
  for _, part in ipairs(message.content) do
    if part.type ~= "text" then only_text = false end
  end
  if only_text then return Message.text_of(message) end
  local parts = {}
  for _, part in ipairs(message.content) do
    if part.type == "text" then
      parts[#parts + 1] = { type = "text", text = part.text }
    elseif part.type == "image" then
      local url = part.url or ("data:" .. part.mime .. ";base64," .. part.data)
      parts[#parts + 1] = { type = "image_url", image_url = { url = url } }
    end
  end
  return parts
end

--- Neutral messages -> wire messages. A tool message becomes one wire message per result.
function Dialect.messages(messages)
  local out = {}
  for _, message in ipairs(messages) do
    if message.role == "tool" then
      for _, part in ipairs(message.content) do
        if part.type == "tool_result" then
          local text = type(part.result) == "string" and part.result or json.encode(part.result)
          out[#out + 1] = { role = "tool", tool_call_id = part.id, content = text }
        end
      end
    elseif message.role == "assistant" then
      local wire = { role = "assistant", content = Message.text_of(message) }
      local calls = Message.tool_calls(message)
      if #calls > 0 then
        wire.tool_calls = {}
        for index, call in ipairs(calls) do
          wire.tool_calls[index] = { id = call.id, type = "function",
            ["function"] = { name = call.name, arguments = json.encode(json.object(call.arguments)) } }
        end
      end
      out[#out + 1] = wire
    else
      out[#out + 1] = { role = message.role, content = content_of(message) }
    end
  end
  return out
end

--- Tool specs `{ name, description, parameters }` -> wire tools.
function Dialect.tools(tools)
  local out = {}
  for index, tool in ipairs(tools or {}) do
    out[index] = { type = "function", ["function"] = {
      name = tool.name, description = tool.description,
      parameters = tool.parameters or { type = "object", properties = json.object() },
    } }
  end
  return out
end

local function headers(provider, key)
  local out = { ["Content-Type"] = "application/json", Accept = "application/json" }
  if key and key ~= "" then out.Authorization = "Bearer " .. key end
  for name, value in pairs(provider.headers or {}) do out[name] = value end
  return out
end

--- request = { messages, tools, stream, temperature, max_tokens, model, extra = { ... } }
function Dialect.request(provider, request, key)
  local body = {
    model = request.model or provider.model,
    messages = Dialect.messages(request.messages),
    stream = request.stream == true,
    temperature = request.temperature,
    max_tokens = request.max_tokens,
  }
  if request.tools and #request.tools > 0 then body.tools = Dialect.tools(request.tools) end
  if body.stream then body.stream_options = { include_usage = true } end
  for name, value in pairs(request.extra or {}) do body[name] = value end
  local wire_headers = headers(provider, key)
  if body.stream then wire_headers.Accept = "text/event-stream" end
  return { method = "POST", path = "/chat/completions", headers = wire_headers, body = body }
end

function Dialect.models_request(provider, key)
  return { method = "GET", path = "/models", headers = headers(provider, key) }
end

--- A decoded `/models` body -> a sorted list of model ids.
function Dialect.models_response(body)
  local ids = {}
  for _, entry in ipairs(type(body) == "table" and (body.data or body.models) or {}) do
    local id = type(entry) == "table" and (entry.id or entry.name) or entry
    if type(id) == "string" then ids[#ids + 1] = id end
  end
  table.sort(ids)
  return ids
end

--- The error a decoded body carries, as { code, message }, or nil.
function Dialect.error_of(body, status)
  local err = type(body) == "table" and body.error
  if err then
    if type(err) == "string" then return { code = "provider", message = err, status = status } end
    return { code = tostring(err.code or err.type or "provider"), message = tostring(err.message or "provider error"), status = status }
  end
  return nil
end

local FINISH = { stop = "stop", tool_calls = "tool_calls", length = "length", function_call = "tool_calls" }

local function decode_arguments(text)
  if type(text) == "table" then return text end
  if text == nil or text == "" then return json.object() end
  local ok, value = pcall(json.decode, text)
  if ok and type(value) == "table" then return value end
  return nil
end

local function usage_of(usage)
  if type(usage) ~= "table" then return nil end
  return { input = usage.prompt_tokens or 0, output = usage.completion_tokens or 0 }
end

--- A decoded, non-streamed response -> { message, finish, usage }, or nil and { code, message }.
function Dialect.response(body, status)
  local err = Dialect.error_of(body, status)
  if err then return nil, err end
  local choice = type(body) == "table" and body.choices and body.choices[1]
  if not choice or type(choice.message) ~= "table" then
    return nil, { code = "bad_response", message = "the response has no choices[1].message", status = status }
  end
  local parts = {}
  if type(choice.message.content) == "string" and choice.message.content ~= "" then
    parts[#parts + 1] = Message.text(choice.message.content)
  end
  for _, call in ipairs(choice.message.tool_calls or {}) do
    local fn = call["function"] or {}
    local arguments = decode_arguments(fn.arguments)
    if not arguments then
      return nil, { code = "bad_tool_call", message = "tool call " .. tostring(fn.name) .. " has arguments that are not JSON" }
    end
    parts[#parts + 1] = Message.tool_call(call.id, fn.name, arguments)
  end
  return {
    message = { role = "assistant", content = parts },
    finish = FINISH[choice.finish_reason] or (#Message.tool_calls({ content = parts }) > 0 and "tool_calls" or "stop"),
    usage = usage_of(body.usage),
  }
end

--- A fresh accumulator for a streamed reply.
function Dialect.stream_new()
  return { text = {}, calls = {}, order = {}, finish = nil, usage = nil }
end

--- Fold one SSE event's data into the accumulator. Returns the visible deltas it carried:
--- { { type = "text", text } }, plus `true` when the stream said it is done, or nil and
--- { code, message } for an error chunk.
function Dialect.stream_event(state, data)
  if data == "[DONE]" then return {}, true end
  local ok, chunk = pcall(json.decode, data)
  if not ok or type(chunk) ~= "table" then return {} end          -- keep-alives and noise are not errors
  local err = Dialect.error_of(chunk)
  if err then return nil, err end
  if chunk.usage then state.usage = usage_of(chunk.usage) end
  local deltas = {}
  local choice = chunk.choices and chunk.choices[1]
  if choice then
    local delta = choice.delta or {}
    if type(delta.content) == "string" and delta.content ~= "" then
      state.text[#state.text + 1] = delta.content
      deltas[#deltas + 1] = { type = "text", text = delta.content }
    end
    for _, call in ipairs(delta.tool_calls or {}) do
      local slot = (call.index or 0) + 1
      local entry = state.calls[slot]
      if not entry then
        entry = { id = nil, name = nil, arguments = {} }
        state.calls[slot] = entry
        state.order[#state.order + 1] = slot
      end
      local fn = call["function"] or {}
      entry.id = call.id or entry.id
      entry.name = fn.name or entry.name
      if type(fn.arguments) == "string" then entry.arguments[#entry.arguments + 1] = fn.arguments end
    end
    if choice.finish_reason then state.finish = choice.finish_reason end
  end
  return deltas, false
end

--- The accumulated stream as a response: { message, finish, usage }, or nil and an error.
function Dialect.stream_finish(state)
  local parts = {}
  local text = table.concat(state.text)
  if text ~= "" then parts[#parts + 1] = Message.text(text) end
  table.sort(state.order)
  for _, slot in ipairs(state.order) do
    local entry = state.calls[slot]
    local arguments = decode_arguments(table.concat(entry.arguments))
    if not arguments then
      return nil, { code = "bad_tool_call", message = "tool call " .. tostring(entry.name) .. " has arguments that are not JSON" }
    end
    parts[#parts + 1] = Message.tool_call(entry.id or ("call_" .. slot), entry.name, arguments)
  end
  local has_calls = #state.order > 0
  return {
    message = { role = "assistant", content = parts },
    finish = FINISH[state.finish] or (has_calls and "tool_calls" or "stop"),
    usage = state.usage,
  }
end

return Dialect
