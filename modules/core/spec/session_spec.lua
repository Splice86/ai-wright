-- The part of the session socket that can be proved without a socket: the bytes on the wire.
-- (The connect/poll half needs a listening host; that is a Linux integration check.)
local session = require("modules.core.session")
local json = require("modules.core.json")

return function(t)
  t.test("a frame is a 4-byte big-endian length, then the payload", function()
    local frame = session.frame(string.rep("x", 300))
    t.eq(#frame, 304)
    t.eq(frame:byte(1), 0)
    t.eq(frame:byte(2), 0)
    t.eq(frame:byte(3), 1)
    t.eq(frame:byte(4), 44, "300 = 0x012c")
    t.eq(session.frame(""):byte(4), 0, "an empty payload is length zero")
  end)

  t.test("an event is real JSON, whatever the value contains", function()
    -- `%q` would write a newline as a backslash and a real newline: not JSON, so the session could not read it.
    local text = session.encode_event("note", "change", 'line one\nline "two"\ttab\\')
    local event = json.decode(text)
    t.eq(event.id, "note")
    t.eq(event.kind, "change")
    t.eq(event.value, 'line one\nline "two"\ttab\\')
    t.eq(text:find("\n", 1, true), nil, "no raw newline inside the document")
  end)

  t.test("a missing value is an empty string, a number is its text", function()
    t.eq(json.decode(session.encode_event("a", "activate")).value, "")
    t.eq(json.decode(session.encode_event("a", "change", 12)).value, "12")
  end)

  t.test("write_all keeps going after a short write, from where it stopped", function()
    -- Passing the start of the payload every time would send a short write's first bytes twice.
    local got = {}
    local calls = 0
    local ok = session.write_all(function(chunk)
      calls = calls + 1
      local take = math.min(#chunk, 3)
      got[#got + 1] = chunk:sub(1, take)
      return take
    end, "abcdefghij")
    t.eq(ok, true)
    t.eq(table.concat(got), "abcdefghij")
    t.eq(calls, 4, "3 + 3 + 3 + 1")
  end)

  t.test("write_all fails when the peer is gone", function()
    t.eq(session.write_all(function() return -1 end, "abc"), false)
    t.eq(session.write_all(function() return 0 end, "abc"), false)
    t.eq(session.write_all(function() return nil end, "abc"), false)
  end)

  t.test("an empty message is trivially written", function()
    t.eq(session.write_all(function() error("nothing to send") end, ""), true)
  end)

  t.test("take_frame waits for a whole frame and refuses one over the limit", function()
    local frame = session.frame("hello") .. session.frame("x")
    t.eq(session.take_frame(frame:sub(1, 3)), nil, "a partial header is not a frame")
    t.eq(session.take_frame(frame:sub(1, 7)), nil, "a partial payload is not a frame")
    local first, rest = session.take_frame(frame)
    t.eq(first, "hello"); t.eq(rest, session.frame("x"))
    local refused, why = session.take_frame(string.char(255, 255, 255, 255))
    t.eq(refused, false); t.contains(why, "max_frame")
  end)

  -- Poll must not see a readable socket and then read a whole frame with blocking reads: half a
  -- frame would stall the main thread until the rest came.
  t.test("poll keeps a partial frame for the next call instead of waiting for it", function()
    local ok_ffi, ffi = pcall(require, "ffi")
    if not ok_ffi or ffi.os ~= "Linux" then t.skip("a socket pair needs Linux") end
    pcall(ffi.cdef, [[
      int ai_wright_test_socketpair(int domain, int type, int protocol, int *sv) __asm__("socketpair");
      long ai_wright_test_write(int fd, const void *buf, unsigned long count) __asm__("write");
      int ai_wright_test_close(int fd) __asm__("close");
    ]])
    local pair = ffi.new("int[2]")
    if ffi.C.ai_wright_test_socketpair(1, 1, 0, pair) ~= 0 then t.skip("no socketpair") end
    local view = setmetatable({ fd = pair[0], path = "pair", buffer = "" }, session)
    local function send(bytes) ffi.C.ai_wright_test_write(pair[1], bytes, #bytes) end
    local frame = session.frame('{"n":1}')
    send(frame:sub(1, 6))                                 -- the header and two bytes of the payload
    t.eq(view:poll(), nil, "returns at once with nothing")
    send(frame:sub(7) .. session.frame("two"))
    t.eq(view:poll(), '{"n":1}')
    t.eq(view:poll(), "two", "the second frame was already buffered")
    t.eq(view:poll(), nil)
    send(string.char(127, 0, 0, 0))                       -- a header claiming ~2 GB
    local nothing, why = view:poll()
    t.eq(nothing, nil); t.contains(tostring(why), "max_frame")
    t.eq(view.closed, true)
    ffi.C.ai_wright_test_close(pair[1])
    view:shutdown()
  end)
end
