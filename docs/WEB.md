# Web: HTTP and WebSocket

`modules/web` lets a program, a tool or an editor talk to web services: call an HTTP API, post a
score, stream a long reply, follow a live feed over a WebSocket (Home Assistant's websocket
API, a hub, a browser page). It is optional and separate from `modules/core`. A program that
wants it copies `modules/web` from the toolkit repository into its own `modules/`; one that
does not carries nothing. `modules/llm` is built on it, so a program with `modules/llm` copies
`modules/web` too.

It knows nothing about any service: URLs, headers and payloads are the program's business.

## The shape of it

```text
                 HTTP                                       WebSocket
program ── Http:request() ── jobs ── Transport.run      program ── ws.Client ──Channels── ws.Link (worker)
        Http:update()      (worker: socket|curl|https)        receive()               ws.Session (protocol)
        handle.done                                            send()                 ws.Frame, ws.Handshake
```

- **The frame never waits on the network.** Every request and every connection lives on a
  worker thread (`THREADING.md`). The program polls once per frame.
- **A reply enters the program as a command**, at a defined point, so a replay does not depend
  on when the network answered. The program does this, in its update.
- **Everything is testable with no network.** `Transport.fake` answers HTTP requests inline;
  the WebSocket protocol (`Session`, `Frame`, `Handshake`) is pure, and a `Link` can be stepped
  in-process.

## HTTP

```lua
local Jobs = require("modules.core.jobs")
local Http = require("modules.web.http")

local jobs = Jobs.new()
local http = Http.new({ jobs = jobs })

local states = http:get("http://192.168.1.10:8123/api/states",
  { headers = { Authorization = "Bearer " .. token }, json = true })
local saved = http:post_json("http://10.0.0.5:8000/scores", { name = "ada", score = 9 })
local live = http:request({ method = "GET", url = "http://10.0.0.5:8000/events", stream = true,
  on_chunk = function(chunk) feed:push(chunk) end })        -- pieces as the server sends them

-- every frame
http:update()                                               -- also updates jobs
if states.done then
  if states.ok then commands:dispatch("hub_states", { list = states.data })
  else show(states.error) end
end

-- on quit
jobs:shutdown()
```

`Http.new({ jobs, transport, timeout, max_bytes, on_event })`. `timeout` (seconds, default
60) is for the whole request, not each read. `max_bytes` (default 32 MiB,
`Transport.MAX_BYTES`) is the largest reply accepted; a longer one ends with `too_large`.

| Call | Returns |
|---|---|
| `http:request{ method, url, headers, body, timeout, max_bytes, stream, on_chunk, json }` | a handle, at once |
| `http:get(url, { headers, timeout, max_bytes, stream, on_chunk, json })` | a handle |
| `http:post_json(url, value, { headers, timeout, method })` | a handle; the body is `json.encode(value)`, the reply is decoded |
| `http:update()` | how many requests are still open; callbacks run here |
| `http:cancel(handle)` | true if it was still open |
| `http:busy()` | true while any request is open |

A finished handle has:

| Field | |
|---|---|
| `done` | true |
| `ok` | true for a 2xx answer |
| `status` | the HTTP status; 0 when no answer came |
| `headers` | the reply's headers, lowercase names (a repeated one joined with ", ") |
| `body` | the whole body, also when it was streamed |
| `error`, `code` | when not ok: a message, and `no_transport`, `no_jobs`, `invalid_request`, `network`, `timeout`, `too_large`, `cancelled` or `http_<status>` |
| `data`, `json_error` | with `json = true`: the decoded body, or why it would not decode |

There are no retries: what to do about a failure is the program's policy. `modules/llm` adds its
own (bounded, with a doubling delay).

**Transports.** `Transport.pick(url)` chooses, per request; `Http.new{ transport = name }`
forces one:

| Transport | For | Streaming | Needs |
|---|---|---|---|
| `socket` | `http://`: a server on the LAN | yes | nothing: LuaSocket ships with LÖVE |
| `curl` | `https://` (and `http://`) | yes | the `curl` program on the PATH |
| `https` | `https://` | no (the reply arrives whole) | LÖVE's `https` module (LÖVE 12, or installed) |
| a fake | tests | as scripted | nothing |

LÖVE 11.5 has no TLS of its own, which is why HTTPS goes through `curl` or the `https`
module. With curl, a streamed reply's last chunk ends with one extra newline (the body
itself is exact).

