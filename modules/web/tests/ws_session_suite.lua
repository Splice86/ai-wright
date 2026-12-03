-- The WebSocket client session as a state machine: bytes and time in, bytes and events out.
-- The server side is played here with the same frame codec and handshake.
local Frame = require("modules.web.ws.frame")
local Handshake = require("modules.web.ws.handshake")
local Session = require("modules.web.ws.session")

local crypto = {
  sha1 = function(bytes) return love.data.hash("sha1", bytes) end,
  base64 = function(bytes) return love.data.encode("string", "base64", bytes) end,
}

-- Deterministic "random" bytes: 1, 2, 3, ...
local function counter()
  local n = 0
  return function(count)
    local bytes = {}
    for i = 1, count do n = (n + 1) % 256; bytes[i] = n end
    return string.char(unpack(bytes))
  end
end

local function new(opts)
  opts = opts or {}
  opts.url = opts.url or assert(Handshake.parse_url("ws://hub.local:8123/api/websocket"))
  opts.crypto, opts.random = crypto, counter()
  return Session.new(opts)
end

-- Accept the upgrade the session sent. Returns the server's 101 answer.
local function accept(request_text, protocol)
  local head = assert(Handshake.split(request_text))
  return assert(Handshake.response(assert(Handshake.parse_request(head)), crypto, protocol))
end

-- What the client wrote, as frames (every one must be masked).
local function sent(t, session)
  local frames = assert(Frame.reader():feed(session:take()))
  for _, frame in ipairs(frames) do t.eq(frame.masked, true, "a client frame is masked") end
  return frames
end

local function opened(t, opts)
  local session = new(opts)
  local events = session:feed(accept(session:open(0)), 0)
  t.eq(events[1].type, "open")
  t.eq(session.state, "open")
  return session
end

local function server(opcode, payload, fin)
  return Frame.encode({ opcode = opcode, payload = payload, fin = fin })
end

