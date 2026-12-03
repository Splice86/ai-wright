-- Client: the program's handle on one MQTT connection. It never blocks: the connection lives on
-- a worker thread, and the program reads what arrived once per frame.
--
--   local Jobs = require("modules.core.jobs")
--   local MQTT = require("modules.iot.mqtt.client")
--   local jobs = Jobs.new()
--   local mqtt = MQTT.new({ jobs = jobs, host = "192.168.1.10", client_id = "lamp-panel" })
--   mqtt:subscribe("home/+/temperature")
--   mqtt:publish("home/lamp/set", "on", { qos = 1 })
--
--   -- each frame
--   jobs:update()
--   for _, e in ipairs(mqtt:receive()) do
--     if e.type == "message" then commands:dispatch({ type = "sensor_reading", topic = e.topic, value = e.payload }) end
--   end
--   mqtt:status()       -- "connecting" | "online" | "offline" | "refused" | "closed"
--
--   mqtt:close()        -- on quit, before jobs:shutdown()
--
-- The events are the session's (see `session.lua`): connected, refused, message, subscribed,
-- unsubscribed, delivered, offline (with reason and retry_in), plus overflow (messages dropped
-- because the program did not read them) and closed.
--
-- In-process instead, with no thread (tests, the fake broker): pass `link = Link.new{...}`
-- and the client steps it on every `receive`.
--
-- Boundaries: main-thread glue over Channels. It checks arguments and tracks the status; it
-- does not know what topics mean.
local Topic = require("modules.iot.mqtt.topic")

local Client = {}
Client.__index = Client

-- What the worker is given; everything else in opts stays here.
local LINK_OPTS = { "host", "port", "client_id", "keepalive", "clean", "username", "password", "will",
  "connect_timeout", "queue_limit", "max_packet", "reconnect_min", "reconnect_max", "inbox_limit" }

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- opts.jobs: a `modules.core.jobs` (thread mode), or opts.link: an in-process Link.
--- opts.clock: for the in-process link (default love.timer.getTime). The rest is passed to
--- the link: host, port, client_id, keepalive, clean, username, password, will,
--- connect_timeout, queue_limit, max_packet, reconnect_min, reconnect_max, inbox_limit.
--- Returns the client, or nil and why.
function Client.new(opts)
  opts = opts or {}
  if opts.will then
    local ok, why = Topic.name(opts.will.topic)
    if not ok then return nil, "will: " .. why end
  end
  local self = setmetatable({ state = "connecting", clock = opts.clock or default_clock }, Client)
  if opts.link then
    self.link = opts.link
  else
    if not opts.jobs then return nil, "MQTT client needs jobs (a modules.core.jobs) or a link" end
    if opts.jobs.limit == 0 then return nil, "MQTT client needs worker threads; this jobs runs inline" end
    self.jobs = opts.jobs
    self.inbox, self.outbox = love.thread.newChannel(), love.thread.newChannel()
    local args = { inbox = self.inbox, outbox = self.outbox }
    for _, key in ipairs(LINK_OPTS) do args[key] = opts[key] end
    self.job = opts.jobs:run("modules.iot.mqtt.link", "run", args, { timeout = math.huge })
  end
  return self
end

local function send(self, cmd)
  if self.state == "closed" or self.state == "refused" then return nil, "the connection is " .. self.state end
  if self.link then return self.link:command(cmd, self.clock()) end
  self.outbox:push(cmd)
  return true
end

--- Publish `payload` (a string; numbers are converted) to `topic`. opts.qos 0|1, opts.retain.
--- Offline, it is sent on the next connection. Returns true, or nil and why.
function Client:publish(topic, payload, opts)
  opts = opts or {}
  local ok, why = Topic.name(topic)
  if not ok then return nil, why end
  if type(payload) == "number" then payload = tostring(payload) end
  if payload ~= nil and type(payload) ~= "string" then return nil, "payload must be a string" end
  local qos = opts.qos or 0
  if qos ~= 0 and qos ~= 1 then return nil, "qos must be 0 or 1" end
  return send(self, { op = "publish", topic = topic, payload = payload or "", qos = qos, retain = opts.retain == true })
end

--- Subscribe to a filter (wildcards + and #); kept across reconnects. qos 0|1, default 0.
function Client:subscribe(filter, qos)
  local ok, why = Topic.filter(filter)
  if not ok then return nil, why end
  qos = qos or 0
  if qos ~= 0 and qos ~= 1 then return nil, "qos must be 0 or 1" end
  return send(self, { op = "subscribe", filter = filter, qos = qos })
end

function Client:unsubscribe(filter)
  local ok, why = Topic.filter(filter)
  if not ok then return nil, why end
  return send(self, { op = "unsubscribe", filter = filter })
end

local STATUS = { connected = "online", offline = "offline", refused = "refused", closed = "closed" }

--- Everything that happened since the last call, in order. Call once per frame.
function Client:receive()
  local events = {}
  if self.link then
    if self.state ~= "closed" then events = self.link:step(self.clock()) end
  elseif self.inbox then
    while true do
      local e = self.inbox:pop()
      if not e then break end
      events[#events + 1] = e
    end
    if self.job.done and not self.job.ok and self.state ~= "closed" and self.job.error ~= "cancelled" then
      events[#events + 1] = { type = "closed", reason = "the connection worker stopped: " .. tostring(self.job.error) }
    end
  end
  for _, e in ipairs(events) do
    local status = STATUS[e.type]
    if status and not (self.state == "refused" and status == "closed") then self.state = status end
  end
  return events
end

--- "connecting" | "online" | "offline" | "refused" | "closed"
function Client:status() return self.state end

--- Disconnect politely and stop. The worker ends on its own.
function Client:close()
  if self.state == "closed" then return end
  if self.link then self.link:close()
  elseif self.outbox then self.outbox:push({ op = "close" }) end
  self.state = "closed"
end

return Client