## WebSocket

```lua
local WS = require("modules.web.ws.client")

local ws = assert(WS.new({ jobs = jobs, url = "ws://192.168.1.10:8123/api/websocket" }))

-- every frame
jobs:update()
for _, e in ipairs(ws:receive()) do
  if e.type == "open" then
    ws:send(json.encode({ type = "auth", access_token = token }))     -- on every connection
  elseif e.type == "message" then
    commands:dispatch("hub_said", { text = e.data })
  end
end

-- on quit
ws:close()
jobs:shutdown()
```

`WS.new{ jobs, url, headers, protocols, ... }` returns the client, or nil and why (a bad URL,
`wss://`, no worker threads). `send(text)`, `send_binary(bytes)`, `ping(data)`, `receive()`,
`status()`, `close(code, reason)`.

`receive()` returns plain tables, in order:

| `type` | fields | when |
|---|---|---|
| `open` | `protocol` | the upgrade was accepted |
| `message` | `data`, `binary` | a whole message (fragments are joined) |
| `pong` | `data` | the answer to `ping` |
| `refused` | `status`, `reason` | the server answered the upgrade with an HTTP error. A 4xx (but 408, 429) is final: it stops |
| `offline` | `reason`, `code`, `clean`, `retry_in` | the connection ended or could not be made; it retries |
| `dropped` | `reason` | a send the link could not take (queue full, too large) |
| `overflow` | `dropped` | messages were dropped because the program did not call `receive` |
| `closed` | `reason` | the client is finished |

`status()` is `"connecting"`, `"open"`, `"offline"`, `"refused"` or `"closed"`.

What it does:

- **RFC 6455**, version 13: the upgrade with a random `Sec-WebSocket-Key` and a checked
  `Sec-WebSocket-Accept`; text and binary messages; every client frame masked; 7, 16 and
  64-bit lengths; fragmented messages joined; pings answered; the close handshake both ways.
- **Bounded**: a message larger than `max_message` (16 MiB) closes the connection with 1009
  before it is buffered; a protocol error closes it with 1002; at most `inbox_limit` (1024)
  messages wait for the program.
- **Keep-alive**: an idle connection is pinged every `ping_interval` seconds (30; 0 turns it
  off); a server that does not answer within another interval is dropped and reconnected.
- **Reconnect** with backoff from `reconnect_min` (1 s) doubling to `reconnect_max` (30 s);
  `reconnect = false` stops at the first drop.
- **Sends while not open are queued**, up to `queue_limit` (256), and go out when the next
  connection opens. A protocol that must say something first on each connection (an auth
  message) should send it on each `open` event instead.

Not supported: `wss://`, extensions (permessage-deflate is never
offered), UTF-8 validation of text messages, sending fragmented messages, a WebSocket server.

### Without a network

```lua
local Link = require("modules.web.ws.link")
local client = WS.new({ link = Link.new({ url = "ws://127.0.0.1:9000/", connect = fake_connect }),
  clock = function() return now end })                    -- in-process: stepped by receive()
```

`connect(host, port)` returns `{ send(bytes), receive() -> bytes | "" | nil, why, close() }`.
`Session` alone is the protocol with bytes and time in, bytes and events out;
`modules/web/tests/ws_session_suite.lua` drives it with a server written from `Frame` and
`Handshake.response`, and `ws_link_suite.lua` runs a real echo server on a local socket.

## Update check

An installed program asks "is there a newer version?" `modules.web.update` fetches a JSON release
manifest through the program's `Http` (so on a worker thread), checks it, and compares versions.
It never downloads or installs anything: what to show, and whether to open `url` in a browser,
is the program's.

```lua
local Update = require("modules.web.update")

local check = Update.check({ http = http, url = "https://example.com/myprogram/release.json",
  current = "1.2.0", channel = "beta", timeout = 10 })

-- every frame
http:update()
local result = check:poll()                                 -- nil until the reply is in
if result and result.ok and result.available then
  commands:dispatch("update_known", { version = result.version, url = result.url })
end
```

`Update.check{ http, url, current, channel, timeout, allow_http }` returns a handle at once;
`handle:poll()` returns nil until the reply has arrived, then the same result table each time;
`handle:cancel()` stops it.

