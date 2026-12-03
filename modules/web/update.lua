-- Update: ask "is there a newer version?" without stopping the frame.
--
--   local Update = require("modules.web.update")
--   local check = Update.check({ http = http, url = "https://example.com/myprogram/release.json",
--     current = "1.2.0", channel = "beta", timeout = 10 })
--
--   -- every frame
--   http:update()
--   local result = check:poll()                   -- nil until the reply has arrived
--   if result then
--     if result.ok and result.available then commands:dispatch({ type = "update_known", version = result.version }) end
--   end
--
-- `check` starts one GET of a JSON release manifest through the program's `modules.web.http`
-- client (on a worker thread, or inline with a fake transport) and returns a handle at once.
-- `poll` returns the result once the reply is in, and the same table on every later call:
--
--   { ok = true, available, required, version, url, notes, published, current, channel }
--   { ok = false, error, code }
--
-- `available` is true when the offered version is newer than `current`; `required` is true
-- when `current` is older than the manifest's `min_supported`. `code` is one of
-- "insecure_url" (an http:// URL without `allow_http`), "bad_url", "bad_json",
-- "bad_manifest", "cancelled", or the http handle's code ("network", "timeout",
-- "http_404", ...). The manifest (docs/WEB.md, "Update check"):
--
--   { "latest": { "version": "1.3.0", "url": "https://...", "notes": "...", "published": "2026-11-30" },
--     "channels": { "beta": { "version": "1.4.0-beta.1", "url": "https://..." } },
--     "min_supported": "1.1.0" }
--
-- With a `channel`, the newer of `latest` and `channels[channel]` is offered, so a beta
-- user still sees a release that overtook the beta; a channel the manifest does not name
-- falls back to `latest`.
--
-- Versions are semver-ish: `major[.minor[.patch]][-pre.release][+build]`, an optional
-- leading "v"; missing parts are 0, numbers compare as numbers, a pre-release sorts before
-- its release (1.2.0-beta.2 < 1.2.0), build metadata is ignored. `compare` and `parse`
-- are pure.
--
-- Boundaries: it never downloads or installs anything; what to do with the answer is the
-- program's. The network comes from the `http` passed in. A bad manifest is a result, never
-- an exception; a missing `http`, `url` or a `current` that is not a version is a
-- programmer mistake and raises.
local Update = {}

local Check = {}
Check.__index = Check

-- The largest manifest accepted: a release list, not a download.
Update.MAX_BYTES = 1024 * 1024

