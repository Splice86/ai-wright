-- Ssdp: UPnP's discovery. An M-SEARCH goes to 239.255.255.250:1900 over UDP; each device
-- (camera, hub, TV, router, speaker) answers the sender with an HTTP-style response whose
-- LOCATION header points to an XML description of the device.
--
--   local Ssdp = require("modules.iot.discovery.ssdp")
--   socket:sendto(Ssdp.search("ssdp:all", 2), Ssdp.ADDRESS, Ssdp.PORT)
--   local reply = Ssdp.parse(datagram)       -- { location, st, usn, server, headers } | nil
--   local about = Ssdp.description(xml, reply.location)
--   about.friendly_name, about.manufacturer, about.model_name, about.presentation_url
--
-- A description's serial number and UDN are not read: they identify the unit, not the kind.
--
-- Boundaries: pure. Strings in, tables out; no sockets, no HTTP.
local Xml = require("modules.iot.discovery.xml")

local Ssdp = {}

Ssdp.ADDRESS = "239.255.255.250"
Ssdp.PORT = 1900

--- An M-SEARCH request for search target `st` (default "ssdp:all"); devices spread their
--- answers over `mx` seconds (default 2, 1..5).
function Ssdp.search(st, mx)
  return table.concat({
    "M-SEARCH * HTTP/1.1",
    "HOST: " .. Ssdp.ADDRESS .. ":" .. Ssdp.PORT,
    'MAN: "ssdp:discover"',
    "MX: " .. tostring(math.max(1, math.min(5, math.floor(mx or 2)))),
    "ST: " .. (st or "ssdp:all"),
    "", "",
  }, "\r\n")
end

--- One response (or NOTIFY) datagram as { status, method, headers (lowercase names),
--- location, st, usn, server }, or nil and why when it is not SSDP.
function Ssdp.parse(text)
  if type(text) ~= "string" then return nil, "not a string" end
  local first, rest = text:match("^([^\r\n]*)\r?\n(.*)$")
  if not first then return nil, "no header lines" end
  local reply = { headers = {} }
  local status = first:match("^HTTP/1%.%d%s+(%d+)")
  if status then reply.status = tonumber(status)
  else
    local method = first:match("^([%u%-]+)%s+%*%s+HTTP/1%.%d")
    if not method then return nil, "not an SSDP message" end
    reply.method = method
  end
  for line in rest:gmatch("([^\r\n]*)\r?\n?") do
    if line == "" then break end
    local name, value = line:match("^([^:]+):%s*(.-)%s*$")
    if name then reply.headers[name:lower()] = value end
  end
  local h = reply.headers
  reply.location, reply.st, reply.usn, reply.server = h.location, h.st or h.nt, h.usn, h.server
  return reply
end

local function origin(url)
  return url and url:match("^(%a[%w+.-]*://[^/]+)")
end

--- The URL `href` means when found in a description fetched from `base`.
function Ssdp.resolve(href, base)
  if not href or href == "" then return nil end
  if href:match("^%a[%w+.-]*://") then return href end
  local root = origin(base)
  if not root then return nil end
  if href:sub(1, 1) == "/" then return root .. href end
  local dir = base:match("^(.*/)") or (root .. "/")
  if dir:sub(1, #root) ~= root or #dir <= #root then dir = root .. "/" end
  return dir .. href
end

--- The fields of the root device in a description XML, as { friendly_name, manufacturer,
--- manufacturer_url, model_name, model_number, model_description, device_type,
--- presentation_url }. Missing fields are nil. `location` resolves a relative presentation URL.
function Ssdp.description(xml, location)
  if type(xml) ~= "string" then return {} end
  -- The root device's own fields come before its <deviceList> of embedded devices.
  local device = Xml.blocks(xml, "device")[1] or xml
  local own = device:match("^(.-)<[%w_%-]*:?deviceList[%s>]") or device
  local base = Xml.first(xml, "URLBase")
  local function field(name)
    local v = Xml.first(own, name)
    if v == "" then return nil end
    return v
  end
  return {
    friendly_name = field("friendlyName"), manufacturer = field("manufacturer"),
    manufacturer_url = field("manufacturerURL"), model_name = field("modelName"),
    model_number = field("modelNumber"), model_description = field("modelDescription"),
    device_type = field("deviceType"),
    presentation_url = Ssdp.resolve(field("presentationURL"), base ~= "" and base or location),
  }
end

return Ssdp
