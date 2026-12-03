-- The Anthropic Messages dialect.
--
-- The same job as `dialects/openai.lua` for Anthropic's wire format: content blocks,
-- `tool_use` / `tool_result`, a separate system prompt, and typed stream events.
--
-- Boundaries: pure Lua, no love.*, no network. `provider.base_url` ends where the API
-- begins (`https://api.anthropic.com/v1`).
local json = require("modules.core.json")
local Message = require("modules.llm.message")

local Dialect = { name = "anthropic" }

Dialect.VERSION = "2023-06-01"
Dialect.DEFAULT_MAX_TOKENS = 1024          -- this API requires the field

local function blocks_of(message)
  local blocks = {}
  for _, part in ipairs(message.content) do
    if part.type == "text" then
      blocks[#blocks + 1] = { type = "text", text = part.text }
    elseif part.type == "image" then
      if part.url then
        blocks[#blocks + 1] = { type = "image", source = { type = "url", url = part.url } }
      else
        blocks[#blocks + 1] = { type = "image", source = { type = "base64", media_type = part.mime, data = part.data } }
      end
    elseif part.type == "tool_call" then
      blocks[#blocks + 1] = { type = "tool_use", id = part.id, name = part.name, input = json.object(part.arguments) }
    elseif part.type == "tool_result" then
      local text = type(part.result) == "string" and part.result or json.encode(part.result)
      blocks[#blocks + 1] = { type = "tool_result", tool_use_id = part.id, content = text, is_error = part.is_error or nil }
    end
  end
  return blocks
end

--- Neutral messages -> the system string and the wire messages. Tool results travel in a
--- user message, as this API wants.
function Dialect.messages(messages)
  local system, out = {}, {}
  for _, message in ipairs(messages) do
    if message.role == "system" then
      system[#system + 1] = Message.text_of(message)
    else
      local role = message.role == "assistant" and "assistant" or "user"
      out[#out + 1] = { role = role, content = blocks_of(message) }
    end
  end
  return #system > 0 and table.concat(system, "\n\n") or nil, out
end

function Dialect.tools(tools)
  local out = {}
  for index, tool in ipairs(tools or {}) do
    out[index] = { name = tool.name, description = tool.description,
      input_schema = tool.parameters or { type = "object", properties = json.object() } }
  end
  return out
end

local function headers(provider, key)
  local out = { ["Content-Type"] = "application/json", Accept = "application/json", ["anthropic-version"] = Dialect.VERSION }
  if key and key ~= "" then out["x-api-key"] = key end
  for name, value in pairs(provider.headers or {}) do out[name] = value end
  return out
end

function Dialect.request(provider, request, key)
  local system, messages = Dialect.messages(request.messages)
  local body = {
    model = request.model or provider.model,
    system = system,
    messages = messages,
    stream = request.stream == true,
    temperature = request.temperature,
    max_tokens = request.max_tokens or Dialect.DEFAULT_MAX_TOKENS,
  }
  if request.tools and #request.tools > 0 then body.tools = Dialect.tools(request.tools) end
  for name, value in pairs(request.extra or {}) do body[name] = value end
  local wire_headers = headers(provider, key)
  if body.stream then wire_headers.Accept = "text/event-stream" end
  return { method = "POST", path = "/messages", headers = wire_headers, body = body }
end

function Dialect.models_request(provider, key)
  return { method = "GET", path = "/models", headers = headers(provider, key) }
end

function Dialect.models_response(body)
  local ids = {}
  for _, entry in ipairs(type(body) == "table" and body.data or {}) do
    if type(entry) == "table" and type(entry.id) == "string" then ids[#ids + 1] = entry.id end
  end
  table.sort(ids)
  return ids
end

function Dialect.error_of(body, status)
  if type(body) == "table" and body.type == "error" and type(body.error) == "table" then
    return { code = tostring(body.error.type or "provider"), message = tostring(body.error.message or "provider error"), status = status }
  end
  return nil
end

local FINISH = { end_turn = "stop", stop_sequence = "stop", tool_use = "tool_calls", max_tokens = "length" }

local function usage_of(usage)
  if type(usage) ~= "table" then return nil end
  return { input = usage.input_tokens or 0, output = usage.output_tokens or 0 }
end

function Dialect.response(body, status)
  local err = Dialect.error_of(body, status)
  if err then return nil, err end
  if type(body) ~= "table" or type(body.content) ~= "table" then
    return nil, { code = "bad_response", message = "the response has no content", status = status }
  end
  local parts = {}
  for _, block in ipairs(body.content) do
    if block.type == "text" and block.text ~= "" then
      parts[#parts + 1] = Message.text(block.text)
    elseif block.type == "tool_use" then
      parts[#parts + 1] = Message.tool_call(block.id, block.name, block.input or json.object())
    end
  end
  return { message = { role = "assistant", content = parts }, finish = FINISH[body.stop_reason] or "stop", usage = usage_of(body.usage) }
end

function Dialect.stream_new()
  return { blocks = {}, order = {}, finish = nil, usage = { input = 0, output = 0 } }
end

function Dialect.stream_event(state, data)
  local ok, event = pcall(json.decode, data)
  if not ok or type(event) ~= "table" then return {} end
  local err = Dialect.error_of(event)
  if err then return nil, err end
  local deltas = {}
  local kind = event.type
  if kind == "message_start" then
    local usage = event.message and event.message.usage
    if usage then state.usage.input = usage.input_tokens or 0 end
  elseif kind == "content_block_start" then
    local slot = (event.index or 0) + 1
    local block = event.content_block or {}
    state.blocks[slot] = { type = block.type, id = block.id, name = block.name, text = {}, json = {} }
    state.order[#state.order + 1] = slot
    if block.type == "text" and type(block.text) == "string" and block.text ~= "" then
      state.blocks[slot].text[1] = block.text
      deltas[#deltas + 1] = { type = "text", text = block.text }
    end
  elseif kind == "content_block_delta" then
    local block = state.blocks[(event.index or 0) + 1]
    local delta = event.delta or {}
    if block and delta.type == "text_delta" then
      block.text[#block.text + 1] = delta.text
      deltas[#deltas + 1] = { type = "text", text = delta.text }
    elseif block and delta.type == "input_json_delta" then
      block.json[#block.json + 1] = delta.partial_json
    end
  elseif kind == "message_delta" then
    if event.delta and event.delta.stop_reason then state.finish = event.delta.stop_reason end
    if event.usage and event.usage.output_tokens then state.usage.output = event.usage.output_tokens end
  elseif kind == "message_stop" then
    return deltas, true
  end
  return deltas, false
end

function Dialect.stream_finish(state)
  local parts = {}
  table.sort(state.order)
  for _, slot in ipairs(state.order) do
    local block = state.blocks[slot]
    if block.type == "text" then
      local text = table.concat(block.text)
      if text ~= "" then parts[#parts + 1] = Message.text(text) end
    elseif block.type == "tool_use" then
      local raw = table.concat(block.json)
      local arguments = json.object()
      if raw ~= "" then
        local ok, value = pcall(json.decode, raw)
        if not ok or type(value) ~= "table" then
          return nil, { code = "bad_tool_call", message = "tool call " .. tostring(block.name) .. " has arguments that are not JSON" }
        end
        arguments = value
      end
      parts[#parts + 1] = Message.tool_call(block.id, block.name, arguments)
    end
  end
  return { message = { role = "assistant", content = parts }, finish = FINISH[state.finish] or "stop", usage = state.usage }
end

return Dialect
