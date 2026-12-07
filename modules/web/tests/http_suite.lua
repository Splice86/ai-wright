-- HTTP: the client against the fake transport (no thread, no network), the transport's
-- pieces, and real requests on a worker thread to a LuaSocket server started in this suite.
local Http = require("modules.web.http")
local Jobs = require("modules.core.jobs")
local json = require("modules.core.json")
local Transport = require("modules.web.transport")

local function server()
  local ok, socket = pcall(require, "socket")
  if not ok then return nil end
  local listener = assert(socket.bind("127.0.0.1", 0))
  local _, port = listener:getsockname()
  return socket, listener, tonumber(port)
end

-- Pump `http` until `done()` or two seconds pass. Returns whether it got there.
local function pump(socket, http, done)
  local deadline = socket.gettime() + 3
  while socket.gettime() < deadline do
    http:update()
    if done() then return true end
    socket.sleep(0.002)
  end
  return false
end

-- Accept one connection while pumping the client, and read its request.
local function accept(socket, listener, http)
  listener:settimeout(0)
  local peer
  pump(socket, http, function()
    peer = listener:accept()
    return peer ~= nil
  end)
  assert(peer, "the client never connected")
  peer:settimeout(2)
  local request = { headers = {} }
  local line = assert(peer:receive("*l"))
  request.method, request.path = line:match("^(%u+) (%S+) HTTP/1%.1$")
  while true do
    line = assert(peer:receive("*l"))
    if line == "" then break end
    local name, value = line:match("^([^:]+):%s*(.*)$")
    request.headers[name:lower()] = value
  end
  local length = tonumber(request.headers["content-length"] or 0)
  request.body = length > 0 and assert(peer:receive(length)) or ""
  return peer, request
end

