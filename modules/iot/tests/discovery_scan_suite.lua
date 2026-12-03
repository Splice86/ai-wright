-- The scan end to end: in-process over a fake network (deterministic), then on a real worker
-- thread against fake responders bound on 127.0.0.1 (unicast; nothing leaves the machine).
local Discovery = require("modules.iot.discovery")
local Dns = require("modules.iot.discovery.dns")
local F = require("modules.iot.tests.discovery_fixtures")
local Jobs = require("modules.core.jobs")
local Scan = require("modules.iot.discovery.scan")

local function mdns_reply(id, ip)
  return Dns.encode({ id = id, qr = true, aa = true,
    answers = { { name = "_http._tcp.local", type = "PTR", target = "Cam web._http._tcp.local" } },
    additionals = {
      { name = "Cam web._http._tcp.local", type = "SRV", port = 80, target = "cam.local" },
      { name = "Cam web._http._tcp.local", type = "TXT", strings = { "path=/" } },
      { name = "cam.local", type = "A", address = ip },
    } })
end

-- What a responder says to a datagram sent to the group of `protocol`.
local function answer(protocol, data, ip)
  if protocol == "onvif" then
    if not data:find("NetworkVideoTransmitter", 1, true) then return nil end
    return F.probe_matches(ip, data:match("<w:MessageID>(.-)</w:MessageID>"))
  elseif protocol == "upnp" then
    return F.ssdp_response(ip)
  elseif protocol == "mdns" then
    local q = Dns.decode(data)
    if q and q.questions[1] and q.questions[1].type == "PTR" then return mdns_reply(q.id, ip) end
  end
end

