-- MQTT actions: mqtt.publish, mqtt.request (publish, then wait for the matching reply), and
-- agent.ask (llm.ask's twin, answered by an external agent over MQTT; docs/FLOWS.md has the
-- convention the agent implements).
--
--   Mqtt.install(registry, {
--     client = mqtt,                       -- a modules.iot MQTT client, created by the program
--     program = "home",                        -- the <program> in ai-wright/<program>/agent/...
--     instance = "panel",                  -- this program's reply topic: ai-wright/<program>/agent/reply/<instance>
--     jobs = jobs,                         -- to encode pictures for agent.ask (or encoder = fn)
--     display = display,                   -- for agent.ask's `into`
--   })
--
-- Replies arrive as facts: the program feeds every MQTT message to the engine, as it does for
-- rules (`engine:feed({ type = "mqtt", topic = e.topic, payload = e.payload })`), and the
-- waiting request whose id the reply carries takes it. Several requests may be in flight;
-- each is matched by its id. Waiting never blocks: the step is polled until the reply comes
-- or its timeout passes (code "timeout", and the flow's on_error runs).
--
-- Boundaries: an adapter over a modules.iot client it is given. No love.*.
local Actions = require("modules.rules.actions")
local Image = require("modules.rules.library.image")
local Llm = require("modules.rules.library.llm")
local json = require("modules.core.json")

local Mqtt = {}

--: The version of the agent convention (docs/FLOWS.md, "Connecting an external agent over MQTT").
Mqtt.AGENT_VERSION = 1

--- The convention's topics for a program: request, reply (for an instance).
function Mqtt.topics(program, instance)
  local base = "ai-wright/" .. tostring(program or "program") .. "/agent"
  return base .. "/request", base .. "/reply/" .. tostring(instance or "main")
end

local function topic_match(filter, topic)
  if filter == topic then return true end
  local ok, Topic = pcall(require, "modules.iot.mqtt.topic")
  if ok and Topic.match then return Topic.match(filter, topic) end
  return false
end

local function decode(payload)
  if type(payload) ~= "string" then return nil end
  local first = payload:match("^%s*(.)")
  if first ~= "{" and first ~= "[" then return nil end
  local ok, value = pcall(json.decode, payload)
  if ok and type(value) == "table" then return value end
  return nil
end

--- Register mqtt.publish, mqtt.request and agent.ask. Returns true, or false and why.
function Mqtt.install(registry, opts)
  opts = opts or {}
  local client = opts.client
  if not client then
    local why = "no MQTT client (mqtt = { client = MQTT.new(...) })"
    for _, name in ipairs({ "mqtt.publish", "mqtt.request", "agent.ask" }) do registry:unavailable(name, why) end
    return false, why
  end
  local request_topic, reply_topic = Mqtt.topics(opts.program or opts.app, opts.instance)  -- opts.app: deprecated
  request_topic = opts.request_topic or request_topic
  reply_topic = opts.reply_topic or reply_topic
  local prefix = tostring(opts.id_prefix or opts.instance or "req")
  local counter = 0
  local pending = {}             -- id -> handle
  local subscribed = {}
  local display = opts.display
  local encode = opts.encoder or Image.encoder(opts.jobs, opts.image or { format = "jpeg", quality = 70, max_side = 1024 })
  local max_bytes = opts.max_bytes or 1000000

  local function subscribe(topic)
    if subscribed[topic] then return true end
    local ok, why = client:subscribe(topic, 1)
    if not ok then return nil, why end
    subscribed[topic] = true
    return true
  end

  local function encode_payload(payload)
    if type(payload) == "table" then return json.encode(payload) end
    if payload == nil then return "" end
    return tostring(payload)
  end

  -- Publish a request and return a handle that finishes with the reply. `body` is a table
  -- (id and reply_to are written into it) or a string (JSON object text is decoded and
  -- written into; other text is wrapped as { v, id, reply_to, body }).
  local function request(body, topic, reply, timeout, qos, now, on_partial)
    counter = counter + 1
    local id = prefix .. "-" .. counter
    local ok, why = subscribe(reply)
    if not ok then return nil, "cannot subscribe to " .. reply .. ": " .. tostring(why) end
    local message
    if type(body) == "table" then
      message = {}
      for key, value in pairs(body) do message[key] = value end
    else
      message = decode(body)
      if type(message) ~= "table" or #message > 0 then message = { v = Mqtt.AGENT_VERSION, body = body } end
    end
    message.id, message.reply_to = id, reply
    local sent, err = client:publish(topic, json.encode(message), { qos = qos or 1 })
    if not sent then return nil, "cannot publish to " .. topic .. ": " .. tostring(err) end
    local h = Actions.handle({ id = id, reply_topic = reply, sent = now })
    local deadline = now + (tonumber(timeout) or 30)
    pending[id] = h
    h.on_partial = on_partial
    function h:poll(t)
      if self.reply then
        pending[id] = nil
        local reply_msg = self.reply
        self:finish({ payload = reply_msg.payload, data = reply_msg.data, topic = reply_msg.topic, latency = t - self.sent, id = id })
      elseif t >= deadline then
        pending[id] = nil
        self:fail("timeout", "no reply on " .. reply .. " in " .. tostring(tonumber(timeout) or 30) .. " s")
      end
    end
    function h:cancel() pending[id] = nil end
    return h
  end

  local function observe(fact)
    if type(fact) ~= "table" or fact.type ~= "mqtt" or type(fact.topic) ~= "string" then return end
    local matched = false
    for topic in pairs(subscribed) do
      if topic_match(topic, fact.topic) then matched = true break end
    end
    if not matched then return end
    local data = decode(fact.payload)
    local id = data and (data.id or data.correlation_id)
    local h = id and pending[tostring(id)]
    if not h or h.done then return end
    if data.partial then
      h.progress = data.text
      if h.on_partial then h.on_partial(data) end
      return
    end
    h.reply = { payload = fact.payload, data = data, topic = fact.topic }
  end

  registry:define("mqtt.publish", {
    description = "Publish an MQTT message.",
    inputs = { topic = { type = "string", required = true }, payload = { description = "text, or a table sent as JSON" },
      qos = { type = "number", description = "0 or 1" }, retain = { type = "boolean" } },
    outputs = { topic = "the topic" },
    observe = observe,
    run = function(input)
      local ok, why = client:publish(input.topic, encode_payload(input.payload), { qos = input.qos, retain = input.retain })
      if not ok then return nil, why end
      return { topic = input.topic }
    end,
  })

  registry:define("mqtt.request", {
    description = "Publish a request with an id and a reply topic, and wait for the reply that carries the id.",
    async = true,
    inputs = { topic = { type = "string", required = true }, payload = { description = "a table (JSON) or text" },
      reply_topic = { type = "string", description = "default " .. reply_topic },
      timeout = { type = "number", description = "seconds, default 30" }, qos = { type = "number", description = "default 1" } },
    outputs = { payload = "the reply's text", data = "the reply's JSON", latency = "seconds", id = "the request id" },
    start = function(input, ctx)
      return request(input.payload, input.topic, input.reply_topic or reply_topic, input.timeout, input.qos or 1, ctx.now)
    end,
  })

  local inputs = {}
  for key, value in pairs(Llm.INPUTS) do inputs[key] = value end
  inputs.timeout = { type = "number", description = "seconds, default 60" }
  inputs.context = { description = "anything else the agent should know (a table)" }
  inputs.topic = { type = "string", description = "default " .. request_topic }
  registry:define("agent.ask", {
    description = "Ask the external agent over MQTT (llm.ask's twin: the same inputs and outputs).",
    async = true, inputs = inputs, outputs = Llm.OUTPUTS,
    start = function(input, ctx)
      if type(input.prompt) ~= "string" or input.prompt == "" then return nil, "prompt is the question, text" end
      local timeout = tonumber(input.timeout) or 60
      local h = Actions.handle()
      local images = Image.collect(input)
      local encoding = #images > 0 and Image.encode_all(images, encode, { quality = input.quality, max_side = input.max_side,
        max_bytes = max_bytes }) or Actions.done({})
      local function show(fields)
        if display and type(input.into) == "string" and input.into ~= "" then display:set(input.into, fields, ctx.now) end
      end
      show({ text = "", status = "asking", error = false })
      local inner
      function h:poll(now)
        if not inner then
          if not encoding.done and encoding.poll then encoding:poll(now) end
          if not encoding.done then return end
          if not encoding.ok then
            show({ status = "failed", error = encoding.error.message })
            self:fail(encoding.error.code, encoding.error.message)
            return
          end
          local body = { v = Mqtt.AGENT_VERSION, kind = "ask", prompt = input.prompt, system = input.system,
            json = input.json, context = input.context, model = input.model, provider = input.provider,
            timeout = timeout, deadline = now + timeout }
          if #encoding.result > 0 then
            body.images = {}
            for index, part in ipairs(encoding.result) do
              body.images[index] = { mime = part.mime, data = part.base64, width = part.width, height = part.height }
            end
          end
          local why
          inner, why = request(body, input.topic or request_topic, reply_topic, timeout, 1, now, function(data)
            self.progress = data.text
            show({ text = data.text, status = "streaming" })
          end)
          if not inner then
            show({ status = "failed", error = why })
            self:fail("publish", why)
          end
          return
        end
        inner:poll(now)
        if inner.progress ~= nil then self.progress = inner.progress end
        if not inner.done then return end
        if not inner.ok then
          show({ status = "failed", error = inner.error.message })
          self:fail(inner.error.code, inner.error.message)
          return
        end
        local reply = inner.result.data or {}
        if reply.ok == false then
          local err = reply.error
          local code = type(err) == "table" and err.code or "agent_error"
          local message = type(err) == "table" and err.message or tostring(err or "the agent refused")
          show({ status = "failed", error = message })
          self:fail(code, message)
          return
        end
        local result = { text = reply.text or "", data = reply.data, latency = inner.result.latency, model = reply.model,
          usage = reply.usage, finish = reply.finish or "stop" }
        if input.json and type(result.data) ~= "table" then
          local data, why = Llm.parse_json(result.text)
          if not data then
            show({ text = result.text, status = "failed", error = why })
            self:fail("bad_json", why)
            return
          end
          result.data = data
        end
        show({ text = result.text, status = "done" })
        self:finish(result)
      end
      function h:cancel()
        if encoding.cancel then encoding:cancel() end
        if inner and inner.cancel then inner:cancel() end
        show({ status = "cancelled" })
      end
      h:poll(ctx.now)
      return h
    end,
  })
  return true
end

return Mqtt
