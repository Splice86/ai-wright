-- Http: make an HTTP request without ever stopping the frame.
--
--   local Http = require("modules.web.http")
--   local http = Http.new({ jobs = jobs })
--
--   local handle = http:get("http://192.168.1.10:8123/api/states", { headers = { Authorization = "Bearer " .. token } })
--   local sent = http:post_json("http://10.0.0.5:8000/scores", { name = "ada", score = 9 })
--   local live = http:request({ method = "GET", url = url, stream = true,
--     on_chunk = function(chunk, handle) log = log .. chunk end })       -- pieces as they arrive
--
--   -- every frame
--   http:update()
--   if handle.done then
--     if handle.ok then use(handle.body) else show(handle.error) end
--   end
--
-- `request` returns at once. The request runs on a worker thread (`modules.core.jobs` and
-- `modules.web.transport`); `update` collects what has arrived. A finished handle has
-- `status` (0 when no response came), `headers` (lowercase names), `body`, `ok` (a 2xx
-- answer) and, when not ok, `error` (a message) and `code`: "no_transport", "no_jobs",
-- "invalid_request" (a line break in a header, a space in the URL: `Transport.check`),
-- "network", "timeout", "too_large" (the reply passed `max_bytes`), "cancelled" or
-- "http_<status>". `timeout` is for the whole request, not each read. With `json = true` (post_json sets
-- it) a JSON body is decoded into `handle.data`, or `handle.json_error` says why not.
--
-- Failures are data, never exceptions. There are no retries: what to do about a failure is
-- the caller's policy. Request headers (where a token goes) are handed to the transport and
-- kept nowhere else: not on the handle, not in an event.
--
-- Boundaries: an adapter that owns no policy. The thread comes from `jobs` and the network
-- from a transport, both passed in. With `transport = Transport.fake(...)` there is no
-- thread and no network, and code that uses it is exactly as testable as a pure module.
local json = require("modules.core.json")
local Transport = require("modules.web.transport")

local Http = {}
Http.__index = Http

--- opts.jobs (a `modules.core.jobs`; needed for a real request), opts.transport ("socket" |
--- "curl" | "https", or a `Transport.fake`; default: chosen from each URL), opts.timeout
--- (seconds, default 60), opts.max_bytes (the largest reply accepted, default
--- `Transport.MAX_BYTES`), opts.on_event(name, fields): a hook for logging; it receives the
--- method, URL, status and sizes, never a header or a body.
function Http.new(opts)
  opts = opts or {}
  return setmetatable({
    jobs = opts.jobs, transport = opts.transport, timeout = opts.timeout or 60, max_bytes = opts.max_bytes,
    on_event = opts.on_event, handles = {}, next_id = 0,
  }, Http)
end

local function event(self, name, fields)
  if self.on_event then pcall(self.on_event, name, fields) end
end

local function code_of(message)
  if message == "cancelled" then return "cancelled" end
  if message:find("timeout", 1, true) or message:find("did not finish", 1, true) then return "timeout" end
  return "network"
end

