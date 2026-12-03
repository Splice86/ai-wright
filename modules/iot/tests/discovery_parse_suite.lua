-- The pure discovery codecs: DNS (mDNS / DNS-SD), WS-Discovery, SSDP, the XML reader and
-- the mDNS browser, against synthetic fixtures. No sockets.
local Dns = require("modules.iot.discovery.dns")
local F = require("modules.iot.tests.discovery_fixtures")
local Mdns = require("modules.iot.discovery.mdns")
local Ssdp = require("modules.iot.discovery.ssdp")
local Wsd = require("modules.iot.discovery.wsd")
local Xml = require("modules.iot.discovery.xml")

local function by_type(records, t)
  for _, rr in ipairs(records) do if rr.type == t then return rr end end
end

return function(t)
  -- -- DNS -------------------------------------------------------------------

  t.test("a hand-built mDNS response with compression decodes", function()
    local m = assert(Dns.decode(F.mdns_response()))
    t.eq(m.id, 0x1234); t.ok(m.qr); t.ok(m.aa)
    t.eq(#m.answers, 1); t.eq(#m.additionals, 3)
    local ptr = m.answers[1]
    t.eq(ptr.type, "PTR"); t.eq(ptr.name, "_http._tcp.local"); t.eq(ptr.target, "Example._http._tcp.local")
    t.eq(ptr.ttl, 4500); t.eq(ptr.cache_flush, false)
    local srv = by_type(m.additionals, "SRV")
    t.eq(srv.name, "Example._http._tcp.local"); t.eq(srv.port, 8080); t.eq(srv.target, "example-pi.local")
    t.ok(srv.cache_flush)
    local txt = by_type(m.additionals, "TXT")
    t.eq(#txt.strings, 2); t.eq(txt.txt.path, "/"); t.eq(txt.txt.md, "Pi")
    local a = by_type(m.additionals, "A")
    t.eq(a.name, "example-pi.local"); t.eq(a.address, "192.168.1.30")
  end)

  t.test("encode then decode gives the same message, and repeats are compressed", function()
    local message = {
      id = 9, qr = true, aa = true,
      answers = {
        { name = "_http._tcp.local", type = "PTR", ttl = 4500, target = "Lamp\\.v2._http._tcp.local" },
      },
      additionals = {
        { name = "Lamp\\.v2._http._tcp.local", type = "SRV", cache_flush = true, port = 80, target = "lamp.local" },
        { name = "Lamp\\.v2._http._tcp.local", type = "TXT", strings = { "path=/ui", "flag" } },
        { name = "lamp.local", type = "A", address = "10.0.0.7" },
      },
    }
    local bytes = Dns.encode(message)
    local m = assert(Dns.decode(bytes))
    t.eq(m.answers[1].target, "Lamp\\.v2._http._tcp.local")
    t.eq(Dns.labels(m.answers[1].target)[1], "Lamp.v2", "a dot inside a label survives")
    t.eq(m.additionals[1].port, 80); t.eq(m.additionals[1].target, "lamp.local"); t.ok(m.additionals[1].cache_flush)
    t.eq(m.additionals[2].txt.path, "/ui"); t.eq(m.additionals[2].txt.flag, true)
    t.eq(m.additionals[3].address, "10.0.0.7")
    -- Uncompressed, "_http._tcp.local" alone would appear 4 times (18 bytes each).
    local _, count = bytes:gsub("_http", "")
    t.eq(count, 1, "the service name is written once")
  end)

  t.test("a query carries its questions and the QU bit", function()
    local m = assert(Dns.decode(Dns.query(77, { "_hap._tcp.local", { name = "x.local", type = "A" } }, true)))
    t.eq(m.id, 77); t.eq(m.qr, false); t.eq(#m.questions, 2)
    t.eq(m.questions[1].type, "PTR"); t.ok(m.questions[1].unicast)
    t.eq(m.questions[2].name, "x.local"); t.eq(m.questions[2].type, "A")
  end)

  t.test("malformed DNS is an error value, never a raise", function()
    t.eq(Dns.decode("short"), nil)
    -- a name that points at itself
    local loop = string.char(0, 1, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0) .. string.char(0xc0, 12) .. string.char(0, 1, 0, 1, 0, 0, 0, 1, 0, 4, 1, 2, 3, 4)
    local m, why = Dns.decode(loop)
    t.eq(m, nil); t.contains(why, "loops")
    -- every truncation of a good packet
    local good = F.mdns_response()
    for n = 12, #good - 1 do
      local ok, result = pcall(Dns.decode, good:sub(1, n))
      t.ok(ok, "decoding " .. n .. " bytes raised: " .. tostring(result))
    end
  end)

  -- -- mDNS browser ----------------------------------------------------------

  t.test("the browser turns one full answer into one instance", function()
    local b = Mdns.browser({ "_http._tcp" })
    local q = assert(Dns.decode(b:query(5)))
    t.eq(q.questions[1].name, "_http._tcp.local"); t.ok(q.questions[1].unicast)
    local found = b:feed(Dns.decode(F.mdns_response()), "192.168.1.30")
    t.eq(#found, 1)
    local f = found[1]
    t.eq(f.service, "_http._tcp"); t.eq(f.instance, "Example"); t.eq(f.port, 8080)
    t.eq(f.ip, "192.168.1.30"); t.eq(f.host, "example-pi.local"); t.eq(f.txt.md, "Pi")
    t.eq(#b:feed(Dns.decode(F.mdns_response()), "192.168.1.30"), 0, "nothing new the second time")
    t.eq(#b:follow_up(), 0, "nothing left to ask")
  end)

  t.test("a PTR alone asks SRV and TXT, then A; flush places what has no address", function()
    local b = Mdns.browser({ "_rtsp._tcp" })
    local ptr = Dns.encode({ qr = true, answers = { { name = "_rtsp._tcp.local", type = "PTR", target = "Cam._rtsp._tcp.local" } } })
    t.eq(#b:feed(Dns.decode(ptr), "10.0.0.9"), 0)
    local asks = b:follow_up()
    t.eq(#asks, 2); t.eq(asks[1].type, "SRV"); t.eq(asks[2].type, "TXT")
    t.eq(#b:follow_up(), 0, "each question is asked once")
    local srv = Dns.encode({ qr = true, answers = { { name = "Cam._rtsp._tcp.local", type = "SRV", port = 554, target = "cam.local" } } })
    t.eq(#b:feed(Dns.decode(srv), "10.0.0.9"), 0, "no address yet")
    local more = b:follow_up()
    t.eq(#more, 1); t.eq(more[1].type, "A"); t.eq(more[1].name, "cam.local")
    local found = b:flush()
    t.eq(#found, 1); t.eq(found[1].ip, "10.0.0.9", "placed where the answer came from"); t.eq(found[1].port, 554)
  end)

  t.test("records for services nobody asked about are ignored", function()
    local b = Mdns.browser({ "_hap._tcp" })
    t.eq(#b:feed(Dns.decode(F.mdns_response()), "192.168.1.30"), 0)
    t.eq(#b:feed(nil, "x"), 0)
    t.eq(#b:feed(Dns.decode(Dns.query(1, { "_hap._tcp.local" })), "x"), 0, "a query is not an answer")
  end)

  -- -- WS-Discovery ----------------------------------------------------------

  t.test("a probe is a SOAP envelope with a typed Probe", function()
    local id = Wsd.message_id(function() return 3 end)
    t.eq(id, "uuid:33333333-3333-4333-a333-333333333333")
    local probe = Wsd.probe(id, "NetworkVideoTransmitter")
    t.contains(probe, "<w:MessageID>" .. id .. "</w:MessageID>")
    t.contains(probe, "<d:Types>dn:NetworkVideoTransmitter</d:Types>")
    t.contains(probe, 'xmlns:dn="http://www.onvif.org/ver10/network/wsdl"')
    t.contains(probe, "discovery/Probe</w:Action>")
    t.eq(Xml.first(Wsd.probe(id), "Types"), nil, "an untyped probe has no Types")
  end)

  t.test("ProbeMatches gives xaddrs, types and the descriptive scopes only", function()
    local matches = Wsd.parse(F.probe_matches("192.168.1.64"))
    t.eq(#matches, 1)
    local m = matches[1]
    t.eq(m.xaddrs[1], "http://192.168.1.64:8000/onvif/device_service"); t.eq(#m.xaddrs, 2)
    t.eq(m.types[1], "dn:NetworkVideoTransmitter"); t.eq(m.types[2], "tds:Device")
    t.eq(m.name, "Dahua"); t.eq(m.hardware, "IPC-EXAMPLE")
    t.eq(m.location, "country/Nowhere Land, city/Testville")
    t.eq(m.scope_types[1], "video_encoder"); t.eq(m.profiles[1], "Streaming"); t.eq(m.profiles[2], "T")
    t.eq(m.relates_to, "uuid:00000000-0000-4000-a000-000000000001")
    for k, v in pairs(m) do
      local text = type(v) == "table" and table.concat(v, " ") or tostring(v)
      t.ok(not text:find("02:00:00", 1, true) and not text:find("SYNTHETIC", 1, true), "no MAC or serial in " .. k)
      t.ok(not text:find("urn:uuid", 1, true), "no endpoint UUID in " .. k)
    end
  end)

  t.test("anything that is not a ProbeMatches gives no matches", function()
    t.eq(#Wsd.parse(Wsd.probe("uuid:x", "Device")), 0)
    t.eq(#Wsd.parse("<<not xml"), 0)
    t.eq(#Wsd.parse(nil), 0)
  end)

  -- -- SSDP ------------------------------------------------------------------

  t.test("M-SEARCH is the standard request", function()
    local s = Ssdp.search(nil, 9)
    t.contains(s, "M-SEARCH * HTTP/1.1\r\n"); t.contains(s, "HOST: 239.255.255.250:1900\r\n")
    t.contains(s, 'MAN: "ssdp:discover"\r\n'); t.contains(s, "MX: 5\r\n"); t.contains(s, "ST: ssdp:all\r\n")
    t.eq(s:sub(-4), "\r\n\r\n")
  end)

  t.test("a response's headers, case-insensitive", function()
    local r = assert(Ssdp.parse(F.ssdp_response("192.168.1.64")))
    t.eq(r.status, 200); t.eq(r.location, "http://192.168.1.64:49152/rootDesc.xml")
    t.eq(r.st, "upnp:rootdevice"); t.eq(r.server, "Linux/4.19 UPnP/1.0 IpCam/1.0"); t.eq(r.headers.ext, "")
    local notify = assert(Ssdp.parse("NOTIFY * HTTP/1.1\r\nnt: upnp:rootdevice\r\nLocation: http://h/d.xml\r\n\r\n"))
    t.eq(notify.method, "NOTIFY"); t.eq(notify.st, "upnp:rootdevice"); t.eq(notify.location, "http://h/d.xml")
    t.eq(Ssdp.parse("GET / HTTP/1.1\r\n\r\n"), nil)
    t.eq(Ssdp.parse("garbage"), nil)
  end)

  t.test("a description gives the root device, not its embedded ones, and no serial", function()
    local d = Ssdp.description(F.description, "http://192.168.1.64:49152/rootDesc.xml")
    t.eq(d.friendly_name, "Camera A & B"); t.eq(d.manufacturer, "Dahua")
    t.eq(d.model_name, "IPC-EXAMPLE"); t.eq(d.model_number, "100")
    t.eq(d.device_type, "urn:schemas-upnp-org:device:Basic:1")
    t.eq(d.presentation_url, "http://192.168.1.64:49152/index.html")
    t.eq(d.serial_number, nil); t.eq(d.udn, nil)
    t.eq(Ssdp.description(nil).friendly_name, nil)
  end)

  t.test("relative URLs resolve against the description's location", function()
    t.eq(Ssdp.resolve("/a", "http://h:1/x/y.xml"), "http://h:1/a")
    t.eq(Ssdp.resolve("a", "http://h:1/x/y.xml"), "http://h:1/x/a")
    t.eq(Ssdp.resolve("http://o/p", "http://h:1/x"), "http://o/p")
    t.eq(Ssdp.resolve("a", "http://h:1"), "http://h:1/a")
    t.eq(Ssdp.resolve("", "http://h"), nil)
  end)

  -- -- XML -------------------------------------------------------------------

  t.test("elements by local name, entities, CDATA and self-closing tags", function()
    local x = '<a:Root><b:Name>x &lt;1&gt; &#65;&#x42;</b:Name><Name><![CDATA[<raw> & co]]></Name><Empty/><NameLong>no</NameLong></a:Root>'
    local all = Xml.all(x, "Name")
    t.eq(#all, 2); t.eq(all[1], "x <1> AB"); t.eq(all[2], "<raw> & co")
    t.eq(Xml.first(x, "Empty"), ""); t.eq(Xml.first(x, "Missing"), nil)
  end)

  t.test("a character reference beyond Unicode or a surrogate becomes U+FFFD, never a raise", function()
    local bad = "\239\191\189"
    t.eq(Xml.text("&#99999999;"), bad); t.eq(Xml.text("&#x7fffffff;"), bad)
    t.eq(Xml.text("&#xD800;"), bad); t.eq(Xml.text("&#x10FFFF;"), "\244\143\191\191")
    local msg = '<s:Envelope><s:Body><d:ProbeMatches><d:ProbeMatch><a:EndpointReference><a:Address>urn:x</a:Address>'
      .. '</a:EndpointReference><d:Types>dn:NetworkVideoTransmitter</d:Types><d:XAddrs>http://1.2.3.4/&#99999999;</d:XAddrs>'
      .. '</d:ProbeMatch></d:ProbeMatches></s:Body></s:Envelope>'
    local ok, matches = pcall(Wsd.parse, msg)
    t.ok(ok, tostring(matches)); t.eq(#matches, 1)
    local ok2, about = pcall(Ssdp.description, "<root><device><friendlyName>&#x7fffffff;</friendlyName></device></root>",
      "http://1.2.3.4/d.xml")
    t.ok(ok2, tostring(about)); t.eq(about.friendly_name, bad)
  end)
end
