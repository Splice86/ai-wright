-- Merging discovery observations into one record per device, and the stream URL guesses.
local Devices = require("modules.iot.discovery.devices")
local F = require("modules.iot.tests.discovery_fixtures")
local Ssdp = require("modules.iot.discovery.ssdp")
local Wsd = require("modules.iot.discovery.wsd")

local function onvif(ip)
  local m = Wsd.parse(F.probe_matches(ip))[1]
  m.protocol, m.ip = "onvif", ip
  return m
end

local function has(list, value)
  for _, v in ipairs(list) do if v == value then return true end end
  return false
end

return function(t)
  t.test("an ONVIF camera alone: urls.onvif on its own address, and a marked RTSP guess", function()
    local set = Devices.new()
    t.ok(set:add(onvif("192.168.1.64")))
    t.eq(set:add(onvif("192.168.1.64")), false, "the same answer again changes nothing")
    local d = set:list()[1]
    t.eq(d.ip, "192.168.1.64"); t.eq(d.kinds[1], "onvif"); t.eq(#d.kinds, 1)
    t.eq(d.urls.onvif, "http://192.168.1.64:8000/onvif/device_service")
    t.eq(d.name, "Dahua"); t.eq(d.model, "IPC-EXAMPLE"); t.eq(d.manufacturer, "Dahua")
    t.eq(d.onvif.hardware, "IPC-EXAMPLE")
    local g = d.rtsp_guess
    t.ok(g and g.guess == true, "the stream URL is marked as a guess")
    t.eq(g.vendor, "Dahua")
    t.eq(g.main, "rtsp://192.168.1.64:554/cam/realmonitor?channel=1&subtype=0"); t.eq(g.sub, "rtsp://192.168.1.64:554/cam/realmonitor?channel=1&subtype=1")
  end)

  t.test("ONVIF, UPnP, a description and mDNS on one address merge into one device", function()
    local set = Devices.new()
    local ip = "192.168.1.64"
    set:add(onvif(ip))
    local r = Ssdp.parse(F.ssdp_response(ip))
    set:add({ protocol = "upnp", ip = ip, location = r.location, st = r.st, server = r.server })
    set:add({ protocol = "upnp", ip = ip, location = r.location, st = "urn:schemas-upnp-org:device:Basic:1", server = r.server })
    local about = Ssdp.description(F.description, r.location)
    about.protocol, about.ip, about.location = "upnp_description", ip, r.location
    set:add(about)
    set:add({ protocol = "mdns", ip = ip, service = "_http._tcp", instance = "Cam web", host = "cam.local", port = 80, txt = { path = "ui" } })
    set:add({ protocol = "mdns", ip = ip, service = "_rtsp._tcp", instance = "Cam", host = "cam.local", port = 554, txt = {} })
    local list = set:list()
    t.eq(#list, 1)
    local d = list[1]
    t.eq(table.concat(d.kinds, ","), "mdns:_http._tcp,mdns:_rtsp._tcp,onvif,upnp")
    t.eq(d.name, "Camera A & B", "the UPnP friendly name wins")
    t.eq(d.manufacturer, "Dahua"); t.eq(d.model, "IPC-EXAMPLE")
    t.eq(d.urls.description, "http://192.168.1.64:49152/rootDesc.xml")
    t.eq(d.urls.web, "http://192.168.1.64:49152/index.html")
    t.eq(d.urls.http, "http://192.168.1.64:80/ui")
    t.eq(d.urls.rtsp, "rtsp://192.168.1.64:554")
    t.eq(d.upnp.server, "Linux/4.19 UPnP/1.0 IpCam/1.0"); t.eq(#d.upnp.targets, 2)
    t.eq(#d.mdns, 2)
  end)

  t.test("mDNS services: names and models from TXT, URLs by service", function()
    local set = Devices.new()
    set:add({ protocol = "mdns", ip = "10.0.0.5", service = "_googlecast._tcp", instance = "Chromecast-0000", port = 8009,
      txt = { fn = "Living Room TV", md = "Chromecast" } })
    set:add({ protocol = "mdns", ip = "10.0.0.6", service = "_home-assistant._tcp", instance = "Home", port = 8123,
      txt = { base_url = "http://10.0.0.6:8123" } })
    set:add({ protocol = "mdns", ip = "10.0.0.7", service = "_mqtt._tcp", instance = "broker", port = 1883, txt = {} })
    local list = set:list()
    t.eq(list[1].name, "Living Room TV"); t.eq(list[1].model, "Chromecast"); t.eq(list[1].rtsp_guess, nil)
    t.eq(list[2].urls.home_assistant, "http://10.0.0.6:8123")
    t.eq(list[3].urls.mqtt, "mqtt://10.0.0.7:1883")
  end)

  t.test("the maker is recognised from any field; unknown makers get no guess", function()
    local set = Devices.new()
    set:add({ protocol = "mdns", ip = "10.0.0.20", service = "_http._tcp", instance = "HIKVISION DS-2CD2000 - X", port = 80, txt = {} })
    set:add({ protocol = "upnp", ip = "10.0.0.21", st = "upnp:rootdevice", server = "Linux UPnP/1.0 Amcrest/2.0", location = "http://10.0.0.21/d.xml" })
    set:add({ protocol = "onvif", ip = "10.0.0.22", xaddrs = {}, types = {}, name = "NoName Cam" })
    local list = set:list()
    t.eq(list[1].rtsp_guess.vendor, "Hikvision"); t.eq(list[1].manufacturer, "Hikvision")
    t.eq(list[1].rtsp_guess.main, "rtsp://10.0.0.20:554/Streaming/Channels/101")
    t.eq(list[2].rtsp_guess.vendor, "Amcrest")
    t.eq(list[2].rtsp_guess.sub, "rtsp://10.0.0.21:554/cam/realmonitor?channel=1&subtype=1")
    t.eq(list[3].rtsp_guess, nil); t.eq(list[3].manufacturer, nil)
  end)

  t.test("devices are sorted by address and the list is a fresh copy", function()
    local set = Devices.new()
    for _, ip in ipairs({ "192.168.1.100", "192.168.1.9", "10.0.0.1" }) do
      set:add({ protocol = "upnp", ip = ip, st = "upnp:rootdevice" })
    end
    local list = set:list()
    t.eq(list[1].ip, "10.0.0.1"); t.eq(list[2].ip, "192.168.1.9"); t.eq(list[3].ip, "192.168.1.100")
    list[1].kinds[1] = "changed"
    t.ok(has(set:list()[1].kinds, "upnp"), "changing a listed device does not change the set")
    t.eq(set:add({ protocol = "nonsense", ip = "1.1.1.1" }), false)
    t.eq(set:add({ protocol = "upnp" }), false, "no ip, no device")
  end)

  t.test("the guesses carry no credentials and every vendor has both streams", function()
    for _, cam in ipairs(require("modules.iot.discovery.cameras")) do
      t.ok(cam.vendor and cam.main and cam.sub and #cam.match > 0, "complete: " .. tostring(cam.vendor))
      t.ok(not cam.main:find("@", 1, true), "no user in " .. cam.vendor)
      t.contains(cam.main, "{host}")
    end
  end)
end
