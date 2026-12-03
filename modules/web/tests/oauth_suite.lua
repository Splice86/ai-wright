-- OAuth sign-in against fakes (no thread, no network): PKCE (RFC 7636 appendix B), the browser
-- flow with a faked browser hitting a faked listener, state mismatch, access_denied, a failed
-- exchange, timeout and cancel, the device flow (authorization_pending, slow_down,
-- expired_token), refresh before expiry, refresh refused and offline, the store, and that no
-- secret reaches an event, a result or an error. One case runs the real loopback listener
-- with a LuaSocket client on this machine.
local Http = require("modules.web.http")
local Transport = require("modules.web.transport")
local OAuth = require("modules.web.oauth")
local json = require("modules.core.json")

local PROVIDER = {
  name = "example", authorize_url = "https://auth.example.com/authorize",
  token_url = "https://auth.example.com/token", device_url = "https://auth.example.com/device",
  client_id = "program-123", scopes = { "read", "write" },
}

local ACCESS, REFRESH, CODE = "at-SECRET-1111", "rt-SECRET-2222", "code-SECRET-3333"

-- Deterministic crypto: love.data's SHA-256 and base64, fixed "random" bytes.
local function crypto()
  local real = assert(OAuth.love_crypto(), "love.data is available on a test worker")
  local n = 0
  return { sha256 = real.sha256, base64 = real.base64,
    random = function(count) n = n + 1; return string.rep(string.char(n), count) end }
end

local function memory_store()
  local store = { values = {}, sets = 0 }
  function store:get(name) return self.values[name:match("^secret:(.+)$") or name] end
  function store:set(name, value) self.sets = self.sets + 1; self.values[name] = value; return true, "memory" end
  function store:delete(name) self.values[name] = nil; return true end
  return store
end