return function(t)
  t.test("the entry point loads each piece on first use", function()
    local Web = require("modules.web")
    t.eq(Web.Http, Http); t.eq(Web.Transport, Transport)
    t.eq(Web.ws.Client, require("modules.web.ws.client")); t.eq(Web.ws.Frame, require("modules.web.ws.frame"))
    t.eq(Web.nothing, nil)
    t.eq(Web.Update, require("modules.web.update"))
    t.eq(Web.OAuth, require("modules.web.oauth"))
    t.eq(#require("modules.web.manifest").modules, 10)
  end)

  t.test("a GET with the fake: status, headers and body on the handle; nothing before update", function()
    local fake = Transport.fake({ { status = 200, headers = { ["content-type"] = "text/plain" }, body = "hello" } })
    local http = Http.new({ transport = fake })
    local handle = http:get("http://10.0.0.5/greeting", { headers = { Authorization = "Bearer secret" } })
    t.eq(handle.done, false, "a reply arrives on update, as a real one would")
    t.eq(http:busy(), true)
    t.eq(http:update(), 0)
    t.eq(handle.done, true); t.eq(handle.ok, true); t.eq(handle.status, 200)
    t.eq(handle.body, "hello"); t.eq(handle.headers["content-type"], "text/plain")
    t.eq(fake.requests[1].method, "GET"); t.eq(fake.requests[1].headers.Authorization, "Bearer secret")
    t.eq(handle.headers.Authorization, nil); t.eq(handle.request, nil, "the handle keeps no request headers")
    t.eq(http:busy(), false)
  end)

  t.test("post_json sends JSON and decodes the JSON reply", function()
    local fake = Transport.fake({ { status = 201, body = '{"id":7,"ok":true}' } })
    local http = Http.new({ transport = fake })
    local handle = http:post_json("http://10.0.0.5/scores", { name = "ada", score = 9 }, { headers = { ["content-type"] = "application/json; charset=utf-8" } })
    http:update()
    local sent = fake.requests[1]
    t.eq(sent.method, "POST")
    t.eq(json.decode(sent.body).score, 9)
    t.eq(sent.headers.Accept, "application/json")
    t.eq(sent.headers["Content-Type"], nil, "a header given in another case replaces the default")
    t.eq(sent.headers["content-type"], "application/json; charset=utf-8")
    t.eq(handle.ok, true); t.eq(handle.data.id, 7)
    fake.script[2] = { status = 200, body = "<html>proxy</html>" }
    local bad = http:post_json("http://10.0.0.5/scores", {})
    http:update()
    t.eq(bad.ok, true); t.eq(bad.data, nil); t.ok(bad.json_error, "a reply that is not JSON says so")
  end)

  t.test("failures are data with codes: an HTTP error, no connection, no transport, no jobs", function()
    local fake = Transport.fake({ { status = 404, body = "no such thing" }, { status = 0, error = "connection refused" },
      { status = 0, error = "timeout" } })
    local http = Http.new({ transport = fake })
    local missing, refused, slow = http:get("http://h/a"), http:get("http://h/b"), http:get("http://h/c")
    http:update()
    t.eq(missing.ok, false); t.eq(missing.code, "http_404"); t.eq(missing.status, 404); t.eq(missing.body, "no such thing")
    t.eq(refused.code, "network"); t.contains(refused.error, "refused"); t.eq(refused.status, 0)
    t.eq(slow.code, "timeout")
    local nowhere = Http.new():get("ftp://h/x")
    t.eq(nowhere.done, true); t.eq(nowhere.code, "no_transport")
    local no_jobs = Http.new({ transport = "socket" }):get("http://h/x")
    t.eq(no_jobs.done, true); t.eq(no_jobs.code, "no_jobs")
  end)

  t.test("a stream delivers its chunks in order through on_chunk, and the body is all of them", function()
    local got = {}
    local fake = Transport.fake({ { status = 200, chunks = { "one ", "two ", "three" } } })
    local http = Http.new({ transport = fake })
    local handle = http:request({ url = "http://h/events", stream = true, on_chunk = function(chunk, h)
      got[#got + 1] = chunk
      t.eq(h.done, false, "chunks arrive before the handle is done")
    end })
    http:update()
    t.eq(table.concat(got, "|"), "one |two |three"); t.eq(handle.body, "one two three")
    t.eq(fake.requests[1].stream, true)
    t.eq(fake.requests[1].on_chunk, nil, "the callback does not travel to the transport")
  end)

  t.test("cancel ends a request; the log hook sees no header and no body", function()
    local seen = {}
    local http = Http.new({ transport = Transport.fake({ { status = 200, body = "late" } }),
      on_event = function(name, fields) seen[#seen + 1] = name .. " " .. json.encode(fields) end })
    local handle = http:get("http://h/x", { headers = { Authorization = "Bearer hunter2" } })
    t.eq(http:cancel(handle), true); t.eq(handle.code, "cancelled"); t.eq(http:cancel(handle), false)
    http:update()
    t.eq(handle.body, "", "the late reply is ignored")
    t.eq(table.concat(seen, "\n"):find("hunter2", 1, true), nil)
    t.contains(seen[1], "http_request")
  end)

  t.test("shell quoting survives quotes and spaces; the curl command carries only paths", function()
    if package.config:sub(1, 1) == "\\" or not io.popen then return t.skip("POSIX only") end
    for _, text in ipairs({ "/tmp/plain", "/tmp/it's here/a.cfg", "/tmp/'''", "/tmp/$HOME `x` \"q\"" }) do
      local pipe = io.popen("printf '%s' " .. Transport.shell_quote(text))
      t.eq(pipe:read("*a"), text)
      pipe:close()
    end
    local command = Transport.curl_command("/tmp/o'neil/request.cfg", "/tmp/o'neil/request.err")
    t.eq(command, "echo $$; exec curl -q --config '/tmp/o'\\''neil/request.cfg' 2>'/tmp/o'\\''neil/request.err'")
    local path, cleanup = Transport.temp_files()
    t.ok(path("x"):match("/ai%-wright%-web%.%w+/x$"), "the default label is web: " .. path("x"))
    cleanup()
    local config = Transport.curl_config({ url = "https://h/x", headers = { Authorization = "Bearer k" } }, nil, "/tmp/h")
    t.contains(config, 'dump-header = "/tmp/h"')
    t.eq(command:find("Bearer", 1, true), nil)
  end)

  t.test("a curl header dump: the last response's headers, lowercase, repeats joined", function()
    local dump = "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nSet-Cookie: a=1\r\nSet-Cookie: b=2\r\n\r\n"
    local headers = Transport.parse_header_dump(dump)
    t.eq(headers["content-type"], "text/plain"); t.eq(headers["set-cookie"], "a=1, b=2")
  end)

  t.test("real requests on a worker thread to a local server: GET, POST, headers", function()
    local socket, listener, port = server()
    if not socket then return t.skip("no LuaSocket") end
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then listener:close(); return t.skip("no worker threads here") end
    local http = Http.new({ jobs = jobs, timeout = 5 })
    local base = "http://127.0.0.1:" .. port

    local get = http:get(base .. "/hello", { headers = { ["X-Token"] = "abc" } })
    local peer, request = accept(socket, listener, http)
    t.eq(request.method, "GET"); t.eq(request.path, "/hello"); t.eq(request.headers["x-token"], "abc")
    peer:send("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nX-Reply: yes\r\nContent-Length: 5\r\n\r\nhello")
    t.ok(pump(socket, http, function() return get.done end), "the GET finished")
    peer:close()
    t.eq(get.ok, true); t.eq(get.status, 200); t.eq(get.body, "hello"); t.eq(get.headers["x-reply"], "yes")

    local post = http:post_json(base .. "/echo", { n = 3 })
    peer, request = accept(socket, listener, http)
    t.eq(request.method, "POST"); t.eq(json.decode(request.body).n, 3)
    t.eq(request.headers["content-type"], "application/json")
    local reply = json.encode({ doubled = json.decode(request.body).n * 2 })
    peer:send("HTTP/1.1 418 I'm a teapot\r\nContent-Length: " .. #reply .. "\r\n\r\n" .. reply)
    t.ok(pump(socket, http, function() return post.done end))
    peer:close()
    t.eq(post.ok, false); t.eq(post.code, "http_418"); t.eq(post.data.doubled, 6, "an error's JSON body is still decoded")

    listener:close()
    local refused = http:get(base .. "/gone")
    t.ok(pump(socket, http, function() return refused.done end))
    t.eq(refused.code, "network"); t.eq(refused.status, 0)
    jobs:shutdown()
  end)

  -- The server sends one piece, waits until the client has it, then sends the next: so a
  -- pass proves the pieces arrived while the request was still open.
  local function streaming(transport)
    return function()
      local socket, listener, port = server()
      if not socket then return t.skip("no LuaSocket") end
      if transport == "curl" and not Transport.available().curl then listener:close(); return t.skip("no curl") end
      local jobs = Jobs.new({ threads = 1 })
      if jobs.limit == 0 then listener:close(); return t.skip("no worker threads here") end
      local http = Http.new({ jobs = jobs, transport = transport, timeout = 5 })
      local got = {}
      local handle = http:request({ url = "http://127.0.0.1:" .. port .. "/stream", stream = true,
        on_chunk = function(chunk) got[#got + 1] = chunk end })
      local peer = accept(socket, listener, http)
      peer:send("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n")
      local pieces = { "data: one\n\n", "data: two\n\n", "data: three\n\n" }
      for index, piece in ipairs(pieces) do
        peer:send(string.format("%x\r\n%s\r\n", #piece, piece))
        t.ok(pump(socket, http, function() return table.concat(got):find(piece, 1, true) ~= nil end),
          "piece " .. index .. " arrived before the next was sent")
        t.eq(handle.done, false)
      end
      peer:send("0\r\n\r\n")
      t.ok(pump(socket, http, function() return handle.done end))
      peer:close(); listener:close()
      t.eq(handle.ok, true); t.eq(handle.status, 200)
      t.eq(handle.body, table.concat(pieces), "the body is exactly what was sent")
      t.eq(handle.headers["content-type"], "text/event-stream")
      jobs:shutdown()
    end
  end
  t.test("streaming over the socket transport: chunks arrive as they are sent", streaming("socket"))
  t.test("streaming through curl: chunks arrive as they are sent, the body is exact", streaming("curl"))

  t.test("Transport.lines splits a pipe into lines, the last one without a newline too", function()
    if not io.popen then return t.skip("no io.popen") end
    local pipe = assert(io.popen("printf 'one\\ntwo\\n\\nlast'"))
    local got = {}
    for line in Transport.lines(pipe) do got[#got + 1] = line end
    pipe:close()
    t.eq(table.concat(got, "|"), "one|two||last")
  end)

  -- LuaJIT's io.popen calls fflush(NULL), which waits for every FILE's lock; a FILE read
  -- blocked on a slow reply holds its lock, and the waiting fflush holds glibc's list of open
  -- files, so io.open waits too. curl reading a FIFO nobody writes yet is a reply that has
  -- not started: while a worker waits on it, this thread must still start processes and open files.
  t.test("a slow curl reply on a worker does not block io.popen or io.open on another thread", function()
    if not Transport.available().curl then return t.skip("no curl") end
    local function attempt()
      local fifo = os.tmpname()
      os.remove(fifo)
      if not os.execute("mkfifo " .. fifo .. " 2>/dev/null") then return nil, t.skip("no mkfifo here") end
      local jobs = Jobs.new({ threads = 1 })
      if jobs.limit == 0 then os.remove(fifo); return nil, t.skip("no worker threads here") end
      local job = jobs:run("modules.web.transport", "run", { transport = "curl", method = "GET",
        url = "file://" .. fifo, timeout = 10 }, { timeout = 10 })
      love.timer.sleep(0.3)                                -- the worker is now waiting on curl
      -- Whatever happens below, the reply arrives in 1 s, so a regression fails instead of hanging.
      os.execute("(sleep 1; printf 'late\\n' > " .. fifo .. ") >/dev/null 2>&1 &")
      local started = love.timer.getTime()
      local pipe = io.popen("true")
      if pipe then pipe:close() end
      local file = io.open(fifo .. ".probe", "wb")
      if file then file:close(); os.remove(fifo .. ".probe") end
      local waited = love.timer.getTime() - started
      t.ok(jobs:wait(job, 10), "the request finished once the reply came")
      jobs:shutdown()
      os.remove(fifo)
      return waited
    end
    -- Other suites run beside this one, and their own pipes can hold this thread up for a moment. The
    -- fault this guards against holds it up every time, so one clean attempt out of three settles it.
    local waited
    for _ = 1, 3 do
      waited = attempt()
      if not waited or waited < 0.5 then break end
    end
    if waited then t.ok(waited < 0.5, string.format("io.popen and io.open took %.2f s while the worker waited", waited)) end
  end)

  t.test("a line break or a space that would end a request line is refused before anything is sent", function()
    local socket, listener, port = server()
    if not socket then return t.skip("no LuaSocket") end
    local base = "http://127.0.0.1:" .. port
    local cases = {
      { url = base .. "/a?q=x HTTP/1.1\r\nHost: evil\r\n\r\nGET /admin" },
      { url = base .. "/a b" },
      { url = base .. "/a", headers = { X = "v\r\nInjected: 1" } },
      { url = base .. "/a", headers = { ["X\r\nInjected"] = "1" } },
      { url = base .. "/a", headers = { ["X Y"] = "1" } },
      { url = base .. "/a", method = "GET /admin HTTP/1.1\r\nX:" },
    }
    for i, case in ipairs(cases) do
      for _, transport in ipairs({ "socket", "curl" }) do
        local reply = Transport.run({ transport = transport, method = case.method, url = case.url,
          headers = case.headers, timeout = 0.3 })
        t.eq(reply.code, "invalid_request", "case " .. i .. " over " .. transport .. ": " .. tostring(reply.error))
        t.eq(tostring(reply.error):find("Injected: 1", 1, true), nil, "the reason does not quote a value")
      end
    end
    listener:settimeout(0)
    t.eq(listener:accept(), nil, "no connection was made")
    listener:close()
    t.eq(Transport.check({ url = base .. "/a%20b?x=1", headers = { Authorization = "Bearer k", ["X-Id"] = 3 } }), nil)
    local fake = Transport.fake({ { status = 200, body = "" } })
    local handle = Http.new({ transport = fake }):get(base .. "/a", { headers = { X = "a\nb" } })
    t.eq(handle.code, "invalid_request"); t.eq(#fake.requests, 0, "the transport never saw it")
    local Handshake = require("modules.web.ws.handshake")
    t.eq(Handshake.parse_url("ws://h/a HTTP/1.1\r\nX: 1"), nil, "a WebSocket URL with a line break is refused")
    t.eq(Handshake.parse_url("ws://h/a b"), nil)
    t.eq(pcall(Handshake.request, { host = "h", port = 80, path = "/a\r\nX: 1" }, "k"), false)
  end)

  t.test("Transport.redact hides Authorization values and Bearer tokens in error text", function()
    local text = Transport.redact("> GET / HTTP/1.1\r\n> authorization: Basic dXNlcjpwYXNz\r\n> X: Bearer abc.def-123\r\nok")
    t.eq(text:find("dXNlcjpwYXNz", 1, true), nil); t.eq(text:find("abc.def-123", 1, true), nil)
    t.contains(text, "[redacted]"); t.contains(text, "ok")
  end)

  t.test("curl reads no ~/.curlrc: a verbose one would print the Authorization header", function()
    if package.config:sub(1, 1) == "\\" or not io.popen then return t.skip("POSIX only") end
    if not Transport.available().curl then return t.skip("no curl") end
    local socket, listener, port = server()
    if not socket then return t.skip("no LuaSocket") end
    local path, cleanup = assert(Transport.temp_files("test"))
    local home = path("home")
    os.execute("mkdir " .. Transport.shell_quote(home))
    local rc = io.open(home .. "/.curlrc", "wb")
    rc:write("verbose\n")
    rc:close()
    local config, err = path("request.cfg"), path("request.err")
    Transport.write_private(config, Transport.curl_config({ url = "http://127.0.0.1:" .. port .. "/x",
      headers = { Authorization = "Bearer SECRET-TOKEN" }, timeout = 1 }))
    -- The listener never answers: curl sends its request (into the backlog) and gives up after 1 s.
    os.execute("export CURL_HOME=" .. Transport.shell_quote(home) .. " HOME=" .. Transport.shell_quote(home)
      .. "; (" .. Transport.curl_command(config, err) .. ") >/dev/null")
    local file = io.open(err, "rb")
    local text = file and file:read("*a") or ""
    if file then file:close() end
    os.remove(home .. "/.curlrc"); os.remove(home)
    cleanup(); listener:close()
    t.eq(text:find("SECRET-TOKEN", 1, true), nil, "curl's stderr: " .. text:sub(1, 200))
  end)

  -- A server on the main thread for one request on a worker: `serve(peer)` writes the reply.
  local function one_reply(transport, request, serve)
    local socket, listener, port = server()
    if not socket then return nil, "no LuaSocket" end
    if transport == "curl" and not Transport.available().curl then listener:close(); return nil, "no curl" end
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then listener:close(); return nil, "no worker threads here" end
    local http = Http.new({ jobs = jobs, transport = transport, timeout = request.timeout or 5 })
    request.url = "http://127.0.0.1:" .. port .. "/x"
    local handle = http:request(request)
    local peer = accept(socket, listener, http)
    local started = socket.gettime()
    serve(peer, socket, http, handle)
    pump(socket, http, function() return handle.done end)
    peer:close(); listener:close()
    jobs:shutdown()
    return handle, socket.gettime() - started
  end

  t.test("a reply longer than max_bytes ends the request as too_large, by every kind of body", function()
    local bodies = {
      length = "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n" .. string.rep("a", 100),
      chunked = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" .. string.rep("8\r\naaaaaaaa\r\n", 10) .. "0\r\n\r\n",
      close = "HTTP/1.1 200 OK\r\n\r\n" .. string.rep("aaaaaaa\n", 10),
    }
    for _, transport in ipairs({ "socket", "curl" }) do
      for kind, reply in pairs(bodies) do
        local handle, why = one_reply(transport, { max_bytes = 40 }, function(peer) peer:send(reply); peer:shutdown("send") end)
        if not handle then return t.skip(why) end
        t.eq(handle.code, "too_large", transport .. " " .. kind .. ": " .. tostring(handle.error))
      end
      local handle = one_reply(transport, { max_bytes = 200 }, function(peer) peer:send(bodies.length) end)
      t.eq(handle.ok, true, transport .. ": a reply under the cap is fine"); t.eq(#handle.body, 100)
    end
  end)

  t.test("the timeout is for the whole request: a server trickling a byte at a time is cut off", function()
    local handle, waited = one_reply("socket", { timeout = 0.5 }, function(peer, socket, http, h)
      peer:send("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n")
      local stop = socket.gettime() + 3
      while not h.done and socket.gettime() < stop do
        peer:send("a")
        socket.sleep(0.05)
        http:update()
      end
    end)
    if not handle then return t.skip(waited) end
    t.eq(handle.code, "timeout", tostring(handle.error)); t.eq(handle.ok, false)
    t.ok(waited < 1.5, string.format("it gave up after %.2f s", waited))
  end)

  -- curl reading a FIFO nobody writes is a reply that never comes.
  local function stuck_curl(job_args, act)
    if package.config:sub(1, 1) == "\\" then return nil, "POSIX only" end
    if not Transport.available().curl then return nil, "no curl" end
    local fifo = os.tmpname()
    os.remove(fifo)
    if not os.execute("mkfifo " .. fifo .. " 2>/dev/null") then return nil, "no mkfifo here" end
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then os.remove(fifo); return nil, "no worker threads here" end
    job_args.transport, job_args.method, job_args.url = "curl", "GET", "file://" .. fifo
    local job = jobs:run("modules.web.transport", "run", job_args, { timeout = 30 })
    love.timer.sleep(0.3)
    -- A regression fails instead of hanging: the reply arrives after 6 s whatever happens.
    -- Then something reads it (curl, or the cat that also removes the FIFO).
    os.execute("(sleep 6; printf 'late\\n' > " .. fifo .. ") >/dev/null 2>&1 &")
    local started = love.timer.getTime()
    act(jobs, job)
    -- The worker is free once the stuck request has returned: a second job runs after it.
    local after = jobs:run("modules.web.transport", "run", { transport = "nothing" }, { timeout = 30 })
    jobs:wait(after, 10)
    local waited = love.timer.getTime() - started
    -- curl is a child of this process (the shell that started it became curl).
    local pipe = io.popen("pgrep -x -P $PPID curl 2>/dev/null")
    local left = pipe and pipe:read("*a") or ""
    if pipe then pipe:close() end
    jobs:shutdown()
    os.execute("(cat " .. fifo .. " >/dev/null; rm -f " .. fifo .. ") >/dev/null 2>&1 &")
    return { waited = waited, curl_left = left ~= "", job = job }
  end

  t.test("cancelling a curl request kills curl at once instead of waiting for it", function()
    local r, why = stuck_curl({ timeout = 20 }, function(jobs, job) jobs:cancel(job) end)
    if not r then return t.skip(why) end
    t.ok(r.waited < 1.5, string.format("the worker was free after %.2f s", r.waited))
    t.eq(r.curl_left, false, "no curl is left running")
  end)

  t.test("a curl request that outlives its timeout is killed", function()
    local r, why = stuck_curl({ timeout = 0.2 }, function(jobs, job) jobs:wait(job, 10) end)
    if not r then return t.skip(why) end
    t.ok(r.job.done and r.job.result.status == 0, "the request failed")
    t.contains(tostring(r.job.result.error), "timeout")
    t.ok(r.waited < 4, string.format("it gave up after %.2f s", r.waited))
    t.eq(r.curl_left, false, "no curl is left running")
  end)
end
