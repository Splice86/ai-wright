-- Client: ask a model something without ever stopping the frame.
--
--   local Client = require("modules.llm.client")
--   local client = Client.new({ provider = config, credentials = credentials, jobs = jobs })
--
--   local handle = client:chat({
--     messages = { Message.system("Be brief."), Message.user("Name three colours.") },
--     stream = true,
--     on_delta = function(delta) line = line .. delta.text end,     -- text as it arrives
--   })
--
--   -- every frame
--   client:update(dt)
--   if handle.done then
--     if handle.ok then use(handle.response.message) else show(handle.error.message) end
--   end
--
-- `chat` returns at once. The request runs on a worker thread (`modules.core.jobs` and
-- `modules.web.http`); `update` collects what has arrived. A finished handle has
-- `ok` and `response = { message, finish, usage }`, or `error = { code, message }`.
--
-- Failures are data, never exceptions: "no_transport", "network", "http_401", "timeout",
-- "bad_response", a provider's own code. A 429, a 5xx or a dropped connection is retried a
-- bounded number of times with a growing delay, unless text has already been streamed to
-- the caller. Every message that could carry a request is passed through
-- `credentials:redact` first.
--
-- Boundaries: an adapter that owns no policy. The provider is data, the key comes from
-- `credentials`, the wire format from a dialect, the thread from `jobs`, and the network
-- from a transport (through `modules.web.http`), all passed in. With
-- `transport = Transport.fake(...)` there is no thread and no network, and the client is
-- exactly as testable as a pure module.
local json = require("modules.core.json")
local SSE = require("modules.llm.sse")
require("modules.llm.transport")          -- fails with a clear message when modules/web is missing
local Http = require("modules.web.http")

local Client = {}
Client.__index = Client

