-- The link over a real TCP socket on this machine, and the client on a real worker thread.
-- The broker end is the in-memory one, fed by hand from a LuaSocket server.
local Broker = require("modules.iot.mqtt.broker")
local Client = require("modules.iot.mqtt.client")
local Jobs = require("modules.core.jobs")
local Link = require("modules.iot.mqtt.link")

local function server()
  local ok, socket = pcall(require, "socket")
  if not ok then return nil end
  local listener = assert(socket.bind("127.0.0.1", 0))
  listener:settimeout(1)
  local _, port = listener:getsockname()
  return socket, listener, tonumber(port)
end

-- Relay bytes between one accepted TCP connection and a fake broker connection.
local function relay(peer, conn)
  local data, err, partial = peer:receive(65536)
  local bytes = data or partial
  if bytes and bytes ~= "" then conn:send(bytes) end
  local reply = conn:receive()
  if reply and reply ~= "" then peer:send(reply) end
  return err ~= "closed"
end

return function(t)
  t.test("connect, subscribe and receive over TCP", function()
    local socket, listener, port = server()
    if not socket then return t.skip("no LuaSocket") end
    local broker = Broker.new()
    local link = Link.new({ host = "127.0.0.1", port = port, client_id = "tcp-test" })
    link:command({ op = "subscribe", filter = "home/#", qos = 1 }, 0)
    local events = link:step(0)                  -- connects and sends CONNECT
    local peer = assert(listener:accept())
    peer:settimeout(0.05)
    local conn = broker:open()
    local got = {}
    local clock = socket.gettime
    local deadline = clock() + 2
    local published = false
    while clock() < deadline do
      relay(peer, conn)
      for _, e in ipairs(link:step(clock())) do got[#got + 1] = e end
      if not published and broker.conns[1].subs["home/#"] then
        broker:publish("home/room1/temperature", "21.5", { qos = 1 })
        published = true
      end
      local message
      for _, e in ipairs(got) do if e.type == "message" then message = e end end
      if message then
        t.eq(message.topic, "home/room1/temperature"); t.eq(message.payload, "21.5")
        break
      end
      link:wait(0.005)
    end
    t.eq(#events, 0, "nothing to report before the broker answers")
    t.eq(got[1].type, "connected")
    t.ok(published, "the subscription reached the broker")
    link:close()
    peer:close(); listener:close()
  end)

  t.test("a refused TCP connection is an offline event with a retry", function()
    local socket, listener, port = server()
    if not socket then return t.skip("no LuaSocket") end
    listener:close()
    -- Port 1 is privileged: no suite can bind it, so the refusal cannot race with another suite's server
    -- taking the port just freed (suites run in parallel). The real TCP path is still the one tested.
    local link = Link.new({ host = "127.0.0.1", port = 1, connect_timeout = 1 })
    local e = link:step(0)[1]
    t.eq(e.type, "offline"); t.contains(e.reason, "cannot connect"); t.eq(e.retry_in, 1)
  end)
  t.test("the client on a worker thread: both directions through the Channels", function()
    local socket, listener, port = server()
    if not socket then return t.skip("no LuaSocket") end
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then listener:close(); return t.skip("no worker threads here") end
    local broker = Broker.new()
    local client = assert(Client.new({ jobs = jobs, host = "127.0.0.1", port = port, client_id = "thread-test" }))
    client:subscribe("home/door")
    client:publish("home/lamp/set", "on", { qos = 1 })
    local peer = assert(listener:accept())
    peer:settimeout(0.01)
    local conn = broker:open()
    local message, delivered, published
    local deadline = socket.gettime() + 3
    while socket.gettime() < deadline and not (message and delivered) do
      relay(peer, conn)
      jobs:update()
      for _, e in ipairs(client:receive()) do
        if e.type == "message" then message = e end
        if e.type == "delivered" then delivered = e end
      end
      if not published and broker.conns[1].subs["home/door"] then
        broker:publish("home/door", "open")
        published = true
      end
    end
    t.eq(client:status(), "online")
    t.ok(delivered, "the lamp command was acknowledged")
    t.eq(broker.published[1].payload, "on", "the broker got the lamp command")
    t.ok(message, "the door message arrived")
    t.eq(message and message.payload, "open")
    client:close()
    deadline = socket.gettime() + 2
    while socket.gettime() < deadline and not jobs:idle() do relay(peer, conn); jobs:update(); socket.sleep(0.005) end
    t.ok(jobs:idle(), "the worker ended after close")
    t.eq(broker:online(), 0, "it said goodbye")
    jobs:shutdown()
    peer:close(); listener:close()
  end)
end
