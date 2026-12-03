# IoT: devices in the program

`modules/iot` connects a program to the devices around it: a temperature sensor shows up in the
world, a button on the wall fires an event, a lever in the program turns on a real lamp. It is
optional and separate from `modules/core`. A program that wants it copies `modules/iot` from the
toolkit repository into its own `modules/`; a program that does not carries nothing.

It also finds devices on the LAN (ONVIF cameras, UPnP, mDNS services): "Finding devices" below.

It speaks **MQTT 3.1.1** to a broker on the LAN (Mosquitto, the Home Assistant add-on, or any
other). It knows nothing about any program or any device: topics and payloads are the program's
business.

## The shape of it

```text
program ── commands ── Client ──Channels──  Link (worker thread) ── TCP ── broker ── devices
 (main thread)       receive()            Session (protocol)
                     publish()
```

- **The frame never waits on the network.** The connection lives on a worker thread
  (`docs/THREADING.md`). The program calls `client:receive()` once per frame and gets what has
  arrived; `publish` and `subscribe` return at once.
- **A device's message enters the program as a command**, at a defined point, so a replay does not
  depend on when the network delivered it. The program does this, in its update.
- **Everything is testable with no network and no broker.** `Broker` is an in-memory broker
  that speaks the same bytes; the protocol itself (`Session`) is pure.

## The quickest start

```lua
local Jobs = require("modules.core.jobs")
local MQTT = require("modules.iot.mqtt.client")

local jobs = Jobs.new()
local mqtt = assert(MQTT.new({
  jobs = jobs, host = "192.168.1.10", port = 1883, client_id = "lamp-panel",
  username = settings.mqtt_user, password = settings.mqtt_password,     -- omit for an open broker
  will = { topic = "program/panel/status", payload = "offline", retain = true },
}))
mqtt:subscribe("home/+/temperature")
mqtt:subscribe("home/door", 1)

-- every frame
jobs:update()
for _, e in ipairs(mqtt:receive()) do
  if e.type == "message" then
    commands:dispatch("device_reading", { topic = e.topic, value = e.payload })
  elseif e.type == "connected" then
    mqtt:publish("program/panel/status", "online", { retain = true })
  end
end

-- a rule decided the lamp goes on
mqtt:publish("home/lamp/set", "on", { qos = 1 })

-- on quit
mqtt:close()
jobs:shutdown()
```

## Events

`receive()` returns plain tables, in order:

| `type` | fields | when |
|---|---|---|
| `connected` | `session_present` | the broker accepted the connection |
| `message` | `topic`, `payload`, `qos`, `retain` | a device (or anyone) published to a subscribed topic |
| `subscribed` | `filter`, `qos` (nil when refused) | the broker answered a subscribe |
| `unsubscribed` | `filter` | |
| `delivered` | `topic`, `id` | the broker acknowledged a QoS 1 publish |
| `offline` | `reason`, `retry_in` | the connection dropped or could not be made; it retries |
| `refused` | `code`, `reason` | bad login, or not authorised: it stops, it does not retry |
| `overflow` | `dropped` | messages were dropped because the program did not call `receive` |
| `closed` | `reason` | the client is finished |

`client:status()` is `"connecting"`, `"online"`, `"offline"`, `"refused"` or `"closed"`.

## What it does

- **Subscribe** with wildcards: `+` is one level (`home/+/temperature`), `#` is the rest
  (`home/#`). Subscriptions are kept and sent again after every reconnect.