local function fake_listener(port)
  local listener = { port = port or 49152, queue = {}, responses = {}, closed = false }
  function listener:poll() local q = self.queue; self.queue = {}; return q end
  function listener:respond(request, status, text)
    self.responses[#self.responses + 1] = { path = request.path, status = status, text = text }
    return true
  end
  function listener:close() self.closed = true end
  -- The browser arriving at the redirect.
  function listener:visit(query, path) self.queue[#self.queue + 1] = { method = "GET", path = path or "/callback", query = query } end
  return listener
end

local function token_reply(extra)
  local body = { access_token = ACCESS, refresh_token = REFRESH, expires_in = 3600, token_type = "bearer", scope = "read write" }
  for k, v in pairs(extra or {}) do body[k] = v end
  return { status = 200, headers = { ["content-type"] = "application/json" }, body = json.encode(body) }
end

local function error_reply(status, err, description)
  return { status = status, body = json.encode({ error = err, error_description = description }) }
end

-- A session over a fake transport, fake listener, fake clock and fake browser.
local function setup(script, opts)
  opts = opts or {}
  local env = { now = 1000, events = {}, opened = {} }
  env.fake = Transport.fake(script)
  env.http = Http.new({ transport = env.fake })
  env.listener = fake_listener(opts.port)
  env.store = opts.store or memory_store()
  env.session = assert(OAuth.new({
    provider = opts.provider or PROVIDER, http = env.http, store = env.store, crypto = crypto(),
    clock = function() return env.now end,
    listen = function(port) env.listen_port = port; return env.listener end,
    open_url = function(url) env.opened[#env.opened + 1] = url; return true end,
    on_event = function(name, fields) env.events[#env.events + 1] = { name = name, fields = fields } end,
  }))
  function env.step()
    env.http:update()
    return env.flow and env.flow:poll()
  end
  function env.state()                     -- the state the browser carries back, read from the URL it opened
    return OAuth.parse_query(env.flow.url:match("%?(.*)$")).state
  end
  return env
end

-- Everything a program could log or show, as one string.
local function visible(env, ...)
  local parts = {}
  for _, e in ipairs(env.events) do parts[#parts + 1] = e.name .. " " .. json.encode(e.fields) end
  for _, v in ipairs({ ... }) do
    parts[#parts + 1] = type(v) == "table" and json.encode(v) or tostring(v)
  end
  parts[#parts + 1] = tostring(env.session.tokens)
  return table.concat(parts, "\n")
end

local function no_secrets(t, text, label)
  for _, secret in ipairs({ ACCESS, REFRESH, CODE, "SECRET" }) do
    t.ok(not text:find(secret, 1, true), (label or "") .. ": " .. secret .. " leaked")
  end
end

return function(t)
  t.test("PKCE: RFC 7636 appendix B, and a fresh pair is 43 characters", function()
    local c = assert(OAuth.love_crypto())
    t.eq(OAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", c), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    local verifier = OAuth.base64url(string.char(116, 24, 223, 180, 151, 153, 224, 37, 79, 250, 96, 125, 216, 173,
      187, 186, 22, 212, 37, 77, 105, 214, 191, 240, 91, 88, 5, 88, 83, 132, 141, 121), c)
    t.eq(verifier, "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
    local v, ch = OAuth.pkce(c)
    t.eq(#v, 43); t.ok(v:match("^[%w%-_]+$"), v); t.eq(ch, OAuth.challenge(v, c))
    local v2 = OAuth.pkce(c)
    t.ok(v ~= v2, "two verifiers differ")
  end)

  t.test("form and query: escaping both ways", function()
    t.eq(OAuth.form({ { "a", "x y" }, { "skip", nil }, { "b", "1&2=3/+" } }), "a=x%20y&b=1%262%3D3%2F%2B")
    local q = OAuth.parse_query("a=x%20y&b=1%262%3D3&c=p+q&a=second&flag")
    t.eq(q.a, "x y"); t.eq(q.b, "1&2=3"); t.eq(q.c, "p q"); t.eq(q.flag, "")
  end)

  t.test("a provider is checked as data", function()
    t.eq(OAuth.check_provider(PROVIDER), nil)
    local function with(changes)
      local p = {}
      for k, v in pairs(PROVIDER) do p[k] = v end
      for k, v in pairs(changes) do if v == false then p[k] = nil else p[k] = v end end
      return p
    end
    t.ok(OAuth.check_provider(with({ client_id = false })):find("client_id"))
    t.ok(OAuth.check_provider(with({ token_url = "http://auth.example.com/token" })):find("not https"))
    t.eq(OAuth.check_provider(with({ token_url = "http://10.0.0.2/token" }), true), nil, "allow_http")
    t.ok(OAuth.check_provider(with({ authorize_url = false, device_url = false })):find("authorize_url"))
    t.ok(OAuth.check_provider(with({ scopes = { "a b" } })):find("scope"))
    t.ok(OAuth.check_provider(with({ redirect_port = 70000 })):find("redirect_port"))
    local session, why = OAuth.new({ provider = with({ name = "bad name" }), http = Http.new({ transport = Transport.fake() }) })
    t.eq(session, nil); t.ok(why:find("name"))
  end)

  t.test("the browser flow: PKCE, state, loopback answer, code exchange, tokens saved", function()
    local env = setup({ token_reply() }, { provider = (function()
      local p = {}
      for k, v in pairs(PROVIDER) do p[k] = v end
      p.redirect_port = 8765
      return p
    end)() })
    env.flow = env.session:sign_in()
    t.eq(env.listen_port, 8765)
    t.eq(env.flow.status, "waiting"); t.eq(env.flow.browser, true)
    t.eq(env.opened[1], env.flow.url)
    local q = OAuth.parse_query(env.flow.url:match("%?(.*)$"))
    t.ok(env.flow.url:find("^https://auth%.example%.com/authorize%?"))
    t.eq(q.response_type, "code"); t.eq(q.client_id, "program-123"); t.eq(q.scope, "read write")
    t.eq(q.redirect_uri, "http://127.0.0.1:49152/callback"); t.eq(q.code_challenge_method, "S256")
    t.ok(q.state and #q.state >= 16); t.eq(#q.code_challenge, 43)
    t.eq(env.step(), nil, "nothing until the browser comes back")

    env.listener:visit("favicon", "/favicon.ico")
    env.listener:visit("code=" .. CODE .. "&state=" .. q.state)
    t.eq(env.step(), nil, "the exchange is in flight")
    t.eq(env.flow.status, "exchanging")
    t.eq(env.listener.responses[1].status, 404)
    t.eq(env.listener.responses[2].status, 200)
    t.ok(env.listener.responses[2].text:find("You can close this window", 1, true))

    local sent = env.fake.requests[1]
    t.eq(sent.method, "POST"); t.eq(sent.url, PROVIDER.token_url)
    t.eq(sent.headers["Content-Type"], "application/x-www-form-urlencoded"); t.eq(sent.headers.Accept, "application/json")
    local body = OAuth.parse_query(sent.body)
    t.eq(body.grant_type, "authorization_code"); t.eq(body.code, CODE); t.eq(body.client_id, "program-123")
    t.eq(body.redirect_uri, q.redirect_uri); t.eq(body.client_secret, nil)
    t.eq(OAuth.challenge(body.code_verifier, crypto()), q.code_challenge, "the verifier matches the challenge")

    local result = env.step()
    t.eq(result.ok, true); t.eq(result.saved, true); t.eq(result.scope, "read write")
    t.eq(result.expires_at, 1000 + 3600); t.eq(result.token_type, "bearer")
    t.eq(result.access_token, nil, "the result holds no token")
    t.eq(env.flow:poll(), result, "the same table later")
    t.eq(env.listener.closed, true)
    t.eq(env.session:token(), ACCESS); t.eq(env.session:signed_in(), true)
    local saved = json.decode(env.store.values["oauth/example"])
    t.eq(saved.access_token, ACCESS); t.eq(saved.refresh_token, REFRESH); t.eq(saved.expires_at, 4600)
    local shown = {}
    for k, v in pairs(env.flow) do if k ~= "session" then shown[k] = v end end
    no_secrets(t, visible(env, result, shown), "events, result and the flow")
    t.eq(json.encode(env.session.tokens), "[]", "a snapshot of the session sees no token")
  end)

  t.test("saved tokens are loaded by a new session; sign_out removes them", function()
    local store = memory_store()
    store.values["oauth/example"] = json.encode({ access_token = ACCESS, refresh_token = REFRESH, expires_at = 5000,
      scope = "read", token_type = "Bearer" })
    local env = setup({}, { store = store })
    t.eq(env.session:token(), ACCESS)
    env.session:sign_out()
    t.eq(store.values["oauth/example"], nil)
    local token, why, code = env.session:token()
    t.eq(token, nil); t.eq(code, "signed_out"); t.ok(why)
  end)

  t.test("a state that does not match is refused", function()
    local env = setup({ token_reply() })
    env.flow = env.session:sign_in()
    env.listener:visit("code=" .. CODE .. "&state=forged")
    local result = env.step()
    t.eq(result.ok, false); t.eq(result.code, "state_mismatch")
    t.eq(#env.fake.requests, 0, "no exchange"); t.eq(env.listener.responses[1].status, 400)
    t.eq(env.listener.closed, true); t.eq(env.session:signed_in(), false)
    no_secrets(t, visible(env, result), "state mismatch")
  end)

  t.test("error=access_denied ends the flow with that code", function()
    local env = setup({})
    env.flow = env.session:sign_in()
    env.listener:visit("error=access_denied&error_description=The+user+said+no&state=" .. env.state())
    local result = env.step()
    t.eq(result.ok, false); t.eq(result.code, "access_denied")
    t.ok(result.error:find("The user said no", 1, true), result.error)
    t.ok(env.listener.responses[1].text:find("You can close this window", 1, true))
  end)

  t.test("a failed exchange: provider error, http error, no access_token; nothing secret", function()
    local env = setup({ error_reply(400, "invalid_grant", "code " .. CODE .. " was already used") })
    env.flow = env.session:sign_in()
    env.listener:visit("code=" .. CODE .. "&state=" .. env.state())
    env.step()
    local result = env.step()
    t.eq(result.ok, false); t.eq(result.code, "invalid_grant")
    t.ok(result.error:find("[redacted]", 1, true), "the echoed code is redacted: " .. result.error)
    no_secrets(t, visible(env, result), "failed exchange")

    local down = setup({ { status = 0, error = "connection refused" } })
    down.flow = down.session:sign_in()
    down.listener:visit("code=" .. CODE .. "&state=" .. down.state())
    down.step()
    t.eq(down.step().code, "network")

    local empty = setup({ { status = 200, body = "{}" } })
    empty.flow = empty.session:sign_in()
    empty.listener:visit("code=" .. CODE .. "&state=" .. empty.state())
    empty.step()
    t.eq(empty.step().code, "bad_reply")
  end)

  t.test("a provider that answers 200 with an error, or form-encoded, is read", function()
    local env = setup({ { status = 200, body = json.encode({ error = "bad_verification_code" }) } })
    env.flow = env.session:sign_in()
    env.listener:visit("code=" .. CODE .. "&state=" .. env.state())
    env.step()
    t.eq(env.step().code, "bad_verification_code")

    local form = setup({ { status = 200, body = "access_token=" .. ACCESS .. "&scope=read&token_type=bearer" } })
    form.flow = form.session:sign_in()
    form.listener:visit("code=" .. CODE .. "&state=" .. form.state())
    form.step()
    local result = form.step()
    t.eq(result.ok, true); t.eq(result.expires_at, nil)
    t.eq(form.session:token(), ACCESS, "a token with no expiry stays valid")
  end)

  t.test("the browser flow times out, and can be cancelled", function()
    local env = setup({})
    env.flow = env.session:sign_in({ timeout = 60 })
    env.now = 1059
    t.eq(env.step(), nil)
    env.now = 1060
    local result = env.step()
    t.eq(result.code, "timeout"); t.eq(env.listener.closed, true)

    local other = setup({ token_reply() })
    other.flow = other.session:sign_in()
    other.listener:visit("code=" .. CODE .. "&state=" .. other.state())
    other.step()
    t.eq(other.flow:cancel(), true)
    t.eq(other.flow:poll().code, "cancelled")
    t.eq(other.flow:cancel(), false)
    other.http:update()
    t.eq(other.session:signed_in(), false, "a cancelled exchange signs nobody in")
  end)

  t.test("no listener, no browser, no crypto", function()
    local env = setup({})
    env.session.listen = function() return nil, "port in use" end
    local flow = env.session:sign_in()
    t.eq(flow:poll().code, "no_listener"); t.ok(flow:poll().error:find("port in use"))

    local quiet = setup({})
    quiet.session.open_url = nil
    quiet.flow = quiet.session:sign_in()
    t.eq(quiet.flow.browser, false, "the program shows flow.url itself")
    t.ok(quiet.flow.url)

    local bare = setup({})
    bare.session.crypto = nil
    t.eq(bare.session:sign_in():poll().code, "no_crypto")
  end)

  t.test("device flow: code shown, pending, slow_down, then tokens", function()
    local env = setup({
      { status = 200, body = json.encode({ device_code = "dev-SECRET-4444", user_code = "WDJB-MJHT",
        verification_uri = "https://auth.example.com/device", verification_uri_complete = "https://auth.example.com/device?code=WDJB-MJHT",
        expires_in = 900, interval = 5 }) },
      error_reply(400, "authorization_pending"),
      error_reply(400, "slow_down"),
      error_reply(400, "authorization_pending"),
      token_reply(),
    })
    env.flow = env.session:sign_in_device()
    t.eq(env.flow.status, "requesting")
    local first = OAuth.parse_query(env.fake.requests[1].body)
    t.eq(env.fake.requests[1].url, PROVIDER.device_url); t.eq(first.client_id, "program-123"); t.eq(first.scope, "read write")
    t.eq(env.step(), nil)
    t.eq(env.flow.status, "waiting")
    t.eq(env.flow.device.user_code, "WDJB-MJHT"); t.eq(env.flow.device.verification_uri, "https://auth.example.com/device")
    t.eq(env.flow.device.interval, 5); t.eq(env.flow.device.expires_in, 900)
    t.eq(env.flow.device.device_code, nil, "the device code is not shown")

    env.step(); t.eq(#env.fake.requests, 1, "not before the interval")
    env.now = 1005; env.step(); t.eq(#env.fake.requests, 2, "polled after the interval")
    local poll = OAuth.parse_query(env.fake.requests[2].body)
    t.eq(poll.grant_type, "urn:ietf:params:oauth:grant-type:device_code"); t.eq(poll.device_code, "dev-SECRET-4444")
    env.step()                                         -- pending: next at 1010
    env.now = 1009; env.step(); t.eq(#env.fake.requests, 2)
    env.now = 1010; env.step(); t.eq(#env.fake.requests, 3)
    env.step()                                         -- slow_down: interval 10, next at 1020
    t.eq(env.flow.device.interval, 10)
    env.now = 1019; env.step(); t.eq(#env.fake.requests, 3)
    env.now = 1020; env.step(); t.eq(#env.fake.requests, 4)
    env.step()                                         -- pending: next at 1030
    env.now = 1030; env.step()
    local result = env.step()
    t.eq(result.ok, true); t.eq(env.session:token(), ACCESS)
    no_secrets(t, visible(env, result, env.flow.device), "device flow")
  end)

  t.test("device flow: expired_token from the provider, and the local deadline", function()
    local code_reply = { status = 200, body = json.encode({ device_code = "d", user_code = "U", verification_url = "https://x.example/d",
      expires_in = 30, interval = 5 }) }
    local env = setup({ code_reply, error_reply(400, "expired_token") })
    env.flow = env.session:sign_in_device()
    env.step()
    t.eq(env.flow.device.verification_uri, "https://x.example/d", "verification_url is accepted")
    env.now = 1005; env.step()
    t.eq(env.step().code, "expired_token")

    local late = setup({ code_reply, error_reply(400, "authorization_pending") })
    late.flow = late.session:sign_in_device()
    late.step()
    late.now = 1005; late.step(); late.step()
    late.now = 1030
    local result = late.step()
    t.eq(result.code, "expired_token")

    local denied = setup({ code_reply, error_reply(400, "access_denied") })
    denied.flow = denied.session:sign_in_device()
    denied.step(); denied.now = 1005; denied.step()
    t.eq(denied.step().code, "access_denied")

    local none = setup({}, { provider = { name = "n", client_id = "c", authorize_url = "https://a.example/a", token_url = "https://a.example/t" } })
    t.eq(none.session:sign_in_device():poll().code, "no_device_url")
  end)

  t.test("refresh before expiry: the old token until the new one arrives", function()
    local store = memory_store()
    store.values["oauth/example"] = json.encode({ access_token = ACCESS, refresh_token = REFRESH, expires_at = 2000 })
    local env = setup({ token_reply({ access_token = "at-SECRET-new", refresh_token = json.null, expires_in = 3600 }) },
      { store = store })
    env.now = 1900
    t.eq(env.session:token(), ACCESS); t.eq(#env.fake.requests, 0, "not yet within the margin")
    env.now = 1950
    t.eq(env.session:token(), ACCESS, "still valid while the refresh runs")
    t.eq(#env.fake.requests, 1)
    local body = OAuth.parse_query(env.fake.requests[1].body)
    t.eq(body.grant_type, "refresh_token"); t.eq(body.refresh_token, REFRESH); t.eq(body.client_id, "program-123")
    env.session:token(); t.eq(#env.fake.requests, 1, "one refresh at a time")
    env.http:update()
    t.eq(env.session:token(), "at-SECRET-new")
    local saved = json.decode(store.values["oauth/example"])
    t.eq(saved.access_token, "at-SECRET-new"); t.eq(saved.refresh_token, REFRESH, "the refresh token is kept")
    t.eq(saved.expires_at, 1950 + 3600)
    t.eq(OAuth.token(env.session), "at-SECRET-new")
  end)

  t.test("an expired token waits for the refresh", function()
    local store = memory_store()
    store.values["oauth/example"] = json.encode({ access_token = ACCESS, refresh_token = REFRESH, expires_at = 900 })
    local env = setup({ token_reply({ access_token = "at-SECRET-new" }) }, { store = store })
    local token, why, code = env.session:token()
    t.eq(token, nil); t.eq(code, "refreshing"); t.ok(why)
    env.http:update()
    t.eq(env.session:token(), "at-SECRET-new")
  end)

  t.test("a refused refresh says sign in again and forgets the tokens", function()
    local store = memory_store()
    store.values["oauth/example"] = json.encode({ access_token = ACCESS, refresh_token = REFRESH, expires_at = 900 })
    local env = setup({ error_reply(400, "invalid_grant", "refresh token " .. REFRESH .. " revoked") }, { store = store })
    env.session:token()
    env.http:update()
    local token, why, code = env.session:token()
    t.eq(token, nil); t.eq(code, "sign_in_again"); t.ok(why:find("sign in again", 1, true), why)
    t.eq(store.values["oauth/example"], nil, "removed from the store")
    no_secrets(t, visible(env, why), "refused refresh")

    local stale = memory_store()
    stale.values["oauth/example"] = json.encode({ access_token = ACCESS, expires_at = 900 })
    local env2 = setup({}, { store = stale })
    local _, _, code2 = env2.session:token()
    t.eq(code2, "sign_in_again", "expired with no refresh token")
  end)

  t.test("a refresh that cannot reach the provider is retried later, tokens kept", function()
    local store = memory_store()
    store.values["oauth/example"] = json.encode({ access_token = ACCESS, refresh_token = REFRESH, expires_at = 900 })
    local env = setup({ { status = 0, error = "connection refused" }, { status = 503, body = "" },
      token_reply({ access_token = "at-SECRET-new" }) }, { store = store })
    env.session:token(); env.http:update()
    local token, _, code = env.session:token()
    t.eq(token, nil); t.eq(code, "offline"); t.eq(#env.fake.requests, 1)
    t.ok(store.values["oauth/example"], "kept in the store")
    env.now = 1029; env.session:token(); t.eq(#env.fake.requests, 1, "not before retry")
    env.now = 1030; env.session:token(); t.eq(#env.fake.requests, 2)
    env.http:update()
    t.eq(select(3, env.session:token()), "offline", "a 503 is retried too")
    env.now = 1060; env.session:token(); env.http:update()
    t.eq(env.session:token(), "at-SECRET-new")
  end)

  t.test("a confidential client sends its secret in the body only", function()
    local p = {}
    for k, v in pairs(PROVIDER) do p[k] = v end
    p.client_secret = "cs-SECRET-5555"
    local env = setup({ token_reply() }, { provider = p })
    env.flow = env.session:sign_in()
    t.ok(not env.flow.url:find("cs-SECRET", 1, true), "never in the browser URL")
    env.listener:visit("code=" .. CODE .. "&state=" .. env.state())
    env.step()
    t.eq(OAuth.parse_query(env.fake.requests[1].body).client_secret, "cs-SECRET-5555")
    t.eq(env.step().ok, true)
  end)

  t.test("the real loopback listener answers a browser on 127.0.0.1", function()
    local ok, socket = pcall(require, "socket")
    if not ok then return t.skip("no LuaSocket") end
    local listener = assert(OAuth.loopback(0))
    t.ok(listener.port and listener.port > 0)
    local client = assert(socket.connect("127.0.0.1", listener.port))
    client:settimeout(2)
    assert(client:send("GET /callback?code=abc&state=xyz HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"))
    local requests
    local deadline = socket.gettime() + 2
    repeat
      requests = listener:poll()
      if #requests == 0 then socket.sleep(0.005) end
    until #requests > 0 or socket.gettime() > deadline
    t.eq(#requests, 1)
    t.eq(requests[1].method, "GET"); t.eq(requests[1].path, "/callback"); t.eq(requests[1].query, "code=abc&state=xyz")
    t.eq(listener:respond(requests[1], 200, "You can close this window.\n"), true)
    local reply = client:receive("*a")
    client:close()
    t.ok(reply:find("^HTTP/1.1 200 OK"), reply)
    t.ok(reply:find("text/plain", 1, true)); t.ok(reply:find("You can close this window.", 1, true))
    listener:close()
    -- Not "a connect is refused": suites run side by side, and another may be given the freed port.
    t.eq(listener.server, nil, "closed")
    t.eq(#listener:poll(), 0)
  end)

  t.test("end to end: real listener, a browser on a socket, the exchange on a worker thread", function()
    local ok, socket = pcall(require, "socket")
    if not ok then return t.skip("no LuaSocket") end
    local Jobs = require("modules.core.jobs")
    local server = assert(socket.bind("127.0.0.1", 0))
    server:settimeout(0)
    local _, server_port = server:getsockname()
    local base = "http://127.0.0.1:" .. server_port
    local jobs = Jobs.new({ threads = 1 })
    local http = Http.new({ jobs = jobs, transport = "socket" })
    local session = assert(OAuth.new({ http = http, allow_http = true, clock = socket.gettime,
      provider = { name = "local", client_id = "program", authorize_url = base .. "/authorize", token_url = base .. "/token" } }))
    local flow = session:sign_in({ timeout = 10 })
    t.eq(flow.browser, false)
    local q = OAuth.parse_query(flow.url:match("%?(.*)$"))
    local port = tonumber(q.redirect_uri:match(":(%d+)/callback$"))
    local browser = assert(socket.connect("127.0.0.1", port))
    browser:settimeout(0)
    browser:send("GET /callback?code=" .. CODE .. "&state=" .. q.state .. " HTTP/1.1\r\nHost: x\r\n\r\n")
    local page, token_request, peer = "", nil, nil
    local deadline = socket.gettime() + 5
    local result
    while socket.gettime() < deadline and not result do
      http:update()
      result = flow:poll()
      local got, _, partial = browser:receive("*a")
      page = page .. (got or partial or "")
      if not peer then
        peer = server:accept()
        if peer then
          peer:settimeout(2)
          local length = 0
          repeat
            local line = assert(peer:receive("*l"))
            length = tonumber(line:match("^[Cc]ontent%-[Ll]ength:%s*(%d+)")) or length
          until line == ""
          token_request = OAuth.parse_query(peer:receive(length))
          local body = json.encode({ access_token = ACCESS, token_type = "Bearer", expires_in = 60 })
          peer:send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " .. #body ..
            "\r\nConnection: close\r\n\r\n" .. body)
          peer:close()
        end
      end
      socket.sleep(0.002)
    end
    browser:close(); server:close(); jobs:shutdown()
    t.ok(result and result.ok, result and result.error or "no result in time")
    t.eq(token_request.code, CODE); t.eq(OAuth.challenge(token_request.code_verifier, assert(OAuth.love_crypto())), q.code_challenge)
    t.ok(page:find("You can close this window", 1, true), page)
    t.eq(session:token(), ACCESS)
  end)
end
