-- Handshake: the HTTP upgrade that opens a WebSocket (RFC 6455 section 4), both sides.
--
--   local Handshake = require("modules.web.ws.handshake")
--   local url = Handshake.parse_url("ws://192.168.1.10:8123/api/websocket")
--   local key = Handshake.key(sixteen_random_bytes, crypto)
--   local request = Handshake.request(url, key, { headers = { Authorization = "Bearer ..." } })
--   -- read the reply until Handshake.split(buffer) finds the end of its head, then
--   local response = Handshake.parse_response(head)
--   local ok, why = Handshake.check(response, key, crypto)
--
-- `crypto` is { sha1 = function(bytes) -> 20 raw bytes, base64 = function(bytes) -> text }.
-- The host passes LÖVE's (`love.data.hash` and `love.data.encode`; see
-- `modules.web.ws.link`), which keeps this file free of love.* and testable anywhere.
--
-- Boundaries: pure. Text in, text out. It never sees a socket.
local Handshake = {}

Handshake.GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

--- Split "ws://host:port/path?query" into { scheme, host, port, path, secure }, or nil
--- and why. "wss://" is recognised so the reason can say it is not supported. A space or a
--- control character is refused: it would end the request line (percent-encode it).
function Handshake.parse_url(url)
  if tostring(url):find("[%c ]") then
    return nil, "the URL contains a space or a control character: percent-encode it (a space is %20)"
  end
  local scheme, rest = tostring(url):match("^(%a[%w+.-]*)://(.*)$")
  if not scheme then return nil, "the URL must start with ws://" end
  scheme = scheme:lower()
  if scheme == "wss" or scheme == "https" then
    return nil, "wss:// (WebSocket over TLS) is not supported: LÖVE 11.5's LuaSocket has no TLS. Use ws:// on the LAN"
  end
  if scheme ~= "ws" and scheme ~= "http" then return nil, "the URL must start with ws://" end
  local authority, path = rest:match("^([^/?#]*)(.*)$")
  path = path:gsub("#.*$", "")
  if path == "" then path = "/" elseif path:sub(1, 1) == "?" then path = "/" .. path end
  local host, port = authority:match("^%[([^%]]+)%]:?(%d*)$")
  if not host then host, port = authority:match("^([^:]+):?(%d*)$") end
  if not host or host == "" then return nil, "the URL has no host" end
  port = tonumber(port) or 80
  if port < 1 or port > 65535 then return nil, "the port is out of range" end
  return { scheme = "ws", host = host, port = port, path = path, secure = false }
end

