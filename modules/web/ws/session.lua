-- Session: the client side of one WebSocket connection as a state machine. Bytes and time
-- in, bytes and events out; it never touches a socket.
--
--   local session = Session.new({ url = Handshake.parse_url("ws://10.0.0.2:8123/api/websocket"),
--     crypto = crypto, random = random_bytes })
--   socket_send(session:open(now))               -- the upgrade request
--   for _, e in ipairs(session:feed(bytes, now)) do ... end
--   session:send('{"type":"auth"}')               -- queued until open, then framed and masked
--   socket_send(session:take())
--
-- States: "idle" -> "handshake" -> "open" -> "closing" -> "offline". `open` starts again from
-- any state, so one session serves every reconnect, and what was queued while offline goes
-- out when the next connection opens.
--
-- Events, in order:
--   { type = "open", protocol }                      the upgrade was accepted
--   { type = "message", data, binary }               a whole message (fragments joined)
--   { type = "pong", data }                          an answer to a ping
--   { type = "refused", status, reason }             the server answered the upgrade with an HTTP error
--   { type = "offline", reason, code, clean }        this connection is over (code from a close frame)
--
-- It answers pings, joins fragments, refuses a message larger than `max_message` (close
-- 1009), fails the connection on a protocol error (close 1002), pings an idle server every
-- `ping_interval` seconds and gives up on one that does not answer within another interval.
--
-- Boundaries: pure. Randomness (for keys and masks) and hashing (`crypto`) are passed in.
local Frame = require("modules.web.ws.frame")
local Handshake = require("modules.web.ws.handshake")

local Session = {}
Session.__index = Session

--- opts.url (from `Handshake.parse_url`), opts.crypto ({ sha1, base64 }), opts.random(n)
--- -> n random bytes, opts.headers / opts.protocols (for the upgrade), opts.max_message
--- (bytes, default 16 MiB), opts.ping_interval (seconds, default 30; 0 turns it off),
--- opts.handshake_timeout (default 10), opts.close_timeout (default 2), opts.queue_limit
--- (messages held while not open, default 256).
function Session.new(opts)
  opts = opts or {}
  assert(opts.url and opts.crypto and opts.random, "Session.new needs url, crypto and random")
  return setmetatable({
    url = opts.url, crypto = opts.crypto, random = opts.random,
    headers = opts.headers, protocols = opts.protocols,
    max_message = opts.max_message or 16 * 1024 * 1024,
    ping_interval = opts.ping_interval or 30,
    handshake_timeout = opts.handshake_timeout or 10, close_timeout = opts.close_timeout or 2,
    queue_limit = opts.queue_limit or 256,
    state = "idle", out = {}, queue = {},
  }, Session)
end