-- A fake LuaSocket: sockets that answer from `answer`, and a clock that `select` advances.
local function fake_net(device_ip)
  local net = { time = 0, sent = {}, sockets = {} }
  local PORTS = { [3702] = "onvif", [1900] = "upnp", [5353] = "mdns" }
  function net.udp()
    local s = { queue = {}, closed = false }
    function s.setsockname() return 1 end
    function s.settimeout() end
    function s.setoption() return 1 end
    function s.close() s.closed = true end
    function s.sendto(_, bytes, host, port)
      net.sent[#net.sent + 1] = { host = host, port = port, bytes = bytes }
      local reply = answer(PORTS[port], bytes, device_ip)
      if reply then s.queue[#s.queue + 1] = reply end
      return #bytes
    end
    function s.receivefrom()
      local d = table.remove(s.queue, 1)
      if d then return d, device_ip, 9999 end
      return nil, "timeout"
    end
    net.sockets[#net.sockets + 1] = s
    return s
  end
  function net.select(socks, seconds)
    net.time = net.time + seconds
    local out = {}
    for _, s in ipairs(socks) do if #s.queue > 0 then out[#out + 1] = s end end
    return out
  end
  function net.now() return net.time end
  return net
end

local function collector()
  local got = {}
  return got, { emit = function(v) got[#got + 1] = v end, cancelled = function() return false end }
end

local function protocols(observations)
  local seen = {}
  for _, o in ipairs(observations) do seen[o.protocol] = (seen[o.protocol] or 0) + 1 end
  return seen
end

return function(t)
  t.test("in-process: every probe goes to its group, every answer becomes an observation", function()
    local net = fake_net("192.168.1.64")
    local got, ctx = collector()
    local summary = Scan.run({ timeout = 1, listen_mdns = false, seed = 1 }, ctx, net)
    local groups = {}
    for _, s in ipairs(net.sent) do groups[s.host .. ":" .. s.port] = (groups[s.host .. ":" .. s.port] or 0) + 1 end
    t.eq(groups["239.255.255.250:3702"], 4, "two typed probes, each sent twice")
    t.eq(groups["239.255.255.250:1900"], 2); t.eq(groups["224.0.0.251:5353"], 2)
    local seen = protocols(got)
    t.eq(seen.onvif, 1, "the repeated answer is not emitted twice"); t.eq(seen.upnp, 1); t.eq(seen.mdns, 1)
    t.eq(summary.sent.onvif, 4); t.eq(summary.observations, 3); t.eq(#summary.errors, 0)
    t.eq(summary.received.onvif, 2, "only the NetworkVideoTransmitter probe is answered, twice")
    for _, s in ipairs(net.sockets) do t.ok(s.closed, "every socket is closed") end
    t.ok(net.time >= 1 and net.time < 1.2, "it listened for the timeout: " .. net.time)
  end)

  t.test("in-process: only the protocols asked for; a cancelled scan stops at once", function()
    local net = fake_net("10.0.0.2")
    local got, ctx = collector()
    Scan.run({ timeout = 1, protocols = { "mdns" }, listen_mdns = false }, ctx, net)
    for _, s in ipairs(net.sent) do t.eq(s.port, 5353) end
    t.eq(protocols(got).mdns, 1)
    local net2 = fake_net("10.0.0.2")
    Scan.run({ timeout = 10 }, { emit = function() end, cancelled = function() return true end }, net2)
    t.eq(net2.time, 0, "no listening after a cancel")
  end)

  t.test("the handle merges, fetches the UPnP description, and is done after both", function()
    local Transport = require("modules.web.transport")
    local Http = require("modules.web.http")
    local fake = Transport.fake(function() return { status = 200, headers = {}, body = F.description } end)
    local jobs = Jobs.new({ threads = false })
    -- Inline jobs run the real Scan.run, so point it at a port that answers nothing; the
    -- observations are fed as the worker would.
    local scan = assert(Discovery.scan({ jobs = jobs, http = Http.new({ transport = fake }), timeout = 0.05,
      protocols = {}, listen_mdns = false }))
    local r = require("modules.iot.discovery.ssdp").parse(F.ssdp_response("192.168.1.64"))
    scan:observe({ protocol = "upnp", ip = "192.168.1.64", location = r.location, st = r.st, server = r.server })
    scan:observe({ protocol = "upnp", ip = "192.168.1.64", location = r.location, st = "other", server = r.server })
    t.eq(scan.done, false)
    t.ok(scan:update(), "the device list changed")
    t.ok(scan.done)
    t.eq(#fake.requests, 1, "one location, one fetch"); t.eq(fake.requests[1].url, r.location)
    t.eq(#scan.devices, 1)
    t.eq(scan.devices[1].name, "Camera A & B"); t.eq(scan.devices[1].manufacturer, "Dahua")
    t.eq(scan.devices[1].rtsp_guess.vendor, "Dahua")
    t.eq(scan:update(), false, "a finished scan does not change")
  end)

  t.test("a failed description is reported and does not hold the scan open", function()
    local Transport = require("modules.web.transport")
    local Http = require("modules.web.http")
    local fake = Transport.fake(function() return { status = 0, error = "refused" } end)
    local scan = assert(Discovery.scan({ jobs = Jobs.new({ threads = false }), http = Http.new({ transport = fake }),
      timeout = 0.05, protocols = {} }))
    scan:observe({ protocol = "upnp", ip = "10.0.0.3", location = "http://10.0.0.3/d.xml", st = "upnp:rootdevice" })
    scan:update()
    t.ok(scan.done); t.eq(#scan.failed_descriptions, 1); t.eq(scan.devices[1].ip, "10.0.0.3")
    t.eq(Discovery.scan({}), nil, "jobs are required")
  end)

  t.test("a reply that raises is counted and skipped; a scan that raises still closes every socket", function()
    local net = fake_net("10.0.0.9")
    local real_udp = net.udp
    net.udp = function()
      local s = real_udp()
      local sendto = s.sendto
      -- Each socket hears one datagram its parser raises on before the real answer.
      s.sendto = function(self, bytes, host, port)
        s.queue[#s.queue + 1] = "RAISE"
        return sendto(self, bytes, host, port)
      end
      return s
    end
    local Wsd = require("modules.iot.discovery.wsd")
    local real_parse = Wsd.parse
    Wsd.parse = function(data) if data == "RAISE" then error("parser raised") end return real_parse(data) end
    local got, ctx = collector()
    local ran, summary = pcall(Scan.run, { timeout = 1, listen_mdns = false, seed = 1 }, ctx, net)
    Wsd.parse = real_parse
    t.ok(ran, tostring(summary))
    local seen = protocols(got)
    t.eq(seen.onvif, 1); t.eq(seen.upnp, 1); t.eq(seen.mdns, 1, "the good answers after the bad ones still count")
    t.ok((summary.rejected.onvif or 0) >= 1, "the bad reply is counted")
    t.ok(#summary.errors >= 1); t.contains(summary.errors[1], "bad reply")
    for _, s in ipairs(net.sockets) do t.ok(s.closed, "every socket is closed") end

    local net2 = fake_net("10.0.0.9")
    local ok, err = pcall(Scan.run, { timeout = 1, listen_mdns = false },
      { emit = function() end, cancelled = function() error("the host went away") end }, net2)
    t.eq(ok, false); t.contains(tostring(err), "the host went away")
    t.ok(#net2.sockets > 0)
    for _, s in ipairs(net2.sockets) do t.ok(s.closed, "closed although the scan raised") end
  end)

  t.test("an unreadable UPnP description is a failed description, not a raise on the main thread", function()
    local Transport = require("modules.web.transport")
    local Http = require("modules.web.http")
    local Ssdp = require("modules.iot.discovery.ssdp")
    local body = "<root><device><friendlyName>&#x7fffffff;</friendlyName></device></root>"
    local fake = Transport.fake(function() return { status = 200, headers = {}, body = body } end)
    local function scan_with()
      local scan = assert(Discovery.scan({ jobs = Jobs.new({ threads = false }), http = Http.new({ transport = fake }),
        timeout = 0.05, protocols = {} }))
      scan:observe({ protocol = "upnp", ip = "10.0.0.4", location = "http://10.0.0.4/d.xml", st = "upnp:rootdevice" })
      return scan, pcall(scan.update, scan)
    end
    local scan, ok, err = scan_with()
    t.ok(ok, tostring(err)); t.ok(scan.done); t.eq(#scan.failed_descriptions, 0)
    local real = Ssdp.description
    Ssdp.description = function() error("broken parser") end
    scan, ok, err = scan_with()
    Ssdp.description = real
    t.ok(ok, tostring(err)); t.eq(#scan.failed_descriptions, 1)
    t.contains(scan.failed_descriptions[1].error, "broken parser")
  end)

  t.test("on a worker thread, against responders on 127.0.0.1", function()
    local ok, socket = pcall(require, "socket")
    if not ok then return t.skip("no LuaSocket") end
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local responders, targets = {}, {}
    for _, protocol in ipairs({ "onvif", "upnp", "mdns" }) do
      local s = assert(socket.udp4 and socket.udp4() or socket.udp())
      assert(s:setsockname("127.0.0.1", 0))
      s:settimeout(0)
      local _, port = s:getsockname()
      responders[#responders + 1] = { sock = s, protocol = protocol }
      targets[protocol] = { host = "127.0.0.1", port = tonumber(port) }
    end
    local scan = assert(Discovery.scan({ jobs = jobs, timeout = 0.6, targets = targets, describe = false }))
    local answered, grew = 0, 0
    local deadline = socket.gettime() + 8
    while not scan.done and socket.gettime() < deadline do
      for _, r in ipairs(responders) do
        local data, ip, port = r.sock:receivefrom()
        if data then
          local reply = answer(r.protocol, data, "127.0.0.1")
          if reply then r.sock:sendto(reply, ip, port); answered = answered + 1 end
        end
      end
      if scan:update() then grew = grew + 1 end
      socket.sleep(0.002)
    end
    for _, r in ipairs(responders) do r.sock:close() end
    jobs:shutdown()
    t.ok(scan.done, "the scan finished"); t.eq(scan.error, nil)
    t.ok(answered >= 3, "every responder heard a probe")
    t.ok(grew >= 1, "the list grew while the scan ran")
    t.eq(#scan.devices, 1, "three protocols, one address, one device")
    local d = scan.devices[1]
    t.eq(d.ip, "127.0.0.1")
    t.eq(table.concat(d.kinds, ","), "mdns:_http._tcp,onvif,upnp")
    t.eq(d.urls.onvif, "http://127.0.0.1:8000/onvif/device_service")
    t.eq(d.urls.http, "http://127.0.0.1:80/")
    t.eq(d.rtsp_guess.main, "rtsp://127.0.0.1:554/cam/realmonitor?channel=1&subtype=0")
    t.eq(scan.summary.sent.onvif, 4); t.eq(scan.summary.listening.mdns, false)
  end)
end