--- The Sec-WebSocket-Key for 16 random bytes: their base64 (24 characters).
function Handshake.key(random16, crypto)
  assert(type(random16) == "string" and #random16 == 16, "the key is made from 16 random bytes")
  return crypto.base64(random16)
end

--- The Sec-WebSocket-Accept a server must answer for `key`: base64(sha1(key .. GUID)).
function Handshake.accept(key, crypto)
  return crypto.base64(crypto.sha1(key .. Handshake.GUID))
end

--- The upgrade request. opts.headers: extra headers (Authorization, Origin...);
--- opts.protocols: a list of subprotocols to offer.
function Handshake.request(url, key, opts)
  opts = opts or {}
  local host = url.host:find(":", 1, true) and ("[" .. url.host .. "]") or url.host
  if url.port ~= 80 then host = host .. ":" .. url.port end
  assert(not tostring(url.path):find("[%c ]") and not tostring(url.host):find("[%c ]"),
    "the path and host may not contain a space or a control character")
  local lines = {
    "GET " .. url.path .. " HTTP/1.1",
    "Host: " .. host,
    "Upgrade: websocket",
    "Connection: Upgrade",
    "Sec-WebSocket-Key: " .. key,
    "Sec-WebSocket-Version: 13",
  }
  if opts.protocols and #opts.protocols > 0 then
    lines[#lines + 1] = "Sec-WebSocket-Protocol: " .. table.concat(opts.protocols, ", ")
  end
  local names = {}
  for name in pairs(opts.headers or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local value = tostring(opts.headers[name])
    assert(not (name .. value):find("[\r\n]"), "a header may not contain a line break")
    lines[#lines + 1] = name .. ": " .. value
  end
  return table.concat(lines, "\r\n") .. "\r\n\r\n"
end

--- Find the end of an HTTP head in `buffer`. Returns the head (without the blank line) and
--- whatever followed it (the first frames may arrive in the same packet), or nil.
function Handshake.split(buffer)
  local stop = buffer:find("\r\n\r\n", 1, true)
  if not stop then return nil end
  return buffer:sub(1, stop - 1), buffer:sub(stop + 4)
end

local function parse_headers(lines, first)
  local headers = {}
  for i = first, #lines do
    local name, value = lines[i]:match("^([^:]+):%s*(.-)%s*$")
    if name then
      name = name:lower()
      headers[name] = headers[name] and (headers[name] .. ", " .. value) or value
    end
  end
  return headers
end

local function lines_of(head)
  local lines = {}
  for line in (head .. "\r\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
  return lines
end

--- A response head to { status, reason, headers } (lowercase names), or nil and why.
function Handshake.parse_response(head)
  local lines = lines_of(head)
  local status, reason = (lines[1] or ""):match("^HTTP/%d%.%d (%d%d%d)%s*(.*)$")
  if not status then return nil, "the server did not answer with HTTP" end
  return { status = tonumber(status), reason = reason, headers = parse_headers(lines, 2) }
end

local function has_token(value, token)
  for part in tostring(value or ""):gmatch("[^,]+") do
    if part:match("^%s*(.-)%s*$"):lower() == token then return true end
  end
  return false
end

--- Is `response` a valid acceptance of `key` (RFC 6455 4.1)? Returns true and the chosen
--- subprotocol (or nil), or nil and why.
function Handshake.check(response, key, crypto, protocols)
  if response.status ~= 101 then
    return nil, "the server refused the upgrade: " .. response.status .. " " .. (response.reason or "")
  end
  local h = response.headers
  if not has_token(h.upgrade, "websocket") then return nil, "the server did not upgrade to websocket" end
  if not has_token(h.connection, "upgrade") then return nil, "the server's Connection header is not Upgrade" end
  if h["sec-websocket-accept"] ~= Handshake.accept(key, crypto) then
    return nil, "the server's Sec-WebSocket-Accept does not match the key"
  end
  if h["sec-websocket-extensions"] and h["sec-websocket-extensions"] ~= "" then
    return nil, "the server chose an extension that was not offered"
  end
  local chosen = h["sec-websocket-protocol"]
  if chosen then
    local offered = false
    for _, protocol in ipairs(protocols or {}) do if protocol == chosen then offered = true end end
    if not offered then return nil, "the server chose a subprotocol that was not offered: " .. chosen end
  end
  return true, chosen
end

--- The server side, for tests and tools: a request head to { method, path, headers }, or nil.
function Handshake.parse_request(head)
  local lines = lines_of(head)
  local method, path = (lines[1] or ""):match("^(%u+) (%S+) HTTP/1%.1$")
  if not method then return nil, "not an HTTP/1.1 request" end
  return { method = method, path = path, headers = parse_headers(lines, 2) }
end

--- The server's 101 answer to a parsed request, or nil and why.
function Handshake.response(request, crypto, protocol)
  local h = request.headers
  if request.method ~= "GET" or not has_token(h.upgrade, "websocket") or not h["sec-websocket-key"] then
    return nil, "not a WebSocket upgrade"
  end
  local lines = {
    "HTTP/1.1 101 Switching Protocols", "Upgrade: websocket", "Connection: Upgrade",
    "Sec-WebSocket-Accept: " .. Handshake.accept(h["sec-websocket-key"], crypto),
  }
  if protocol then lines[#lines + 1] = "Sec-WebSocket-Protocol: " .. protocol end
  return table.concat(lines, "\r\n") .. "\r\n\r\n"
end

return Handshake
