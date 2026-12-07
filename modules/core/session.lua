-- session.lua -- an optional UNIX-socket JSON client for an external host.
--
-- A view is LÖVE Lua, and LÖVE has no socket library -- but it runs LuaJIT, so FFI is enough: a UNIX socket, a
-- 4-byte big-endian length, then JSON. Blocking reads are only safe where the session has already promised a
-- frame (right after connect), so everything after that polls with a zero timeout and never stalls a frame.
--
-- The session does not push: a view asks on every frame, which is what keeps the draw loop in charge of time.
--
-- `poll` reads only what has already arrived and keeps a partial frame for the next call: a frame split across
-- packets never makes it wait for the rest. A frame longer than `session.max_frame` bytes (16 MiB) is refused:
-- the session is closed and `poll` returns nil and why, rather than allocate whatever a bad header says.
--
-- This module is optional: a normal LÖVE program does not need it. It is for a program or tool whose UI is driven by a
-- separate process that speaks the wire format below.
--
-- PLATFORM: Linux only, today. `ai_wright_sockaddr_un` below is the Linux layout (`unsigned short` family, 108-byte
-- path); macOS has a length byte and a 104-byte path, and Windows has neither `poll` nor libc sockets in
-- `ffi.C`. Known gap on Linux: `write` to a socket the peer already closed raises SIGPIPE;
-- `send(..., MSG_NOSIGNAL)` is the fix and wants a Linux run to prove it.
--
-- Every C function has an `ai_wright_` name bound to the real symbol with `__asm__`, as `modules.proc.posix`
-- does: another FFI module may declare `poll` or `read` with a different prototype, and one conflicting
-- declaration would otherwise make this whole cdef fail and leave every symbol here undeclared.

local ffi = require("ffi")
local json = require("modules.core.json")

pcall(ffi.cdef, [[
typedef struct { unsigned short sun_family; char sun_path[108]; } ai_wright_sockaddr_un;
typedef struct { int fd; short events; short revents; } ai_wright_pollfd;
int ai_wright_socket(int domain, int type, int protocol) __asm__("socket");
int ai_wright_connect(int sockfd, const void *addr, unsigned int addrlen) __asm__("connect");
int ai_wright_poll(ai_wright_pollfd *fds, unsigned long nfds, int timeout) __asm__("poll");
long ai_wright_read(int fd, void *buf, unsigned long count) __asm__("read");
long ai_wright_write(int fd, const void *buf, unsigned long count) __asm__("write");
int ai_wright_close(int fd) __asm__("close");
]])

local AF_UNIX, SOCK_STREAM, POLLIN = 1, 1, 1

local session = {}
session.__index = session

--- The longest frame accepted, in bytes. A length header above it closes the session.
session.max_frame = 16 * 1024 * 1024

local function encode_length(length)
  return string.char(
    math.floor(length / 16777216) % 256,
    math.floor(length / 65536) % 256,
    math.floor(length / 256) % 256,
    length % 256)
end

