-- Transport: send one HTTP request and bring back the reply. This runs on a worker thread.
--
-- A request can take seconds, so it never runs on the main thread. `modules.web.http` hands
-- `Transport.run` to `modules.core.jobs`; the worker blocks on the network, emits the body
-- as it arrives (which is what makes streaming work), and returns the status.
--
--   jobs:run("modules.web.transport", "run", {
--     transport = "socket", method = "POST", url = "http://192.168.1.20:8080/v1/chat/completions",
--     headers = { ["Content-Type"] = "application/json" }, body = '{"model":...}', timeout = 120,
--   }, { on_progress = function(chunk) ... end })
--   -- job.result = { status = 200, headers = { ["content-type"] = "..." }, body = "..." }
--   --           or { status = 0, error = "connection refused" }
--
-- Three ways to reach a server, chosen by `Transport.pick(url)`:
--   "socket"  LÖVE's bundled LuaSocket. Plain HTTP: a server on the LAN. No dependency.
--   "https"   the `https` module, where LÖVE has it (LÖVE 12, or installed). No streaming.
--   "curl"    the `curl` program, for HTTPS anywhere it is installed. Streams.
--
-- A secret never appears on a command line, where any process on the machine could read
-- it. With curl, headers and body go into files only this user can read, in a directory
-- only this user can enter, curl is pointed at them, and they are deleted when it finishes.
-- curl runs with -q, so a ~/.curlrc (a `verbose` one would print the Authorization header)
-- is not read, and Authorization and Bearer values are taken out of any error text.
--
-- Limits, per request: `timeout` (seconds, default 60) is for the whole request, not for
-- each read, so a server that trickles a byte at a time cannot hold a worker longer;
-- `max_bytes` (default `Transport.MAX_BYTES`, 32 MiB) caps the reply, and a longer one ends
-- the request with { status = 0, code = "too_large" }. A cancel, the timeout or the cap
-- stops curl at once (it is killed, not waited for).
--
-- A request that cannot be put on the wire as it is (a line break in a header, a space in
-- the URL: see `Transport.check`) is refused with { status = 0, code = "invalid_request" }.
--
-- Boundaries: an adapter, and the only file in modules/web that opens an HTTP connection or
-- starts a process. It knows HTTP and nothing about what is asked. It must stay requireable
-- on a worker: no window, no state from the program.
local Transport = {}

Transport.STATUS_MARK = "\n__AI_WRIGHT_HTTP_STATUS__:"
Transport.MAX_BYTES = 32 * 1024 * 1024

local TOKEN = "^[%w!#$%%&'*+%-%.^_`|~]+$"          -- RFC 9110 5.6.2

--- Why `args` cannot be sent as it is, or nil when it can. The method and each header name
--- must be an HTTP token; the URL may not hold a space or a control character, and a header
--- value no line break or NUL. Otherwise a value built from data (a templated URL in a flow)
--- could end the request line and add headers, or a second request. Percent-encode a space
--- in a URL as %20. The reason never quotes a header's value (it may be a token).
function Transport.check(args)
  local method = args.method or "GET"
  if type(method) ~= "string" or not method:match(TOKEN) then
    return "the method must be one HTTP token (letters, no spaces or line breaks)"
  end
  if type(args.url) ~= "string" then return "the URL must be a string" end
  if args.url:find("[%c ]") then
    return "the URL contains a space or a control character: percent-encode it (a space is %20)"
  end
  if args.headers ~= nil and type(args.headers) ~= "table" then return "headers must be a table" end
  for name, value in pairs(args.headers or {}) do
    if type(name) ~= "string" or not name:match(TOKEN) then
      return string.format("the header name %q is not an HTTP token", tostring(name))
    end
    if tostring(value):find("[\r\n%z]") then return "the value of the header " .. name .. " contains a line break" end
  end
  return nil
end