local function emit(self, frame)
  frame.mask = self.random(4)
  self.out[#self.out + 1] = Frame.encode(frame)
end

--- Start a connection: returns the upgrade request to send. Anything not yet sent from the
--- last connection is dropped; queued messages stay queued.
function Session:open(now)
  self.key = Handshake.key(self.random(16), self.crypto)
  self.state = "handshake"
  self.since = now
  self.buffer = ""
  self.reader = Frame.reader({ max_frame = self.max_message })
  self.fragments = nil
  self.last_heard, self.ping_at = now, nil
  self.out = {}
  return Handshake.request(self.url, self.key, { headers = self.headers, protocols = self.protocols })
end

local function offline(self, reason, code, clean)
  self.state = "offline"
  self.reader, self.fragments = nil, nil
  return { type = "offline", reason = reason, code = code, clean = clean == true }
end

-- Fail the connection (RFC 6455 7.1.7): say why in a close frame, and stop reading.
local function fail(self, code, why)
  emit(self, { opcode = Frame.CLOSE, payload = Frame.close_payload(code, why:sub(1, 120)) })
  return offline(self, why, code, false)
end

local function flush_queue(self)
  for _, message in ipairs(self.queue) do
    emit(self, { opcode = message.binary and Frame.BINARY or Frame.TEXT, payload = message.data })
  end
  self.queue = {}
end

local function on_frame(self, frame, events)
  if frame.masked then return fail(self, 1002, "the server masked a frame") end
  if frame.rsv ~= 0 then return fail(self, 1002, "a frame used reserved bits") end
  local op = frame.opcode
  if op == Frame.PING then
    if self.state == "open" then emit(self, { opcode = Frame.PONG, payload = frame.payload }) end
  elseif op == Frame.PONG then
    events[#events + 1] = { type = "pong", data = frame.payload }
  elseif op == Frame.CLOSE then
    local code, reason = Frame.parse_close(frame.payload)
    if #frame.payload == 1 or (code and not Frame.valid_close_code(code)) then
      return fail(self, 1002, "a close frame with an invalid code")
    end
    if self.state == "open" then
      emit(self, { opcode = Frame.CLOSE, payload = Frame.close_payload(code or 1000) })
      return offline(self, reason ~= "" and reason or "closed by the server", code, true)
    end
    return offline(self, "closed", code, true)
  elseif op == Frame.TEXT or op == Frame.BINARY then
    if self.fragments then return fail(self, 1002, "a new message began inside a fragmented one") end
    if frame.fin then
      events[#events + 1] = { type = "message", data = frame.payload, binary = op == Frame.BINARY }
    else
      self.fragments = { binary = op == Frame.BINARY, parts = { frame.payload }, size = #frame.payload }
    end
  else -- continuation
    local fragments = self.fragments
    if not fragments then return fail(self, 1002, "a continuation frame with no message to continue") end
    fragments.size = fragments.size + #frame.payload
    if fragments.size > self.max_message then
      return fail(self, 1009, "a message larger than " .. self.max_message .. " bytes")
    end
    fragments.parts[#fragments.parts + 1] = frame.payload
    if frame.fin then
      self.fragments = nil
      events[#events + 1] = { type = "message", data = table.concat(fragments.parts), binary = fragments.binary }
    end
  end
  return nil
end

local function read_frames(self, bytes, events)
  local frames, why = self.reader:feed(bytes)
  if not frames then
    local code = why:find("larger than", 1, true) and 1009 or 1002
    events[#events + 1] = fail(self, code, why)
    return
  end
  for _, frame in ipairs(frames) do
    if self.state ~= "open" and self.state ~= "closing" then break end
    local ended = on_frame(self, frame, events)
    if ended then
      events[#events + 1] = ended
      return
    end
  end
end

--- Bytes from the server. Returns the events they caused.
function Session:feed(bytes, now)
  local events = {}
  if self.state == "idle" or self.state == "offline" or bytes == nil or bytes == "" then return events end
  self.last_heard, self.ping_at = now, nil
  if self.state == "handshake" then
    self.buffer = self.buffer .. bytes
    if #self.buffer > 65536 then
      events[1] = offline(self, "the upgrade response is too long")
      return events
    end
    local head, rest = Handshake.split(self.buffer)
    if not head then return events end
    self.buffer = ""
    local response, why = Handshake.parse_response(head)
    if not response then
      events[1] = offline(self, why)
      return events
    end
    if response.status ~= 101 then
      events[1] = { type = "refused", status = response.status, reason = response.reason }
      events[2] = offline(self, "the server refused the upgrade: " .. response.status .. " " .. response.reason)
      return events
    end
    local ok, chosen = Handshake.check(response, self.key, self.crypto, self.protocols)
    if not ok then
      events[1] = offline(self, chosen)
      return events
    end
    self.state = "open"
    self.protocol = chosen
    events[1] = { type = "open", protocol = chosen }
    flush_queue(self)
    bytes = rest
    if bytes == "" then return events end
  end
  read_frames(self, bytes, events)
  return events
end

--- Time passing: handshake and close timeouts, keep-alive pings. Returns events.
function Session:tick(now)
  local events = {}
  if self.state == "handshake" and now - self.since > self.handshake_timeout then
    events[1] = offline(self, "the server did not answer the upgrade in " .. self.handshake_timeout .. "s")
  elseif self.state == "closing" and now - self.since > self.close_timeout then
    events[1] = offline(self, "closed", nil, false)
  elseif self.state == "open" and self.ping_interval > 0 then
    if self.ping_at and now - self.ping_at > self.ping_interval then
      events[1] = offline(self, "the server did not answer a ping in " .. self.ping_interval .. "s")
    elseif not self.ping_at and now - self.last_heard >= self.ping_interval then
      emit(self, { opcode = Frame.PING, payload = "" })
      self.ping_at = now
    end
  end
  return events
end

--- Send a text message (or binary, with `binary` true). Not open yet: it is queued and goes
--- out when the connection opens. Returns true, or nil and why.
function Session:send(data, binary)
  if type(data) ~= "string" then return nil, "a message is a string" end
  if #data > self.max_message then return nil, "the message is larger than " .. self.max_message .. " bytes" end
  if self.state == "closing" then return nil, "the connection is closing" end
  if self.state == "open" then
    emit(self, { opcode = binary and Frame.BINARY or Frame.TEXT, payload = data })
    return true
  end
  if #self.queue >= self.queue_limit then return nil, "the send queue is full" end
  self.queue[#self.queue + 1] = { data = data, binary = binary == true }
  return true
end

--- Ping the server; the answer is a "pong" event. Only while open.
function Session:ping(data)
  data = data or ""
  if self.state ~= "open" then return nil, "not open" end
  if #data > 125 then return nil, "a ping carries at most 125 bytes" end
  emit(self, { opcode = Frame.PING, payload = data })
  return true
end

--- Begin the closing handshake (code default 1000). Returns true when a close frame was
--- queued; the connection then waits for the server's close, up to `close_timeout`.
function Session:close(code, reason, now)
  if self.state ~= "open" then
    if self.state ~= "offline" then self.state = "offline" end
    return false
  end
  emit(self, { opcode = Frame.CLOSE, payload = Frame.close_payload(code or 1000, reason) })
  self.state, self.since = "closing", now or self.since
  return true
end

--- The bytes waiting to be written.
function Session:take()
  if #self.out == 0 then return "" end
  local bytes = table.concat(self.out)
  self.out = {}
  return bytes
end

--- The connection ended underneath (the socket closed or failed). Returns the offline
--- event, or nil when the session already knew.
function Session:closed(why)
  if self.state == "offline" or self.state == "idle" then return nil end
  return offline(self, why)
end

return Session
