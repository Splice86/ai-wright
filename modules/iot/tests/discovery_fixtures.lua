-- Synthetic discovery replies for the discovery suites. Modelled on the shapes real devices
-- send; every name, address, UUID, serial and MAC here is made up.
local bit = require("bit")

local F = {}

--- A WS-Discovery ProbeMatches from an ONVIF camera at `host`.
function F.probe_matches(host, relates_to)
  return table.concat({
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<SOAP-ENV:Envelope xmlns:SOAP-ENV="http://www.w3.org/2003/05/soap-envelope"',
    ' xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing"',
    ' xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"',
    ' xmlns:dn="http://www.onvif.org/ver10/network/wsdl" xmlns:tds="http://www.onvif.org/ver10/device/wsdl">',
    '<SOAP-ENV:Header><wsa:MessageID>uuid:00000000-0000-4000-a000-000000000002</wsa:MessageID>',
    '<wsa:RelatesTo>', relates_to or "uuid:00000000-0000-4000-a000-000000000001", '</wsa:RelatesTo>',
    '<wsa:To SOAP-ENV:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</wsa:To>',
    '<wsa:Action SOAP-ENV:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/ProbeMatches</wsa:Action>',
    '</SOAP-ENV:Header><SOAP-ENV:Body><d:ProbeMatches><d:ProbeMatch>',
    '<wsa:EndpointReference><wsa:Address>urn:uuid:00000000-0000-4000-a000-0000000000aa</wsa:Address></wsa:EndpointReference>',
    '<d:Types>dn:NetworkVideoTransmitter tds:Device</d:Types>',
    '<d:Scopes>onvif://www.onvif.org/type/video_encoder onvif://www.onvif.org/Profile/Streaming ',
    'onvif://www.onvif.org/Profile/T onvif://www.onvif.org/name/Dahua ',
    'onvif://www.onvif.org/hardware/IPC-EXAMPLE onvif://www.onvif.org/location/country/Nowhere%20Land ',
    'onvif://www.onvif.org/location/city/Testville onvif://www.onvif.org/MAC/02:00:00:00:00:01 ',
    'onvif://www.onvif.org/serial/SYNTHETIC0001</d:Scopes>',
    '<d:XAddrs>http://', host, ':8000/onvif/device_service http://[fe80::1]:8000/onvif/device_service</d:XAddrs>',
    '<d:MetadataVersion>1</d:MetadataVersion></d:ProbeMatch></d:ProbeMatches></SOAP-ENV:Body></SOAP-ENV:Envelope>',
  })
end

--- An SSDP M-SEARCH response from a device at `host`.
function F.ssdp_response(host, st)
  return table.concat({
    "HTTP/1.1 200 OK",
    "CACHE-CONTROL: max-age=1800",
    "EXT:",
    "LOCATION: http://" .. host .. ":49152/rootDesc.xml",
    "SERVER: Linux/4.19 UPnP/1.0 IpCam/1.0",
    "ST: " .. (st or "upnp:rootdevice"),
    "USN: uuid:00000000-0000-4000-a000-0000000000bb::upnp:rootdevice",
    "", "",
  }, "\r\n")
end

--- A UPnP description with an embedded device (whose fields must not win).
F.description = [[<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <device>
    <deviceType>urn:schemas-upnp-org:device:Basic:1</deviceType>
    <friendlyName>Camera A &amp; B</friendlyName>
    <manufacturer>Dahua</manufacturer>
    <manufacturerURL>https://example.invalid/</manufacturerURL>
    <modelName>IPC-EXAMPLE</modelName>
    <modelNumber>100</modelNumber>
    <serialNumber>SYNTHETIC0001</serialNumber>
    <UDN>uuid:00000000-0000-4000-a000-0000000000bb</UDN>
    <presentationURL>/index.html</presentationURL>
    <deviceList>
      <device>
        <deviceType>urn:schemas-upnp-org:device:Embedded:1</deviceType>
        <friendlyName>Embedded part</friendlyName>
        <manufacturer>Someone else</manufacturer>
      </device>
    </deviceList>
  </device>
</root>]]

local function u16(n) return string.char(bit.rshift(n, 8), bit.band(n, 0xff)) end
local function u32(n) return u16(bit.rshift(n, 16)) .. u16(bit.band(n, 0xffff)) end

--- An mDNS response built byte by byte (not with the encoder under test), with name
--- compression in every record:
---   offset 12  _http._tcp.local              (question-less answer: PTR)
---   offset 40  Example._http._tcp.local      (PTR rdata: "Example" + pointer to 12)
---   SRV  Example... -> example-pi.local:8080 (target: "example-pi" + pointer to "local" at 23)
---   TXT  path=/ md=Pi
---   A    example-pi.local -> 192.168.1.30   (name: pointer to the SRV target at 68)
function F.mdns_response()
  local parts = {
    u16(0x1234), u16(0x8400), u16(0), u16(1), u16(0), u16(3),
    -- answer: PTR at offset 12
    "\5_http\4_tcp\5local\0", u16(12), u16(1), u32(4500), u16(10), "\7Example", u16(0xc00c),
    -- additional: SRV, name -> 40
    u16(0xc028), u16(33), u16(0x8001), u32(120), u16(6 + 13), u16(0), u16(0), u16(8080),
    "\10example-pi", u16(0xc017),
    -- TXT
    u16(0xc028), u16(16), u16(0x8001), u32(4500), u16(13), "\6path=/", "\5md=Pi",
    -- A, name -> 68
    u16(0xc044), u16(1), u16(0x8001), u32(120), u16(4), string.char(192, 168, 1, 30),
  }
  return table.concat(parts)
end

return F
