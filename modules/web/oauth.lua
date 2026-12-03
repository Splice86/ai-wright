-- OAuth: sign in to a web service (OAuth 2) without stopping the frame, for any provider
-- described by data.
--
--   local OAuth = require("modules.web.oauth")
--   local github = assert(OAuth.new({
--     provider = { name = "github", authorize_url = "https://github.com/login/oauth/authorize",
--       token_url = "https://github.com/login/oauth/access_token",
--       device_url = "https://github.com/login/device/code", client_id = "Iv1.0123", scopes = { "repo" } },
--     http = http, store = secrets_store, open_url = backend.open_url,
--   }))
--
--   local flow = github:sign_in()             -- browser + loopback redirect; or github:sign_in_device()
--   -- every frame
--   http:update()
--   local result = flow:poll()                -- nil until finished; flow.url / flow.device to show meanwhile
--   local token, why, code = github:token()   -- a valid access token, refreshed before it expires
--
-- Two ways to sign in, each a flow handle with `poll()` (nil until done, then the same result
-- table every time) and `cancel()`:
--
--   sign_in        Authorization Code with PKCE (RFC 7636, S256) through a loopback redirect
--                  (RFC 8252): a one-shot listener on 127.0.0.1, polled by `poll` (non-blocking
--                  LuaSocket), the browser opened through the injected `open_url`, the `state`
--                  checked, the code exchanged at `token_url` with the code_verifier.
--   sign_in_device Device Authorization Grant (RFC 8628) for a kiosk with no browser:
--                  `flow.device` = { user_code, verification_uri, verification_uri_complete,
--                  interval, expires_in } to show, then polling that respects `interval` and
--                  `slow_down` until the person approves or the code expires.
--
-- A result is { ok = true, scope, token_type, expires_at, saved, warning } or
-- { ok = false, error, code }. It never holds a token. `code` is "cancelled", "timeout",
-- "state_mismatch", "bad_callback", "no_listener", "no_crypto", "no_device_url",
-- "bad_reply", "expired_token", the provider's own error ("access_denied",
-- "invalid_grant", ...) or the http handle's ("network", "timeout", "http_500", ...).
--
-- `token()` returns the access token, or nil, why and a code: "signed_out", "refreshing"
-- (a refresh is in flight and the token has expired: ask again next frame), "offline" (the
-- refresh could not reach the provider; it is retried after `retry` seconds) or
-- "sign_in_again" (the provider refused the refresh, or there is no refresh token: the
-- tokens are forgotten and removed from the store). Within `margin` seconds of expiry it
-- starts the refresh and keeps returning the still-valid token.
--
-- Tokens are { access_token, refresh_token, expires_at, scope, token_type }, kept in the
-- session where `pairs`, `json.encode` and a state snapshot do not see them, and saved as
-- one line of JSON through the injected `store` (a `modules.secrets` Store or anything with
-- get/set/delete) under `key` (default "oauth/<provider.name>", a reference
-- "secret:oauth/<name>"). Nothing secret goes into an event, a result or an error message:
-- provider text is passed through `session:redact`.
--
-- Boundaries: an adapter over the program's `modules.web.http` (so HTTPS is curl or LÖVE's
-- `https` module; there is no TLS here). The clock, the crypto (SHA-256, base64, random
-- bytes), the browser, the store and the listener are passed in; defaults use love.data,
-- /dev/urandom and LuaSocket. It knows no provider: everything provider-specific is data.
local json = require("modules.core.json")
local Transport = require("modules.web.transport")

local OAuth = {}

local Session = {}
Session.__index = Session

local Flow = {}
Flow.__index = Flow

local Loopback = {}
Loopback.__index = Loopback

OAuth.MARGIN = 60              -- refresh this many seconds before the access token expires
OAuth.RETRY = 30               -- after a refresh that could not reach the provider
OAuth.SIGN_IN_TIMEOUT = 300    -- how long sign_in waits for the browser
OAuth.REQUEST_TIMEOUT = 30     -- each request to the provider
OAuth.CALLBACK_PATH = "/callback"