--- Connect to a session socket. Returns the session, or nil and why.
function session.open(path)
  local fd = ffi.C.ai_wright_socket(AF_UNIX, SOCK_STREAM, 0)
  if fd < 0 then
    return nil, "cannot make a socket"
  end
  local address = ffi.new("ai_wright_sockaddr_un")
  address.sun_family = AF_UNIX
  if #path >= 108 then
    ffi.C.ai_wright_close(fd)
    return nil, "the socket path is too long"
  end
  ffi.copy(address.sun_path, path, #path)
  if ffi.C.ai_wright_connect(fd, address, ffi.sizeof(address)) ~= 0 then
    ffi.C.ai_wright_close(fd)
    return nil, "no session is listening on " .. path
  end
  return setmetatable({ fd = fd, path = path, buffer = "" }, session)
end

local function read_exactly(fd, count)
  local buffer = ffi.new("char[?]", count)
  local got = 0
  while got < count do
    local now = ffi.C.ai_wright_read(fd, buffer + got, count - got)
    if now <= 0 then
      return nil
    end
    got = got + tonumber(now)
  end
  return ffi.string(buffer, count)
end

local function length_of(header)
  local a, b, c, d = header:byte(1, 4)
  return a * 16777216 + b * 65536 + c * 256 + d
end

local function too_long(length)
  return "a frame of " .. length .. " bytes is longer than session.max_frame (" .. session.max_frame .. ")"
end

--- One whole frame, blocking until it is there. Returns the payload, or nil and why.
local function read_frame(fd)
  local header = read_exactly(fd, 4)
  if header == nil then
    return nil
  end
  local length = length_of(header)
  if length > session.max_frame then return nil, too_long(length) end
  if length == 0 then
    return ""
  end
  return read_exactly(fd, length)
end

--- The first whole frame in `buffer`: the payload and what is left; nil and the buffer when it
--- is not all there yet; or false and why when its length is over the limit. Pure.
function session.take_frame(buffer)
  if #buffer < 4 then return nil, buffer end
  local length = length_of(buffer)
  if length > session.max_frame then return false, too_long(length) end
  if #buffer < 4 + length then return nil, buffer end
  return buffer:sub(5, 4 + length), buffer:sub(5 + length)
end

--- One message as bytes: a 4-byte big-endian length, then the payload. Pure, so it can be proved.
function session.frame(payload)
  return encode_length(#payload) .. payload
end

--- Send every byte of `bytes` through `write(chunk) -> count`, advancing past what was accepted.
--- (A short write must resume where it stopped, or bytes are sent twice and the frame is corrupt.) `write` is
--- injected so a short write can be tested without a socket.
function session.write_all(write, bytes)
  local sent = 0
  while sent < #bytes do
    local now = write(sent == 0 and bytes or bytes:sub(sent + 1))
    if now == nil or now <= 0 then
      return false
    end
    sent = sent + tonumber(now)
  end
  return true
end

local function write_frame(fd, payload)
  return session.write_all(function(chunk)
    return ffi.C.ai_wright_write(fd, chunk, #chunk)
  end, session.frame(payload))
end

--- The snapshot the session sends on connect. Blocks, because the session has already promised one.
function session:greeting()
  local frame, why = read_frame(self.fd)
  if frame == nil then
    return nil, why or "the session closed before it sent a snapshot"
  end
  return frame
end

local CHUNK = 65536

--- A snapshot if one is waiting, nil otherwise. Never blocks: a frame that is not there yet is not an error,
--- and the part that has arrived is kept for the next poll. Returns nil and why when the session sent a frame
--- longer than `session.max_frame` (it is closed then).
function session:poll()
  local buffer = self.buffer or ""
  local fds = ffi.new("ai_wright_pollfd[1]")
  fds[0].fd = self.fd
  fds[0].events = POLLIN
  local chunk = nil
  -- Read only what is there: `poll` with a zero timeout says so, and then one `read` returns what has
  -- arrived without waiting for more. Stop once a whole frame is buffered.
  while not self.closed and ffi.C.ai_wright_poll(fds, 1, 0) > 0 do
    chunk = chunk or ffi.new("char[?]", CHUNK)
    local got = ffi.C.ai_wright_read(self.fd, chunk, CHUNK)
    if got <= 0 then
      self.closed = true
      break
    end
    buffer = buffer .. ffi.string(chunk, tonumber(got))
    local frame = session.take_frame(buffer)
    if frame ~= nil then break end
  end
  local frame, rest = session.take_frame(buffer)
  if frame == false then
    self.closed, self.buffer = true, ""
    return nil, rest
  end
  self.buffer = rest
  return frame
end

--- An event as a flat JSON object: the session reads it with a field lookup and nothing else.
--- Built with the toolkit's encoder: `%q` is Lua's escaping, not JSON's (it writes a newline as a backslash
--- and a real newline), so a value containing one made a document the session could not read.
function session.encode_event(id, kind, value)
  return json.encode({
    id = id or "",
    kind = kind or "",
    value = value == nil and "" or tostring(value),
  })
end

function session:event(id, kind, value)
  if not write_frame(self.fd, session.encode_event(id, kind, value)) then
    self.closed = true
    return false
  end
  return true
end

function session:shutdown()
  if self.fd ~= nil then
    ffi.C.ai_wright_close(self.fd)
    self.fd = nil
  end
end

return session
