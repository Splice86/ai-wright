-- Frame: WebSocket frames (RFC 6455 section 5) to bytes and back, with an incremental
-- reader for a byte stream.
--
--   local Frame = require("modules.web.ws.frame")
--   local bytes = Frame.encode({ opcode = Frame.TEXT, payload = "hi", mask = "\1\2\3\4" })
--   local reader = Frame.reader({ max_frame = 1048576 })
--   local frames, why = reader:feed(bytes)     -- every whole frame so far, or nil and why
--   -- frame = { fin, opcode, payload, masked, rsv }
--
-- A client masks every frame it sends (`mask` is 4 bytes); a server never does. The reader
-- unmasks whatever it is given and says whether the frame was masked, so the side that
-- reads it decides whether that was allowed.
--
-- Boundaries: pure. No sockets, no love.*. It knows the frame layout, not what a message
-- means: fragments are reassembled by `modules.web.ws.session`.
local Frame = {}

Frame.CONTINUATION, Frame.TEXT, Frame.BINARY = 0x0, 0x1, 0x2
Frame.CLOSE, Frame.PING, Frame.PONG = 0x8, 0x9, 0xA

local KNOWN = { [0x0] = true, [0x1] = true, [0x2] = true, [0x8] = true, [0x9] = true, [0xA] = true }

local ok_bit, bit = pcall(require, "bit")
local bxor = ok_bit and bit.bxor or function(a, b)
  local result, value = 0, 1
  while a > 0 or b > 0 do
    if a % 2 ~= b % 2 then result = result + value end
    a, b, value = math.floor(a / 2), math.floor(b / 2), value * 2
  end
  return result
end

local unpack = unpack or table.unpack

local BLOCK = 4096             -- bytes per string.char call: well under LuaJIT's argument limit

--- XOR `payload` with the 4-byte `mask`, repeating it (masking and unmasking are the same).
function Frame.apply_mask(payload, mask)
  local m1, m2, m3, m4 = mask:byte(1, 4)
  local keys = { m1, m2, m3, m4 }
  local out = {}
  local length = #payload
  for start = 1, length, BLOCK do
    local stop = math.min(start + BLOCK - 1, length)
    local bytes = { payload:byte(start, stop) }
    local offset = start - 1
    for i = 1, #bytes do
      bytes[i] = bxor(bytes[i], keys[(offset + i - 1) % 4 + 1])
    end
    out[#out + 1] = string.char(unpack(bytes))
  end
  return table.concat(out)
end

--- frame = { opcode, payload (string, default ""), fin (default true), mask (4 bytes, or
--- nil for none), rsv (0..7, default 0) } -> bytes.
function Frame.encode(frame)
  local payload = frame.payload or ""
  local length = #payload
  local first = (frame.fin == false and 0 or 0x80) + (frame.rsv or 0) * 16 + (frame.opcode or Frame.TEXT)
  local mask_bit = frame.mask and 0x80 or 0
  local head
  if length <= 125 then
    head = string.char(first, mask_bit + length)
  elseif length <= 0xFFFF then
    head = string.char(first, mask_bit + 126, math.floor(length / 256), length % 256)
  else
    local bytes = {}
    local rest = length
    for i = 8, 1, -1 do
      bytes[i] = rest % 256
      rest = math.floor(rest / 256)
    end
    head = string.char(first, mask_bit + 127, unpack(bytes))
  end
  if frame.mask then
    assert(#frame.mask == 4, "a mask is 4 bytes")
    return head .. frame.mask .. Frame.apply_mask(payload, frame.mask)
  end
  return head .. payload
end

--- A close frame's payload: a 2-byte status code and a UTF-8 reason (RFC 6455 5.5.1).
function Frame.close_payload(code, reason)
  if not code then return "" end
  return string.char(math.floor(code / 256), code % 256) .. (reason or "")
end

--- The code and reason in a close frame's payload; nil code when it carried none.
function Frame.parse_close(payload)
  if not payload or #payload < 2 then return nil, "" end
  local high, low = payload:byte(1, 2)
  return high * 256 + low, payload:sub(3)
end

--- Is `code` one a peer may send in a close frame (RFC 6455 7.4)?
function Frame.valid_close_code(code)
  if code >= 1000 and code <= 1003 then return true end
  if code >= 1007 and code <= 1014 then return true end
  return code >= 3000 and code <= 4999
end

local Reader = {}
Reader.__index = Reader

--- A reader for a stream of frames. opts.max_frame: the largest payload accepted (default
--- 16 MiB); a bigger one is an error before any of it is buffered.
function Frame.reader(opts)
  opts = opts or {}
  return setmetatable({ parts = {}, pos = 1, size = 0, max_frame = opts.max_frame or 16 * 1024 * 1024 }, Reader)
end

-- The unread bytes as one string and the position they start at, holding at least `n` of
-- them (n <= self.size). Pieces are joined only when the first one is too short, so every
-- byte is copied at most once more on its way into a frame.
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

-- Parse the header at `at` in `bytes`: header length, payload length, first byte, masked;
-- or nil (not enough yet); or false and why.
local function header(bytes, at, available)
  if available < 2 then return nil end
  local b1, b2 = bytes:byte(at, at + 1)
  local length = b2 % 128
  local size = 2
  if length == 126 then
    if available < 4 then return nil end
    local h, l = bytes:byte(at + 2, at + 3)
    length, size = h * 256 + l, 4
  elseif length == 127 then
    if available < 10 then return nil end
    if bytes:byte(at + 2) >= 128 then return false, "a 64-bit length with the high bit set" end
    length = 0
    for i = at + 2, at + 9 do length = length * 256 + bytes:byte(i) end
    size = 10
  end
  local masked = b2 >= 128
  if masked then size = size + 4 end
  return size, length, b1, masked
end

local function fail(self, why)
  self.failed = why
  return nil, why
end

--- Feed bytes. Returns the list of whole frames now available (possibly empty), or nil and
--- why when the stream is not valid WebSocket framing. After an error the reader is spent.
function Reader:feed(bytes)
  if self.failed then return nil, self.failed end
  if bytes and bytes ~= "" then
    self.parts[#self.parts + 1] = bytes
    self.size = self.size + #bytes
  end
  local frames = {}
  while self.size >= 2 do
    local available = math.min(self.size, 14)
    local text, at = front(self, available)
    local head_length, length, b1, masked = header(text, at, available)
    if head_length == false then return fail(self, length) end
    if not head_length or self.size < head_length then break end
    local opcode = b1 % 16
    if not KNOWN[opcode] then return fail(self, "unknown opcode " .. opcode) end
    if opcode >= 0x8 then
      if b1 < 128 then return fail(self, "a fragmented control frame") end
      if length > 125 then return fail(self, "a control frame longer than 125 bytes") end
    end
    if length > self.max_frame then
      return fail(self, "a frame of " .. length .. " bytes is larger than the limit of " .. self.max_frame)
    end
    local total = head_length + length
    if self.size < total then break end
    text, at = front(self, total)
    local payload = text:sub(at + head_length, at + total - 1)
    if masked then payload = Frame.apply_mask(payload, text:sub(at + head_length - 4, at + head_length - 1)) end
    self.pos = at + total
    self.size = self.size - total
    if self.pos > #text then
      table.remove(self.parts, 1)
      self.pos = 1
    end
    frames[#frames + 1] = { fin = b1 >= 128, rsv = math.floor(b1 / 16) % 8, opcode = opcode,
      payload = payload, masked = masked }
  end
  return frames
end

return Frame
