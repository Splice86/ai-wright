-- Link: one WebSocket connection that stays up. It connects, feeds the session, keeps it
-- alive and reconnects with backoff when the connection drops. This is the only file in
-- modules/web/ws that opens a socket.
--
-- It runs on a worker thread, started by `modules.web.ws.client`:
--
--   jobs:run("modules.web.ws.link", "run", { url = "ws://192.168.1.10:8123/api/websocket",
--     inbox = inbox, outbox = outbox }, { timeout = math.huge })
--
-- The two Channels are the whole interface: commands go in on `outbox`
-- ({ op = "send", data, binary } | { op = "ping", data } | { op = "close", code, reason })
-- and events come back on `inbox`. Channels, not `ctx.emit`, because a job keeps every
-- emitted value and this job may run for days.
--
-- In-process, for tests, it is stepped by hand:
--
--   local link = Link.new({ url = "ws://127.0.0.1:9000/", crypto = crypto, random = random })
--   link:command({ op = "send", data = "hello" }, now)
--   local events = link:step(now)
--
-- `opts.connect(host, port)` returns a connection: send(bytes) -> count sent | nil, why;
-- receive() -> bytes ("" when nothing has arrived) | nil, why; close(); and optionally
-- wait(seconds). The default is `Link.tcp`, LÖVE's bundled LuaSocket. There is no TLS, so
-- there is no wss://.
--
-- Boundaries: an adapter. Protocol decisions are in `session.lua`; this moves bytes.
local Handshake = require("modules.web.ws.handshake")
local Session = require("modules.web.ws.session")

local Link = {}
Link.__index = Link

--- A TCP connection through LuaSocket, non-blocking after the connect.
function Link.tcp(host, port, timeout)
  local socket = require("socket")
  local sock = socket.tcp()
  sock:settimeout(timeout or 5)
  local ok, why = sock:connect(host, port)
  if not ok then sock:close(); return nil, why end
  sock:settimeout(0)
  pcall(sock.setoption, sock, "tcp-nodelay", true)
  local ended = nil
  local conn = {}
  function conn.send(_, bytes)
    local sent, err, last = sock:send(bytes)
    if sent then return sent end
    if err == "timeout" then return last or 0 end
    return nil, err
  end
  function conn.receive()
    if ended then return nil, ended end
    local data, err, partial = sock:receive(65536)
    if data then return data end
    if err == "timeout" then return partial or "" end
    ended = err
    if partial and partial ~= "" then return partial end
    return nil, err
  end
  function conn.wait(_, seconds) socket.select({ sock }, nil, seconds) end
  function conn.close() sock:close() end
  return conn
end

--- LÖVE's hashing and base64, for the handshake. Needs `love.data` (every thread has it).
function Link.love_crypto()
  return {
    sha1 = function(bytes) return love.data.hash("sha1", bytes) end,
    base64 = function(bytes) return love.data.encode("string", "base64", bytes) end,
  }
end

--- Random bytes from `love.math` where it is loaded, else `math.random`.
function Link.random_bytes(n)
  local random = (love and love.math and love.math.random) or math.random
  local bytes = {}
  for i = 1, n do bytes[i] = random(0, 255) end
  return string.char(unpack(bytes))
end

--- A fresh random(n) -> n bytes with a generator of its own, seeded from /dev/urandom, or
--- where there is none from the time, a fresh table's address and os.clock. `love.math.random`
--- is LÖVE's one shared generator, seeded with os.time() when the program starts: two programs
--- started in the same second, or anyone who knows that second, would share or know the
--- Sec-WebSocket-Key and every mask, which RFC 6455 (10.3) says must be unpredictable.
--- A link uses one of these unless opts.random is given.
function Link.seeded_random()
  local lo, hi
  local file = io.open("/dev/urandom", "rb")
  local bytes = file and file:read(8)
  if file then file:close() end
  if bytes and #bytes == 8 then
    local b = { bytes:byte(1, 8) }
    lo = ((b[1] * 256 + b[2]) * 256 + b[3]) * 256 + b[4]
    hi = ((b[5] * 256 + b[6]) * 256 + b[7]) * 256 + b[8]
  else
    local address = tonumber((tostring({}):match("0x(%x+)")) or "0", 16) or 0
    lo = (os.time() + address) % 4294967296
    hi = math.floor((os.clock() * 1e6 + address / 4294967296) % 4294967296)
  end
  local ok, lmath = pcall(require, "love.math")
  if ok and type(lmath) == "table" and lmath.newRandomGenerator then
    local rng = lmath.newRandomGenerator(lo, hi)
    return function(n)
      local out = {}
      for i = 1, n do out[i] = rng:random(0, 255) end
      return string.char(unpack(out))
    end
  end
  math.randomseed(lo + hi)
  return function(n)
    local out = {}
    for i = 1, n do out[i] = math.random(0, 255) end
    return string.char(unpack(out))
  end
end

-- A 4xx answer to the upgrade will not change by asking again (except these).
local function final_refusal(status)
  return status >= 400 and status <= 499 and status ~= 408 and status ~= 429
end

