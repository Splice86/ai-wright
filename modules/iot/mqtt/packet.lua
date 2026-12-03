-- Packet: MQTT 3.1.1 control packets to bytes and back. Pure Lua, no I/O.
--
--   local Packet = require("modules.iot.mqtt.packet")
--   local bytes = Packet.encode({ type = "publish", topic = "home/lamp/set", payload = "on", qos = 1, id = 7 })
--   local reader = Packet.reader()
--   local packets, why = reader:feed(bytes_from_the_socket)   -- any split; whole packets out
--
-- A packet is a plain table with `type` and the fields of that type:
--   connect     client_id, keepalive, clean, username, password, will = { topic, payload, qos, retain }
--   connack     session_present, code
--   publish     topic, payload, qos, retain, dup, id (qos > 0)
--   puback      id
--   subscribe   id, topics = { { filter, qos }... }
--   suback      id, codes = { 0|1|2|128 ... }
--   unsubscribe id, filters = { ... }
--   unsuback    id
--   pingreq, pingresp, disconnect
--
-- QoS 2 (pubrec/pubrel/pubcomp) is not carried: a client here subscribes at QoS 0 or 1, so a
-- broker never sends it QoS 2.
--
-- Boundaries: bytes and tables only. It knows nothing about sockets, sessions or topics' meaning.
local Packet = {}

local CODES = {
  connect = 1, connack = 2, publish = 3, puback = 4, subscribe = 8, suback = 9,
  unsubscribe = 10, unsuback = 11, pingreq = 12, pingresp = 13, disconnect = 14,
}
local NAMES = {}
for name, code in pairs(CODES) do NAMES[code] = name end
Packet.CODES = CODES

--- Why a broker refused a connection, by CONNACK return code.
Packet.REFUSED = {
  [1] = "unacceptable protocol version", [2] = "client id rejected", [3] = "server unavailable",
  [4] = "bad user name or password", [5] = "not authorized",
}

Packet.MAX_LENGTH = 268435455

local char, byte, floor = string.char, string.byte, math.floor

