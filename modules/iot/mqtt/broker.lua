-- Broker: an in-memory MQTT broker for tests, and for trying an IoT program with no devices.
--
--   local Broker = require("modules.iot.mqtt.broker")
--   local broker = Broker.new({ users = { panel = "secret" } })   -- omit users to accept anyone
--   local link = Link.new({ connect = broker.connect, ... })        -- the client talks to it
--   broker:publish("home/room1/temperature", "21.5", { retain = true })   -- a device speaks
--   broker.published                                                -- every publish it routed
--   broker:drop_all()                                               -- pull the cable
--
-- It speaks the same bytes as a real broker: CONNECT/CONNACK, SUBSCRIBE with wildcards,
-- QoS 0 and 1, retained messages, ping, UNSUBSCRIBE, DISCONNECT, and the will on a lost
-- connection. It does not persist sessions: every connection is clean.
--
-- Boundaries: pure Lua and in-process. A connection is a table with send/receive/close, the
-- same shape `modules.iot.mqtt.link` expects of a socket.
local Packet = require("modules.iot.mqtt.packet")
local Topic = require("modules.iot.mqtt.topic")

local Broker = {}
Broker.__index = Broker

--- opts.users: { name = password } to require a login; opts.refuse: a CONNACK code to refuse
--- every connection with (for tests).
function Broker.new(opts)
  opts = opts or {}
  local self = setmetatable({ users = opts.users, refuse = opts.refuse, conns = {}, retained = {},
    published = {}, connects = 0 }, Broker)
  self.connect = function(host, port) return self:open(host, port) end
  return self
end

local function deliver(conn, topic, payload, qos, retain)
  local p = { type = "publish", topic = topic, payload = payload, qos = qos, retain = retain }
  if qos == 1 then
    conn.next_id = conn.next_id % 65535 + 1
    p.id = conn.next_id
  end
  conn.to_client[#conn.to_client + 1] = Packet.encode(p)
end

--- Route one publish to every subscriber, as a broker does. A device's publish, or a client's.
function Broker:publish(topic, payload, opts)
  opts = opts or {}
  local qos = opts.qos or 0
  self.published[#self.published + 1] = { topic = topic, payload = payload, qos = qos, retain = opts.retain == true }
  if opts.retain then self.retained[topic] = (payload ~= "" and payload) or nil end
  for _, conn in ipairs(self.conns) do
    if conn.online then
      local best
      for filter, granted in pairs(conn.subs) do
        if Topic.match(filter, topic) then best = math.max(best or 0, granted) end
      end
      if best then deliver(conn, topic, payload, math.min(qos, best), false) end
    end
  end
end

local function lost(self, conn, send_will)
  if not conn.online then return end
  conn.online = false
  if send_will and conn.will then
    self:publish(conn.will.topic, conn.will.payload, { qos = conn.will.qos, retain = conn.will.retain })
  end
end

local function handle(self, conn, p)
  local reply = function(q) conn.to_client[#conn.to_client + 1] = Packet.encode(q) end
  if p.type == "connect" then
    local code = self.refuse or 0
    if code == 0 and self.users and self.users[p.username or ""] ~= p.password then code = 4 end
    reply({ type = "connack", code = code })
    if code ~= 0 then conn.online = false; return end
    conn.client_id, conn.will, conn.connected = p.client_id, p.will, true
    self.connects = self.connects + 1
  elseif not conn.connected then
    lost(self, conn, false)
  elseif p.type == "subscribe" then
    local codes = {}
    for index, topic in ipairs(p.topics) do
      if Topic.filter(topic.filter) then
        local granted = math.min(topic.qos, 1)
        conn.subs[topic.filter] = granted
        codes[index] = granted
      else
        codes[index] = 128
      end
    end
    reply({ type = "suback", id = p.id, codes = codes })
    for index, topic in ipairs(p.topics) do
      if codes[index] < 128 then
        local names = {}
        for name in pairs(self.retained) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
          if Topic.match(topic.filter, name) then deliver(conn, name, self.retained[name], codes[index], true) end
        end
      end
    end
  elseif p.type == "unsubscribe" then
    for _, filter in ipairs(p.filters) do conn.subs[filter] = nil end
    reply({ type = "unsuback", id = p.id })
  elseif p.type == "publish" then
    if p.qos == 1 then reply({ type = "puback", id = p.id }) end
    if not p.dup or not conn.seen[p.id] then
      if p.id then conn.seen[p.id] = true end
      self:publish(p.topic, p.payload, { qos = p.qos, retain = p.retain })
    end
  elseif p.type == "pingreq" then
    reply({ type = "pingresp" })
  elseif p.type == "disconnect" then
    lost(self, conn, false)
  end
end

--- A new connection from a client. Returns a socket-like table:
--- send(bytes) -> #bytes | nil, "closed"; receive() -> bytes ("" when nothing) | nil, "closed"; close().
function Broker:open()
  local conn = { online = true, subs = {}, to_client = {}, seen = {}, next_id = 0, reader = Packet.reader() }
  self.conns[#self.conns + 1] = conn
  local broker = self
  local socket = {}
  function socket.send(_, bytes)
    if not conn.online then return nil, "closed" end
    local packets = conn.reader:feed(bytes)
    if not packets then lost(broker, conn, true); return nil, "closed" end
    for _, p in ipairs(packets) do
      if conn.online then handle(broker, conn, p) end
    end
    return #bytes
  end
  function socket.receive()
    local bytes = table.concat(conn.to_client)
    conn.to_client = {}
    if bytes ~= "" then return bytes end
    if not conn.online then return nil, "closed" end
    return ""
  end
  function socket.close() lost(broker, conn, true) end
  conn.socket = socket
  return socket
end

--- How many connections are up.
function Broker:online()
  local n = 0
  for _, conn in ipairs(self.conns) do if conn.online then n = n + 1 end end
  return n
end

--- Lose every connection, as when the network goes down. Wills are sent.
function Broker:drop_all()
  for _, conn in ipairs(self.conns) do lost(self, conn, true) end
end

return Broker