--- opts: url ("ws://host:port/path"), headers and protocols (for the upgrade), connect (see
--- above), connect_timeout (default 5), reconnect (default true), reconnect_min /
--- reconnect_max (seconds between attempts, default 1 and 30), crypto (default LÖVE's) and
--- random (default `Link.seeded_random()`), and the session's own: max_message, ping_interval, handshake_timeout,
--- close_timeout, queue_limit. Returns the link, or nil and why (a bad or wss:// URL).
function Link.new(opts)
  opts = opts or {}
  local url, why = Handshake.parse_url(opts.url)
  if not url then return nil, why end
  local session_opts = {}
  for key, value in pairs(opts) do session_opts[key] = value end
  session_opts.url = url
  session_opts.crypto = opts.crypto or Link.love_crypto()
  session_opts.random = opts.random or Link.seeded_random()
  return setmetatable({
    url = url,
    connect = opts.connect or function(host, port) return Link.tcp(host, port, opts.connect_timeout) end,
    reconnect = opts.reconnect ~= false,
    reconnect_min = opts.reconnect_min or 1, reconnect_max = opts.reconnect_max or 30,
    session = Session.new(session_opts),
    backoff = opts.reconnect_min or 1, next_attempt = nil, unsent = "",
    stopping = false, stopped = nil,
  }, Link)
end

--- Apply one command from the program. Returns true, or nil and why.
function Link:command(cmd, now)
  if self.stopped then return nil, "the link is " .. self.stopped end
  if cmd.op == "send" then return self.session:send(cmd.data, cmd.binary)
  elseif cmd.op == "ping" then return self.session:ping(cmd.data)
  elseif cmd.op == "close" then
    self.stopping = true
    if not self.session:close(cmd.code, cmd.reason, now) then self:close() end
    return true
  end
  return nil, "unknown command " .. tostring(cmd.op)
end

local function flush(self)
  if not self.conn then return true end
  local bytes = self.unsent .. self.session:take()
  if bytes == "" then return true end
  local sent, why = self.conn:send(bytes)
  if not sent then return nil, why end
  self.unsent = bytes:sub(sent + 1)
  return true
end

local function drop(self, now, events, final)
  if self.conn then
    pcall(flush, self)                   -- a close frame the session just queued
    self.conn:close()
  end
  self.conn, self.unsent = nil, ""
  if final or self.stopping or not self.reconnect then
    self.stopped = final and "refused" or "closed"
    return
  end
  self.next_attempt = now + self.backoff
  for i = #events, 1, -1 do
    if events[i].type == "offline" then events[i].retry_in = self.backoff break end
  end
  self.backoff = math.min(self.backoff * 2, self.reconnect_max)
end

local function append(events, more)
  for _, e in ipairs(more) do events[#events + 1] = e end
end

--- Do whatever is due: connect, read, keep alive, write, reconnect. Returns events, in order.
function Link:step(now)
  local events = {}
  if self.stopped then return events end
  local s = self.session

  if not self.conn then
    if self.next_attempt and now < self.next_attempt then return events end
    local conn, why = self.connect(self.url.host, self.url.port)
    if not conn then
      events[1] = { type = "offline", reason = "cannot connect: " .. tostring(why) }
      drop(self, now, events)
      return events
    end
    self.conn = conn
    self.unsent = s:open(now)
  end

  local data, why = self.conn:receive()
  if data == nil then
    local e = s:closed("connection closed: " .. tostring(why))
    if e then events[#events + 1] = e end
  elseif data ~= "" then
    append(events, s:feed(data, now))
  end
  if s.state ~= "offline" then append(events, s:tick(now)) end

  if s.state ~= "offline" then
    local ok, err = flush(self)
    if not ok then
      local e = s:closed("send failed: " .. tostring(err))
      if e then events[#events + 1] = e end
    end
  end

  local refused = nil
  for _, e in ipairs(events) do
    if e.type == "open" then self.backoff = self.reconnect_min end
    if e.type == "refused" then refused = e end
  end
  if s.state == "offline" then drop(self, now, events, refused and final_refusal(refused.status)) end
  return events
end

--- Wait up to `seconds` for something to arrive (or just sleep, on a connection without wait).
function Link:wait(seconds)
  if self.conn and self.conn.wait then return self.conn:wait(seconds) end
  if love and love.timer and love.timer.sleep then love.timer.sleep(seconds) end
end

--- Stop for good at once: send a close frame if the connection is open, then drop it.
function Link:close()
  if self.stopped == "closed" then return end
  if self.conn then
    self.session:close(1000, nil)
    pcall(flush, self)
    self.conn:close()
    self.conn = nil
  end
  self.stopped = "closed"
end

--- The worker's entry point (see the top of this file). Returns when closed or cancelled.
function Link.run(args, ctx)
  local inbox, outbox = args.inbox, args.outbox
  local limit = args.inbox_limit or 1024
  local clock = love.timer.getTime
  local link, why = Link.new(args)
  if not link then
    inbox:push({ type = "closed", reason = why })
    return true
  end
  local overflow = 0
  local function push(e)
    if e.type == "message" and inbox:getCount() >= limit then overflow = overflow + 1; return end
    if overflow > 0 then inbox:push({ type = "overflow", dropped = overflow }); overflow = 0 end
    inbox:push(e)
  end
  while not ctx.cancelled() and link.stopped == nil do
    while true do
      local cmd = outbox:pop()
      if not cmd then break end
      local ok, problem = link:command(cmd, clock())
      if not ok and cmd.op == "send" then push({ type = "dropped", reason = problem }) end
    end
    if link.stopped then break end
    for _, e in ipairs(link:step(clock())) do push(e) end
    if link.stopped == nil then link:wait(0.01) end
  end
  local stopped = link.stopped
  link:close()
  push({ type = "closed", reason = stopped == "refused" and "refused" or "closed" })
  return true
end

return Link