local function u16(n) return char(floor(n / 256) % 256, n % 256) end
local function str(s) return u16(#s) .. s end

local function varint(n)
  local out = {}
  repeat
    local digit = n % 128
    n = floor(n / 128)
    if n > 0 then digit = digit + 128 end
    out[#out + 1] = char(digit)
  until n == 0
  return table.concat(out)
end

local function frame(first, body)
  assert(#body <= Packet.MAX_LENGTH, "mqtt packet too large")
  return char(first) .. varint(#body) .. body
end

local function check_id(id)
  assert(type(id) == "number" and id >= 1 and id <= 65535 and id % 1 == 0, "mqtt packet id must be 1..65535")
  return id
end

local encoders = {}

function encoders.connect(p)
  local flags = 0
  if p.clean ~= false then flags = flags + 2 end
  local will = p.will
  if will then
    flags = flags + 4 + (will.qos or 0) * 8
    if will.retain then flags = flags + 32 end
  end
  if p.password then flags = flags + 64 end
  if p.username then flags = flags + 128 end
  local parts = { str("MQTT"), char(4), char(flags), u16(p.keepalive or 60), str(p.client_id or "") }
  if will then parts[#parts + 1] = str(will.topic); parts[#parts + 1] = str(will.payload or "") end
  if p.username then parts[#parts + 1] = str(p.username) end
  if p.password then parts[#parts + 1] = str(p.password) end
  return frame(0x10, table.concat(parts))
end

function encoders.connack(p)
  return frame(0x20, char(p.session_present and 1 or 0, p.code or 0))
end

function encoders.publish(p)
  local qos = p.qos or 0
  assert(qos == 0 or qos == 1, "mqtt publish qos must be 0 or 1")
  local first = 0x30 + qos * 2 + (p.retain and 1 or 0) + (p.dup and 8 or 0)
  local body = str(p.topic) .. (qos > 0 and u16(check_id(p.id)) or "") .. (p.payload or "")
  return frame(first, body)
end

function encoders.puback(p) return frame(0x40, u16(check_id(p.id))) end
function encoders.unsuback(p) return frame(0xB0, u16(check_id(p.id))) end

function encoders.subscribe(p)
  local parts = { u16(check_id(p.id)) }
  for _, topic in ipairs(p.topics) do parts[#parts + 1] = str(topic.filter) .. char(topic.qos or 0) end
  return frame(0x82, table.concat(parts))
end

function encoders.suback(p)
  local parts = { u16(check_id(p.id)) }
  for _, code in ipairs(p.codes) do parts[#parts + 1] = char(code) end
  return frame(0x90, table.concat(parts))
end

function encoders.unsubscribe(p)
  local parts = { u16(check_id(p.id)) }
  for _, filter in ipairs(p.filters) do parts[#parts + 1] = str(filter) end
  return frame(0xA2, table.concat(parts))
end

function encoders.pingreq() return char(0xC0, 0) end
function encoders.pingresp() return char(0xD0, 0) end
function encoders.disconnect() return char(0xE0, 0) end

--- A packet table to its bytes. Raises on a packet that cannot be encoded (a programming error).
function Packet.encode(p)
  local encode = encoders[p.type]
  assert(encode, "mqtt: no packet type " .. tostring(p.type))
  return encode(p)
end

-- -- decoding -----------------------------------------------------------------

-- A cursor over one packet's body. Every read returns nil past the end.
local function cursor(body)
  local at = 1
  local c = {}
  function c.u8() local b = byte(body, at); if b then at = at + 1 end; return b end
  function c.u16()
    if at + 1 > #body then return nil end
    local hi, lo = byte(body, at, at + 1)
    at = at + 2
    return hi * 256 + lo
  end
  function c.str()
    local n = c.u16()
    if not n or at + n - 1 > #body then return nil end
    local s = body:sub(at, at + n - 1)
    at = at + n
    return s
  end
  function c.rest() local s = body:sub(at); at = #body + 1; return s end
  function c.done() return at > #body end
  return c
end

local decoders = {}

function decoders.connect(flags, c)
  if c.str() ~= "MQTT" then return nil, "not MQTT" end
  if c.u8() ~= 4 then return nil, "not MQTT 3.1.1" end
  local f, keepalive = c.u8(), c.u16()
  if not keepalive then return nil, "short connect" end
  local p = { client_id = c.str(), keepalive = keepalive, clean = f % 4 >= 2 }
  if not p.client_id then return nil, "short connect" end
  if f % 8 >= 4 then
    p.will = { qos = floor(f / 8) % 4, retain = f % 64 >= 32, topic = c.str(), payload = c.str() }
    if not p.will.payload then return nil, "short will" end
  end
  if f >= 128 then p.username = c.str() end
  if f % 128 >= 64 then p.password = c.str() end
  return p
end

function decoders.connack(_, c)
  local f, code = c.u8(), c.u8()
  if not code then return nil, "short connack" end
  return { session_present = f % 2 == 1, code = code }
end

function decoders.publish(flags, c)
  local qos = floor(flags / 2) % 4
  if qos == 3 then return nil, "publish qos 3" end
  local p = { topic = c.str(), qos = qos, retain = flags % 2 == 1, dup = flags >= 8 }
  if not p.topic then return nil, "short publish" end
  if qos > 0 then
    p.id = c.u16()
    if not p.id then return nil, "short publish" end
  end
  p.payload = c.rest()
  return p
end

local function only_id(_, c)
  local id = c.u16()
  if not id then return nil, "short packet" end
  return { id = id }
end
decoders.puback, decoders.unsuback = only_id, only_id

function decoders.subscribe(_, c)
  local p = { id = c.u16(), topics = {} }
  if not p.id then return nil, "short subscribe" end
  while not c.done() do
    local filter, qos = c.str(), c.u8()
    if not qos then return nil, "short subscribe" end
    p.topics[#p.topics + 1] = { filter = filter, qos = qos }
  end
  return p
end

function decoders.suback(_, c)
  local p = { id = c.u16(), codes = {} }
  if not p.id then return nil, "short suback" end
  while not c.done() do p.codes[#p.codes + 1] = c.u8() end
  return p
end

function decoders.unsubscribe(_, c)
  local p = { id = c.u16(), filters = {} }
  if not p.id then return nil, "short unsubscribe" end
  while not c.done() do
    local filter = c.str()
    if not filter then return nil, "short unsubscribe" end
    p.filters[#p.filters + 1] = filter
  end
  return p
end

local function empty() return {} end
decoders.pingreq, decoders.pingresp, decoders.disconnect = empty, empty, empty

--- One packet from its first byte and body. Returns the packet, or nil and why.
function Packet.decode(first, body)
  local name = NAMES[floor(first / 16)]
  if not name then return nil, "unknown packet type " .. floor(first / 16) end
  local p, why = decoders[name](first % 16, cursor(body))
  if not p then return nil, why end
  p.type = name
  return p
end

local Reader = {}
Reader.__index = Reader

Packet.MAX_PACKET = 1024 * 1024

--- An incremental reader: bytes go in, in any pieces; whole packets come out.
--- opts.max_packet: the largest packet accepted, header included (default
--- `Packet.MAX_PACKET`, 1 MiB; the protocol allows 256 MiB); a bigger one is an error as
--- soon as its length is read, before its body is buffered.
function Packet.reader(opts)
  opts = opts or {}
  return setmetatable({ parts = {}, pos = 1, size = 0, max_packet = opts.max_packet or Packet.MAX_PACKET }, Reader)
end

-- The unread bytes as one string and the position they start at, holding at least `n` of
-- them (n <= self.size). Pieces are joined only when the first one is too short, so every
-- byte is copied at most once more on its way into a packet (as in web/ws/frame.lua).
local function front(self, n)
  local first = self.parts[1]
  if #first - self.pos + 1 >= n then return first, self.pos end
  local joined = { first:sub(self.pos) }
  local count, used = #joined[1], 1
  while count < n do
    used = used + 1
    joined[used] = self.parts[used]
    count = count + #self.parts[used]
  end
  local text = table.concat(joined)
  for _ = 1, used do table.remove(self.parts, 1) end
  table.insert(self.parts, 1, text)
  self.pos = 1
  return text, 1
end

local function fail(self, why)
  self.failed = why
  return nil, why
end

--- Returns the list of whole packets now available, or nil and why on a malformed stream or
--- a packet over max_packet (the connection should be dropped). After an error the reader
--- is spent.
function Reader:feed(bytes)
  if self.failed then return nil, self.failed end
  if bytes and bytes ~= "" then
    self.parts[#self.parts + 1] = bytes
    self.size = self.size + #bytes
  end
  local packets = {}
  while self.size >= 2 do
    local available = math.min(self.size, 5)
    local text, at0 = front(self, available)
    local length, multiplier, at = 0, 1, at0 + 1
    local complete = false
    for _ = 1, 4 do
      if at - at0 >= available then break end
      local digit = byte(text, at)
      length = length + (digit % 128) * multiplier
      multiplier = multiplier * 128
      at = at + 1
      if digit < 128 then complete = true; break end
    end
    if not complete then
      if at - at0 > 4 then return fail(self, "malformed remaining length") end
      break
    end
    local head = at - at0
    local total = head + length
    if total > self.max_packet then
      return fail(self, "a packet of " .. total .. " bytes is larger than the limit of " .. self.max_packet)
    end
    if self.size < total then break end
    text, at0 = front(self, total)
    local p, why = Packet.decode(byte(text, at0), text:sub(at0 + head, at0 + total - 1))
    if not p then return fail(self, why) end
    packets[#packets + 1] = p
    self.pos = at0 + total
    self.size = self.size - total
    if self.pos > #text then
      table.remove(self.parts, 1)
      self.pos = 1
    end
  end
  return packets
end

return Packet