- **Publish** at QoS 0 (fire and forget) or QoS 1 (acknowledged, resent after a reconnect
  until acknowledged), with `retain` for state a newcomer should see (a lamp's state).
- **Offline** publishes wait for the next connection, up to `queue_limit` (256); past that
  the oldest are dropped.
- **Keep-alive**: an idle connection is pinged every `keepalive` seconds (30); a broker
  that stops answering is noticed within two keepalives.
- **Reconnect** with backoff from `reconnect_min` (1 s) doubling to `reconnect_max` (30 s).
- **Will**: a message the broker publishes if the program vanishes without closing
  (a crash, a pulled cable). `close()` does not send it.
- Payloads are bytes. For structured data use `modules.core.json` on both ends.
- **Size**: a packet from the broker larger than `max_packet` (1 MiB) ends the connection
  (`offline`, with a reason that says so) before it is buffered; it then reconnects.

Not supported: QoS 2, TLS (`mqtts://`, port 8883), MQTT 5, persistent
sessions (`clean = false` is sent, but the client keeps no state on disk).

## Without a broker

```lua
local Broker = require("modules.iot.mqtt.broker")
local Link = require("modules.iot.mqtt.link")
local MQTT = require("modules.iot.mqtt.client")

local broker = Broker.new()                                -- users = { name = password } to require a login
local mqtt = MQTT.new({ link = Link.new({ connect = broker.connect, client_id = "test" }),
  clock = function() return now end })                     -- in-process: stepped by receive()
broker:publish("home/room1/temperature", "21.5")         -- a device speaks
broker.published                                           -- what the program sent
broker:drop_all()                                          -- the network goes down
```

The same in-process client is how a suite tests a program's device rules: no thread, no socket,
no timing. `modules/iot/tests/` has examples of every path.

## Finding devices

`modules/iot/discovery` lists what is on the LAN so nobody has to type an address: IP
cameras that speak ONVIF, UPnP devices (hubs, TVs, routers, many cameras) and services
advertised over mDNS / DNS-SD (Chromecast, HomeKit, Home Assistant, MQTT brokers, web UIs).

```lua
local Discovery = require("modules.iot.discovery")      -- or require("modules.iot").discovery

local scan = Discovery.scan({ jobs = jobs, timeout = 3 })   -- returns at once

-- every frame
scan:update()
for _, device in ipairs(scan.devices) do ... end            -- grows as answers arrive
if scan.done then ... end                                    -- scan.error if it failed

scan:cancel()                                                -- the screen closed
```

The multicasts are sent and the answers heard on a worker thread for `timeout` seconds;
`scan.devices` is rebuilt on the main thread whenever something new arrives (`update`
returns true then, and `scan.version` goes up). When `modules/web` is present, the UPnP
description XML behind each `LOCATION` is fetched with `modules.web.http` and merged in
(`describe = false` skips it); `scan.done` waits for those fetches too.

Options: `protocols` (`{ "onvif", "upnp", "mdns" }`, the default), `services` (the mDNS
types to browse; default `_http._tcp`, `_rtsp._tcp`, `_hap._tcp`, `_home-assistant._tcp`,
`_mqtt._tcp`, `_googlecast._tcp`), `describe`, `http`, `describe_timeout` (3 s).

A device is plain data, one per IP address:

```lua
{ ip = "192.168.1.64", name = "Camera 1", manufacturer = "Hikvision", model = "DS-2CD2043G2",
  kinds = { "mdns:_http._tcp", "onvif", "upnp" },                     -- sorted
  urls = { onvif = "http://192.168.1.64/onvif/device_service",         -- each only when known:
           description = "http://...", web = "http://...",             -- UPnP
           http = "http://192.168.1.64:80/", rtsp = ..., mqtt = ..., home_assistant = ... },   -- mDNS
  rtsp_guess = { guess = true, vendor = "Hikvision",
                 main = "rtsp://192.168.1.64:554/Streaming/Channels/101",
                 sub = "rtsp://192.168.1.64:554/Streaming/Channels/102", note = "..." },
  onvif = { xaddrs, types, name, hardware, location, profiles },      -- what each protocol said
  upnp = { server, targets, locations, device_type },
  mdns = { { service, instance, host, port, txt }... } }
```

The name comes from the UPnP friendly name, an mDNS name (`fn` in TXT, else the instance),
or the ONVIF name scope, in that order; the model and maker likewise from the description
first. Discovery reads no serial numbers, UDNs or MAC scopes; mDNS host and instance names
are kept as the device advertises them, and some makers put a serial in those.

### The camera's stream URL

Discovery finds a camera; it does not log in to it. The real RTSP URI comes from ONVIF
`GetStreamUri` (the Media service at `urls.onvif`), and that needs the camera's user and
password. It is not supported. Instead there is:

- `rtsp_guess`: when the maker is recognised (in the manufacturer, a name, the model, the
  SSDP `SERVER` header), the URL shape that maker documents, from
  `modules/iot/discovery/cameras.lua` (Reolink, Hikvision, Dahua, Amcrest). It is a
  **guess**, marked `guess = true`: an OEM rebrand, an NVR channel or another firmware can
  differ. Add the credentials (`rtsp://user:pass@host...`) from the player's settings and
  hand it to `modules/video` (`docs/VIDEO.md`); if it does not play, the guess was wrong.
- `urls.rtsp`: a device that advertises `_rtsp._tcp` over mDNS gives a real one.

To add a maker, add an entry to `cameras.lua`: data, no code.

### From a terminal

```sh
love tools/discover                          # every protocol, 3 s; JSON on stdout
love tools/discover --timeout 5 --protocols onvif,mdns --no-describe
```

`Discovery.scan_blocking(opts)` is the same scan, waited for: for tools and tests only,
never during play. It runs inline unless given `jobs`.

### What goes on the wire

Only discovery: two WS-Discovery Probes (`NetworkVideoTransmitter`, `Device`) to
239.255.255.250:3702, one SSDP `M-SEARCH ssdp:all` to 239.255.255.250:1900, one mDNS browse
query (QU bit) to 224.0.0.251:5353 from an ephemeral port, the SRV/TXT/A follow-up questions
it needs, each probe repeated once (UDP loses packets), and an HTTP GET of each UPnP
`LOCATION`. Answers come back to the sending socket by unicast. It also listens on 5353
(shared with Avahi and browsers, `SO_REUSEADDR`) for responders that answer the group. No
port scans, no logins.

What it cannot see: devices on another subnet or VLAN (multicast stays on the link), a
camera with ONVIF or UPnP switched off in its settings (common: many ship with ONVIF
discovery off), devices behind a Wi-Fi access point that filters multicast, and IPv6-only
devices.

### Testing without a network

The codecs are pure (`dns`, `wsd`, `ssdp`, `xml`, `mdns`, `devices`), so a suite feeds them
bytes. `Scan.run(args, ctx, net)` takes a fake `net` (udp, select, now) for an in-process
scan, and `targets = { onvif = { host = "127.0.0.1", port = p }, ... }` points a real scan at
fake responders on localhost. `modules/iot/tests/discovery_*_suite.lua` do all three.

## Security

- The password crosses to the worker and to the broker; it is never put in an event or a log.
  Keep it in the player's settings or the environment, never in a content file or the repo.
- Plain MQTT is unencrypted. It is for a broker on your own network. Do not point it at a
  broker on the internet.
- Anyone who can publish to a topic the program subscribes to can drive what it does: validate
  payloads in the command, as you would player input.

## The pieces

| Module | Kind | What |
|---|---|---|
| `mqtt.packet` | pure | MQTT 3.1.1 packets to bytes and back; an incremental reader |
| `mqtt.topic` | pure | check names and filters; match `+` and `#` |
| `mqtt.session` | pure | the client protocol: bytes and time in, bytes and events out |
| `mqtt.broker` | pure | an in-memory broker for tests |
| `mqtt.link` | adapter | the TCP connection, keep-alive and reconnect; the worker's job |
| `mqtt.client` | adapter | the program's handle: publish, subscribe, receive, status |
| `discovery` | adapter | the main-thread scan handle: merge, describe, `devices`, `done` |
| `discovery.scan` | adapter | the worker job: send the multicasts, listen, emit observations |
| `discovery.dns`, `.mdns` | pure | DNS messages with compression; a DNS-SD browser |
| `discovery.wsd`, `.ssdp`, `.xml` | pure | WS-Discovery probe and ProbeMatches; M-SEARCH, responses, descriptions |
| `discovery.devices` | pure | one record per IP, with the stream-URL guess |
| `discovery.cameras`, `.services` | data | URL shapes per camera maker; what each mDNS service gives |

`modules/iot/manifest.lua` lists them as data.
