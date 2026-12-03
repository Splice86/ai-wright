-- Machine-readable index of modules.web, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.web.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (network, files, processes, threads)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "web"

Manifest.modules = {
  {
    name = "web", path = "modules/web/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the web pieces (Web.Http, Web.Transport, Web.ws.Client and the rest).",
    entry = "Web.Http / Transport / Update / OAuth; Web.ws.Client / Link / Session / Frame / Handshake",
    dependencies = { "none" }, tests = "modules/web/tests/http_suite.lua",
  },
  {
    name = "web.transport", path = "modules/web/transport.lua", kind = "adapter", deterministic = false,
    summary = "One HTTP request on a worker thread: LuaSocket for http, curl or the https module for https, streaming, reply headers, secrets off the command line, and a fake for tests.",
    entry = "Transport.run(args, ctx) (a jobs function); pick(url); available(); check(args); redact(text); fake(script); write_private(path, text); temp_files(label); shell_quote(s); curl_config; curl_command",
    dependencies = { "socket (LuaSocket, bundled with LÖVE)", "curl (optional)", "https (optional)" }, tests = "modules/web/tests/http_suite.lua",
  },
  {
    name = "web.http", path = "modules/web/http.lua", kind = "adapter", deterministic = false,
    summary = "Non-blocking HTTP: request/get/post_json return a handle polled per frame (done, ok, status, headers, body, error, code), streaming chunks, cancel; no retries.",
    entry = "Http.new({jobs=, transport=, timeout=, on_event=}); request{method, url, headers, body, timeout, stream, on_chunk, json} -> handle; get(url, opts); post_json(url, value, opts); update(); cancel(handle); busy()",
    dependencies = { "core.jobs", "core.json", "web.transport" }, tests = "modules/web/tests/http_suite.lua",
  },
  {
    name = "web.update", path = "modules/web/update.lua", kind = "adapter", deterministic = false,
    summary = "Is there a newer version? Fetches a JSON release manifest through web.http, validates it, compares semver-ish versions (channels, min_supported); never downloads or installs.",
    entry = "Update.check({http=, url=, current=, channel=, timeout=, allow_http=}) -> handle; handle:poll() -> nil | {ok, available, required, version, url, notes, published} | {ok=false, error, code}; handle:cancel(); compare(a, b); parse(v); evaluate(manifest, opts)",
    dependencies = { "web.http" }, tests = "modules/web/tests/update_suite.lua",
  },
  {
    name = "web.oauth", path = "modules/web/oauth.lua", kind = "adapter", deterministic = false,
    summary = "OAuth 2 sign-in for any provider described by data: Authorization Code with PKCE (S256) through a non-blocking loopback listener on 127.0.0.1, the Device Authorization Grant (RFC 8628), tokens refreshed before expiry and kept in an injected store (a modules.secrets Store); never logs a token.",
    entry = "OAuth.new({provider={name, authorize_url, token_url, device_url, client_id, client_secret, scopes, redirect_port}, http=, store=, key=, open_url=, clock=, crypto=, listen=, margin=, retry=, allow_http=, on_event=}) -> session | nil, why; session:sign_in({timeout=}) / sign_in_device() -> flow; flow:poll() -> nil | {ok, scope, token_type, expires_at, saved, warning} | {ok=false, error, code}; flow.url / flow.device; flow:cancel(); session:token() -> token | nil, why, code; signed_in(); sign_out(); load(); redact(text); OAuth.token(session); pkce(crypto); challenge(verifier, crypto); base64url; form; parse_query; escape; check_provider; loopback(port); love_crypto()",
    dependencies = { "web.http (passed in)", "web.transport (redact)", "core.json", "LuaSocket (the loopback listener)", "love.data (default crypto)" }, tests = "modules/web/tests/oauth_suite.lua",
  },
  {
    name = "web.ws.frame", path = "modules/web/ws/frame.lua", kind = "pure", deterministic = true,
    summary = "RFC 6455 frames to bytes and back: lengths 7/16/64-bit, masking, close payloads, an incremental reader with a size limit.",
    entry = "Frame.encode{opcode, payload, fin, mask}; Frame.reader{max_frame}:feed(bytes) -> frames | nil, why; apply_mask; close_payload; parse_close",
    dependencies = { "none" }, tests = "modules/web/tests/ws_frame_suite.lua",
  },
  {
    name = "web.ws.handshake", path = "modules/web/ws/handshake.lua", kind = "pure", deterministic = true,
    summary = "The WebSocket upgrade, both sides: ws:// URLs, Sec-WebSocket-Key/Accept, request, response check; hashing passed in.",
    entry = "Handshake.parse_url(url); key(random16, crypto); accept(key, crypto); request(url, key, {headers, protocols}); split(buffer); parse_response(head); check(response, key, crypto, protocols); parse_request; response",
    dependencies = { "none (crypto passed in)" }, tests = "modules/web/tests/ws_frame_suite.lua",
  },
  {
    name = "web.ws.session", path = "modules/web/ws/session.lua", kind = "pure", deterministic = true,
    summary = "The WebSocket client protocol as a state machine: bytes and time in, bytes and events out; fragments, ping/pong, close handshake, max message size, send queue.",
    entry = "Session.new{url, crypto, random, ...}; open(now); feed(bytes, now); tick(now); send(data, binary); ping(data); close(code, reason, now); take(); closed(why)",
    dependencies = { "web.ws.frame", "web.ws.handshake" }, tests = "modules/web/tests/ws_session_suite.lua",
  },
  {
    name = "web.ws.link", path = "modules/web/ws/link.lua", kind = "adapter", deterministic = false,
    summary = "One WebSocket connection that stays up: LuaSocket TCP, reconnect with backoff; runs on a worker thread, talks through two Channels.",
    entry = "Link.run(args, ctx) (a job); Link.new(opts):command(cmd, now) / step(now) / close(); Link.tcp(host, port); love_crypto(); random_bytes(n)",
    dependencies = { "web.ws.session", "LuaSocket (bundled with LÖVE)", "love.data" }, tests = "modules/web/tests/ws_link_suite.lua",
  },
  {
    name = "web.ws.client", path = "modules/web/ws/client.lua", kind = "adapter", deterministic = false,
    summary = "The program's non-blocking WebSocket handle: send, send_binary, ping, receive() events once per frame, status().",
    entry = "Client.new{jobs=, url=, headers=, ...} | Client.new{link=}; send(text); send_binary(bytes); ping(data); receive(); status(); close(code, reason)",
    dependencies = { "core.jobs", "web.ws.link", "web.ws.handshake" }, tests = "modules/web/tests/ws_link_suite.lua",
  },
}

return Manifest