--- Parse a version string into { major, minor, patch, pre = { ... } }, or nil and why.
--- `pre` holds the dot-separated pre-release identifiers (numbers as numbers), empty for a release.
function Update.parse(text)
  if type(text) ~= "string" then return nil, "a version must be a string, got " .. type(text) end
  local body = text:match("^v?([^+]+)") or ""
  local core, pre = body:match("^([^-]+)%-(.+)$")
  core = core or body
  local parts = {}
  for part in (core .. "."):gmatch("([^.]*)%.") do
    if not part:match("^%d+$") then return nil, "not a version: " .. text end
    parts[#parts + 1] = tonumber(part)
  end
  if #parts < 1 or #parts > 3 then return nil, "not a version: " .. text end
  local version = { major = parts[1], minor = parts[2] or 0, patch = parts[3] or 0, pre = {} }
  if pre then
    for id in (pre .. "."):gmatch("([^.]*)%.") do
      if not id:match("^[%w-]+$") then return nil, "not a version: " .. text end
      version.pre[#version.pre + 1] = id:match("^%d+$") and tonumber(id) or id
    end
  end
  return version
end

local function compare_pre(a, b)
  if #a == 0 or #b == 0 then
    -- A release sorts after any of its pre-releases.
    if #a == #b then return 0 end
    return #a == 0 and 1 or -1
  end
  for i = 1, math.max(#a, #b) do
    local x, y = a[i], b[i]
    if x == nil then return -1 end
    if y == nil then return 1 end
    if x ~= y then
      local nx, ny = type(x) == "number", type(y) == "number"
      if nx and ny then return x < y and -1 or 1 end
      if nx ~= ny then return nx and -1 or 1 end            -- numeric identifiers sort first
      return x < y and -1 or 1
    end
  end
  return 0
end

--- Compare two version strings: -1 when a < b, 0 when equal, 1 when a > b; nil and why
--- when either is not a version.
function Update.compare(a, b)
  local va, why = Update.parse(a)
  if not va then return nil, why end
  local vb, why_b = Update.parse(b)
  if not vb then return nil, why_b end
  for _, field in ipairs({ "major", "minor", "patch" }) do
    if va[field] ~= vb[field] then return va[field] < vb[field] and -1 or 1 end
  end
  return compare_pre(va.pre, vb.pre)
end

-- nil when `url` may be used, else a message and a code.
local function check_url(url, allow_http, what)
  if type(url) ~= "string" then return what .. " is not a string", "bad_manifest" end
  if url:match("^https://[^/%s]+") then return nil end
  if url:match("^http://[^/%s]+") then
    if allow_http then return nil end
    return what .. " is not https (pass allow_http to accept it): " .. url, "insecure_url"
  end
  return what .. " is not an http(s) URL: " .. url, "bad_url"
end

-- The entry at `path` as { version, url, notes, published }, or nil, why, code.
local function read_entry(entry, path, allow_http)
  if type(entry) ~= "table" then return nil, path .. " is not an object", "bad_manifest" end
  if type(entry.version) ~= "string" then return nil, path .. ".version is missing", "bad_manifest" end
  if not Update.parse(entry.version) then
    return nil, path .. ".version is not a version: " .. entry.version, "bad_manifest"
  end
  if entry.url == nil then return nil, path .. ".url is missing", "bad_manifest" end
  local why, code = check_url(entry.url, allow_http, path .. ".url")
  if why then return nil, why, code end
  for _, field in ipairs({ "notes", "published" }) do
    if entry[field] ~= nil and type(entry[field]) ~= "string" then
      return nil, path .. "." .. field .. " is not a string", "bad_manifest"
    end
  end
  return { version = entry.version, url = entry.url, notes = entry.notes, published = entry.published }
end

--- Read a decoded manifest for `opts` ({ current, channel, allow_http }): the result table
--- `poll` returns, ok or not. Pure; `check` uses it on the reply.
function Update.evaluate(manifest, opts)
  local function fail(why, code) return { ok = false, error = why, code = code } end
  if type(manifest) ~= "table" then return fail("the manifest is not a JSON object", "bad_manifest") end
  local offer, why, code = read_entry(manifest.latest, "latest", opts.allow_http)
  if not offer then return fail(why, code) end
  if opts.channel and manifest.channels ~= nil then
    if type(manifest.channels) ~= "table" then return fail("channels is not an object", "bad_manifest") end
    local entry = manifest.channels[opts.channel]
    if entry ~= nil then
      local other
      other, why, code = read_entry(entry, "channels." .. opts.channel, opts.allow_http)
      if not other then return fail(why, code) end
      if Update.compare(other.version, offer.version) > 0 then offer = other end
    end
  end
  local required = false
  if manifest.min_supported ~= nil then
    if type(manifest.min_supported) ~= "string" or not Update.parse(manifest.min_supported) then
      return fail("min_supported is not a version", "bad_manifest")
    end
    required = Update.compare(opts.current, manifest.min_supported) < 0
  end
  return {
    ok = true, available = Update.compare(offer.version, opts.current) > 0, required = required,
    version = offer.version, url = offer.url, notes = offer.notes, published = offer.published,
    current = opts.current, channel = opts.channel,
  }
end

--- Start a check. opts = { http (a `modules.web.http`), url (the manifest's URL), current
--- (this program's version), channel, timeout (seconds; default the http client's),
--- allow_http (accept http:// URLs, for a server on the LAN) }. Returns a handle at once;
--- call `handle:poll()` after `http:update()`.
function Update.check(opts)
  assert(type(opts) == "table", "Update.check needs opts")
  assert(type(opts.http) == "table" and opts.http.request, "Update.check needs http (a modules.web.http)")
  assert(type(opts.url) == "string", "Update.check needs url")
  assert(Update.parse(opts.current), "Update.check needs current, a version: " .. tostring(opts.current))
  assert(opts.channel == nil or type(opts.channel) == "string", "Update.check: channel must be a string")
  local handle = setmetatable({
    done = false, http = opts.http,
    opts = { current = opts.current, channel = opts.channel, allow_http = opts.allow_http == true },
  }, Check)
  local why, code = check_url(opts.url, handle.opts.allow_http, "the manifest url")
  if why then
    handle.done, handle.result = true, { ok = false, error = why, code = code }
    return handle
  end
  handle.request = opts.http:get(opts.url, { json = true, timeout = opts.timeout, max_bytes = Update.MAX_BYTES,
    headers = { Accept = "application/json" } })
  return handle
end

--- The result once the reply has arrived (the same table on every later call), else nil.
function Check:poll()
  if self.done then return self.result end
  local reply = self.request
  if not reply.done then return nil end
  self.done, self.request = true, nil
  if not reply.ok then
    self.result = { ok = false, error = reply.error, code = reply.code }
  elseif reply.json_error or reply.data == nil then
    self.result = { ok = false, error = "the manifest is not JSON: " .. tostring(reply.json_error or "empty body"),
      code = "bad_json" }
  else
    self.result = Update.evaluate(reply.data, self.opts)
  end
  return self.result
end

--- Stop a check still in flight; its result becomes { ok = false, code = "cancelled" }.
function Check:cancel()
  if self.done then return false end
  self.http:cancel(self.request)
  self.done, self.request = true, nil
  self.result = { ok = false, error = "cancelled", code = "cancelled" }
  return true
end

return Update
