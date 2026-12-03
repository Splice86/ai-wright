-- Session: the MQTT 3.1.1 client protocol as a pure state machine. No sockets, no clock of
-- its own: bytes and the time are passed in, bytes and events come out.
--
--   local Session = require("modules.iot.mqtt.session")
--   local s = Session.new({ client_id = "lamp-panel", keepalive = 30, username = "u", password = "p" })
--   s:subscribe("home/+/state", 1)
--   send(s:open(now))                       -- a fresh connection: the CONNECT packet
--   local events = s:feed(bytes, now)       -- what arrived; replies are queued
--   s:tick(now)                             -- keep-alive and timeouts
--   send(s:take())                          -- every byte queued since the last take
--   s:closed("connection reset")            -- the connection is gone
--
-- Events (plain tables):
--   { type = "connected", session_present }          CONNACK accepted
--   { type = "refused", code, reason }               CONNACK refused; do not retry blindly
--   { type = "message", topic, payload, qos, retain } a PUBLISH from the broker
--   { type = "subscribed", filter, qos }             qos is the granted one, or nil when refused
--   { type = "unsubscribed", filter }
--   { type = "delivered", topic, id }                a QoS 1 publish was acknowledged
--   { type = "offline", reason }                     the connection is lost or should be dropped
--
-- What it keeps across connections: subscriptions (sent again on every CONNACK, since a clean
-- session forgets them), QoS 1 publishes not yet acknowledged (sent again with dup set), and
-- publishes made while offline (up to opts.queue_limit, oldest dropped first).
--
-- Boundaries: protocol only. It knows nothing about sockets, threads or what topics mean.
local Packet = require("modules.iot.mqtt.packet")

local Session = {}
Session.__index = Session

--- opts: client_id (default "": the broker assigns one), keepalive (seconds, default 30),
--- clean (default true), username, password, will = { topic, payload, qos, retain },
--- connect_timeout (seconds to wait for CONNACK, default 10), queue_limit (default 256),
--- max_packet (the largest packet accepted from the broker, default 1 MiB: a bigger one
--- ends the connection with a protocol error that says so).
function Session.new(opts)
  opts = opts or {}
  return setmetatable({
    opts = opts,
    keepalive = opts.keepalive or 30,
    connect_timeout = opts.connect_timeout or 10,
    queue_limit = opts.queue_limit or 256,
    state = "offline",
    out = {},
    subscriptions = {}, order = {},   -- filter -> qos, and filters in the order they were added
    inflight = {}, inflight_order = {}, -- id -> publish packet (QoS 1, not acknowledged)
    queued = {},                       -- publishes made while offline
    pending = {},                      -- id -> { kind, filters }
    next_id = 0, dropped = 0,
  }, Session)
end

