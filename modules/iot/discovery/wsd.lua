-- Wsd: WS-Discovery as ONVIF devices (IP cameras, recorders) speak it. A Probe goes to
-- 239.255.255.250:3702 over UDP; each device answers the sender with a ProbeMatches.
--
--   local Wsd = require("modules.iot.discovery.wsd")
--   socket:sendto(Wsd.probe("uuid:...", "NetworkVideoTransmitter"), Wsd.ADDRESS, Wsd.PORT)
--   for _, match in ipairs(Wsd.parse(reply)) do
--     match.xaddrs     -- { "http://192.168.1.64:8000/onvif/device_service" }
--     match.types      -- { "dn:NetworkVideoTransmitter", "tds:Device" }
--     match.name, match.hardware, match.location   -- from the onvif:// scopes, or nil
--   end
--
-- Only the scopes that describe the device are kept (name, hardware, location, type,
-- profile). Scopes some vendors add with a MAC address or serial number are dropped, and so
-- is the endpoint UUID, which is often derived from the MAC.
--
-- Boundaries: pure. Strings in, tables out; no sockets.
local Xml = require("modules.iot.discovery.xml")

local Wsd = {}

Wsd.ADDRESS = "239.255.255.250"
Wsd.PORT = 3702

-- The type a probe asks for, by short name, with the namespace it lives in.
Wsd.TYPES = {
  NetworkVideoTransmitter = { prefix = "dn", ns = "http://www.onvif.org/ver10/network/wsdl" },
  Device = { prefix = "tds", ns = "http://www.onvif.org/ver10/device/wsdl" },
}

--- A Probe message. `message_id` is a "uuid:..." string; `kind` a key of Wsd.TYPES, or nil
--- to probe for every type (some devices answer only a typed probe, some only an untyped one).
function Wsd.probe(message_id, kind)
  local t = kind and Wsd.TYPES[kind]
  local ns = t and (' xmlns:' .. t.prefix .. '="' .. t.ns .. '"') or ""
  local types = t and ("<d:Types>" .. t.prefix .. ":" .. kind .. "</d:Types>") or ""
  return table.concat({
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope"',
    ' xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing"',
    ' xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"', ns, '>',
    '<e:Header><w:MessageID>', message_id, '</w:MessageID>',
    '<w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>',
    '<w:Action e:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action>',
    '</e:Header><e:Body><d:Probe>', types, '</d:Probe></e:Body></e:Envelope>',
  })
end

--- A random "uuid:..." for a probe's MessageID. `random(n)` returns 0..n-1 (default math.random).
function Wsd.message_id(random)
  random = random or function(n) return math.random(0, n - 1) end
  local hex = {}
  for i = 1, 32 do hex[i] = string.format("%x", random(16)) end
  local s = table.concat(hex)
  return "uuid:" .. s:sub(1, 8) .. "-" .. s:sub(9, 12) .. "-4" .. s:sub(14, 16) .. "-a" .. s:sub(18, 20) .. "-" .. s:sub(21, 32)
end

local function words(s)
  local out = {}
  for word in (s or ""):gmatch("%S+") do out[#out + 1] = word end
  return out
end

local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local KEPT = { name = true, hardware = true, location = true, type = true, profile = true }

--- The onvif:// scopes as fields: { name, hardware, location, scope_types = {...}, profiles = {...} }.
--- A scope's path is percent-decoded; a location's parts are joined with "/".
function Wsd.scopes(list)
  local out = { scope_types = {}, profiles = {} }
  local location = {}
  for _, scope in ipairs(list) do
    local key, rest = scope:match("^onvif://www%.onvif%.org/([^/]+)/?(.*)$")
    key = key and key:lower()
    if key and KEPT[key] and rest ~= "" then
      local value = unescape(rest)
      if key == "name" then out.name = out.name or value
      elseif key == "hardware" then out.hardware = out.hardware or value
      elseif key == "location" then location[#location + 1] = value
      elseif key == "type" then out.scope_types[#out.scope_types + 1] = value
      elseif key == "profile" then out.profiles[#out.profiles + 1] = value end
    end
  end
  if #location > 0 then out.location = table.concat(location, ", ") end
  return out
end

--- Every ProbeMatch in a reply: a list of { xaddrs, types, name?, hardware?, location?,
--- scope_types, profiles, relates_to? }. A reply that is not a ProbeMatches gives {}.
function Wsd.parse(text)
  local out = {}
  if type(text) ~= "string" then return out end
  local relates_to = Xml.first(text, "RelatesTo")
  for _, block in ipairs(Xml.blocks(text, "ProbeMatch")) do
    local match = Wsd.scopes(words(Xml.first(block, "Scopes")))
    match.xaddrs = words(Xml.first(block, "XAddrs"))
    match.types = words(Xml.first(block, "Types"))
    match.relates_to = relates_to
    out[#out + 1] = match
  end
  return out
end

return Wsd
