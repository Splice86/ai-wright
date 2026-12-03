-- WebSocket frames and the upgrade handshake: pure, no socket.
local Frame = require("modules.web.ws.frame")
local Handshake = require("modules.web.ws.handshake")

local crypto = {
  sha1 = function(bytes) return love.data.hash("sha1", bytes) end,
  base64 = function(bytes) return love.data.encode("string", "base64", bytes) end,
}

local function roundtrip(t, frame)
  local frames, why = Frame.reader():feed(Frame.encode(frame))
  t.ok(frames, why)
  t.eq(#frames, 1)
  return frames[1]
end

return function(t)
  t.test("RFC 6455's own examples encode byte for byte", function()
    -- 5.7: a single-frame unmasked text message, and the same masked with 37 fa 21 3d.
    t.eq(Frame.encode({ opcode = Frame.TEXT, payload = "Hello" }), "\x81\x05\x48\x65\x6c\x6c\x6f")
    t.eq(Frame.encode({ opcode = Frame.TEXT, payload = "Hello", mask = "\x37\xfa\x21\x3d" }),
      "\x81\x85\x37\xfa\x21\x3d\x7f\x9f\x4d\x51\x58")
    -- a fragmented unmasked text message
    t.eq(Frame.encode({ opcode = Frame.TEXT, payload = "Hel", fin = false }), "\x01\x03\x48\x65\x6c")
    t.eq(Frame.encode({ opcode = Frame.CONTINUATION, payload = "lo" }), "\x80\x02\x6c\x6f")
    -- an unmasked ping with "Hello"
    t.eq(Frame.encode({ opcode = Frame.PING, payload = "Hello" }), "\x89\x05\x48\x65\x6c\x6c\x6f")
    local frame = roundtrip(t, { opcode = Frame.TEXT, payload = "Hello", mask = "\x37\xfa\x21\x3d" })
    t.eq(frame.payload, "Hello"); t.eq(frame.masked, true); t.eq(frame.fin, true); t.eq(frame.opcode, Frame.TEXT)
  end)

  t.test("masking is its own inverse and leaves no byte untouched by the key", function()
    local payload = string.rep("abcdefghij", 1000) .. "xyz"
    local mask = "\1\2\3\4"
    local masked = Frame.apply_mask(payload, mask)
    t.eq(#masked, #payload)
    t.ok(masked ~= payload)
    t.eq(Frame.apply_mask(masked, mask), payload)
    t.eq(masked:byte(5), require("bit").bxor(string.byte("e"), 1), "byte 5 uses the first key byte again")
  end)

  t.test("the length boundaries: 125 in 7 bits, 126 and 65535 in 16, 65536 in 64", function()
    local cases = { { 0, 2 }, { 125, 2 }, { 126, 4 }, { 65535, 4 }, { 65536, 10 }, { 70000, 10 } }
    for _, case in ipairs(cases) do
      local length, head = case[1], case[2]
      local payload = string.rep("z", length)
      local bytes = Frame.encode({ opcode = Frame.BINARY, payload = payload })
      t.eq(#bytes, head + length, "header size for " .. length)
      local marker = bytes:byte(2) % 128
      t.eq(marker, length <= 125 and length or (length <= 65535 and 126 or 127), "length marker for " .. length)
      local masked = Frame.encode({ opcode = Frame.BINARY, payload = payload, mask = "\9\8\7\6" })
      t.eq(#masked, head + 4 + length)
      local frame = roundtrip(t, { opcode = Frame.BINARY, payload = payload, mask = "\9\8\7\6" })
      t.eq(#frame.payload, length); t.eq(frame.payload, payload)
    end
    t.eq(Frame.encode({ opcode = Frame.BINARY, payload = string.rep("z", 65536) }):sub(3, 10), "\0\0\0\0\0\1\0\0")
  end)

  t.test("the reader takes a stream in any pieces, even one byte at a time", function()
    local stream = Frame.encode({ opcode = Frame.TEXT, payload = "first" })
      .. Frame.encode({ opcode = Frame.BINARY, payload = string.rep("b", 300), mask = "abcd" })
      .. Frame.encode({ opcode = Frame.PONG, payload = "" })
    local reader = Frame.reader()
    local frames = {}
    for i = 1, #stream do
      for _, frame in ipairs(assert(reader:feed(stream:sub(i, i)))) do frames[#frames + 1] = frame end
    end
    t.eq(#frames, 3)
    t.eq(frames[1].payload, "first"); t.eq(#frames[2].payload, 300); t.eq(frames[3].opcode, Frame.PONG)
    local whole = assert(Frame.reader():feed(stream))
    t.eq(#whole, 3, "and all at once")
    t.eq(#assert(Frame.reader():feed(stream:sub(1, 8))), 1, "a partial second frame waits")
  end)

  t.test("bad framing is an error: unknown opcode, fragmented or long control, too large, 64-bit high bit", function()
    local function err(bytes, opts)
      local frames, why = Frame.reader(opts):feed(bytes)
      t.eq(frames, nil)
      return why
    end
    t.contains(err("\x83\x00"), "unknown opcode")
    t.contains(err("\x09\x00"), "fragmented control")
    t.contains(err(Frame.encode({ opcode = Frame.PING, payload = string.rep("p", 126) })), "longer than 125")
    t.contains(err(Frame.encode({ opcode = Frame.TEXT, payload = string.rep("x", 200) }), { max_frame = 100 }), "larger than")
    t.contains(err("\x82\x7f\x80\0\0\0\0\0\0\0"), "high bit")
    local reader = Frame.reader()
    reader:feed("\x83\x00")
    t.eq(reader:feed(Frame.encode({ opcode = Frame.TEXT, payload = "ok" })), nil, "a failed reader stays failed")
  end)

  t.test("close payloads carry a code and a reason", function()
    local payload = Frame.close_payload(1001, "going away")
    t.eq(payload, "\x03\xe9going away")
    local code, reason = Frame.parse_close(payload)
    t.eq(code, 1001); t.eq(reason, "going away")
    t.eq(Frame.parse_close(""), nil)
    t.eq(Frame.valid_close_code(1000), true); t.eq(Frame.valid_close_code(1005), false)
    t.eq(Frame.valid_close_code(1006), false); t.eq(Frame.valid_close_code(4000), true)
    t.eq(Frame.valid_close_code(999), false)
  end)

  t.test("the accept value for the RFC's sample key", function()
    t.eq(Handshake.accept("dGhlIHNhbXBsZSBub25jZQ==", crypto), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    local key = Handshake.key("the sample nonce", crypto)
    t.eq(key, "dGhlIHNhbXBsZSBub25jZQ==", "the key is the base64 of 16 bytes")
  end)

  t.test("URLs: ws:// parts, defaults, IPv6; wss:// says why it is not supported", function()
    local url = assert(Handshake.parse_url("ws://192.168.1.10:8123/api/websocket?x=1#frag"))
    t.eq(url.host, "192.168.1.10"); t.eq(url.port, 8123); t.eq(url.path, "/api/websocket?x=1")
    local plain = assert(Handshake.parse_url("ws://hub.local"))
    t.eq(plain.port, 80); t.eq(plain.path, "/")
    t.eq(assert(Handshake.parse_url("ws://hub?a=b")).path, "/?a=b")
    local v6 = assert(Handshake.parse_url("ws://[::1]:9000/"))
    t.eq(v6.host, "::1"); t.eq(v6.port, 9000)
    local none, why = Handshake.parse_url("wss://example.com/")
    t.eq(none, nil); t.contains(why, "not supported")
    t.eq(Handshake.parse_url("ftp://x/"), nil)
    t.eq(Handshake.parse_url("ws://:80/"), nil)
  end)

  t.test("the request, the server's answer, and the check of it", function()
    local url = assert(Handshake.parse_url("ws://hub.local:8123/api/websocket"))
    local key = "dGhlIHNhbXBsZSBub25jZQ=="
    local text = Handshake.request(url, key, { headers = { Authorization = "Bearer t" }, protocols = { "chat", "v2" } })
    t.contains(text, "GET /api/websocket HTTP/1.1\r\n")
    t.contains(text, "Host: hub.local:8123\r\n")
    t.contains(text, "Upgrade: websocket\r\nConnection: Upgrade\r\n")
    t.contains(text, "Sec-WebSocket-Key: " .. key .. "\r\n"); t.contains(text, "Sec-WebSocket-Version: 13\r\n")
    t.contains(text, "Sec-WebSocket-Protocol: chat, v2\r\n"); t.contains(text, "Authorization: Bearer t\r\n")
    t.eq(text:sub(-4), "\r\n\r\n")
    t.eq(pcall(Handshake.request, url, key, { headers = { X = "a\r\nInjected: 1" } }), false, "no header injection")

    local head = Handshake.split(text)
    local request = assert(Handshake.parse_request(head))
    local answer = assert(Handshake.response(request, crypto, "chat"))
    t.contains(answer, "Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    local reply_head, rest = Handshake.split(answer .. "\x81\x02hi")
    t.eq(rest, "\x81\x02hi", "bytes after the head are kept for the frame reader")
    local response = assert(Handshake.parse_response(reply_head))
    t.eq(response.status, 101)
    local ok, protocol = Handshake.check(response, key, crypto, { "chat", "v2" })
    t.eq(ok, true); t.eq(protocol, "chat")

    local wrong = Handshake.parse_response(reply_head:gsub("s3pP", "AAAA"))
    t.eq(Handshake.check(wrong, key, crypto, { "chat" }), nil)
    t.eq(select(2, Handshake.check(response, key, crypto, {})), "the server chose a subprotocol that was not offered: chat")
    local refused = Handshake.parse_response("HTTP/1.1 401 Unauthorized\r\nContent-Length: 0")
    local no, why = Handshake.check(refused, key, crypto)
    t.eq(no, nil); t.contains(why, "401")
    t.eq(Handshake.parse_response("SSH-2.0-OpenSSH"), nil)
  end)
end