local function send(self, p, now)
  self.out[#self.out + 1] = Packet.encode(p)
  if now then self.last_out = now end
end

local function new_id(self)
  for _ = 1, 65535 do
    self.next_id = self.next_id % 65535 + 1
    local id = self.next_id
    if not self.inflight[id] and not self.pending[id] then return id end
  end
  error("mqtt: every packet id is in use")
end

--- Start a connection. Returns the bytes to send first (CONNECT).
function Session:open(now)
  self.reader = Packet.reader({ max_packet = self.opts.max_packet })
  self.state = "connecting"
  self.opened_at, self.last_out, self.ping_at = now, now, nil
  self.pending = {}
  self.out = {}
  local o = self.opts
  send(self, { type = "connect", client_id = o.client_id or "", keepalive = self.keepalive,
    clean = o.clean ~= false, username = o.username, password = o.password, will = o.will }, now)
  return self:take()
end

--- The connection is gone. Returns the offline event, or nil when it was already offline.
function Session:closed(reason)
  if self.state == "offline" then return nil end
  self.state = "offline"
  self.reader, self.out, self.pending = nil, {}, {}
  return { type = "offline", reason = reason or "closed" }
end

--- The bytes queued since the last call, as one string ("" when nothing is queued).
function Session:take()
  local bytes = table.concat(self.out)
  self.out = {}
  return bytes
end

local function send_subscriptions(self, filters, now)
  if #filters == 0 then return end
  local id, topics = new_id(self), {}
  for index, filter in ipairs(filters) do topics[index] = { filter = filter, qos = self.subscriptions[filter] } end
  self.pending[id] = { kind = "subscribe", filters = filters }
  send(self, { type = "subscribe", id = id, topics = topics }, now)
end

local function send_publish(self, p, now)
  if p.qos == 1 then
    if not p.id then
      p.id = new_id(self)
      self.inflight[p.id] = p
      self.inflight_order[#self.inflight_order + 1] = p.id
    end
  end
  send(self, p, now)
end

local function on_connack(self, p, now, events)
  if p.code ~= 0 then
    self.state = "offline"
    events[#events + 1] = { type = "refused", code = p.code, reason = Packet.REFUSED[p.code] or ("code " .. p.code) }
    return
  end
  self.state = "connected"
  events[#events + 1] = { type = "connected", session_present = p.session_present }
  send_subscriptions(self, self.order, now)
  local resend = {}
  for _, id in ipairs(self.inflight_order) do
    local q = self.inflight[id]
    if q then q.dup = true; resend[#resend + 1] = q end
  end
  for _, q in ipairs(resend) do send(self, q, now) end
  local queued = self.queued
  self.queued = {}
  for _, q in ipairs(queued) do send_publish(self, q, now) end
end

local function on_packet(self, p, now, events)
  local kind = p.type
  if kind == "connack" then
    if self.state ~= "connecting" then return "unexpected connack" end
    on_connack(self, p, now, events)
  elseif self.state ~= "connected" then
    return "a " .. kind .. " before connack"
  elseif kind == "publish" then
    events[#events + 1] = { type = "message", topic = p.topic, payload = p.payload, qos = p.qos, retain = p.retain }
    if p.qos == 1 then send(self, { type = "puback", id = p.id }, now) end
  elseif kind == "puback" then
    local q = self.inflight[p.id]
    if q then
      self.inflight[p.id] = nil
      for index, id in ipairs(self.inflight_order) do
        if id == p.id then table.remove(self.inflight_order, index); break end
      end
      events[#events + 1] = { type = "delivered", topic = q.topic, id = p.id }
    end
  elseif kind == "suback" then
    local pending = self.pending[p.id]
    if pending and pending.kind == "subscribe" then
      self.pending[p.id] = nil
      for index, filter in ipairs(pending.filters) do
        local code = p.codes[index]
        events[#events + 1] = { type = "subscribed", filter = filter, qos = (code and code < 128) and code or nil }
      end
    end
  elseif kind == "unsuback" then
    local pending = self.pending[p.id]
    if pending and pending.kind == "unsubscribe" then
      self.pending[p.id] = nil
      for _, filter in ipairs(pending.filters) do events[#events + 1] = { type = "unsubscribed", filter = filter } end
    end
  elseif kind == "pingresp" then
    self.ping_at = nil
  else
    return "a client does not accept " .. kind
  end
end

--- Bytes from the broker. Returns the events they caused, in order. A malformed stream or
--- a protocol error ends with an offline event; the caller should close the connection.
function Session:feed(bytes, now)
  local events = {}
  if self.state == "offline" or not self.reader then return events end
  local packets, why = self.reader:feed(bytes)
  if not packets then
    events[#events + 1] = self:closed("protocol error: " .. why)
    return events
  end
  for _, p in ipairs(packets) do
    local err = on_packet(self, p, now, events)
    if err then
      events[#events + 1] = self:closed("protocol error: " .. err)
      return events
    end
    if self.state == "offline" then break end   -- refused
  end
  return events
end

--- Keep the connection alive and notice when it is dead. Returns events (at most one offline).
function Session:tick(now)
  local events = {}
  if self.state == "connecting" then
    if now - self.opened_at >= self.connect_timeout then events[1] = self:closed("no connack") end
  elseif self.state == "connected" and self.keepalive > 0 then
    if self.ping_at then
      if now - self.ping_at >= self.keepalive then events[1] = self:closed("keepalive timeout") end
    elseif now - self.last_out >= self.keepalive then
      self.ping_at = now
      send(self, { type = "pingreq" }, now)
    end
  end
  return events
end

--- Publish. opts.qos (0 or 1), opts.retain. Offline, it waits for the next connection.
--- Returns true, or nil and why.
function Session:publish(topic, payload, opts, now)
  opts = opts or {}
  local p = { type = "publish", topic = topic, payload = payload or "", qos = opts.qos or 0, retain = opts.retain == true }
  if p.qos ~= 0 and p.qos ~= 1 then return nil, "qos must be 0 or 1" end
  if self.state == "connected" then
    send_publish(self, p, now)
  else
    self.queued[#self.queued + 1] = p
    if #self.queued > self.queue_limit then
      table.remove(self.queued, 1)
      self.dropped = self.dropped + 1
    end
  end
  return true
end

--- Subscribe (kept for every later connection). qos 0 or 1, default 0.
function Session:subscribe(filter, qos, now)
  qos = qos or 0
  if qos ~= 0 and qos ~= 1 then return nil, "qos must be 0 or 1" end
  if self.subscriptions[filter] == nil then self.order[#self.order + 1] = filter end
  self.subscriptions[filter] = qos
  if self.state == "connected" then send_subscriptions(self, { filter }, now) end
  return true
end

function Session:unsubscribe(filter, now)
  if self.subscriptions[filter] == nil then return true end
  self.subscriptions[filter] = nil
  for index, f in ipairs(self.order) do
    if f == filter then table.remove(self.order, index); break end
  end
  if self.state == "connected" then
    local id = new_id(self)
    self.pending[id] = { kind = "unsubscribe", filters = { filter } }
    send(self, { type = "unsubscribe", id = id, filters = { filter } }, now)
  end
  return true
end

--- A polite goodbye: the DISCONNECT bytes to send before closing (the will is not sent).
function Session:disconnect()
  if self.state == "offline" then return "" end
  send(self, { type = "disconnect" })
  local bytes = self:take()
  self:closed("disconnected")
  return bytes
end

return Session
