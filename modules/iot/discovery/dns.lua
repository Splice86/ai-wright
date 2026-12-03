-- Dns: DNS messages to bytes and back, as mDNS / DNS-SD uses them (RFC 1035, RFC 6762).
--
--   local Dns = require("modules.iot.discovery.dns")
--   local bytes = Dns.encode({ id = 7, questions = { { name = "_http._tcp.local", type = "PTR", unicast = true } } })
--   local message = Dns.decode(reply)          -- or nil, why
--   for _, rr in ipairs(message.answers) do print(rr.name, rr.type, rr.target or rr.address) end
--
-- A message is { id, qr, aa, tc, rcode, opcode, questions, answers, authorities, additionals }.
-- A question is { name, type, class, unicast } (`unicast` is mDNS's QU bit). A record is
-- { name, type, class, cache_flush, ttl } plus its data:
--   A      address = "192.168.1.5"           AAAA  address = "fe80:0:0:0:..."
--   PTR    target = "Example._http._tcp.local"
--   SRV    priority, weight, port, target
--   TXT    strings = { "path=/", "md=Cam" }, txt = { path = "/", md = "Cam" } (keys lowercase)
--   other  rdata = the raw bytes
-- `type` is the name ("A", "PTR", ...) when known, else the number.
--
-- Names are dotted strings with no trailing dot. A dot or backslash inside a label (a DNS-SD
-- instance name may contain one) is written `\.` / `\\`; `Dns.labels(name)` splits a name
-- back into raw labels. The decoder follows compression pointers (with a loop guard); the
-- encoder compresses repeated suffixes.
--
-- Boundaries: pure. Bytes in, tables out; no sockets.
local bit = require("bit")

local Dns = {}

Dns.TYPES = { A = 1, PTR = 12, TXT = 16, AAAA = 28, SRV = 33, NSEC = 47, ANY = 255 }
Dns.TYPE_NAMES = {}
for name, code in pairs(Dns.TYPES) do Dns.TYPE_NAMES[code] = name end
Dns.CLASS_IN = 1

local MAX_JUMPS = 64

-- -- names -------------------------------------------------------------------

--- Split a dotted name into raw labels, honouring `\.` and `\\` escapes.
function Dns.labels(name)
  local labels, current, i = {}, {}, 1
  while i <= #name do
    local c = name:sub(i, i)
    if c == "\\" and i < #name then
      current[#current + 1] = name:sub(i + 1, i + 1)
      i = i + 2
    elseif c == "." then
      labels[#labels + 1] = table.concat(current)
      current = {}
      i = i + 1
    else
      current[#current + 1] = c
      i = i + 1
    end
  end
  if #current > 0 then labels[#labels + 1] = table.concat(current) end
  return labels
end

local function escape(label)
  return (label:gsub("\\", "\\\\"):gsub("%.", "\\."))
end

--- Join raw labels into a dotted name, escaping dots and backslashes inside a label.
function Dns.join(labels)
  local out = {}
  for i, label in ipairs(labels) do out[i] = escape(label) end
  return table.concat(out, ".")
end

-- -- encoding ----------------------------------------------------------------

local function u16(n) return string.char(bit.band(bit.rshift(n, 8), 0xff), bit.band(n, 0xff)) end
local function u32(n)
  return string.char(bit.band(bit.rshift(n, 24), 0xff), bit.band(bit.rshift(n, 16), 0xff),
    bit.band(bit.rshift(n, 8), 0xff), bit.band(n, 0xff))
end

local function type_code(t)
  if type(t) == "number" then return t end
  local code = Dns.TYPES[t]
  if not code then error("unknown DNS type " .. tostring(t), 0) end
  return code
end

-- Writes into `out` (a list of strings) and tracks `size` and the suffix table for compression.
local function writer()
  local w = { parts = {}, size = 0, suffixes = {} }
  function w.put(s)
    w.parts[#w.parts + 1] = s
    w.size = w.size + #s
  end
  function w.name(name)
    local labels = Dns.labels(name)
    for i = 1, #labels do
      local key = Dns.join({ unpack(labels, i) }):lower()
      local at = w.suffixes[key]
      if at then
        w.put(u16(bit.bor(0xc000, at)))
        return
      end
      if w.size < 0x3fff then w.suffixes[key] = w.size end
      local label = labels[i]
      if #label > 63 then error("a DNS label is longer than 63 bytes: " .. label, 0) end
      w.put(string.char(#label) .. label)
    end
    w.put("\0")
  end
  return w
end

local function ipv4_bytes(address)
  local a, b, c, d = tostring(address):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then error("not an IPv4 address: " .. tostring(address), 0) end
  return string.char(tonumber(a), tonumber(b), tonumber(c), tonumber(d))
end

local function rdata(w, rr)
  local t = type_code(rr.type)
  -- Names inside rdata may be compressed (PTR, SRV); encode them through the writer so the
  -- offsets are right, by measuring before and after.
  if t == 1 then return ipv4_bytes(rr.address) end
  if t == 16 then
    local parts = {}
    for _, s in ipairs(rr.strings or {}) do
      if #s > 255 then error("a TXT string is longer than 255 bytes", 0) end
      parts[#parts + 1] = string.char(#s) .. s
    end
    if #parts == 0 then parts[1] = "\0" end
    return table.concat(parts)
  end
  if rr.rdata then return rr.rdata end
  return nil
end

local function record(w, rr)
  w.name(rr.name)
  local class = rr.class or Dns.CLASS_IN
  if rr.cache_flush then class = bit.bor(class, 0x8000) end
  local t = type_code(rr.type)
  w.put(u16(t) .. u16(class) .. u32(rr.ttl or 120))
  local data = rdata(w, rr)
  if data then
    w.put(u16(#data) .. data)
    return
  end
  -- PTR and SRV: the rdata holds a name; write a placeholder length and patch it.
  local slot = #w.parts + 1
  w.put("\0\0")
  local before = w.size
  if t == 12 then
    w.name(rr.target)
  elseif t == 33 then
    w.put(u16(rr.priority or 0) .. u16(rr.weight or 0) .. u16(rr.port or 0))
    w.name(rr.target)
  else
    error("no data for a DNS record of type " .. tostring(rr.type), 0)
  end
  w.parts[slot] = u16(w.size - before)
end

--- A message as bytes. Missing fields default to a query with id 0. Raises on bad input
--- (an unknown type, a label over 63 bytes): the caller builds messages, so that is a bug.
function Dns.encode(message)
  local w = writer()
  local flags = 0
  if message.qr then flags = bit.bor(flags, 0x8000) end
  if message.aa then flags = bit.bor(flags, 0x0400) end
  flags = bit.bor(flags, bit.band(message.rcode or 0, 0xf))
  local q, an, ns, ar = message.questions or {}, message.answers or {}, message.authorities or {}, message.additionals or {}
  w.put(u16(message.id or 0) .. u16(flags) .. u16(#q) .. u16(#an) .. u16(#ns) .. u16(#ar))
  for _, question in ipairs(q) do
    w.name(question.name)
    local class = question.class or Dns.CLASS_IN
    if question.unicast then class = bit.bor(class, 0x8000) end
    w.put(u16(type_code(question.type or "PTR")) .. u16(class))
  end
  for _, list in ipairs({ an, ns, ar }) do
    for _, rr in ipairs(list) do record(w, rr) end
  end
  return table.concat(w.parts)
end

--- A query for each of `questions` ({ name, type, unicast } or just a name for a PTR query).
function Dns.query(id, questions, unicast)
  local list = {}
  for i, q in ipairs(questions) do
    if type(q) == "string" then q = { name = q, type = "PTR" } end
    list[i] = { name = q.name, type = q.type or "PTR", unicast = q.unicast == nil and unicast or q.unicast }
  end
  return Dns.encode({ id = id, questions = list })
end

-- -- decoding ----------------------------------------------------------------

local function read_u16(s, at)
  local a, b = s:byte(at, at + 1)
  if not b then return nil end
  return a * 256 + b
end

local function read_u32(s, at)
  local a, b, c, d = s:byte(at, at + 3)
  if not d then return nil end
  return ((a * 256 + b) * 256 + c) * 256 + d
end

-- Read a possibly compressed name at byte `at` (1-based). Returns the name and the position
-- just after it in the original stream, or nil and why.
local function read_name(s, at)
  local labels, jumps, after = {}, 0, nil
  local pos = at
  while true do
    local len = s:byte(pos)
    if not len then return nil, "a name runs past the end of the message" end
    if len == 0 then
      pos = pos + 1
      break
    elseif bit.band(len, 0xc0) == 0xc0 then
      local low = s:byte(pos + 1)
      if not low then return nil, "a compression pointer runs past the end" end
      if not after then after = pos + 2 end
      jumps = jumps + 1
      if jumps > MAX_JUMPS then return nil, "a compression pointer loops" end
      pos = bit.bor(bit.lshift(bit.band(len, 0x3f), 8), low) + 1
    elseif bit.band(len, 0xc0) ~= 0 then
      return nil, "an unknown label type"
    else
      if pos + len > #s then return nil, "a label runs past the end of the message" end
      labels[#labels + 1] = s:sub(pos + 1, pos + len)
      pos = pos + len + 1
    end
  end
  return Dns.join(labels), after or pos
end

local function ipv6(data)
  local groups = {}
  for i = 1, 16, 2 do groups[#groups + 1] = string.format("%x", data:byte(i) * 256 + data:byte(i + 1)) end
  return table.concat(groups, ":")
end

local function parse_rdata(s, rr, at, len)
  local data = s:sub(at, at + len - 1)
  local t = rr.type
  if t == "A" and len == 4 then
    rr.address = string.format("%d.%d.%d.%d", data:byte(1, 4))
  elseif t == "AAAA" and len == 16 then
    rr.address = ipv6(data)
  elseif t == "PTR" then
    local name, why = read_name(s, at)
    if not name then return nil, why end
    rr.target = name
  elseif t == "SRV" and len >= 7 then
    rr.priority, rr.weight, rr.port = read_u16(s, at), read_u16(s, at + 2), read_u16(s, at + 4)
    local name, why = read_name(s, at + 6)
    if not name then return nil, why end
    rr.target = name
  elseif t == "TXT" then
    rr.strings, rr.txt = {}, {}
    local pos = 1
    while pos <= len do
      local n = data:byte(pos)
      local str = data:sub(pos + 1, pos + n)
      pos = pos + n + 1
      if n > 0 then
        rr.strings[#rr.strings + 1] = str
        local key, value = str:match("^([^=]*)=(.*)$")
        if key then rr.txt[key:lower()] = value
        elseif rr.txt[str:lower()] == nil then rr.txt[str:lower()] = true end
      end
    end
  else
    rr.rdata = data
  end
  return true
end

--- Bytes to a message, or nil and why. Never raises on malformed input.
function Dns.decode(s)
  if type(s) ~= "string" or #s < 12 then return nil, "shorter than a DNS header" end
  local flags = read_u16(s, 3)
  local message = {
    id = read_u16(s, 1), qr = bit.band(flags, 0x8000) ~= 0, opcode = bit.band(bit.rshift(flags, 11), 0xf),
    aa = bit.band(flags, 0x0400) ~= 0, tc = bit.band(flags, 0x0200) ~= 0, rcode = bit.band(flags, 0xf),
    questions = {}, answers = {}, authorities = {}, additionals = {},
  }
  local counts = { read_u16(s, 5), read_u16(s, 7), read_u16(s, 9), read_u16(s, 11) }
  local pos = 13
  for _ = 1, counts[1] do
    local name, after = read_name(s, pos)
    if not name then return nil, after end
    local t, class = read_u16(s, after), read_u16(s, after + 2)
    if not class then return nil, "a question runs past the end" end
    message.questions[#message.questions + 1] = { name = name, type = Dns.TYPE_NAMES[t] or t,
      class = bit.band(class, 0x7fff), unicast = bit.band(class, 0x8000) ~= 0 }
    pos = after + 4
  end
  for section, list in ipairs({ message.answers, message.authorities, message.additionals }) do
    for _ = 1, counts[section + 1] do
      local name, after = read_name(s, pos)
      if not name then return nil, after end
      local t, class, ttl, len = read_u16(s, after), read_u16(s, after + 2), read_u32(s, after + 4), read_u16(s, after + 8)
      if not len or after + 10 + len - 1 > #s then return nil, "a record runs past the end" end
      local rr = { name = name, type = Dns.TYPE_NAMES[t] or t, class = bit.band(class, 0x7fff),
        cache_flush = bit.band(class, 0x8000) ~= 0, ttl = ttl }
      local ok, why = parse_rdata(s, rr, after + 10, len)
      if not ok then return nil, why end
      list[#list + 1] = rr
      pos = after + 10 + len
    end
  end
  return message
end

--- Every record of a message (answers, authorities, additionals), in order.
function Dns.records(message)
  local out = {}
  for _, list in ipairs({ message.answers, message.authorities, message.additionals }) do
    for _, rr in ipairs(list) do out[#out + 1] = rr end
  end
  return out
end

return Dns