return function(t)
  t.test("the upgrade opens the session; what was queued before goes out masked", function()
    local session = new({ headers = { Authorization = "Bearer abc" } })
    t.eq(session:send('{"type":"auth"}'), true, "queued before the connection exists")
    local request = session:open(0)
    t.contains(request, "Authorization: Bearer abc\r\n")
    t.eq(session:take(), "", "nothing is framed before the upgrade is accepted")
    local answer = accept(request)
    local events = session:feed(answer:sub(1, 20), 0)
    t.eq(#events, 0, "half an answer is not an answer")
    events = session:feed(answer:sub(21) .. server(Frame.TEXT, "welcome"), 0)
    t.eq(events[1].type, "open")
    t.eq(events[2].type, "message"); t.eq(events[2].data, "welcome"); t.eq(events[2].binary, false)
    local frames = sent(t, session)
    t.eq(#frames, 1); t.eq(frames[1].payload, '{"type":"auth"}'); t.eq(frames[1].opcode, Frame.TEXT)
    t.eq(session:send("\0\1\2", true), true)
    t.eq(sent(t, session)[1].opcode, Frame.BINARY)
  end)

  t.test("fragments are joined, with a ping answered in the middle", function()
    local session = opened(t)
    local stream = server(Frame.TEXT, "Hel", false) .. server(Frame.PING, "are you there")
      .. server(Frame.CONTINUATION, "lo, ", false) .. server(Frame.CONTINUATION, "world")
    local events = session:feed(stream, 1)
    t.eq(#events, 1)
    t.eq(events[1].type, "message"); t.eq(events[1].data, "Hello, world")
    local frames = sent(t, session)
    t.eq(frames[1].opcode, Frame.PONG); t.eq(frames[1].payload, "are you there", "a pong echoes the ping")
    local binary = session:feed(server(Frame.BINARY, "\1\2", false) .. server(Frame.CONTINUATION, "\3"), 1)
    t.eq(binary[1].binary, true); t.eq(binary[1].data, "\1\2\3")
  end)

  t.test("a message over max_message closes with 1009, a single frame or fragments", function()
    local session = opened(t, { max_message = 10 })
    local events = session:feed(server(Frame.TEXT, "12345", false) .. server(Frame.CONTINUATION, "678901"), 1)
    t.eq(events[1].type, "offline"); t.eq(events[1].code, 1009); t.eq(session.state, "offline")
    local close = sent(t, session)[1]
    t.eq(close.opcode, Frame.CLOSE); t.eq((Frame.parse_close(close.payload)), 1009)
    local single = opened(t, { max_message = 10 })
    t.eq(single:feed(server(Frame.TEXT, string.rep("x", 11)), 1)[1].code, 1009)
    t.eq(single:send(string.rep("y", 11)), nil, "nor will it send one")
  end)

  t.test("protocol errors fail the connection with 1002", function()
    local cases = {
      { Frame.encode({ opcode = Frame.TEXT, payload = "x", mask = "abcd" }), "masked" },
      { server(Frame.CONTINUATION, "x"), "continuation" },
      { server(Frame.TEXT, "a", false) .. server(Frame.TEXT, "b"), "new message" },
      { "\x83\x00", "unknown opcode" },
      { "\xc1\x00", "reserved" },
      { server(Frame.CLOSE, "\x03"), "invalid code" },
      { server(Frame.CLOSE, Frame.close_payload(1005)), "invalid code" },
    }
    for _, case in ipairs(cases) do
      local session = opened(t)
      local events = session:feed(case[1], 1)
      local last = events[#events]
      t.eq(last.type, "offline", case[2]); t.eq(last.code, 1002, case[2]); t.contains(last.reason, case[2])
      t.eq((Frame.parse_close(sent(t, session)[1].payload)), 1002)
      t.eq(#session:feed(server(Frame.TEXT, "after"), 1), 0, "nothing is read after a failure")
    end
  end)

  t.test("the server closes: the close is echoed, and the connection is over, cleanly", function()
    local session = opened(t)
    local events = session:feed(server(Frame.TEXT, "bye") .. server(Frame.CLOSE, Frame.close_payload(1001, "restarting")), 1)
    t.eq(events[1].data, "bye")
    t.eq(events[2].type, "offline"); t.eq(events[2].code, 1001); t.eq(events[2].reason, "restarting")
    t.eq(events[2].clean, true)
    local echo = sent(t, session)[1]
    t.eq(echo.opcode, Frame.CLOSE); t.eq((Frame.parse_close(echo.payload)), 1001)
  end)

  t.test("the client closes: a close frame, then the server's answer or a timeout", function()
    local session = opened(t, { close_timeout = 2 })
    t.eq(session:close(1000, "done", 5), true)
    t.eq(session.state, "closing")
    local frame = sent(t, session)[1]
    t.eq(frame.opcode, Frame.CLOSE); t.eq(select(2, Frame.parse_close(frame.payload)), "done")
    t.eq(session:send("late"), nil, "nothing more is sent while closing")
    t.eq(#session:feed(server(Frame.TEXT, "still arriving"), 5), 1, "messages in flight are still delivered")
    local events = session:feed(server(Frame.CLOSE, Frame.close_payload(1000)), 6)
    t.eq(events[1].type, "offline"); t.eq(events[1].clean, true); t.eq(events[1].code, 1000)
    t.eq(session:take(), "", "the server's close is not answered twice")

    local silent = opened(t, { close_timeout = 2 })
    silent:close(nil, nil, 10)
    t.eq(#silent:tick(11), 0)
    local timeout = silent:tick(12.5)
    t.eq(timeout[1].type, "offline"); t.eq(timeout[1].clean, false)
  end)

  t.test("the upgrade refused, answered wrongly, or not at all", function()
    local refused = new()
    refused:open(0)
    local events = refused:feed("HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n", 0)
    t.eq(events[1].type, "refused"); t.eq(events[1].status, 401)
    t.eq(events[2].type, "offline")
    local wrong = new()
    local answer = accept(wrong:open(0)):gsub("Sec%-WebSocket%-Accept: [^\r]+", "Sec-WebSocket-Accept: AAAA")
    events = wrong:feed(answer, 0)
    t.eq(events[1].type, "offline"); t.contains(events[1].reason, "does not match")
    local slow = new({ handshake_timeout = 3 })
    slow:open(0)
    t.eq(#slow:tick(2), 0)
    t.contains(slow:tick(3.5)[1].reason, "did not answer")
  end)

  t.test("an idle server is pinged, and given up on when it does not answer", function()
    local session = opened(t, { ping_interval = 10 })
    t.eq(#session:tick(5), 0); t.eq(session:take(), "")
    session:tick(10)
    t.eq(sent(t, session)[1].opcode, Frame.PING)
    session:tick(15)
    t.eq(session:take(), "", "one ping at a time")
    local events = session:feed(server(Frame.PONG, ""), 16)
    t.eq(events[1].type, "pong")
    session:tick(26)
    t.eq(sent(t, session)[1].opcode, Frame.PING, "heard from again: the clock restarts")
    local gone = session:tick(36.5)
    t.eq(gone[1].type, "offline"); t.contains(gone[1].reason, "did not answer a ping")
    t.eq(session:ping("x"), nil, "no ping while offline")
    t.eq(opened(t, { ping_interval = 0 }):tick(1000)[1], nil, "0 turns keep-alive off")
  end)

  t.test("after a drop the session opens again; sends in between are queued and bounded", function()
    local session = opened(t, { queue_limit = 2 })
    t.eq(session:closed("connection closed: reset").type, "offline")
    t.eq(session:closed("again"), nil, "an ended connection ends once")
    t.eq(session:send("a"), true); t.eq(session:send("b"), true)
    local ok, why = session:send("c")
    t.eq(ok, nil); t.contains(why, "full")
    local events = session:feed(accept(session:open(20)), 20)
    t.eq(events[1].type, "open")
    local frames = sent(t, session)
    t.eq(#frames, 2); t.eq(frames[1].payload, "a"); t.eq(frames[2].payload, "b")
  end)
end