| Result | |
|---|---|
| `ok = true` | `available` (the offered version is newer than `current`), `required` (`current` is below `min_supported`: this version must update), `version`, `url`, `notes`, `published`, `current`, `channel` |
| `ok = false` | `error` (why) and `code`: `insecure_url`, `bad_url`, `bad_json`, `bad_manifest`, `cancelled`, or the request's own (`network`, `timeout`, `http_404`, ...) |

**The manifest** is one JSON file the release process publishes beside the downloads:

```json
{
  "latest": { "version": "1.3.0", "url": "https://example.com/myprogram/1.3.0",
              "notes": "Faster saves.", "published": "2026-11-30" },
  "channels": { "beta": { "version": "1.4.0-beta.1", "url": "https://example.com/myprogram/beta" } },
  "min_supported": "1.1.0"
}
```

- `latest` is required; in it and in each channel entry, `version` and `url` are required,
  `notes` and `published` (any date text) are optional strings.
- `channels` is optional. With `channel = "beta"` the newer of `latest` and `channels.beta` is
  offered, so a beta user still sees a release that overtook the beta. A channel the manifest
  does not name falls back to `latest`.
- `min_supported` is optional: a program older than it gets `required = true`.
- Every URL, the manifest's own included, must be `https://`; `http://` is refused
  (`insecure_url`) unless `allow_http = true` (a server on the LAN). A manifest larger than
  `Update.MAX_BYTES` (1 MiB) is refused.

**Versions** are semver-ish: `major[.minor[.patch]][-pre.release][+build]`, an optional leading
`v`. Missing parts are 0, parts compare as numbers (1.10.0 > 1.9.0), a pre-release sorts before
its release (1.2.0-beta.2 < 1.2.0-beta.10 < 1.2.0), build metadata is ignored.
`Update.compare(a, b)` returns -1, 0 or 1 (nil and why for a bad version); `Update.parse(v)`
and `Update.evaluate(manifest, opts)` are pure too.

## OAuth sign-in

A program signs a person in to a web service (GitHub, Google, Microsoft, a self-hosted Keycloak or
Gitea) and then calls its API with the access token. `modules.web.oauth` does OAuth 2 for any
provider described by data: there is no provider-specific code. Every request goes through the
program's `Http` (so on a worker thread, and HTTPS through curl or LÖVE's `https` module: there is
no TLS here), and every step is start, poll, collect.

```lua
local OAuth = require("modules.web.oauth")
local Secrets = require("modules.secrets")

local store = assert(Secrets.Store.new({ dir = Persist.save_path("secrets") }))
local github = assert(OAuth.new({
  provider = settings.github_oauth,             -- data: see "Providers" below
  http = http, store = store,                   -- tokens kept as "secret:oauth/github"
  open_url = backend.open_url,                  -- or love.system.openURL
}))

local flow = github:sign_in()                   -- the browser opens; or github:sign_in_device()

-- every frame
http:update()
local result = flow and flow:poll()             -- nil until finished
if result then
  flow = nil
  if result.ok then commands:dispatch("signed_in") else show(result.error) end
end

-- whenever a request needs it
local token, why, code = github:token()        -- refreshed before it expires
if token then
  http:get("https://api.github.com/user", { headers = { Authorization = "Bearer " .. token }, json = true })
elseif code == "sign_in_again" then show(why) end
```

**The browser flow** (`session:sign_in{ timeout }`): Authorization Code with PKCE (S256)
through a loopback redirect (RFC 8252). It starts a one-shot listener on `127.0.0.1` (any free
port, or `redirect_port`), opens `flow.url` with `open_url`, and `flow:poll()` reads the
listener without waiting (LuaSocket, timeout 0). The browser's answer must carry the `state`
that was sent, or the flow ends with `state_mismatch`; the code is exchanged at `token_url`
with the `code_verifier`. The browser gets a plain-text page: "Sign-in received. You can close
this window and return to the program." The redirect URI is `http://127.0.0.1:<port>/callback`;
register `http://127.0.0.1/callback` (with the port, if the provider needs a fixed one and
you set `redirect_port`). Without `open_url`, or when it fails, `flow.browser` is false: show
`flow.url` for the person to open. It times out after `timeout` seconds (300).