local PAGE_OK = "Sign-in received. You can close this window and return to the program.\n"
local PAGE_FAILED = "Sign-in did not complete. You can close this window and return to the program.\n"

-- -- small pure helpers --------------------------------------------------------------

-- A box whose value `pairs`, `json.encode`, `tostring` and a snapshot cannot see.
local function vault(value)
  local held = value
  return setmetatable({}, {
    __index = { get = function() return held end, set = function(_, v) held = v end },
    __tostring = function() return "<secret>" end,
    __metatable = false,
  })
end

--- Percent-encode `text` for a URL query or a form body (RFC 3986 unreserved kept).
function OAuth.escape(text)
  return (tostring(text):gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

--- `fields`, a list of { name, value } pairs (a nil value is skipped), as
--- application/x-www-form-urlencoded text, in the order given.
function OAuth.form(fields)
  local out = {}
  for _, pair in ipairs(fields) do
    if pair[2] ~= nil then out[#out + 1] = OAuth.escape(pair[1]) .. "=" .. OAuth.escape(pair[2]) end
  end
  return table.concat(out, "&")
end

--- A query string or form body ("a=1&b=x%20y") as a table; the first of a repeated name wins.
function OAuth.parse_query(text)
  local out = {}
  for pair in tostring(text or ""):gmatch("[^&]+") do
    local name, value = pair:match("^([^=]*)=?(.*)$")
    local function decode(s)
      return (s:gsub("%+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
    end
    name = decode(name)
    if name ~= "" and out[name] == nil then out[name] = decode(value) end
  end
  return out
end

--- Base64url without padding (RFC 4648 section 5) of `bytes`, using `crypto.base64`.
function OAuth.base64url(bytes, crypto)
  return (crypto.base64(bytes):gsub("[%s=]", ""):gsub("%+", "-"):gsub("/", "_"))
end

--- The PKCE S256 code_challenge for a code_verifier: base64url(SHA-256(verifier)).
function OAuth.challenge(verifier, crypto)
  return OAuth.base64url(crypto.sha256(verifier), crypto)
end

--- A fresh PKCE pair: verifier (43 characters from 32 random bytes) and its S256 challenge.
function OAuth.pkce(crypto)
  local verifier = OAuth.base64url(crypto.random(32), crypto)
  return verifier, OAuth.challenge(verifier, crypto)
end

-- n random bytes from the system's generator, else a generator seeded from it.
local fallback_random
local function random_bytes(n)
  local file = io.open("/dev/urandom", "rb")
  if file then
    local bytes = file:read(n)
    file:close()
    if bytes and #bytes == n then return bytes end
  end
  fallback_random = fallback_random or require("modules.web.ws.link").seeded_random()
  return fallback_random(n)
end

--- SHA-256 and base64 from `love.data`, random bytes from /dev/urandom; nil where love.data
--- is not loaded (pass `crypto` to `OAuth.new` there).
function OAuth.love_crypto()
  local ok, data = pcall(require, "love.data")
  if not ok or type(data) ~= "table" or not data.hash then
    data = love and love.data
    if not data then return nil end
  end
  return {
    sha256 = function(text) return data.hash("sha256", text) end,
    base64 = function(bytes) return data.encode("string", "base64", bytes) end,
    random = random_bytes,
  }
end

-- nil when `url` may be used for the provider, else why.
local function check_url(url, what, allow_http)
  if type(url) ~= "string" then return what .. " is missing" end
  if url:match("^https://[^/%s]+") then return nil end
  if url:match("^http://[^/%s]+") then
    if allow_http then return nil end
    return what .. " is not https (pass allow_http for a server on your own network): " .. url
  end
  return what .. " is not an http(s) URL: " .. url
end

--- Why `provider` cannot be used, or nil. provider = { name, authorize_url, token_url,
--- device_url?, client_id, client_secret?, scopes?, redirect_port? }.
function OAuth.check_provider(provider, allow_http)
  if type(provider) ~= "table" then return "the provider must be a table" end
  if type(provider.name) ~= "string" or not provider.name:match("^[%w_%-%.]+$") then
    return "provider.name must be letters, digits, '_', '-' or '.'"
  end
  if type(provider.client_id) ~= "string" or provider.client_id == "" then return "provider.client_id is missing" end
  if provider.client_secret ~= nil and type(provider.client_secret) ~= "string" then
    return "provider.client_secret must be a string"
  end
  if provider.authorize_url == nil and provider.device_url == nil then
    return "the provider needs authorize_url (browser sign-in) or device_url (device sign-in)"
  end
  for _, field in ipairs({ "authorize_url", "token_url", "device_url" }) do
    if field == "token_url" or provider[field] ~= nil then
      local why = check_url(provider[field], "provider." .. field, allow_http)
      if why then return why end
    end
  end
  if provider.scopes ~= nil and type(provider.scopes) ~= "table" then return "provider.scopes must be a list" end
  for _, scope in ipairs(provider.scopes or {}) do
    if type(scope) ~= "string" or scope:find("%s") then return "each scope must be one word" end
  end
  local port = provider.redirect_port
  if port ~= nil and (type(port) ~= "number" or port % 1 ~= 0 or port < 0 or port > 65535) then
    return "provider.redirect_port must be a port number"
  end
  return nil
end

-- -- the loopback listener (adapter) -------------------------------------------------

local MAX_PEERS = 8
local MAX_REQUEST = 16 * 1024

--- A one-shot HTTP listener on 127.0.0.1:`port` (0: any free port), non-blocking. Returns it,
--- or nil and why. `listener.port`; `listener:poll()` -> a list of { method, path, query }
--- requests that arrived; `listener:respond(request, status, text)` answers one with a plain
--- text page and closes it; `listener:close()`. Never waits: every socket has timeout 0.
function OAuth.loopback(port)
  local ok, socket = pcall(require, "socket")
  if not ok then return nil, "LuaSocket is not available" end
  local server, why = socket.bind("127.0.0.1", port or 0)
  if not server then return nil, "could not listen on 127.0.0.1:" .. tostring(port or 0) .. ": " .. tostring(why) end
  server:settimeout(0)
  local _, bound = server:getsockname()
  return setmetatable({ server = server, port = tonumber(bound), peers = {} }, Loopback)
end

-- Send what is left of a peer's answer; true when it is all out (or the peer is gone).
local function flush(peer)
  local sent, err, partial = peer.sock:send(peer.out, peer.sent + 1)
  local last = sent or partial or peer.sent
  peer.sent = last
  if last >= #peer.out or (err and err ~= "timeout") then
    peer.sock:close()
    return true
  end
  return false
end

--- Accept, read and flush without waiting. Returns the requests whose head arrived since the
--- last call (possibly none).
function Loopback:poll()
  local requests = {}
  if not self.server then return requests end
  local sock = self.server:accept()
  if sock then
    if #self.peers < MAX_PEERS then
      sock:settimeout(0)
      self.peers[#self.peers + 1] = { sock = sock, buffer = "" }
    else
      sock:close()
    end
  end
  local kept = {}
  for _, peer in ipairs(self.peers) do
    local keep = true
    if peer.out then
      keep = not flush(peer)
    elseif not peer.request then
      local data, err, partial = peer.sock:receive(4096)
      local got = data or partial
      if got and got ~= "" then peer.buffer = peer.buffer .. got end
      local head = peer.buffer:match("^(.-)\r?\n\r?\n")
      if head then
        local method, target = head:match("^(%u+) (%S+) HTTP/%d%.%d")
        if method then
          local path, query = target:match("^([^?#]*)%??([^#]*)")
          peer.request = { method = method, path = path, query = query }
          self.requests = self.requests or {}
          self.requests[peer.request] = peer
          requests[#requests + 1] = peer.request
        else
          peer.sock:close(); keep = false
        end
      elseif (err and err ~= "timeout") or #peer.buffer > MAX_REQUEST then
        peer.sock:close(); keep = false
      end
    end
    if keep then kept[#kept + 1] = peer end
  end
  self.peers = kept
  return requests
end

--- Answer `request` (from `poll`) with a plain text page; the connection closes once it is sent.
function Loopback:respond(request, status, text)
  local peer = self.requests and self.requests[request]
  if not peer or peer.out then return false end
  self.requests[request] = nil
  local reason = ({ [200] = "OK", [400] = "Bad Request", [404] = "Not Found" })[status] or "OK"
  peer.out = table.concat({
    "HTTP/1.1 ", status, " ", reason, "\r\n",
    "Content-Type: text/plain; charset=utf-8\r\n",
    "Content-Length: ", #text, "\r\n",
    "Cache-Control: no-store\r\n",
    "Connection: close\r\n\r\n", text,
  })
  peer.sent = 0
  if flush(peer) then
    for i, p in ipairs(self.peers) do
      if p == peer then table.remove(self.peers, i) break end
    end
  end
  return true
end

--- Stop listening and drop every connection (a last non-blocking try to send what is pending).
function Loopback:close()
  for _, peer in ipairs(self.peers) do
    if peer.out then flush(peer) end
    pcall(peer.sock.close, peer.sock)
  end
  self.peers, self.requests = {}, nil
  if self.server then self.server:close() end
  self.server = nil
end

-- -- the session ---------------------------------------------------------------------

--- opts = { provider (data: see `check_provider`), http (a `modules.web.http`), store
--- (get/set/delete, e.g. a `modules.secrets` Store; optional), key (a name or "secret:"
--- reference; default "oauth/<provider.name>"), open_url(url) (opens the browser; optional:
--- without it the program shows `flow.url`), clock (seconds; default os.time), crypto
--- ({ sha256, base64, random }; default `OAuth.love_crypto()`), listen(port) (default
--- `OAuth.loopback`), margin, retry, allow_http, on_event(name, fields) (a logging hook:
--- never a token) }. Loads saved tokens from the store. Returns the session, or nil and why
--- for a provider that cannot be used.
function OAuth.new(opts)
  assert(type(opts) == "table", "OAuth.new needs opts")
  assert(type(opts.http) == "table" and opts.http.request, "OAuth.new needs http (a modules.web.http)")
  local why = OAuth.check_provider(opts.provider, opts.allow_http)
  if why then return nil, why end
  local key = opts.key or ("oauth/" .. opts.provider.name)
  key = key:match("^secret:(.+)$") or key
  local self = setmetatable({
    provider = opts.provider, http = opts.http, store = opts.store, key = key,
    open_url = opts.open_url, clock = opts.clock or os.time, listen = opts.listen or OAuth.loopback,
    margin = opts.margin or OAuth.MARGIN, retry = opts.retry or OAuth.RETRY,
    on_event = opts.on_event, tokens = vault(nil), seen = vault({}),
    retry_at = nil, problem = nil, problem_code = nil, refresh = nil,
  }, Session)
  if opts.crypto then self.crypto = opts.crypto else self.crypto = OAuth.love_crypto() end
  self:load()
  return self
end

--- The same as `session:token()`.
function OAuth.token(session) return session:token() end

local function event(self, name, fields)
  fields = fields or {}
  fields.provider = self.provider.name
  if self.on_event then pcall(self.on_event, name, fields) end
end

local function remember(self, value)
  if type(value) == "string" and #value >= 4 then self.seen:get()[value] = true end
end

--- `text` with every token, code and verifier this session has handled, and any
--- Authorization or Bearer value, replaced by [redacted].
function Session:redact(text)
  text = Transport.redact(text)
  for secret in pairs(self.seen:get()) do
    local from = 1
    while true do
      local i, j = text:find(secret, from, true)
      if not i then break end
      text = text:sub(1, i - 1) .. "[redacted]" .. text:sub(j + 1)
      from = i + #"[redacted]"
    end
  end
  return text
end

-- Normalise a token reply into the tokens table, or nil.
local function tokens_from(self, data, now, previous)
  if type(data) ~= "table" or type(data.access_token) ~= "string" or data.access_token == "" then return nil end
  local expires_in = tonumber(data.expires_in)
  local refresh = data.refresh_token
  if type(refresh) ~= "string" or refresh == "" then refresh = previous and previous.refresh_token or nil end
  local tokens = {
    access_token = data.access_token, refresh_token = refresh,
    expires_at = expires_in and (now + expires_in) or nil,
    scope = type(data.scope) == "string" and data.scope or table.concat(self.provider.scopes or {}, " "),
    token_type = type(data.token_type) == "string" and data.token_type or "Bearer",
  }
  remember(self, tokens.access_token)
  remember(self, tokens.refresh_token)
  return tokens
end

-- Save the tokens; true, or false and why.
local function save(self, tokens)
  if not self.store then return false, "no store: the sign-in lasts until the program quits" end
  local ok, where = self.store:set(self.key, json.encode(tokens))
  if not ok then return false, "the sign-in was not saved: " .. self:redact(tostring(where)) end
  return true
end

local function forget(self, why, code)
  self.tokens:set(nil)
  self.problem, self.problem_code = why, code
  if self.store then pcall(self.store.delete, self.store, self.key) end
end

--- Read saved tokens from the store (`OAuth.new` does this). Returns true when there were some.
function Session:load()
  if not self.store then return false end
  local ok, text = pcall(self.store.get, self.store, self.key)
  if not ok or type(text) ~= "string" then return false end
  local decoded, data = pcall(json.decode, text)
  if not decoded or type(data) ~= "table" or type(data.access_token) ~= "string" then return false end
  local tokens = {
    access_token = data.access_token, refresh_token = type(data.refresh_token) == "string" and data.refresh_token or nil,
    expires_at = tonumber(data.expires_at), scope = data.scope, token_type = data.token_type or "Bearer",
  }
  remember(self, tokens.access_token)
  remember(self, tokens.refresh_token)
  self.tokens:set(tokens)
  return true
end

--- True while the session holds tokens (they may need a refresh).
function Session:signed_in() return self.tokens:get() ~= nil end

--- Forget the tokens and remove them from the store.
function Session:sign_out()
  if self.refresh then self.http:cancel(self.refresh); self.refresh = nil end
  forget(self, "signed out", "signed_out")
  event(self, "oauth_signed_out")
end

-- Read a token-endpoint reply: data, or nil, why, code. An OAuth error in the body (some
-- providers answer 200 with one) wins over the status.
local function read_reply(self, handle)
  local data = handle.data
  if type(data) ~= "table" and handle.body and handle.body ~= "" and handle.body:find("=", 1, true) then
    data = OAuth.parse_query(handle.body)        -- a provider that answers form-encoded
  end
  if type(data) == "table" and type(data.error) == "string" then
    local code = data.error:match("^[%w_%-%.]+$") and data.error or "provider_error"
    local why = "the provider said " .. data.error
    if type(data.error_description) == "string" then why = why .. ": " .. data.error_description end
    return nil, self:redact(why), code
  end
  if not handle.ok then return nil, self:redact(tostring(handle.error)), handle.code or "network" end
  if type(data) ~= "table" then return nil, "the provider's reply is not JSON or a form", "bad_reply" end
  return data
end

local function post(self, url, fields)
  return self.http:request({
    method = "POST", url = url, body = OAuth.form(fields), json = true, timeout = OAuth.REQUEST_TIMEOUT,
    headers = { ["Content-Type"] = "application/x-www-form-urlencoded", Accept = "application/json" },
  })
end

local function client_fields(self, fields)
  fields[#fields + 1] = { "client_id", self.provider.client_id }
  fields[#fields + 1] = { "client_secret", self.provider.client_secret }
  return fields
end

-- -- refresh -------------------------------------------------------------------------

local function collect_refresh(self, now)
  local handle = self.refresh
  if not handle or not handle.done then return end
  self.refresh = nil
  local previous = self.tokens:get()
  local data, why, code = read_reply(self, handle)
  local tokens = data and tokens_from(self, data, now, previous)
  if tokens then
    self.tokens:set(tokens)
    self.problem, self.problem_code, self.retry_at = nil, nil, nil
    save(self, tokens)
    event(self, "oauth_refreshed", { expires_at = tokens.expires_at })
    return
  end
  if data then why, code = "the provider's refresh reply has no access_token", "bad_reply" end
  local refused = code ~= "network" and code ~= "timeout" and not tostring(code):match("^http_5")
  if refused then
    forget(self, "sign in again (the refresh was refused: " .. why .. ")", "sign_in_again")
    event(self, "oauth_refresh_failed", { code = code, final = true })
  else
    self.retry_at, self.offline_why = now + self.retry, why
    event(self, "oauth_refresh_failed", { code = code, final = false })
  end
end

--- A valid access token, or nil, why and a code ("signed_out", "refreshing", "offline",
--- "sign_in_again"). Call it whenever a request needs the token (each frame is fine): it
--- collects a refresh in flight and starts one `margin` seconds before the token expires.
function Session:token()
  local now = self.clock()
  collect_refresh(self, now)
  local tokens = self.tokens:get()
  if not tokens then
    return nil, self.problem or "not signed in", self.problem_code or "signed_out"
  end
  if tokens.expires_at == nil or now < tokens.expires_at - self.margin then return tokens.access_token end
  if not tokens.refresh_token then
    if now < tokens.expires_at then return tokens.access_token end
    forget(self, "sign in again (the sign-in expired and cannot be refreshed)", "sign_in_again")
    return nil, self.problem, self.problem_code
  end
  if not self.refresh and now >= (self.retry_at or 0) then
    self.refresh = post(self, self.provider.token_url, client_fields(self, {
      { "grant_type", "refresh_token" }, { "refresh_token", tokens.refresh_token } }))
  end
  if now < tokens.expires_at then return tokens.access_token end
  if self.refresh then return nil, "refreshing the sign-in", "refreshing" end
  return nil, "could not refresh the sign-in: " .. tostring(self.offline_why), "offline"
end

-- -- flows ---------------------------------------------------------------------------

local function finish(flow, result)
  if flow.done then return flow.result end
  flow.done, flow.result, flow.status = true, result, "done"
  if flow.request then flow.session.http:cancel(flow.request); flow.request = nil end
  if flow.listener then flow.listener:close(); flow.listener = nil end
  local session = flow.session
  if result.ok then
    event(session, "oauth_signed_in", { flow = flow.kind, expires_at = result.expires_at, saved = result.saved })
  else
    event(session, "oauth_failed", { flow = flow.kind, code = result.code })
  end
  return result
end

local function fail(flow, code, why)
  return finish(flow, { ok = false, code = code, error = flow.session:redact(why) })
end

local function succeed(flow, tokens)
  local session = flow.session
  session.tokens:set(tokens)
  session.problem, session.problem_code, session.retry_at = nil, nil, nil
  local saved, warning = save(session, tokens)
  return finish(flow, { ok = true, scope = tokens.scope, token_type = tokens.token_type,
    expires_at = tokens.expires_at, saved = saved, warning = warning })
end

local function new_flow(self, kind)
  local flow = setmetatable({ session = self, kind = kind, done = false, status = "starting",
    secret = vault({}) }, Flow)
  event(self, "oauth_started", { flow = kind })
  return flow
end

--- Start the browser sign-in (Authorization Code with PKCE through a loopback redirect).
--- opts = { timeout (seconds to wait for the browser; default `OAuth.SIGN_IN_TIMEOUT`) }.
--- Returns a flow at once: `flow.url` is the page opened in the browser (show it if
--- `flow.browser` is false), `flow:poll()` finishes it.
function Session:sign_in(opts)
  opts = opts or {}
  local flow = new_flow(self, "code")
  local provider = self.provider
  if not provider.authorize_url then
    fail(flow, "no_authorize_url", "this provider has no authorize_url: use sign_in_device")
    return flow
  end
  if not self.crypto then
    fail(flow, "no_crypto", "no SHA-256: love.data is not loaded; pass crypto to OAuth.new")
    return flow
  end
  local listener, why = self.listen(provider.redirect_port or 0)
  if not listener then
    fail(flow, "no_listener", tostring(why))
    return flow
  end
  flow.listener = listener
  local verifier, challenge = OAuth.pkce(self.crypto)
  local state = OAuth.base64url(self.crypto.random(16), self.crypto)
  local redirect_uri = "http://127.0.0.1:" .. tostring(listener.port) .. OAuth.CALLBACK_PATH
  remember(self, verifier)
  flow.secret:set({ verifier = verifier, state = state, redirect_uri = redirect_uri })
  local base = provider.authorize_url
  flow.url = base .. (base:find("?", 1, true) and "&" or "?") .. OAuth.form({
    { "response_type", "code" }, { "client_id", provider.client_id }, { "redirect_uri", redirect_uri },
    { "scope", provider.scopes and #provider.scopes > 0 and table.concat(provider.scopes, " ") or nil },
    { "state", state }, { "code_challenge", challenge }, { "code_challenge_method", "S256" },
  })
  flow.deadline = self.clock() + (opts.timeout or OAuth.SIGN_IN_TIMEOUT)
  flow.status = "waiting"
  flow.browser = false
  if self.open_url then
    local ok, opened = pcall(self.open_url, flow.url)
    flow.browser = ok and opened ~= false
  end
  return flow
end

-- One request to the loopback listener while the code flow waits.
local function on_callback(flow, request)
  local listener, secret = flow.listener, flow.secret:get()
  if flow.status ~= "waiting" or request.path ~= OAuth.CALLBACK_PATH then
    listener:respond(request, 404, "Not found.\n")
    return
  end
  local query = OAuth.parse_query(request.query)
  remember(flow.session, query.code)
  if query.state ~= secret.state then
    listener:respond(request, 400, PAGE_FAILED)
    return fail(flow, "state_mismatch", "the browser's answer is not for this sign-in (state did not match)")
  end
  if query.error then
    listener:respond(request, 400, PAGE_FAILED)
    local code = tostring(query.error):match("^[%w_%-%.]+$") or "provider_error"
    local why = "the provider said " .. tostring(query.error)
    if query.error_description then why = why .. ": " .. query.error_description end
    return fail(flow, code, why)
  end
  if not query.code or query.code == "" then
    listener:respond(request, 400, PAGE_FAILED)
    return fail(flow, "bad_callback", "the browser's answer has no code")
  end
  listener:respond(request, 200, PAGE_OK)
  flow.status = "exchanging"
  local session = flow.session
  flow.request = post(session, session.provider.token_url, client_fields(session, {
    { "grant_type", "authorization_code" }, { "code", query.code }, { "redirect_uri", secret.redirect_uri },
    { "code_verifier", secret.verifier } }))
end

-- The device flow's reply to the device-code request.
local function on_device_code(flow, handle, now)
  local data, why, code = read_reply(flow.session, handle)
  if not data then return fail(flow, code, why) end
  local uri = data.verification_uri or data.verification_url      -- Google says _url
  if type(data.device_code) ~= "string" or type(data.user_code) ~= "string" or type(uri) ~= "string" then
    return fail(flow, "bad_reply", "the device-code reply lacks device_code, user_code or verification_uri")
  end
  remember(flow.session, data.device_code)
  flow.secret:get().device_code = data.device_code
  local interval = math.max(1, tonumber(data.interval) or 5)
  local expires_in = tonumber(data.expires_in) or 900
  flow.device = { user_code = data.user_code, verification_uri = uri,
    verification_uri_complete = type(data.verification_uri_complete) == "string" and data.verification_uri_complete or nil,
    interval = interval, expires_in = expires_in }
  flow.deadline = now + expires_in
  flow.next_poll = now + interval
  flow.status = "waiting"
end

--- Start the device sign-in (RFC 8628). Returns a flow at once; once the provider has
--- answered, `flow.device` = { user_code, verification_uri, verification_uri_complete,
--- interval, expires_in } is for the program to show ("go to <uri> and enter <code>"), and
--- `flow:poll()` finishes when the person has approved, refused, or the code expired.
function Session:sign_in_device()
  local flow = new_flow(self, "device")
  local provider = self.provider
  if not provider.device_url then
    fail(flow, "no_device_url", "this provider has no device_url: use sign_in")
    return flow
  end
  flow.status = "requesting"
  flow.request = post(self, provider.device_url, client_fields(self, {
    { "scope", provider.scopes and #provider.scopes > 0 and table.concat(provider.scopes, " ") or nil } }))
  return flow
end

local function poll_device(flow, now)
  local session = flow.session
  local handle = flow.request
  if flow.status == "requesting" then
    if handle.done then flow.request = nil; on_device_code(flow, handle, now) end
    return
  end
  if handle and handle.done then
    flow.request = nil
    local data, why, code = read_reply(session, handle)
    if data then
      local tokens = tokens_from(session, data, now)
      if tokens then return succeed(flow, tokens) end
      return fail(flow, "bad_reply", "the token reply has no access_token")
    end
    if code == "slow_down" then
      flow.device.interval = flow.device.interval + 5
    elseif code ~= "authorization_pending" and code ~= "network" and code ~= "timeout" then
      return fail(flow, code, why)
    end
    flow.next_poll = now + flow.device.interval
  end
  if now >= flow.deadline then
    return fail(flow, "expired_token", "the device code expired before it was approved")
  end
  if not flow.request and now >= flow.next_poll then
    flow.request = post(session, session.provider.token_url, client_fields(session, {
      { "grant_type", "urn:ietf:params:oauth:grant-type:device_code" },
      { "device_code", flow.secret:get().device_code } }))
  end
end

--- Advance the flow; call after `http:update()`. Returns nil while it runs, then the result
--- ({ ok = true, scope, token_type, expires_at, saved, warning } or { ok = false, error,
--- code }), the same table on every later call. `flow.status` is "requesting", "waiting",
--- "exchanging" or "done".
function Flow:poll()
  if self.done then return self.result end
  local now = self.session.clock()
  if self.kind == "device" then
    poll_device(self, now)
    return self.result
  end
  if self.listener then
    for _, request in ipairs(self.listener:poll()) do
      if self.done then break end
      on_callback(self, request)
    end
    if self.done then return self.result end
  end
  if self.status == "exchanging" and self.request.done then
    local handle = self.request
    self.request = nil
    local data, why, code = read_reply(self.session, handle)
    if not data then return fail(self, code, why) end
    local tokens = tokens_from(self.session, data, now)
    if not tokens then return fail(self, "bad_reply", "the token reply has no access_token") end
    return succeed(self, tokens)
  end
  if self.status == "waiting" and now >= self.deadline then
    return fail(self, "timeout", "no answer from the browser in time")
  end
  return nil
end

--- Stop the flow (the listener closes, a request in flight is cancelled). Its result
--- becomes { ok = false, code = "cancelled" }. Returns false when it had already finished.
function Flow:cancel()
  if self.done then return false end
  fail(self, "cancelled", "cancelled")
  return true
end

return OAuth
