-- Link: one MQTT connection that stays up. It connects, feeds the session, keeps it alive and
-- reconnects with backoff when the connection drops. This is the only file in modules/iot
-- that opens a socket.
--
-- It runs on a worker thread, started by `modules.iot.mqtt.client`:
--
--   jobs:run("modules.iot.mqtt.link", "run", { host = "192.168.1.10", port = 1883,
--     client_id = "panel", inbox = inbox, outbox = outbox }, { timeout = math.huge })
--
-- The two Channels are the whole interface: commands go in on `outbox`
-- ({ op = "publish"|"subscribe"|"unsubscribe"|"close", ... }) and session events come back
-- on `inbox`. Channels, not `ctx.emit`, because a job keeps every emitted value and this job
-- may run for days.
--
-- In-process, for tests and the fake broker, it is stepped by hand:
--
--   local link = Link.new({ connect = broker.connect, client_id = "panel" })
--   link:command({ op = "subscribe", filter = "home/#" }, now)
--   local events = link:step(now)
--
-- `opts.connect(host, port)` returns a connection: send(bytes) -> count sent | nil, why;
-- receive() -> bytes ("" when nothing has arrived) | nil, why; close(); and optionally
-- wait(seconds). The default is `Link.tcp`, LÖVE's bundled LuaSocket.
--
-- Boundaries: an adapter. Protocol decisions are in `session.lua`; this moves bytes.
local Session = require("modules.iot.mqtt.session")

local Link = {}
Link.__index = Link

-- CONNACK codes that will not change by trying again.
local FINAL = { [1] = true, [2] = true, [4] = true, [5] = true }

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

--- opts: host (default "127.0.0.1"), port (default 1883), connect (see above),
--- reconnect_min / reconnect_max (seconds between attempts, default 1 and 30), and the
--- session's own: client_id, keepalive, clean, username, password, will, connect_timeout,
--- queue_limit, max_packet.
function Link.new(opts)
  opts = opts or {}
  return setmetatable({
    host = opts.host or "127.0.0.1", port = opts.port or 1883,
    connect = opts.connect or function(host, port) return Link.tcp(host, port, opts.connect_timeout) end,
    reconnect_min = opts.reconnect_min or 1, reconnect_max = opts.reconnect_max or 30,
    session = Session.new(opts),
    backoff = opts.reconnect_min or 1, next_attempt = nil, unsent = "",
    stopped = nil,
  }, Link)
end

--- Apply one command from the program. Returns true, or nil and why.
function Link:command(cmd, now)
  local s = self.session
  if cmd.op == "publish" then return s:publish(cmd.topic, cmd.payload, { qos = cmd.qos, retain = cmd.retain }, now)
  elseif cmd.op == "subscribe" then return s:subscribe(cmd.filter, cmd.qos, now)
  elseif cmd.op == "unsubscribe" then return s:unsubscribe(cmd.filter, now)
  elseif cmd.op == "close" then self:close(); return true
  end
  return nil, "unknown command " .. tostring(cmd.op)
end

local function drop(self, now, events, final)
  if self.conn then self.conn:close() end
  self.conn, self.unsent = nil, ""
  if final then
    self.stopped = "refused"
    return
  end
  self.next_attempt = now + self.backoff
  if #events > 0 and events[#events].type == "offline" then events[#events].retry_in = self.backoff end
  self.backoff = math.min(self.backoff * 2, self.reconnect_max)
end

local function flush(self)
  local bytes = self.unsent .. self.session:take()
  if bytes == "" then return true end
  local sent, why = self.conn:send(bytes)
  if not sent then return nil, why end
  self.unsent = bytes:sub(sent + 1)
  return true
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
    local conn, why = self.connect(self.host, self.port)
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
    if e.type == "connected" then self.backoff = self.reconnect_min end
    if e.type == "refused" then refused = e end
  end
  if s.state == "offline" then drop(self, now, events, refused and FINAL[refused.code]) end
  return events
end

--- Wait up to `seconds` for something to arrive (or just sleep, on a connection without wait).
function Link:wait(seconds)
  if self.conn and self.conn.wait then return self.conn:wait(seconds) end
  if love and love.timer and love.timer.sleep then love.timer.sleep(seconds) end
end

--- Say goodbye to the broker and stop for good.
function Link:close()
  if self.stopped == "closed" then return end
  if self.conn then
    local bytes = self.unsent .. self.session:disconnect()
    pcall(self.conn.send, self.conn, bytes)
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
  local link = Link.new(args)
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
      link:command(cmd, clock())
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