**The device flow** (`session:sign_in_device()`), for a kiosk or a panel with no browser
(RFC 8628). Once the provider has answered, `flow.device` is `{ user_code, verification_uri,
verification_uri_complete, interval, expires_in }`: show "go to `verification_uri` and enter
`user_code`" (or a QR code of `verification_uri_complete`). `poll` then asks the provider no
more often than `interval`, adds 5 seconds on `slow_down`, keeps going on
`authorization_pending` (and on a network error), and ends on approval, `access_denied`, or
`expired_token` (from the provider, or when `expires_in` has passed).

**A flow** has `poll()` (nil while it runs, then the same result table every time), `cancel()`,
`status` (`"requesting"`, `"waiting"`, `"exchanging"`, `"done"`), `url` (browser flow) and
`device` (device flow).

| Result | |
|---|---|
| `ok = true` | `scope`, `token_type`, `expires_at` (nil: it does not expire), `saved` (false without a store, or when the store refused: `warning` says why) |
| `ok = false` | `error` and `code`: `cancelled`, `timeout`, `state_mismatch`, `bad_callback`, `no_listener`, `no_crypto`, `no_authorize_url`, `no_device_url`, `bad_reply`, `expired_token`, the provider's own error (`access_denied`, `invalid_grant`, ...), or the request's (`network`, `http_500`, ...) |

A result never holds a token.

**Tokens.** `session:token()` (also `OAuth.token(session)`) returns the access token, or nil,
why and a code:

| Code | |
|---|---|
| `signed_out` | there are no tokens |
| `refreshing` | the token has expired and a refresh is in flight: ask again next frame |
| `offline` | the refresh could not reach the provider (network, timeout, 5xx); it is tried again after `retry` seconds (30), and the tokens are kept |
| `sign_in_again` | the provider refused the refresh (`invalid_grant`, a 4xx), or the token expired with no refresh token: the tokens are forgotten and removed from the store |

Within `margin` seconds (60) of expiry `token()` starts the refresh and keeps returning the
still-valid token until the new one arrives. A refresh reply without a `refresh_token` keeps
the old one. `signed_in()`, `sign_out()` (forgets and removes them) and `load()` (`new` calls
it) complete the session.

`OAuth.new{ provider, http, store, key, open_url, clock, crypto, listen, margin, retry,
allow_http, on_event }` returns the session, or nil and why for a provider that cannot be
used. `store` is anything with `get`, `set` and `delete` (a `modules.secrets` Store; `web` does
not require `secrets`); the tokens are one line of JSON under `key` (default
`oauth/<provider.name>`). `clock` is seconds (default `os.time`). `crypto` is `{ sha256, base64,
random }`; the default, `OAuth.love_crypto()`, uses `love.data` and `/dev/urandom`. `listen(port)`
is the listener (default `OAuth.loopback`). `on_event(name, fields)` gets `oauth_started`,
`oauth_signed_in`, `oauth_failed`, `oauth_refreshed`, `oauth_refresh_failed` and
`oauth_signed_out` with the provider name, the flow and a code: never a token.

### Providers

A provider is data, kept in the program's settings or a content file:

