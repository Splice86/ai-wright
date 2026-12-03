-- llm.ask: ask a language model (modules/llm) a question, with pictures if a step has some.
--
--   Llm.install(registry, {
--     client = kit:client(),                 -- or clients = { id = client }, or client_for = function(id) ... end
--     jobs = jobs,                           -- to encode pictures on a worker (or encoder = fn)
--     display = display,                     -- for `into`: streamed text shown in a slot
--     image = { format = "jpeg", quality = 75, max_side = 1024 },
--     pump = true,                           -- call client:update() once a frame (false: the program does)
--   })
--
-- Inputs: prompt (required), image / images (a camera step's output, an ImageData, or a
-- message part), system, provider (a client id), json (true, or a description of the fields:
-- the model is told to answer with a JSON object and the answer is parsed into `data`),
-- into (a display slot the text streams into), stream (default true), temperature,
-- max_tokens, model, quality, max_side.
-- Outputs: text, data (when json), finish, usage, model.
--
-- The picture is encoded (JPEG or PNG, base64) only here, when a model needs it, on a
-- worker. The request runs on the client's worker; this action only polls.
--
-- Boundaries: an adapter over modules.llm. It needs no love.* itself.
local Actions = require("modules.rules.actions")
local Image = require("modules.rules.library.image")
local json = require("modules.core.json")

local Llm = {}

Llm.INPUTS = {
  prompt = { type = "string", required = true, description = "the question" },
  image = { description = "a picture: a camera step's output ({{steps.snap}}) or its image" },
  images = { description = "a list of pictures" },
  system = { type = "string", description = "the system prompt" },
  provider = { type = "string", description = "which model (a provider id); default the default one" },
  json = { description = "true, or the fields to answer with: the answer is parsed into data" },
  into = { type = "string", description = "a display slot the answer streams into" },
  stream = { type = "boolean" }, temperature = { type = "number" }, max_tokens = { type = "number" },
  model = { type = "string" }, quality = { type = "number", description = "JPEG quality 1-100" },
  max_side = { type = "number", description = "shrink pictures so no side is larger" },
}
Llm.OUTPUTS = { text = "the answer", data = "the parsed JSON (json = true)", finish = "stop | length | ...",
  usage = "{ input, output } tokens", model = "the model asked" }

--- The instruction added for `json`.
function Llm.json_instruction(want)
  local text = "Answer with only one JSON object, and nothing else."
  if type(want) == "string" and want ~= "" then text = text .. " Its fields: " .. want end
  return text
end

--- The first JSON object (or array) in a model's text: the whole text, a ```json block, or
--- the outermost {...}. Returns the value, or nil and why.
function Llm.parse_json(text)
  text = tostring(text or "")
  local candidates = { text, text:match("```json%s*(.-)%s*```"), text:match("```%s*(.-)%s*```"),
    text:match("(%b{})"), text:match("(%b[])") }
  for _, candidate in ipairs(candidates) do
    if candidate then
      local ok, value = pcall(json.decode, candidate)
      if ok and type(value) == "table" then return value end
    end
  end
  return nil, "the answer is not JSON: " .. (#text > 80 and (text:sub(1, 77) .. "...") or text)
end

--- The messages for an ask: system (plus the JSON instruction), then the prompt and the
--- image parts. `parts` are { mime, base64 } (Image.encode_all's result).
function Llm.messages(Message, input, parts)
  local messages = {}
  local system = input.system
  if input.json then system = (system and (system .. "\n\n") or "") .. Llm.json_instruction(input.json) end
  if system then messages[#messages + 1] = Message.system(system) end
  local content = { tostring(input.prompt) }
  for _, part in ipairs(parts or {}) do content[#content + 1] = Message.image(part.mime, part.base64) end
  messages[#messages + 1] = Message.user(unpack(content))
  return messages
end

--- Register llm.ask. Returns true, or false and why it is not available.
function Llm.install(registry, opts)
  opts = opts or {}
  local ok_message, Message = pcall(require, "modules.llm.message")
  if not ok_message then
    registry:unavailable("llm.ask", "modules/llm is not installed")
    return false, "modules/llm is not installed"
  end
  local clients = opts.clients or {}
  local function client_for(id)
    if opts.client_for then return opts.client_for(id) end
    if id ~= nil and id ~= "" then return clients[id] end
    return opts.client or clients.default
  end
  if not (opts.client or opts.client_for or next(clients)) then
    registry:unavailable("llm.ask", "no model configured (llm = { client = kit:client() })")
    return false, "no model configured"
  end
  local encode = opts.encoder or Image.encoder(opts.jobs, opts.image)
  local display = opts.display
  local live = {}                                       -- clients with a request in flight

  registry:define("llm.ask", {
    description = "Ask a language model; with pictures if given. Streams the answer.",
    async = true, inputs = Llm.INPUTS, outputs = Llm.OUTPUTS,
    update = opts.pump ~= false and function()
      for client in pairs(live) do client:update() end
    end or nil,
    start = function(input, ctx)
      if type(input.prompt) ~= "string" or input.prompt == "" then return nil, "prompt is the question, text" end
      local client = client_for(input.provider)
      if not client then return nil, "no model " .. tostring(input.provider or "(default)") end
      local h = Actions.handle()
      local images = Image.collect(input)
      local encoding = #images > 0 and Image.encode_all(images, encode, { quality = input.quality, max_side = input.max_side,
        max_bytes = opts.max_bytes }) or Actions.done({})
      local chat
      local text = ""
      local function show(fields)
        if display and type(input.into) == "string" and input.into ~= "" then display:set(input.into, fields, ctx.now) end
      end
      show({ text = "", status = "asking", error = false })
      function h:poll(now)
        if not chat then
          if not encoding.done and encoding.poll then encoding:poll(now) end
          if not encoding.done then return end
          if not encoding.ok then
            show({ status = "failed", error = encoding.error.message })
            self:fail(encoding.error.code, encoding.error.message)
            return
          end
          chat = client:chat({
            messages = Llm.messages(Message, input, encoding.result),
            stream = input.stream ~= false, model = input.model,
            temperature = input.temperature, max_tokens = input.max_tokens,
            on_delta = function(delta)
              if delta and delta.text then
                text = text .. delta.text
                h.progress = text
                show({ text = text, status = "streaming" })
              end
            end,
          })
          live[client] = true
          return
        end
        if not chat.done then return end
        live[client] = nil
        if not chat.ok then
          local err = chat.error or { code = "failed", message = "the model did not answer" }
          show({ status = "failed", error = err.message })
          self:fail(err.code or "failed", err.message or tostring(err))
          return
        end
        local response = chat.response or {}
        local answer = response.message and Message.text_of(response.message) or chat.text or text
        local result = { text = answer, finish = response.finish, usage = response.usage, model = input.model }
        if input.json then
          local data, why = Llm.parse_json(answer)
          if not data then
            show({ text = answer, status = "failed", error = why })
            self:fail("bad_json", why)
            return
          end
          result.data = data
        end
        show({ text = answer, status = "done" })
        self:finish(result)
      end
      function h:cancel()
        if encoding.cancel then encoding:cancel() end
        if chat and not chat.done then client:cancel(chat) end
        live[client] = nil
        show({ status = "cancelled" })
      end
      h:poll(ctx.now)
      return h
    end,
  })
  return true
end

return Llm
