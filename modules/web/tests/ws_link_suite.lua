-- The WebSocket link over a real TCP socket on this machine, and the client on a real worker
-- thread, against a small echo server written here with LuaSocket, the frame codec and the
-- server side of the handshake.
local Client = require("modules.web.ws.client")
local Frame = require("modules.web.ws.frame")
local Handshake = require("modules.web.ws.handshake")
local Jobs = require("modules.core.jobs")
local Link = require("modules.web.ws.link")

local crypto = Link.love_crypto()

-- An echo server. It answers the upgrade (or refuses it with opts.refuse), echoes text and
-- binary messages, answers pings and closes, and on "close-me" closes the connection itself;
-- on "fragments" it answers with a message in three fragments with a ping between them.
local function echo_server(opts)
  opts = opts or {}
  local ok, socket = pcall(require, "socket")
  if not ok then return nil end
  local listener = assert(socket.bind("127.0.0.1", 0))
  listener:settimeout(0)
  local _, port = listener:getsockname()
  local srv = { socket = socket, port = tonumber(port), peers = {}, requests = {}, received = {}, accepted = 0 }

  local function send(peer, opcode, payload, fin)
    peer.sock:settimeout(2)                -- a big echo must go out whole
    assert(peer.sock:send(Frame.encode({ opcode = opcode, payload = payload, fin = fin })))
    peer.sock:settimeout(0)
  end

  local function on_frame(peer, frame)
    assert(frame.masked, "a client frame must be masked")
    if frame.opcode == Frame.TEXT or frame.opcode == Frame.BINARY then
      srv.received[#srv.received + 1] = frame.payload
      if frame.payload == "close-me" then
        send(peer, Frame.CLOSE, Frame.close_payload(1001, "restarting"))
        peer.closing = true
      elseif frame.payload == "fragments" then
        send(peer, Frame.TEXT, "frag", false)
        send(peer, Frame.PING, "mid")
        send(peer, Frame.CONTINUATION, "men", false)
        send(peer, Frame.CONTINUATION, "ted")
      else
        send(peer, frame.opcode, frame.payload)
      end
    elseif frame.opcode == Frame.PING then
      send(peer, Frame.PONG, frame.payload)
    elseif frame.opcode == Frame.PONG then
      srv.pongs = (srv.pongs or 0) + 1
    elseif frame.opcode == Frame.CLOSE then
      if not peer.closing then send(peer, Frame.CLOSE, frame.payload) end
      srv.closes = (srv.closes or 0) + 1
      peer.done = true
    end
  end

  function srv:step()
    local sock = listener:accept()
    if sock then
      sock:settimeout(0)
      self.accepted = self.accepted + 1
      self.peers[#self.peers + 1] = { sock = sock, buffer = "", reader = Frame.reader() }
    end
    for index = #self.peers, 1, -1 do
      local peer = self.peers[index]
      local data, err, partial = peer.sock:receive(65536)
      local bytes = data or partial or ""
      if not peer.open and bytes ~= "" then
        peer.buffer = peer.buffer .. bytes
        bytes = ""
        local head, rest = Handshake.split(peer.buffer)
        if head then
          local request = assert(Handshake.parse_request(head))
          self.requests[#self.requests + 1] = request
          if opts.refuse then
            peer.sock:send("HTTP/1.1 " .. opts.refuse .. " Forbidden\r\nContent-Length: 0\r\n\r\n")
            peer.done = true
          else
            peer.sock:send(assert(Handshake.response(request, crypto)))
            peer.open = true
            bytes = rest
          end
        end
      end
      if peer.open and bytes ~= "" then
        for _, frame in ipairs(assert(peer.reader:feed(bytes))) do on_frame(peer, frame) end
      end
      if peer.done or err == "closed" then
        peer.sock:close()
        table.remove(self.peers, index)
      end
    end
  end

  function srv:close()
    for _, peer in ipairs(self.peers) do peer.sock:close() end
    listener:close()
  end
  return srv
end

-- Step until `done()` or the deadline; `step()` runs once per round.
local function until_done(socket, step, done, seconds)
  local deadline = socket.gettime() + (seconds or 3)
  while socket.gettime() < deadline do
    step()
    if done() then return true end
    socket.sleep(0.002)
  end
  return false
end

local function find(events, kind, from)
  for i = from or 1, #events do if events[i].type == kind then return events[i], i end end
end

return function(t)
  t.test("a link over TCP: upgrade, echo, fragments, a server close, a reconnect, a clean close", function()
    local srv = echo_server()
    if not srv then return t.skip("no LuaSocket") end
    local socket = srv.socket
    local link = assert(Link.new({ url = "ws://127.0.0.1:" .. srv.port .. "/echo?room=1",
      headers = { Authorization = "Bearer token" }, reconnect_min = 0.05 }))
    link:command({ op = "send", data = "hello" }, 0)
    local events = {}
    local function step()
      srv:step()
      for _, e in ipairs(link:step(socket.gettime())) do events[#events + 1] = e end
    end
    t.ok(until_done(socket, step, function() return find(events, "message") ~= nil end), "the echo came back")
    t.eq(events[1].type, "open")
    t.eq(find(events, "message").data, "hello")
    t.eq(srv.requests[1].path, "/echo?room=1"); t.eq(srv.requests[1].headers.authorization, "Bearer token")

    local big = string.rep("0123456789", 7000)                  -- 70000 bytes: a 64-bit length
    link:command({ op = "send", data = big, binary = true }, socket.gettime())
    link:command({ op = "send", data = "fragments" }, socket.gettime())
    link:command({ op = "ping", data = "p1" }, socket.gettime())
    local _, first = find(events, "message")
    t.ok(until_done(socket, step, function()
      local _, at = find(events, "message", first + 1)
      return at and find(events, "message", at + 1) and find(events, "pong")
    end), "the big message, the fragmented one and the pong arrived")
    local _, at = find(events, "message", first + 1)
    t.eq(events[at].binary, true); t.eq(events[at].data, big)
    local joined = find(events, "message", at + 1)
    t.eq(joined.data, "fragmented"); t.eq(find(events, "pong").data, "p1")

    link:command({ op = "send", data = "close-me" }, socket.gettime())
    t.ok(until_done(socket, step, function() return find(events, "offline") ~= nil end))
    local offline = find(events, "offline")
    t.eq(offline.code, 1001); t.eq(offline.reason, "restarting"); t.eq(offline.retry_in, 0.05)
    local count = #events
    t.ok(until_done(socket, step, function() return find(events, "open", count + 1) ~= nil end), "it reconnected")
    t.eq(srv.accepted, 2)

    link:command({ op = "close" }, socket.gettime())
    t.ok(until_done(socket, step, function() return link.stopped ~= nil end))
    t.eq(link.stopped, "closed"); t.eq(srv.closes, 2, "the echo of the server's close, then our own")
    srv:close()
  end)

  t.test("a refused upgrade stops the link; a refused connection retries with backoff", function()
    local srv = echo_server({ refuse = 403 })
    if not srv then return t.skip("no LuaSocket") end
    local socket = srv.socket
    local link = assert(Link.new({ url = "ws://127.0.0.1:" .. srv.port .. "/" }))
    local events = {}
    t.ok(until_done(socket, function()
      srv:step()
      for _, e in ipairs(link:step(socket.gettime())) do events[#events + 1] = e end
    end, function() return link.stopped ~= nil end))
    t.eq(link.stopped, "refused"); t.eq(find(events, "refused").status, 403)
    srv:close()

    -- A port held bound but not listening: a connection to it is refused, and no suite
    -- running beside this one can be given it (the closed server's port could be).
    local held = socket.tcp()
    assert(held:bind("127.0.0.1", 0))
    local _, dead = held:getsockname()
    local closed = assert(Link.new({ url = "ws://127.0.0.1:" .. dead .. "/", connect_timeout = 1 }))
    local e = closed:step(0)[1]
    t.eq(e.type, "offline"); t.contains(e.reason, "cannot connect"); t.eq(e.retry_in, 1)
    t.eq(#closed:step(0.5), 0, "it waits out the backoff")
    t.eq(closed:step(1.1)[1].retry_in, 2, "and doubles it")
    local once = assert(Link.new({ url = "ws://127.0.0.1:" .. dead .. "/", reconnect = false }))
    once:step(0)
    held:close()
    t.eq(once.stopped, "closed", "reconnect = false stops at the first drop")
  end)

  t.test("wss:// and bad URLs are refused up front", function()
    local link, why = Link.new({ url = "wss://example.com/" })
    t.eq(link, nil); t.contains(why, "not supported")
    local client, reason = Client.new({ url = "wss://example.com/", jobs = Jobs.new({ threads = false }) })
    t.eq(client, nil); t.contains(reason, "TLS")
    t.eq(Client.new({ url = "ws://h/" }), nil, "a client needs jobs")
  end)

  t.test("the client in-process: a link stepped on receive, a close that completes", function()
    local srv = echo_server()
    if not srv then return t.skip("no LuaSocket") end
    local socket = srv.socket
    local client = assert(Client.new({ link = assert(Link.new({ url = "ws://127.0.0.1:" .. srv.port .. "/" })),
      clock = socket.gettime }))
    t.eq(client:send("hi"), true)
    local events = {}
    local function step() srv:step(); for _, e in ipairs(client:receive()) do events[#events + 1] = e end end
    t.ok(until_done(socket, step, function() return find(events, "message") ~= nil end))
    t.eq(client:status(), "open")
    client:close()
    t.eq(client:status(), "closed")
    t.ok(until_done(socket, step, function() return find(events, "closed") ~= nil end))
    t.eq(srv.closes, 1)
    t.eq(client:send("late"), nil)
    srv:close()
  end)

  t.test("the client on a worker thread: both directions through the Channels", function()
    local srv = echo_server()
    if not srv then return t.skip("no LuaSocket") end
    local socket = srv.socket
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then srv:close(); return t.skip("no worker threads here") end
    local client = assert(Client.new({ jobs = jobs, url = "ws://127.0.0.1:" .. srv.port .. "/live" }))
    t.eq(client:status(), "connecting")
    client:send('{"type":"auth"}')
    client:send_binary("\0\1\2\255")
    local events = {}
    local function step()
      srv:step()
      jobs:update()
      for _, e in ipairs(client:receive()) do events[#events + 1] = e end
    end
    t.ok(until_done(socket, step, function()
      local _, at = find(events, "message")
      return at and find(events, "message", at + 1)
    end), "both echoes arrived")
    t.eq(client:status(), "open")
    local _, at = find(events, "message")
    t.eq(events[at].data, '{"type":"auth"}'); t.eq(events[at + 1].data, "\0\1\2\255"); t.eq(events[at + 1].binary, true)
    client:ping("are you there")
    t.ok(until_done(socket, step, function() return find(events, "pong") ~= nil end))
    t.eq(find(events, "pong").data, "are you there")
    client:close()
    t.ok(until_done(socket, step, function() return jobs:idle() end), "the worker ended after close")
    t.eq(srv.closes, 1, "it said goodbye")
    t.ok(find(events, "closed"))
    jobs:shutdown()
    srv:close()
  end)

  -- LÖVE seeds its shared generator with os.time(), so two programs started in the same second
  -- (or anyone who knows when it started) would know the key and every mask.
  t.test("the Sec-WebSocket-Key does not follow from love.math's seed", function()
    local srv = echo_server()
    if not srv then return t.skip("no LuaSocket") end
    local ok, lmath = pcall(require, "love.math")
    if not ok or not lmath.setRandomSeed then srv:close(); return t.skip("no love.math") end
    local socket = srv.socket
    local saved = lmath.getRandomState()
    for round = 1, 2 do
      lmath.setRandomSeed(12345)                           -- the same start, as in the same second
      local jobs = Jobs.new({ threads = 1 })               -- a fresh thread, a fresh Lua state
      if jobs.limit == 0 then srv:close(); return t.skip("no worker threads here") end
      local client = assert(Client.new({ jobs = jobs, url = "ws://127.0.0.1:" .. srv.port .. "/k" }))
      t.ok(until_done(socket, function() srv:step(); jobs:update(); client:receive() end,
        function() return #srv.requests >= round end), "the upgrade arrived")
      client:close()
      until_done(socket, function() srv:step(); jobs:update(); client:receive() end, function() return jobs:idle() end)
      jobs:shutdown()
    end
    lmath.setRandomState(saved)
    srv:close()
    local a, b = srv.requests[1].headers["sec-websocket-key"], srv.requests[2].headers["sec-websocket-key"]
    t.ok(a and b, "both keys were read")
    t.ok(a ~= b, "two links from the same love.math seed gave two keys: " .. tostring(a))
    t.ok(Link.seeded_random()(16) ~= Link.seeded_random()(16), "two generators, two streams")
  end)
end