| Field | |
|---|---|
| `name` | letters, digits, `_`, `-`, `.`: the store key and the events |
| `authorize_url` | for `sign_in` |
| `token_url` | required |
| `device_url` | for `sign_in_device` |
| `client_id` | required |
| `client_secret` | discouraged: a desktop program cannot keep it secret. Use a public client (PKCE); some providers (GitHub, Google's desktop clients) still require one. Sent in the token request's body, never in a URL |
| `scopes` | a list of words |
| `redirect_port` | a fixed loopback port, for a provider that needs one registered |

Every URL must be `https://` unless `allow_http = true` (a server on your own network).
Some examples (check each provider's documentation for the scopes you need):

```lua
-- GitHub (an OAuth App or GitHub App with device flow enabled)
{ name = "github", client_id = "Iv1.0123456789abcdef", scopes = { "read:user" },
  authorize_url = "https://github.com/login/oauth/authorize",
  token_url = "https://github.com/login/oauth/access_token",
  device_url = "https://github.com/login/device/code" }

-- Google (client type "Desktop"; "TVs and Limited Input devices" for device flow)
{ name = "google", client_id = "1234-abc.apps.googleusercontent.com", client_secret = "GOCSPX-...",
  scopes = { "openid", "email" },
  authorize_url = "https://accounts.google.com/o/oauth2/v2/auth",
  token_url = "https://oauth2.googleapis.com/token",
  device_url = "https://oauth2.googleapis.com/device/code" }

-- Microsoft Entra ID (register http://127.0.0.1/callback as a "Mobile and desktop
-- applications" redirect; "common" or your tenant id)
{ name = "microsoft", client_id = "00000000-0000-0000-0000-000000000000",
  scopes = { "offline_access", "User.Read" },
  authorize_url = "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
  token_url = "https://login.microsoftonline.com/common/oauth2/v2.0/token",
  device_url = "https://login.microsoftonline.com/common/oauth2/v2.0/devicecode" }

-- A self-hosted Keycloak realm
{ name = "keycloak", client_id = "panel", scopes = { "openid", "offline_access" },
  authorize_url = "https://sso.example.org/realms/home/protocol/openid-connect/auth",
  token_url = "https://sso.example.org/realms/home/protocol/openid-connect/token",
  device_url = "https://sso.example.org/realms/home/protocol/openid-connect/auth/device" }
```

Providers differ in small ways, all handled as data: GitHub answers errors with status 200
(an `error` in the body always wins), a reply may be form-encoded instead of JSON, Google's
device reply says `verification_url`, and a token with no `expires_in` never expires.

**Secrets.** Tokens are held in the session where `pairs`, `json.encode` and a state snapshot
see nothing, saved only through `store`, and never put in an event, a result or a URL. Text
from the provider (an `error_description`) is run through `session:redact`, which takes out
every token, code and verifier the session has handled, and any Authorization or Bearer value.

**Not supported:** OpenID Connect (the `id_token` is not checked), `client_secret_basic` (the
secret goes in the body), token revocation at sign-out, a listener on IPv6 `[::1]`, a custom URI
scheme redirect. The browser flow and the device flow are tested only against fakes and a local
server; they are untested against a real provider.

## Security

- **A secret goes in a header, and headers are never logged.** `Authorization`, an API key or
  a token is passed in `headers`. It crosses to the worker, then to the server, and nowhere
  else: not on a handle, not in an event, not in `on_event` (which gets the method, URL,
  status and sizes). Keep the token in the player's settings, the keychain
  (`modules.secrets`, `SECRETS.md`) or the environment, never in a content file or the repository.
  Do not put a secret in a URL: URLs are logged.
- **A secret never appears on a command line.** With curl, the URL, headers and body go into
  files only this user can read, in a fresh directory only this user can enter (`mktemp -d`),
  and curl is given only the config file's path, quoted for the shell. They are deleted when
  the request ends. curl runs with `-q`, so a `~/.curlrc` (a `verbose` one would print the
  Authorization header) is not read, and Authorization and Bearer values are redacted from
  any error text.
- **What is sent is what was asked, and nothing more.** A method or header name that is not
  an HTTP token, a line break in a header value, or a space or control character in the URL
  is refused (`invalid_request`), so a value built from data cannot add headers or a second
  request. Percent-encode a space in a URL as `%20`.
- **There is no TLS for WebSocket.** LÖVE 11.5's LuaSocket has no TLS, so `wss://` is refused
  with a reason, and no native dependency is added for it. `ws://` is unencrypted: it is for a
  hub on your own network. Do not send a token over `ws://` to a server on the internet.
- Anything that arrives can drive what the program does: validate it in the command, as you
  would player input.

## The pieces

| Module | Kind | What |
|---|---|---|
| `transport` | adapter | one HTTP request on a worker: socket, curl, https; the fake |
| `http` | adapter | the program's handle: request, get, post_json, update, cancel |
| `update` | adapter | "is there a newer version?": a release manifest over `http`; version compare |
| `oauth` | adapter | OAuth 2 sign-in: PKCE through a loopback listener, device code, tokens refreshed and kept in a store |
| `ws.frame` | pure | WebSocket frames to bytes and back; an incremental reader |
| `ws.handshake` | pure | the upgrade, both sides; URL parsing; key and accept |
| `ws.session` | pure | the client protocol: bytes and time in, bytes and events out |
| `ws.link` | adapter | the TCP connection, keep-alive and reconnect; the worker's job |
| `ws.client` | adapter | the program's handle: send, receive, status, close |

`modules/web/manifest.lua` lists them as data. `require("modules.web")` gives lazy access:
`Web.Http`, `Web.Transport`, `Web.Update`, `Web.OAuth`, `Web.ws.Client` and the rest.
