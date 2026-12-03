-- Update check: version comparison, and the check against a fake transport (no thread, no
-- network): newer, same, older, channel, min_supported, bad manifests, timeout, http refused.
local Http = require("modules.web.http")
local Transport = require("modules.web.transport")
local Update = require("modules.web.update")
local json = require("modules.core.json")

local URL = "https://example.com/program/release.json"

-- Run one check against a fake that answers `reply` (a table is encoded as JSON).
local function run(reply, opts)
  if type(reply) == "table" and not reply.status then reply = { status = 200, body = json.encode(reply) } end
  local fake = Transport.fake({ reply })
  local http = Http.new({ transport = fake })
  opts = opts or {}
  opts.http, opts.url, opts.current = http, opts.url or URL, opts.current or "1.2.0"
  local check = Update.check(opts)
  http:update()
  return check:poll(), fake, check
end

local function manifest(version, extra)
  local m = { latest = { version = version, url = "https://example.com/program/" .. version,
    notes = "What changed", published = "2026-11-30" } }
  for k, v in pairs(extra or {}) do m[k] = v end
  return m
end

return function(t)
  t.test("compare: a table of pairs", function()
    local cases = {
      { "1.2.0", "1.2.0", 0 }, { "1.2.0", "1.2.1", -1 }, { "1.10.0", "1.9.9", 1 },
      { "2.0.0", "1.99.99", 1 }, { "1.2", "1.2.0", 0 }, { "1", "1.0.0", 0 }, { "v1.2.0", "1.2.0", 0 },
      { "1.2.0-beta.2", "1.2.0", -1 }, { "1.2.0", "1.2.0-rc.1", 1 },
      { "1.2.0-beta.2", "1.2.0-beta.10", -1 }, { "1.2.0-alpha", "1.2.0-beta", -1 },
      { "1.2.0-beta", "1.2.0-beta.1", -1 }, { "1.2.0-1", "1.2.0-alpha", -1 },
      { "1.2.0-beta.1", "1.1.9", 1 }, { "1.2.0+build.5", "1.2.0", 0 },
    }
    for _, case in ipairs(cases) do
      t.eq(Update.compare(case[1], case[2]), case[3], case[1] .. " vs " .. case[2])
      t.eq(Update.compare(case[2], case[1]), -case[3], case[2] .. " vs " .. case[1])
    end
  end)

  t.test("compare and parse refuse what is not a version, with a reason", function()
    for _, bad in ipairs({ "", "abc", "1..2", "1.2.3.4", "1.2.x", "1.2.0-", "-beta", "1.2.0-be ta" }) do
      local result, why = Update.compare(bad, "1.0.0")
      t.eq(result, nil, bad); t.ok(why and why:find("not a version", 1, true), bad)
    end
    t.eq(Update.compare(nil, "1.0.0"), nil)
    local v = Update.parse("1.2.3-beta.4")
    t.eq(v.major, 1); t.eq(v.minor, 2); t.eq(v.patch, 3); t.eq(v.pre[1], "beta"); t.eq(v.pre[2], 4)
  end)

  t.test("a newer release is available, with its url, notes and date; nothing before update", function()
    local fake = Transport.fake({ { status = 200, body = json.encode(manifest("1.3.0")) } })
    local http = Http.new({ transport = fake })
    local check = Update.check({ http = http, url = URL, current = "1.2.0", timeout = 7 })
    t.eq(check:poll(), nil, "the reply arrives on update")
    http:update()
    local result = check:poll()
    t.eq(result.ok, true); t.eq(result.available, true); t.eq(result.required, false)
    t.eq(result.version, "1.3.0"); t.eq(result.url, "https://example.com/program/1.3.0")
    t.eq(result.notes, "What changed"); t.eq(result.published, "2026-11-30"); t.eq(result.current, "1.2.0")
    t.eq(check:poll(), result, "the same table on later calls")
    local sent = fake.requests[1]
    t.eq(sent.method, "GET"); t.eq(sent.url, URL); t.eq(sent.timeout, 7); t.eq(sent.max_bytes, Update.MAX_BYTES)
  end)

  t.test("the same version and an older one are not available", function()
    local same = run(manifest("1.2.0"))
    t.eq(same.ok, true); t.eq(same.available, false); t.eq(same.version, "1.2.0")
    local older = run(manifest("1.1.0"))
    t.eq(older.ok, true); t.eq(older.available, false)
    local pre = run(manifest("1.2.0-rc.1"))
    t.eq(pre.available, false, "a pre-release of the running version is older")
  end)

  t.test("a channel offers the newer of its entry and latest; an unknown channel falls back", function()
    local channels = { beta = { version = "1.4.0-beta.1", url = "https://example.com/program/beta" } }
    local beta = run(manifest("1.3.0", { channels = channels }), { channel = "beta" })
    t.eq(beta.ok, true); t.eq(beta.available, true); t.eq(beta.version, "1.4.0-beta.1"); t.eq(beta.channel, "beta")
    t.eq(beta.url, "https://example.com/program/beta")
    local overtaken = run(manifest("1.4.0", { channels = channels }), { channel = "beta" })
    t.eq(overtaken.version, "1.4.0", "the release overtook the beta")
    local stable = run(manifest("1.3.0", { channels = channels }))
    t.eq(stable.version, "1.3.0", "no channel: latest only")
    local unknown = run(manifest("1.3.0", { channels = channels }), { channel = "nightly" })
    t.eq(unknown.ok, true); t.eq(unknown.version, "1.3.0")
  end)

  t.test("min_supported above the running version means it must update", function()
    local must = run(manifest("1.3.0", { min_supported = "1.2.1" }))
    t.eq(must.ok, true); t.eq(must.required, true); t.eq(must.available, true)
    local fine = run(manifest("1.3.0", { min_supported = "1.2.0" }))
    t.eq(fine.required, false)
    local bad = run(manifest("1.3.0", { min_supported = "soon" }))
    t.eq(bad.ok, false); t.eq(bad.code, "bad_manifest")
  end)

  t.test("a malformed manifest is refused, and the result says why", function()
    local not_json = run({ status = 200, body = "<html>oops</html>" })
    t.eq(not_json.ok, false); t.eq(not_json.code, "bad_json"); t.ok(not_json.error:find("not JSON", 1, true))
    local empty = run({ status = 200, body = "" })
    t.eq(empty.code, "bad_json")
    local cases = {
      { { version = "1.3.0" }, "latest is not an object" },
      { { latest = { url = "https://x.example/" } }, "latest.version is missing" },
      { { latest = { version = "next", url = "https://x.example/" } }, "latest.version is not a version" },
      { { latest = { version = "1.3.0" } }, "latest.url is missing" },
      { { latest = { version = "1.3.0", url = "ftp://x.example/" } }, "latest.url is not an http(s) URL" },
      { { latest = { version = "1.3.0", url = "https://x.example/", notes = 5 } }, "latest.notes is not a string" },
    }
    for _, case in ipairs(cases) do
      local result = run({ status = 200, body = json.encode(case[1]) })
      t.eq(result.ok, false, case[2])
      t.ok(result.error:find(case[2], 1, true), case[2] .. " / " .. tostring(result.error))
    end
    local bad_channel = run(manifest("1.3.0", { channels = { beta = { version = "1.4.0" } } }), { channel = "beta" })
    t.eq(bad_channel.ok, false); t.ok(bad_channel.error:find("channels.beta.url is missing", 1, true))
  end)

  t.test("a timeout, a network error and an HTTP error are results, not exceptions", function()
    local slow = run({ status = 0, error = "timeout after 5s", code = "timeout" }, { timeout = 5 })
    t.eq(slow.ok, false); t.eq(slow.code, "timeout")
    local missing = run({ status = 404, body = "not found" })
    t.eq(missing.ok, false); t.eq(missing.code, "http_404")
  end)

  t.test("http:// is refused unless allow_http, for the manifest and for the release url", function()
    local result, fake = run(manifest("1.3.0"), { url = "http://10.0.0.5/release.json" })
    t.eq(result.ok, false); t.eq(result.code, "insecure_url"); t.eq(#fake.requests, 0, "nothing was fetched")
    local lan = run(manifest("1.3.0"), { url = "http://10.0.0.5/release.json", allow_http = true })
    t.eq(lan.ok, true)
    local plain = { latest = { version = "1.3.0", url = "http://example.com/program/1.3.0" } }
    local refused = run(plain)
    t.eq(refused.ok, false); t.eq(refused.code, "insecure_url")
    t.eq(run(plain, { allow_http = true }).ok, true)
    local odd = run(manifest("1.3.0"), { url = "file:///etc/release.json" })
    t.eq(odd.code, "bad_url")
  end)

  t.test("cancel ends a check in flight", function()
    local http = Http.new({ transport = Transport.fake({ { status = 200, body = json.encode(manifest("1.3.0")) } }) })
    local check = Update.check({ http = http, url = URL, current = "1.2.0" })
    t.eq(check:cancel(), true)
    http:update()
    t.eq(check:poll().code, "cancelled"); t.eq(check:cancel(), false)
  end)

  t.test("a missing http or a current that is not a version is a programmer mistake", function()
    local http = Http.new({ transport = Transport.fake({}) })
    t.eq(pcall(Update.check, { url = URL, current = "1.0.0" }), false)
    t.eq(pcall(Update.check, { http = http, url = URL, current = "latest" }), false)
    t.eq(pcall(Update.check, { http = http, current = "1.0.0" }), false)
  end)
end