local function finish(self, handle, reply)
  if handle.done then return end
  handle.job, handle.reply = nil, nil
  handle.done = true
  handle.status = tonumber(reply.status) or 0
  handle.headers = type(reply.headers) == "table" and reply.headers or {}
  handle.body = reply.body or (reply.chunks and table.concat(reply.chunks)) or ""
  if handle.status == 0 then
    handle.ok = false
    handle.error = tostring(reply.error or "no response")
    handle.code = reply.code or code_of(handle.error)
  elseif handle.status >= 200 and handle.status <= 299 then
    handle.ok = true
  else
    handle.ok = false
    handle.error = "the server answered " .. handle.status
    handle.code = "http_" .. handle.status
  end
  if handle.json and handle.body ~= "" then
    local ok, value = pcall(json.decode, handle.body)
    if ok then handle.data = value else handle.json_error = tostring(value) end
  end
  event(self, "http_reply", { id = handle.id, status = handle.status, ok = handle.ok, code = handle.code,
    bytes = #handle.body })
end

--- Start a request. request = { method (default "GET"), url, headers, body (a string),
--- timeout (seconds), max_bytes, stream (emit the body as it arrives), on_chunk(chunk,
--- handle), json (decode the reply) }. Returns a handle at once.
function Http:request(request)
  assert(type(request) == "table" and type(request.url) == "string", "Http:request needs { url = ... }")
  self.next_id = self.next_id + 1
  local handle = {
    id = self.next_id, method = request.method or "GET", url = request.url,
    done = false, ok = false, status = 0, json = request.json == true,
  }
  local wire = {
    method = handle.method, url = request.url, headers = request.headers, body = request.body,
    stream = request.stream == true, timeout = request.timeout or self.timeout,
    max_bytes = request.max_bytes or self.max_bytes,
  }
  local on_chunk = wire.stream and request.on_chunk or nil
  handle.on_chunk = on_chunk
  event(self, "http_request", { id = handle.id, method = wire.method, url = wire.url, stream = wire.stream,
    bytes = wire.body and #wire.body or 0 })
  local invalid = Transport.check(wire)
  if invalid then
    finish(self, handle, { status = 0, error = invalid, code = "invalid_request" })
    return handle
  end
  if type(self.transport) == "table" then
    -- A fake: answered inline, and delivered on the next update like any other reply.
    handle.reply = self.transport:request(wire)
  else
    local name, why = self.transport, nil
    if not name then name, why = Transport.pick(wire.url) end
    if not name then
      finish(self, handle, { status = 0, error = why, code = "no_transport" })
      return handle
    end
    if not self.jobs then
      finish(self, handle, { status = 0, error = "a real request needs jobs (a modules.core.jobs)", code = "no_jobs" })
      return handle
    end
    wire.transport = name
    handle.job = self.jobs:run("modules.web.transport", "run", wire, {
      timeout = wire.timeout + 5,
      on_progress = on_chunk and function(chunk) if not handle.done then on_chunk(chunk, handle) end end or nil,
    })
  end
  self.handles[#self.handles + 1] = handle
  return handle
end

--- A GET. opts = { headers, timeout, max_bytes, stream, on_chunk, json }.
function Http:get(url, opts)
  opts = opts or {}
  return self:request({ method = "GET", url = url, headers = opts.headers, timeout = opts.timeout,
    max_bytes = opts.max_bytes,
    stream = opts.stream, on_chunk = opts.on_chunk, json = opts.json })
end

--- POST `value` as JSON and decode the JSON reply into `handle.data`. opts = { headers,
--- timeout, method (default "POST") }; Content-Type and Accept are set unless given.
function Http:post_json(url, value, opts)
  opts = opts or {}
  local headers = { ["Content-Type"] = "application/json", Accept = "application/json" }
  for name, header in pairs(opts.headers or {}) do
    for known in pairs(headers) do
      if known:lower() == tostring(name):lower() then headers[known] = nil end
    end
    headers[name] = header
  end
  return self:request({ method = opts.method or "POST", url = url, headers = headers,
    body = json.encode(value), timeout = opts.timeout, json = true })
end

--- Collect what has arrived; call once per frame (it also updates `jobs`). Callbacks run
--- from here. Returns how many requests are still open.
function Http:update()
  if self.jobs then self.jobs:update() end
  local list = self.handles
  self.handles = {}
  for _, handle in ipairs(list) do
    if not handle.done then
      if handle.reply then
        local reply = handle.reply
        if handle.on_chunk and type(reply.chunks) == "table" then
          for _, chunk in ipairs(reply.chunks) do
            if handle.done then break end
            handle.on_chunk(chunk, handle)
          end
        end
        finish(self, handle, reply)
      elseif handle.job and handle.job.done then
        local job = handle.job
        if job.ok and type(job.result) == "table" then finish(self, handle, job.result)
        else finish(self, handle, { status = 0, error = job.error or "the request failed" }) end
      end
    end
    if not handle.done then self.handles[#self.handles + 1] = handle end
  end
  return #self.handles
end

--- Stop a request. Its handle finishes with the code "cancelled".
function Http:cancel(handle)
  if not handle or handle.done then return false end
  if handle.job and self.jobs then self.jobs:cancel(handle.job) end
  finish(self, handle, { status = 0, error = "cancelled", code = "cancelled" })
  return true
end

--- True while any request is in flight.
function Http:busy()
  for _, handle in ipairs(self.handles) do
    if not handle.done then return true end
  end
  return false
end

return Http
