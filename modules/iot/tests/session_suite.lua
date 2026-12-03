-- The MQTT session against scripted broker bytes: every protocol path, no socket, no clock.
local Packet = require("modules.iot.mqtt.packet")
local Session = require("modules.iot.mqtt.session")

local function sent(s)
  local packets = Packet.reader():feed(s:take())
  return packets
end

local function types(packets)
  local out = {}
  for i, p in ipairs(packets) do out[i] = p.type end
  return table.concat(out, ",")
end

local function online(opts)
  local s = Session.new(opts or { client_id = "panel", keepalive = 10 })
  s:open(0)
  local events = s:feed(Packet.encode({ type = "connack", code = 0 }), 0)
  return s, events
end

return function(t)
  t.test("open sends CONNECT and a CONNACK brings it online", function()
    local s = Session.new({ client_id = "panel", keepalive = 10, username = "u", password = "p" })
    local p = Packet.reader():feed(s:open(0))[1]
    t.eq(p.type, "connect"); t.eq(p.client_id, "panel"); t.eq(p.username, "u")
    t.eq(s.state, "connecting")
    local events = s:feed(Packet.encode({ type = "connack", code = 0 }), 1)
    t.eq(events[1].type, "connected"); t.eq(s.state, "connected")
  end)

  t.test("a refused CONNACK says why and goes offline", function()
    local s = Session.new({})
    s:open(0)
    local events = s:feed(Packet.encode({ type = "connack", code = 4 }), 0)
    t.eq(events[1].type, "refused"); t.eq(events[1].code, 4); t.contains(events[1].reason, "password")
    t.eq(s.state, "offline")
  end)

  t.test("subscriptions made before connecting are sent on CONNACK, and acknowledged", function()
    local s = Session.new({})
    s:subscribe("home/#", 1); s:subscribe("x/+", 0)
    s:open(0)
    s:take()
    s:feed(Packet.encode({ type = "connack", code = 0 }), 0)
    local p = sent(s)[1]
    t.eq(p.type, "subscribe"); t.eq(#p.topics, 2); t.eq(p.topics[1].filter, "home/#"); t.eq(p.topics[1].qos, 1)
    local events = s:feed(Packet.encode({ type = "suback", id = p.id, codes = { 1, 128 } }), 0)
    t.eq(events[1].type, "subscribed"); t.eq(events[1].filter, "home/#"); t.eq(events[1].qos, 1)
    t.eq(events[2].filter, "x/+"); t.eq(events[2].qos, nil, "a refused filter has no qos")
  end)

  t.test("a QoS 1 message from the broker is delivered and acknowledged", function()
    local s = online()
    s:take()
    local events = s:feed(Packet.encode({ type = "publish", topic = "home/temp", payload = "21.5", qos = 1, id = 9 }), 1)
    t.eq(events[1].type, "message"); t.eq(events[1].topic, "home/temp"); t.eq(events[1].payload, "21.5")
    local ack = sent(s)[1]
    t.eq(ack.type, "puback"); t.eq(ack.id, 9)
  end)

  t.test("a QoS 1 publish waits for its PUBACK, and is resent with dup after a reconnect", function()
    local s = online()
    s:take()
    s:publish("home/lamp/set", "on", { qos = 1 }, 1)
    local p = sent(s)[1]
    t.eq(p.type, "publish"); t.eq(p.qos, 1); t.eq(p.dup, false)
    s:closed("cable pulled")
    s:open(2); s:take()
    s:feed(Packet.encode({ type = "connack", code = 0 }), 2)
    local again = sent(s)[1]
    t.eq(again.id, p.id); t.eq(again.dup, true)
    local events = s:feed(Packet.encode({ type = "puback", id = p.id }), 3)
    t.eq(events[1].type, "delivered"); t.eq(events[1].topic, "home/lamp/set")
    t.eq(next(s.inflight), nil)
  end)

  t.test("publishes made offline wait for the connection, the oldest dropped past the limit", function()
    local s = Session.new({ queue_limit = 2 })
    s:publish("a", "1"); s:publish("a", "2"); s:publish("a", "3")
    t.eq(s.dropped, 1)
    s:open(0); s:take()
    s:feed(Packet.encode({ type = "connack", code = 0 }), 0)
    local packets = sent(s)
    t.eq(types(packets), "publish,publish"); t.eq(packets[1].payload, "2"); t.eq(packets[2].payload, "3")
  end)

  t.test("keep-alive pings when idle and gives up when no answer comes", function()
    local s = online({ keepalive = 10 })
    s:take()
    t.eq(#s:tick(5), 0); t.eq(s:take(), "")
    s:tick(10)
    t.eq(sent(s)[1].type, "pingreq")
    s:feed(Packet.encode({ type = "pingresp" }), 11)
    t.eq(s.ping_at, nil)
    s:tick(20)
    t.eq(sent(s)[1].type, "pingreq")
    local events = s:tick(30)
    t.eq(events[1].type, "offline"); t.eq(events[1].reason, "keepalive timeout")
  end)

  t.test("no CONNACK in time is a lost connection", function()
    local s = Session.new({ connect_timeout = 5 })
    s:open(0)
    t.eq(#s:tick(4), 0)
    t.eq(s:tick(5)[1].reason, "no connack")
  end)

  t.test("a broker that breaks the protocol is dropped", function()
    local s = Session.new({})
    s:open(0)
    local events = s:feed(Packet.encode({ type = "publish", topic = "a", payload = "x" }), 0)
    t.eq(events[1].type, "offline"); t.contains(events[1].reason, "before connack")
    s = online()
    events = s:feed("\0\0", 0)
    t.contains(events[1].reason, "protocol error")
  end)

  t.test("unsubscribe forgets the filter for later connections", function()
    local s = online()
    s:subscribe("home/#", 0, 0)
    local sub = sent(s)[1]
    s:feed(Packet.encode({ type = "suback", id = sub.id, codes = { 0 } }), 0)
    s:unsubscribe("home/#", 0)
    local un = sent(s)[1]
    t.eq(un.type, "unsubscribe")
    t.eq(s:feed(Packet.encode({ type = "unsuback", id = un.id }), 0)[1].type, "unsubscribed")
    s:closed("x"); s:open(1); s:take()
    s:feed(Packet.encode({ type = "connack", code = 0 }), 1)
    t.eq(s:take(), "", "nothing to resubscribe")
  end)

  t.test("disconnect sends DISCONNECT and goes offline", function()
    local s = online()
    s:take()
    local p = Packet.reader():feed(s:disconnect())[1]
    t.eq(p.type, "disconnect"); t.eq(s.state, "offline")
  end)
end