--- `text` with the value of any Authorization header and any Bearer token replaced by
--- "[redacted]", for an error message that came from somewhere else (curl's stderr).
function Transport.redact(text)
  text = tostring(text or "")
  text = text:gsub("([Aa][Uu][Tt][Hh][Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn]%s*:%s*)[^\r\n]*", "%1[redacted]")
  text = text:gsub("([Bb][Ee][Aa][Rr][Ee][Rr]%s+)[^%s\"',;]+", "%1[redacted]")
  return text
end

local function too_large(max_bytes)
  return { status = 0, code = "too_large",
    error = "the reply is larger than max_bytes (" .. tostring(max_bytes) .. " bytes)" }
end

local function timed_out(seconds)
  return { status = 0, error = "timeout: no complete reply within " .. tostring(seconds) .. " s" }
end

local function scheme_of(url) return tostring(url):match("^(%a[%w+.-]*)://") end

--- Which transports this machine has: { socket, https, curl }.
function Transport.available()
  local has_socket = pcall(require, "socket")
  local has_https = pcall(require, "https")
  local has_curl = false
  local pipe = io.popen and io.popen("curl --version 2>&1")
  if pipe then
    local text = pipe:read("*a") or ""
    pipe:close()
    has_curl = text:match("^curl %d") ~= nil
  end
  return { socket = has_socket, https = has_https, curl = has_curl }
end

--- The transport for a URL: plain HTTP uses the socket; HTTPS needs `https` or curl.
--- Returns the name, or nil and why.
function Transport.pick(url, available)
  available = available or Transport.available()
  local scheme = scheme_of(url)
  if scheme == "http" then
    if available.socket then return "socket" end
    if available.curl then return "curl" end
    return nil, "no HTTP transport: LuaSocket is missing and curl is not installed"
  elseif scheme == "https" then
    if available.curl then return "curl" end
    if available.https then return "https" end
    return nil, "HTTPS needs curl on the PATH or LÖVE's https module; neither was found"
  end
  return nil, "the URL must start with http:// or https://"
end

--- Add one "Name: value" line to a table of lowercase names. A repeated header is joined
--- with ", " (RFC 9110 5.3).
local function add_header(headers, line)
  local name, value = line:match("^([^:]+):%s*(.-)%s*$")
  if not name then return end
  name = name:lower()
  headers[name] = headers[name] and (headers[name] .. ", " .. value) or value
end

-- -- LuaSocket ----------------------------------------------------------------

--- Split "http://host:port/path?query" into host, port and path.
function Transport.split_url(url)
  local host, port, path = tostring(url):match("^http://([^/:]+):?(%d*)(.*)$")
  if not host then return nil end
  if path == "" then path = "/" end
  return host, tonumber(port) or 80, path
end

-- A small HTTP/1.1 client over a LuaSocket TCP connection. `socket.http` would do the
-- request, but it hands the body over in 8 KB blocks, so a streamed reply that is not
-- chunk-encoded arrives all at once at the end. Reading the body here means every piece is
-- emitted the moment the server sends it.
local function run_socket(args, ctx)
  local socket = require("socket")
  local host, port, path = Transport.split_url(args.url)
  if not host then return { status = 0, error = "the socket transport speaks plain http:// only" } end
  local timeout = args.timeout or 60
  local deadline = socket.gettime() + timeout
  local max_bytes = args.max_bytes or Transport.MAX_BYTES
  local connection = socket.tcp()
  connection:settimeout(timeout)
  local connected, why = connection:connect(host, port)
  if not connected then
    connection:close()
    return { status = 0, error = tostring(why) }
  end

  local lines = { (args.method or "GET") .. " " .. path .. " HTTP/1.1", "Host: " .. host .. ":" .. port, "Connection: close" }
  local names = {}
  for name in pairs(args.headers or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do lines[#lines + 1] = name .. ": " .. tostring(args.headers[name]) end
  if args.body then lines[#lines + 1] = "Content-Length: " .. #args.body end
  connection:settimeout(math.max(0.001, deadline - socket.gettime()), "t")
  local sent, send_error = connection:send(table.concat(lines, "\r\n") .. "\r\n\r\n" .. (args.body or ""))
  if not sent then
    connection:close()
    return { status = 0, error = tostring(send_error) }
  end

  local function stop() return ctx ~= nil and ctx.cancelled() end
  -- Every read goes through here. It waits in short slices, so a cancel is seen within a
  -- quarter of a second, and never past the request's deadline; a partial read carries on
  -- where it stopped (LuaSocket's prefix argument). A line longer than max_bytes ends it.
  local function receive(pattern)
    local prefix = nil
    while true do
      if stop() then return nil, "cancelled" end
      local left = deadline - socket.gettime()
      if left <= 0 then return nil, "deadline", prefix end
      connection:settimeout(math.min(left, 0.25), "t")
      local data, err, partial = connection:receive(pattern, prefix)
      if data or err ~= "timeout" then return data, err, partial end
      prefix = partial
      if prefix and #prefix > max_bytes then return nil, "too_large" end
    end
  end
  local function abandon(err)
    connection:close()
    if err == "cancelled" then return { status = 0, error = "cancelled" } end
    if err == "deadline" then return timed_out(timeout) end
    if err == "too_large" then return too_large(max_bytes) end
    return { status = 0, error = tostring(err) }
  end

  local status_line, read_error = receive("*l")
  if not status_line then return abandon(read_error) end
  local status = tonumber(status_line:match("^HTTP/%d%.%d (%d+)")) or 0
  local headers = {}
  local total = #status_line
  while true do
    local line, err = receive("*l")
    if err == "cancelled" or err == "deadline" or err == "too_large" then return abandon(err) end
    if not line or line == "" then break end
    total = total + #line
    if total > max_bytes then return abandon("too_large") end
    add_header(headers, line)
  end
  if (tonumber(headers["content-length"]) or 0) > max_bytes then return abandon("too_large") end

  local chunks, failure = {}, nil
  local function take(piece)
    if piece == nil or piece == "" then return end
    total = total + #piece
    if total > max_bytes then failure = "too_large" return end
    chunks[#chunks + 1] = piece
    if args.stream and ctx then ctx.emit(piece) end
  end

  if args.method == "HEAD" or status == 204 or status == 304 then
    -- no body, whatever the headers say
  elseif (headers["transfer-encoding"] or ""):lower():find("chunked", 1, true) then
    while failure == nil do
      local size_line, err = receive("*l")
      if not size_line then failure = err break end
      local size = tonumber(size_line:match("^%s*(%x+)"), 16)
      if not size or size == 0 then break end
      if total + size > max_bytes then failure = "too_large" break end
      local data, data_error, partial = receive(size)
      take(data or partial)
      if not data then failure = failure or data_error break end
      receive("*l")                                  -- the CRLF that ends the chunk
    end
  elseif headers["content-length"] then
    local remaining = tonumber(headers["content-length"]) or 0
    while remaining > 0 and failure == nil do
      local data, err, partial = receive(math.min(remaining, 8192))
      local piece = data or partial
      take(piece)
      remaining = remaining - (piece and #piece or 0)
      if not data then failure = failure or err break end
    end
  else
    -- No length and no chunks: the body ends when the server closes. Read by line, so a
    -- stream of events is delivered event by event rather than in fixed blocks.
    while failure == nil do
      local line, err, partial = receive("*l")
      if line then take(line .. "\n")
      else
        take(partial)
        if err ~= "closed" then failure = failure or err end
        break
      end
    end
  end
  if failure == "cancelled" or failure == "deadline" or failure == "too_large" then return abandon(failure) end
  connection:close()
  if failure and #chunks == 0 then return { status = 0, error = tostring(failure) } end
  return { status = status, headers = headers, body = table.concat(chunks) }
end

-- -- the https module -------------------------------------------------------------

local function run_https(args)
  local https = require("https")
  local code, body, reply_headers = https.request(args.url, { method = args.method or "GET", headers = args.headers, data = args.body })
  if type(code) ~= "number" or code == 0 then return { status = 0, error = tostring(body or "request failed") } end
  local max_bytes = args.max_bytes or Transport.MAX_BYTES
  if type(body) == "string" and #body > max_bytes then return too_large(max_bytes) end
  local headers = {}
  for name, value in pairs(type(reply_headers) == "table" and reply_headers or {}) do
    headers[tostring(name):lower()] = tostring(value)
  end
  return { status = code, headers = headers, body = body or "" }
end

-- -- curl ---------------------------------------------------------------------

local function windows() return package.config:sub(1, 1) == "\\" end

--- Quote a string for the shell: POSIX single quotes, with each ' written as '\''. On
--- Windows, double quotes (a Windows path cannot contain one).
function Transport.shell_quote(text)
  text = tostring(text)
  if windows() then return '"' .. text .. '"' end
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

local counter = 0

--- A fresh directory only this user can enter, for one request's temporary files. On POSIX
--- it is made by `mktemp -d`: an unguessable name, created exclusively, mode 0700, so no
--- other process can predict, pre-create or link a path inside it. On Windows the user's
--- temp directory is already private to the account, so files go there under a unique name.
--- `label` names the directory (default "web": `ai-wright-web.XXXXXXXXXX`).
--- Returns a function(name) -> path and a cleanup function, or nil and why.
function Transport.temp_files(label)
  label = tostring(label or "web"):gsub("[^%w_-]", "")
  if windows() or not io.popen then
    counter = counter + 1
    local directory = (os.getenv("TEMP") or os.getenv("TMP") or "."):gsub("[/\\]$", "")
    local prefix = string.format("%s/ai-wright-%s-%d-%d-%d", directory, label, os.time(),
      math.floor((os.clock() * 1e6) % 1e6), counter)
    local made = {}
    return function(name)
      local path = prefix .. "-" .. name
      made[#made + 1] = path
      return path
    end, function()
      for _, path in ipairs(made) do os.remove(path) end
    end
  end
  local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/ai-wright-' .. label .. '.XXXXXXXXXX" 2>/dev/null', "r")
  local dir = pipe and pipe:read("*l")
  if pipe then pipe:close() end
  if not dir or dir == "" then return nil, "could not create a private temporary directory (mktemp -d)" end
  local made = {}
  return function(name)
    local path = dir .. "/" .. name
    made[#made + 1] = path
    return path
  end, function()
    for _, path in ipairs(made) do os.remove(path) end
    os.remove(dir)
  end
end

--- Write a file only this user can read. On POSIX the file is created by a shell whose
--- umask denies everyone else, and the content arrives on its standard input, so neither
--- the mode nor the content is ever exposed. On Windows the user's temp directory is
--- already private to the account.
function Transport.write_private(path, content)
  if not windows() and io.popen then
    local pipe = io.popen("umask 077 && cat > " .. Transport.shell_quote(path), "w")
    if pipe then
      pipe:write(content)
      pipe:close()
      return true
    end
  end
  local file = io.open(path, "wb")
  if not file then return false end
  file:write(content)
  file:close()
  return true
end

local function quote_config(value)
  return '"' .. tostring(value):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", " ") .. '"'
end

--- The curl config for a request. Everything sensitive is in here, not on the command line.
--- `header_path`, when given, is where curl writes the reply's headers.
function Transport.curl_config(args, body_path, header_path)
  local lines = {
    "url = " .. quote_config(args.url),
    "request = " .. quote_config(args.method or "GET"),
    "silent", "show-error", "no-buffer",
    "max-time = " .. tostring(math.max(1, math.ceil(args.timeout or 60))),
    "write-out = " .. quote_config("\\n__AI_WRIGHT_HTTP_STATUS__:%{http_code}\\n"),
  }
  local names = {}
  for name in pairs(args.headers or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    lines[#lines + 1] = "header = " .. quote_config(name .. ": " .. tostring(args.headers[name]))
  end
  if body_path then lines[#lines + 1] = "data-binary = " .. quote_config("@" .. body_path) end
  if header_path then lines[#lines + 1] = "dump-header = " .. quote_config(header_path) end
  return table.concat(lines, "\n") .. "\n"
end

--- The command line: it names the config file and nothing else. Both paths are quoted for
--- the shell, so a temporary directory with a quote or a space in its name is safe. The shell
--- prints its process id on the first line, then becomes curl (`exec`), so that id is curl's
--- and the worker can stop it (not on Windows, where it cannot). `-q` comes first, so no
--- ~/.curlrc is read.
function Transport.curl_command(config_path, error_path)
  if windows() then
    return "curl -q --config " .. Transport.shell_quote(config_path) .. " 2>" .. Transport.shell_quote(error_path)
  end
  return "echo $$; exec curl -q --config " .. Transport.shell_quote(config_path) .. " 2>" .. Transport.shell_quote(error_path)
end

--- The headers of the last response in a curl header dump (a redirect or a 100 Continue
--- writes more than one block).
function Transport.parse_header_dump(text)
  local headers = {}
  for line in (tostring(text or "") .. "\n"):gmatch("(.-)\r?\n") do
    if line:match("^HTTP/") then headers = {}
    elseif line ~= "" then add_header(headers, line) end
  end
  return headers
end

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

-- read(2) on a pipe's descriptor, or nil where there is no FFI (see `Transport.lines`).
local raw = nil
do
  local ok, ffi = pcall(require, "ffi")
  if ok and jit and ffi.os ~= "Windows" then
    pcall(ffi.cdef, [[
      int fileno(void *stream);
      long read(int fd, void *buf, unsigned long count);
    ]])
    if pcall(function() return ffi.C.read, ffi.C.fileno end) then
      local EINTR = 4
      raw = {}
      function raw.fd(file)
        local fp = ffi.cast("void*", file)
        if fp == nil then return nil end
        local fd = ffi.C.fileno(fp)
        return fd >= 0 and fd or nil
      end
      function raw.buffer(n) return ffi.new("uint8_t[?]", n) end
      pcall(ffi.cdef, "struct pollfd { int fd; short events; short revents; };")
      pcall(ffi.cdef, "int poll(struct pollfd *fds, unsigned long nfds, int timeout);")
      if pcall(function() return ffi.C.poll, ffi.new("struct pollfd[1]") end) then
        local POLLIN = 1
        local fds = ffi.new("struct pollfd[1]")
        --- Is there something to read (or the end) within `ms` milliseconds?
        function raw.ready(fd, ms)
          fds[0].fd, fds[0].events, fds[0].revents = fd, POLLIN, 0
          local r = tonumber(ffi.C.poll(fds, 1, ms))
          if r < 0 then return ffi.errno() ~= EINTR end    -- a real error: let read(2) report it
          return r > 0
        end
      end
      --- Whatever has arrived, up to n bytes, once at least one has; nil at the end.
      function raw.some(fd, buf, n)
        while true do
          local r = tonumber(ffi.C.read(fd, buf, n))
          if r > 0 then return ffi.string(buf, r) end
          if r == 0 or ffi.errno() ~= EINTR then return nil end
        end
      end
    end
  end
end

--- The lines of a pipe from `io.popen`, without their newlines (the last one too, when the
--- stream does not end in one), as an iterator. Reads go to the pipe's descriptor with read(2)
--- through LuaJIT's FFI, not through stdio: a FILE read blocked on a slow reply (a streamed LLM
--- answer) holds that FILE's lock, LuaJIT's `io.popen` calls `fflush(NULL)`, which waits for
--- every FILE's lock, and while it waits it holds glibc's list of open files -- so one slow
--- request would stall every `io.popen` and `io.open` in the process, the main thread's too
--- (`modules/video/process.lua` met it first). Without the FFI it falls back to the FILE read.
--- Every read of the pipe must go through this: a FILE read would buffer bytes past a line.
--- `should_stop`, when given, is asked before each read, and every 0.1 s while nothing
--- arrives: when it returns a reason the iterator returns nil and that reason. (Without the
--- FFI it is asked between lines only.)
function Transport.lines(pipe, should_stop)
  local fd = raw and raw.fd(pipe)
  if not fd then
    return function()
      local why = should_stop and should_stop()
      if why then return nil, why end
      return pipe:read("*l")
    end
  end
  local buf, pending, done = raw.buffer(4096), "", false
  return function()
    while true do
      local at = pending:find("\n", 1, true)
      if at then
        local line = pending:sub(1, at - 1)
        pending = pending:sub(at + 1)
        return line
      end
      if done then
        if pending == "" then return nil end
        local line = pending
        pending = ""
        return line
      end
      if should_stop then
        local why = should_stop()
        if why then return nil, why end
        if raw.ready then
          while not raw.ready(fd, 100) do
            why = should_stop()
            if why then return nil, why end
          end
        end
      end
      local chunk = raw.some(fd, buf, 4096)
      if chunk then pending = pending .. chunk else done = true end
    end
  end
end

local function clock()
  local ok, socket = pcall(require, "socket")
  if ok and socket.gettime then return socket.gettime end
  return os.time
end

local function run_curl(args, ctx)
  local now = clock()
  local timeout = args.timeout or 60
  -- curl's max-time is the limit; this is the backstop, should curl not keep to it.
  local deadline = now() + timeout + 2
  local max_bytes = args.max_bytes or Transport.MAX_BYTES
  local temp_path, cleanup = Transport.temp_files()
  if not temp_path then return { status = 0, error = cleanup } end
  local config_path, error_path, header_path = temp_path("request.cfg"), temp_path("request.err"), temp_path("reply.headers")
  local body_path = args.body and temp_path("request.body") or nil
  if body_path and not Transport.write_private(body_path, args.body) then
    cleanup()
    return { status = 0, error = "could not write the request body to a temporary file" }
  end
  if not Transport.write_private(config_path, Transport.curl_config(args, body_path, header_path)) then
    cleanup()
    return { status = 0, error = "could not write the curl config to a temporary file" }
  end
  local pipe = io.popen(Transport.curl_command(config_path, error_path), "r")
  if not pipe then
    cleanup()
    return { status = 0, error = "could not start curl" }
  end
  -- curl writes the body, then "\n__AI_WRIGHT_HTTP_STATUS__:200\n". Lines are emitted the
  -- moment they arrive (a stream of events must not wait for the next line), so the newline
  -- that belongs to the status mark is taken off the body at the end. A streamed reply's
  -- last emitted chunk keeps it: one extra "\n" after the end of a stream.
  local chunks, status, stopped, total = {}, nil, nil, 0
  local next_line = Transport.lines(pipe, function()
    if ctx and ctx.cancelled() then return "cancelled" end
    if now() > deadline then return "deadline" end
  end)
  local pid = (not windows()) and tonumber((next_line())) or nil
  while true do
    local line, why = next_line()
    if not line then stopped = why break end
    total = total + #line + 1
    if total > max_bytes + 64 then stopped = "too_large" break end   -- 64: the status mark
    local code = line:match("^__AI_WRIGHT_HTTP_STATUS__:(%d+)$")
    if code then
      status = tonumber(code)
      local last = chunks[#chunks]
      if last then chunks[#chunks] = last:sub(1, -2) end
    else
      local chunk = line .. "\n"
      chunks[#chunks + 1] = chunk
      if args.stream and ctx then ctx.emit(chunk) end
    end
  end
  -- Stopped early: kill curl rather than wait for it. The pid cannot have been reused, because
  -- curl is this pipe's child and is not reaped until pipe:close().
  if stopped and pid then os.execute("kill -KILL " .. math.floor(pid) .. " 2>/dev/null") end
  pipe:close()
  local problem = read_file(error_path)
  local headers = Transport.parse_header_dump(read_file(header_path))
  cleanup()
  if stopped == "cancelled" then return { status = 0, error = "cancelled" } end
  if stopped == "deadline" then return timed_out(timeout) end
  if stopped == "too_large" then return too_large(max_bytes) end
  if not status or status == 0 then
    problem = problem and problem:gsub("%s+$", "") or ""
    return { status = 0, error = problem ~= "" and problem or "curl returned no status" }
  end
  return { status = status, headers = headers, body = table.concat(chunks) }
end

--- The job function. args = { transport, method, url, headers, body, stream, timeout,
--- max_bytes }. Returns { status, headers, body } or { status = 0, error, code? }. It never
--- raises and never returns a header it was given, so a key cannot leak through a result.
function Transport.run(args, ctx)
  local runner = ({ socket = run_socket, curl = run_curl, https = run_https })[args.transport]
  if not runner then return { status = 0, error = "unknown transport: " .. tostring(args.transport) } end
  local invalid = Transport.check(args)
  if invalid then return { status = 0, error = invalid, code = "invalid_request" } end
  local ok, reply = pcall(runner, args, ctx)
  if not ok then return { status = 0, error = Transport.redact("transport failed: " .. tostring(reply)) } end
  if reply.error then reply.error = Transport.redact(reply.error) end
  return reply
end

--- A transport for tests: no network, no thread. `script` is a list of replies
--- `{ status, headers, body, chunks, error }` used in order, or a function(request, n)
--- returning one. `fake.requests` records every request it was given, headers included, so
--- a test can prove where a key did and did not go.
function Transport.fake(script)
  local fake = { requests = {}, at = 0, script = script or {} }
  function fake:request(request)
    self.requests[#self.requests + 1] = request
    self.at = self.at + 1
    local reply
    if type(self.script) == "function" then reply = self.script(request, self.at)
    else reply = self.script[self.at] end
    return reply or { status = 0, error = "the fake transport has no reply " .. self.at }
  end
  return fake
end

return Transport