local DIALECTS = {
  openai = "modules.llm.dialects.openai",
  anthropic = "modules.llm.dialects.anthropic",
}

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- opts.provider (a config from `modules.llm.providers`), opts.credentials,
--- opts.jobs (a `modules.core.jobs` instance; required for a real transport),
--- opts.transport ("socket" | "curl" | "https", or a `Transport.fake`; default: chosen
--- from the URL), opts.retries (default 2), opts.retry_delay (seconds, default 1, doubled
--- each time), opts.timeout (seconds, default the provider's, else 120), opts.clock,
--- opts.on_event(name, fields): a hook for logging; it receives no key and no body.
function Client.new(opts)
  opts = opts or {}
  local provider = assert(opts.provider, "Client.new needs a provider config")
  local dialect_module = assert(DIALECTS[provider.dialect], "unknown dialect: " .. tostring(provider.dialect))
  return setmetatable({
    provider = provider, dialect = require(dialect_module),
    credentials = opts.credentials, jobs = opts.jobs, transport = opts.transport,
    retries = opts.retries or 2, retry_delay = opts.retry_delay or 1,
    timeout = opts.timeout or provider.timeout or 120,
    clock = opts.clock or now, on_event = opts.on_event,
    http = Http.new({ jobs = opts.jobs, transport = opts.transport }),
    handles = {}, next_id = 0,
    totals = { input = 0, output = 0, requests = 0 },
  }, Client)
end

local function redact(self, text)
  if self.credentials then return self.credentials:redact(tostring(text)) end
  return tostring(text)
end

local function event(self, name, fields)
  if self.on_event then pcall(self.on_event, name, fields) end
end

local function fail(self, handle, code, message, status)
  handle.done, handle.ok = true, false
  handle.error = { code = code, message = redact(self, message), status = status }
  handle.http = nil
  event(self, "llm_error", { id = handle.id, code = code, status = status, attempts = handle.attempts })
end

local function key_of(self)
  local ref = self.provider.key_ref
  if not ref or not self.credentials then return nil end
  return (self.credentials:get(ref))
end

--- Feed received bytes through the stream parser, calling on_delta for visible text.
local function feed(self, handle, chunk, last)
  handle.fed = true
  local events = last and handle.sse:finish() or handle.sse:feed(chunk)
  for _, sse_event in ipairs(events) do
    handle.events = handle.events + 1
    local deltas, done_or_error = self.dialect.stream_event(handle.stream, sse_event.data)
    if deltas == nil then
      handle.stream_error = done_or_error
    else
      for _, delta in ipairs(deltas) do
        if delta.type == "text" then
          handle.text = handle.text .. delta.text
          handle.streamed = true
        end
        if handle.on_delta then handle.on_delta(delta, handle) end
      end
    end
  end
end

local function send(self, handle)
  handle.attempts = handle.attempts + 1
  handle.retry_at = nil
  handle.sse, handle.stream = SSE.new(), self.dialect.stream_new()
  handle.fed, handle.events = false, 0
  local wire = handle.build(key_of(self))
  local request = {
    method = wire.method, url = self.provider.base_url .. wire.path, headers = wire.headers,
    body = wire.body and json.encode(wire.body) or nil,
    stream = handle.stream_wanted, timeout = self.timeout,
  }
  event(self, "llm_request", { id = handle.id, provider = self.provider.id, url = request.url,
    stream = request.stream, attempt = handle.attempts, bytes = request.body and #request.body or 0 })
  if handle.stream_wanted then
    request.on_chunk = function(chunk) feed(self, handle, chunk) end
  end
  local http = self.http:request(request)
  if http.done and (http.code == "no_transport" or http.code == "no_jobs") then
    return fail(self, handle, http.code, http.error)
  end
  handle.http = http
end

local function start(self, build, stream, on_delta, finish)
  self.next_id = self.next_id + 1
  local handle = {
    id = self.next_id, done = false, ok = false, text = "", attempts = 0,
    build = build, stream_wanted = stream == true, on_delta = on_delta, finish = finish,
  }
  self.handles[#self.handles + 1] = handle
  send(self, handle)
  return handle
end

--- Ask the model. request = { messages, tools, stream, on_delta(delta, handle),
--- temperature, max_tokens, model, extra }. Returns a handle at once.
function Client:chat(request)
  assert(type(request) == "table" and type(request.messages) == "table", "Client:chat needs { messages = ... }")
  return start(self, function(key) return self.dialect.request(self.provider, request, key) end,
    request.stream, request.on_delta,
    function(handle, body, status)
      if handle.events > 0 then
        if handle.stream_error then return nil, handle.stream_error end
        return self.dialect.stream_finish(handle.stream)
      end
      return self.dialect.response(body, status)       -- a server may ignore `stream` and answer whole
    end)
end

--- List the provider's models: the cheapest request that proves the address and the key
--- work. The handle's `response` is a sorted list of model ids.
function Client:models()
  return start(self, function(key) return self.dialect.models_request(self.provider, key) end, false, nil,
    function(_, body) return self.dialect.models_response(body) end)
end

local function retryable(status)
  return status == 0 or status == 429 or (status >= 500 and status <= 599)
end

local function settle(self, handle, reply)
  handle.http = nil
  local status = tonumber(reply.status) or 0
  if handle.stream_wanted and status >= 200 and status <= 299 then
    if not handle.fed and reply.body then
      feed(self, handle, reply.body)     -- a transport that delivers the whole stream at the end
    end
    feed(self, handle, nil, true)        -- an event left without its closing blank line
  end

  if status < 200 or status > 299 then
    if retryable(status) and handle.attempts <= self.retries and not handle.streamed then
      handle.retry_at = self.clock() + self.retry_delay * 2 ^ (handle.attempts - 1)
      event(self, "llm_retry", { id = handle.id, status = status, attempt = handle.attempts })
      return
    end
    if status == 0 then
      local message = reply.error or "no response"
      local code = message == "cancelled" and "cancelled" or (message:find("timeout", 1, true) and "timeout" or "network")
      return fail(self, handle, code, message, 0)
    end
    local ok, body = pcall(json.decode, reply.body or "")
    local err = ok and self.dialect.error_of(body, status)
    if err then return fail(self, handle, err.code, err.message, status) end
    return fail(self, handle, "http_" .. status, "the server answered " .. status, status)
  end

  local body = nil
  if handle.events == 0 then
    local ok, decoded = pcall(json.decode, reply.body or "")
    if not ok or type(decoded) ~= "table" then
      return fail(self, handle, "bad_response", "the server's reply is not JSON", status)
    end
    body = decoded
  end
  local response, err = handle.finish(handle, body, status)
  if not response then return fail(self, handle, err.code, err.message, status) end
  handle.done, handle.ok, handle.response = true, true, response
  if type(response) == "table" and response.message then
    local usage = response.usage or {}
    self.totals.input = self.totals.input + (usage.input or 0)
    self.totals.output = self.totals.output + (usage.output or 0)
    if handle.text == "" then
      for _, part in ipairs(response.message.content) do
        if part.type == "text" then handle.text = handle.text .. part.text end
      end
    end
  end
  self.totals.requests = self.totals.requests + 1
  event(self, "llm_reply", { id = handle.id, status = status, attempts = handle.attempts })
end

--- Collect what has arrived. Call once per frame. Returns how many requests are still open.
function Client:update()
  self.http:update()
  local open = {}
  for _, handle in ipairs(self.handles) do
    if not handle.done then
      if handle.retry_at then
        if self.clock() >= handle.retry_at then send(self, handle) end
      elseif handle.http and handle.http.done then
        local http = handle.http
        settle(self, handle, { status = http.status, body = http.body, error = http.error })
      end
    end
    if not handle.done then open[#open + 1] = handle end
  end
  self.handles = open
  return #open
end

--- Stop a request. Its handle finishes with the error code "cancelled".
function Client:cancel(handle)
  if not handle or handle.done then return false end
  if handle.http then self.http:cancel(handle.http) end
  handle.retry_at = nil
  fail(self, handle, "cancelled", "cancelled", 0)
  return true
end

--- Tokens and requests so far: { input, output, requests }.
function Client:usage() return self.totals end

--- True while any request is in flight.
function Client:busy() return #self.handles > 0 end

return Client
