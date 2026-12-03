-- Machine-readable index of modules.iot, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.iot.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (network, files, processes, threads)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "iot"

Manifest.modules = {
  {
    name = "iot", path = "modules/iot/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: lazy access to the IoT pieces (IoT.mqtt.Client and the rest, IoT.discovery).",
    entry = "IoT.mqtt.Client / Session / Packet / Topic / Broker / Link; IoT.discovery.scan{...}",
    dependencies = { "none" }, tests = "modules/iot/tests/client_suite.lua",
  },
  {
    name = "iot.mqtt.packet", path = "modules/iot/mqtt/packet.lua", kind = "pure", deterministic = true,
    summary = "MQTT 3.1.1 control packets to bytes and back, with an incremental reader for a byte stream.",
    entry = "Packet.encode(p); Packet.decode(first, body); Packet.reader():feed(bytes) -> packets | nil, why",
    dependencies = { "none" }, tests = "modules/iot/tests/packet_suite.lua",
  },
  {
    name = "iot.mqtt.topic", path = "modules/iot/mqtt/topic.lua", kind = "pure", deterministic = true,
    summary = "Check topic names and filters, and match a filter (+, #) against a name.",
    entry = "Topic.name(s); Topic.filter(s); Topic.match(filter, name)",
    dependencies = { "none" }, tests = "modules/iot/tests/packet_suite.lua",
  },
  {
    name = "iot.mqtt.session", path = "modules/iot/mqtt/session.lua", kind = "pure", deterministic = true,
    summary = "The MQTT client protocol as a state machine: bytes and time in, bytes and events out; keep-alive, QoS 1, resubscribe and offline queue.",
    entry = "Session.new(opts); open(now); feed(bytes, now); tick(now); take(); closed(why); publish/subscribe/unsubscribe; disconnect()",
    dependencies = { "iot.mqtt.packet" }, tests = "modules/iot/tests/session_suite.lua",
  },
  {
    name = "iot.mqtt.broker", path = "modules/iot/mqtt/broker.lua", kind = "pure", deterministic = true,
    summary = "An in-memory MQTT broker for tests and for playing without devices: wildcards, QoS 0/1, retained, wills.",
    entry = "Broker.new{users=}; broker.connect; broker:publish(topic, payload, {qos, retain}); broker.published; drop_all()",
    dependencies = { "iot.mqtt.packet", "iot.mqtt.topic" }, tests = "modules/iot/tests/client_suite.lua",
  },
  {
    name = "iot.mqtt.link", path = "modules/iot/mqtt/link.lua", kind = "adapter", deterministic = false,
    summary = "One MQTT connection that stays up: LuaSocket TCP, reconnect with backoff; runs on a worker thread, talks through two Channels.",
    entry = "Link.run(args, ctx) (a job); Link.new(opts):command(cmd, now) / step(now) / close(); Link.tcp(host, port)",
    dependencies = { "iot.mqtt.session", "LuaSocket (bundled with LÖVE)" }, tests = "modules/iot/tests/link_suite.lua",
  },
  {
    name = "iot.mqtt.client", path = "modules/iot/mqtt/client.lua", kind = "adapter", deterministic = false,
    summary = "The program's non-blocking MQTT handle: publish, subscribe, receive() events once per frame, status().",
    entry = "Client.new{jobs=, host=, client_id=, ...} | Client.new{link=}; publish(topic, payload, {qos, retain}); subscribe(filter, qos); unsubscribe; receive(); status(); close()",
    dependencies = { "core.jobs", "iot.mqtt.link", "iot.mqtt.topic" }, tests = "modules/iot/tests/client_suite.lua",
  },
  {
    name = "iot.discovery", path = "modules/iot/discovery/init.lua", kind = "adapter", deterministic = false,
    summary = "Find devices on the LAN with no addresses typed: ONVIF cameras (WS-Discovery), UPnP (SSDP + description XML), mDNS / DNS-SD services; merged per IP, results grow as they arrive.",
    entry = "Discovery.scan{jobs=, timeout=3, protocols=, services=, describe=} -> handle: update() per frame, devices, done, error, cancel(); Discovery.scan_blocking(opts) (tools/tests only); CLI: love tools/discover",
    dependencies = { "core.jobs", "iot.discovery.scan", "iot.discovery.devices", "web.http (optional, for UPnP descriptions)" },
    tests = "modules/iot/tests/discovery_scan_suite.lua",
  },
  {
    name = "iot.discovery.scan", path = "modules/iot/discovery/scan.lua", kind = "adapter", deterministic = false,
    summary = "The worker job: send the WS-Discovery, SSDP and mDNS multicasts, listen for a timeout, emit each answer as an observation.",
    entry = "Scan.run(args, ctx[, net]) (a job); Scan.socket_net()",
    dependencies = { "iot.discovery.dns", "iot.discovery.mdns", "iot.discovery.ssdp", "iot.discovery.wsd", "LuaSocket (bundled with LÖVE)" },
    tests = "modules/iot/tests/discovery_scan_suite.lua",
  },
  {
    name = "iot.discovery.devices", path = "modules/iot/discovery/devices.lua", kind = "pure", deterministic = true,
    summary = "Merge observations into one record per IP: name, manufacturer, model, kinds, urls, and a marked RTSP guess for known camera makers.",
    entry = "Devices.new(); set:add(observation) -> changed; set:list(); Devices.vendor(cameras, text)",
    dependencies = { "iot.discovery.cameras", "iot.discovery.services" }, tests = "modules/iot/tests/discovery_devices_suite.lua",
  },
  {
    name = "iot.discovery.dns", path = "modules/iot/discovery/dns.lua", kind = "pure", deterministic = true,
    summary = "DNS messages to bytes and back for mDNS / DNS-SD: PTR, SRV, TXT, A, AAAA; name compression both ways; never raises on bad input.",
    entry = "Dns.encode(message); Dns.decode(bytes) -> message | nil, why; Dns.query(id, questions, unicast); Dns.records(m); Dns.labels(name)",
    dependencies = { "none" }, tests = "modules/iot/tests/discovery_parse_suite.lua",
  },
  {
    name = "iot.discovery.mdns", path = "modules/iot/discovery/mdns.lua", kind = "pure", deterministic = true,
    summary = "A DNS-SD browser: the browse query, then decoded answers in and complete service instances out, with the follow-up questions still to ask.",
    entry = "Mdns.browser(services); b:query(id); b:feed(message, from_ip); b:follow_up(); b:flush()",
    dependencies = { "iot.discovery.dns" }, tests = "modules/iot/tests/discovery_parse_suite.lua",
  },
  {
    name = "iot.discovery.wsd", path = "modules/iot/discovery/wsd.lua", kind = "pure", deterministic = true,
    summary = "WS-Discovery for ONVIF: build a Probe, parse ProbeMatches (XAddrs, Types, name/hardware/location scopes; MAC and serial scopes dropped).",
    entry = "Wsd.probe(message_id, kind); Wsd.message_id(); Wsd.parse(xml); Wsd.scopes(list)",
    dependencies = { "iot.discovery.xml" }, tests = "modules/iot/tests/discovery_parse_suite.lua",
  },
  {
    name = "iot.discovery.ssdp", path = "modules/iot/discovery/ssdp.lua", kind = "pure", deterministic = true,
    summary = "SSDP: the M-SEARCH request, response/NOTIFY headers, and the UPnP description XML's root device fields (no serial, no UDN).",
    entry = "Ssdp.search(st, mx); Ssdp.parse(datagram); Ssdp.description(xml, location); Ssdp.resolve(href, base)",
    dependencies = { "iot.discovery.xml" }, tests = "modules/iot/tests/discovery_parse_suite.lua",
  },
  {
    name = "iot.discovery.xml", path = "modules/iot/discovery/xml.lua", kind = "pure", deterministic = true,
    summary = "Just enough XML for discovery replies: element text by local name, any namespace prefix, entities and CDATA.",
    entry = "Xml.all(text, name); Xml.first(text, name); Xml.blocks(text, name); Xml.text(s)",
    dependencies = { "none" }, tests = "modules/iot/tests/discovery_parse_suite.lua",
  },
  {
    name = "iot.discovery.cameras", path = "modules/iot/discovery/cameras.lua", kind = "pure", deterministic = true,
    summary = "Data: RTSP URL shapes per camera maker (Reolink, Hikvision, Dahua, Amcrest), as GUESSES; the real URI needs ONVIF GetStreamUri with credentials.",
    entry = "require -> { { vendor, match, main, sub, note }... }",
    dependencies = { "none" }, tests = "modules/iot/tests/discovery_devices_suite.lua",
  },
  {
    name = "iot.discovery.services", path = "modules/iot/discovery/services.lua", kind = "pure", deterministic = true,
    summary = "Data: what each browsed mDNS service contributes (URL key and scheme, TXT keys for path, name, model).",
    entry = "require -> { [\"_http._tcp\"] = { url, scheme, path, base, name, model }... }",
    dependencies = { "none" }, tests = "modules/iot/tests/discovery_devices_suite.lua",
  },
}

return Manifest
