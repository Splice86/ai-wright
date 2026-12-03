-- The client and link against the in-memory broker: both directions, reconnect, refusal.
local Broker = require("modules.iot.mqtt.broker")
local Client = require("modules.iot.mqtt.client")
local Link = require("modules.iot.mqtt.link")

local function setup(opts)
  opts = opts or {}
  local broker = Broker.new(opts.broker)
  local now = 0
  local link_opts = { connect = broker.connect, client_id = "panel", keepalive = 10, reconnect_min = 1, reconnect_max = 4 }
  for k, v in pairs(opts.link or {}) do link_opts[k] = v end
  local client = assert(Client.new({ link = Link.new(link_opts), clock = function() return now end }))
  local all = {}
  local function pump(seconds)
    local events = {}
    for _ = 1, 3 do
      for _, e in ipairs(client:receive()) do events[#events + 1] = e; all[#all + 1] = e end
    end
    now = now + (seconds or 0)
    return events
  end
  return broker, client, pump, all, function(n) now = n end
end

local function find(events, kind)
  for _, e in ipairs(events) do if e.type == kind then return e end end
end

return function(t)
  t.test("the program reads a device's messages", function()
    local broker, client, pump = setup()
    client:subscribe("home/+/temperature", 1)
    pump()
    t.eq(client:status(), "online")
    broker:publish("home/room1/temperature", "21.5", { qos = 1 })
    broker:publish("home/room1/humidity", "40")
    local e = find(pump(), "message")
    t.eq(e.topic, "home/room1/temperature"); t.eq(e.payload, "21.5"); t.eq(e.qos, 1)
  end)

  t.test("the program controls a device, and hears it was delivered", function()
    local broker, client, pump = setup()
    pump()
    t.eq(client:publish("home/lamp/set", "on", { qos = 1, retain = true }), true)
    local delivered = find(pump(), "delivered")
    t.eq(delivered.topic, "home/lamp/set")
    t.eq(broker.published[1].topic, "home/lamp/set"); t.eq(broker.published[1].payload, "on")
    t.eq(broker.retained["home/lamp/set"], "on")
  end)

  t.test("a retained state arrives on subscribe", function()
    local broker, client, pump = setup()
    broker:publish("home/door", "closed", { retain = true })
    client:subscribe("home/door")
    local e = find(pump(), "message")
    t.eq(e.payload, "closed"); t.eq(e.retain, true)
  end)

  t.test("bad arguments are refused before they reach the wire", function()
    local _, client = setup()
    local ok, why = client:publish("home/+", "x"); t.eq(ok, nil); t.contains(why, "wildcard")
    ok, why = client:subscribe("home/#/x"); t.eq(ok, nil); t.contains(why, "#")
    ok, why = client:publish("a", {}); t.eq(ok, nil); t.contains(why, "string")
    ok, why = client:publish("a", "x", { qos = 2 }); t.eq(ok, nil); t.contains(why, "qos")
    t.eq(client:publish("a", 21.5), true, "a number is sent as text")
    t.eq(select(2, Client.new({})), "MQTT client needs jobs (a modules.core.jobs) or a link")
  end)

  t.test("a dropped connection comes back, resubscribes and sends what waited", function()
    local broker, client, pump = setup()
    client:subscribe("home/#")
    pump()
    broker:drop_all()
    local lost = find(pump(), "offline")
    t.ok(lost, "the drop is reported"); t.eq(lost.retry_in, 1)
    t.eq(client:status(), "offline")
    client:publish("home/lamp/set", "off")
    pump(1)
    pump()
    t.eq(client:status(), "online")
    t.eq(broker.connects, 2)
    t.eq(broker.published[#broker.published].payload, "off", "the offline publish went out on reconnect")
    broker:publish("home/door", "open")
    t.eq(find(pump(), "message").topic, "home/door", "the subscription survived the reconnect")
  end)

  t.test("an unreachable broker is retried with growing backoff", function()
    local broker = Broker.new()
    local now, attempts = 0, 0
    local link = Link.new({ connect = function(...) attempts = attempts + 1; return nil, "connection refused" end,
      reconnect_min = 1, reconnect_max = 4 })
    local client = Client.new({ link = link, clock = function() return now end })
    local waits = {}
    for step = 0, 20 do
      now = step
      for _, e in ipairs(client:receive()) do waits[#waits + 1] = e.retry_in end
    end
    t.eq(table.concat(waits, ","), "1,2,4,4,4,4,4", "attempts at 0, 1, 3, 7, 11, 15, 19")
    t.eq(client:status(), "offline")
    t.eq(broker:online(), 0)
  end)

  t.test("a refused login stops instead of hammering the broker", function()
    local broker, client, pump = setup({ broker = { users = { panel = "right" } }, link = { username = "panel", password = "wrong" } })
    local e = find(pump(), "refused")
    t.eq(e.code, 4)
    pump(10); pump(10)
    t.eq(client:status(), "refused")
    t.eq(#broker.conns, 1, "no second attempt")
    t.eq(select(2, client:publish("a", "x")), "the connection is refused")
  end)

  t.test("the right login is accepted", function()
    local _, client, pump = setup({ broker = { users = { panel = "right" } }, link = { username = "panel", password = "right" } })
    pump()
    t.eq(client:status(), "online")
  end)

  t.test("the will is published when the program vanishes, not when it closes", function()
    local broker, client, pump = setup({ link = { will = { topic = "home/panel/status", payload = "gone", retain = true } } })
    pump()
    broker:drop_all()
    t.eq(broker.retained["home/panel/status"], "gone")
    local broker2, client2, pump2 = setup({ link = { will = { topic = "home/panel/status", payload = "gone" } } })
    pump2()
    client2:close()
    t.eq(#broker2.published, 0)
    t.eq(client2:status(), "closed")
    t.eq(broker2:online(), 0)
  end)

  t.test("keep-alive holds an idle connection open", function()
    local broker, client, pump = setup()
    pump()
    for _ = 1, 10 do pump(5) end
    t.eq(client:status(), "online")
    t.eq(broker.connects, 1)
  end)
end
