-- Devices: merge what the discovery protocols heard into one record per device (by IP).
--
--   local Devices = require("modules.iot.discovery.devices")
--   local set = Devices.new()
--   set:add({ protocol = "onvif", ip = "192.168.1.64", xaddrs = { ... }, name = "Dahua" })
--   set:add({ protocol = "mdns", ip = "192.168.1.30", service = "_http._tcp", port = 80, ... })
--   set:list()     -- sorted by address:
--   -- { ip, name?, manufacturer?, model?, kinds = { "mdns:_http._tcp", "onvif", "upnp" },
--   --   urls = { onvif?, description?, web?, http?, rtsp?, mqtt?, home_assistant? },
--   --   rtsp_guess? = { guess = true, vendor, main, sub, note? },
--   --   onvif? = { xaddrs, types, name?, hardware?, location?, profiles },
--   --   upnp? = { server?, targets = { st... }, device_type?, locations = { ... } },
--   --   mdns? = { { service, instance, host, port, txt }... } }
--
-- Observations (what `modules.iot.discovery.scan` emits):
--   onvif             ip, xaddrs, types, name?, hardware?, location?, profiles?
--   upnp              ip, location?, st?, server?
--   upnp_description  ip, location, friendly_name?, manufacturer?, model_name?, model_number?,
--                     device_type?, presentation_url?
--   mdns              ip, service, instance, host?, port, txt
--
-- `rtsp_guess` is a GUESS from the maker's documented URL shape (`cameras.lua`), filled in
-- only when the maker is recognised. The real stream URI needs ONVIF GetStreamUri with the
-- camera's credentials; see docs/IOT.md, "Finding devices".
--
-- Boundaries: pure. Plain tables in, plain tables out; `list` builds fresh tables each call.
local Cameras = require("modules.iot.discovery.cameras")
local Services = require("modules.iot.discovery.services")

local Devices = {}
Devices.__index = Devices

--- An empty set. opts.cameras / opts.services replace the bundled data tables.
function Devices.new(opts)
  opts = opts or {}
  return setmetatable({ by_ip = {}, count = 0, version = 0,
    cameras = opts.cameras or Cameras, services = opts.services or Services }, Devices)
end

local function entry(self, ip)
  local e = self.by_ip[ip]
  if not e then
    e = { ip = ip, onvif = nil, upnp = {}, upnp_order = {}, descriptions = {}, desc_order = {}, mdns = {}, mdns_order = {} }
    self.by_ip[ip] = e
    self.count = self.count + 1
  end
  return e
end

local function union(list, more)
  local seen = {}
  for _, v in ipairs(list) do seen[v] = true end
  for _, v in ipairs(more or {}) do
    if not seen[v] then seen[v] = true; list[#list + 1] = v end
  end
  return list
end

local function same(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

--- Add one observation. Returns true when it changed what `list` would return.
function Devices:add(obs)
  if type(obs) ~= "table" or type(obs.ip) ~= "string" then return false end
  local e = entry(self, obs.ip)
  local changed = false
  local p = obs.protocol
  if p == "onvif" then
    local o = e.onvif
    if not o then
      o = { xaddrs = {}, types = {}, profiles = {} }
      e.onvif = o
      changed = true
    end
    local before = #o.xaddrs + #o.types + #o.profiles
    union(o.xaddrs, obs.xaddrs); union(o.types, obs.types); union(o.profiles, obs.profiles)
    if #o.xaddrs + #o.types + #o.profiles ~= before then changed = true end
    for _, k in ipairs({ "name", "hardware", "location" }) do
      if o[k] == nil and obs[k] ~= nil then o[k] = obs[k]; changed = true end
    end
  elseif p == "upnp" then
    local key = tostring(obs.st) .. "|" .. tostring(obs.location)
    if not e.upnp[key] then
      e.upnp[key] = { st = obs.st, location = obs.location, server = obs.server }
      e.upnp_order[#e.upnp_order + 1] = key
      changed = true
    end
  elseif p == "upnp_description" then
    local key = tostring(obs.location)
    local d = {}
    for k, v in pairs(obs) do if k ~= "protocol" and k ~= "ip" then d[k] = v end end
    if not e.descriptions[key] then e.desc_order[#e.desc_order + 1] = key end
    if not same(e.descriptions[key], d) then e.descriptions[key] = d; changed = true end
  elseif p == "mdns" then
    local key = tostring(obs.service) .. "|" .. tostring(obs.instance)
    local m = { service = obs.service, instance = obs.instance, host = obs.host, port = obs.port, txt = obs.txt or {} }
    if not e.mdns[key] then e.mdns_order[#e.mdns_order + 1] = key end
    if not same(e.mdns[key], m) then e.mdns[key] = m; changed = true end
  else
    return false
  end
  if changed then self.version = self.version + 1 end
  return changed
end

local function host_of(url)
  return url and url:match("^%a[%w+.-]*://%[?([^/%]:]+)")
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- Pick the highest-ranked candidate for a field.
local function best()
  local b = { value = nil, rank = -1 }
  function b.offer(value, rank)
    if value ~= nil and value ~= "" and rank > b.rank then b.value, b.rank = value, rank end
  end
  return b
end

--- The camera maker the device seems to be, from `cameras` data, or nil.
function Devices.vendor(cameras, haystack)
  local text = haystack:lower()
  for _, cam in ipairs(cameras) do
    for _, word in ipairs(cam.match or {}) do
      if text:find(word, 1, true) then return cam end
    end
  end
  return nil
end

local function guess(cam, ip)
  local function fill(url) return url and (url:gsub("{host}", ip)) end
  return { guess = true, vendor = cam.vendor, main = fill(cam.main), sub = fill(cam.sub), note = cam.note }
end

local function derive(self, e)
  local d = { ip = e.ip, kinds = {}, urls = {} }
  local name, maker, model = best(), best(), best()
  local kinds, words = {}, {}

  if e.onvif then
    local o = e.onvif
    kinds.onvif = true
    d.onvif = copy(o)
    for _, x in ipairs(o.xaddrs) do
      if host_of(x) == e.ip then d.urls.onvif = x; break end
    end
    d.urls.onvif = d.urls.onvif or o.xaddrs[1]
    name.offer(o.name, 1)
    model.offer(o.hardware, 2)
    words[#words + 1] = o.name
    words[#words + 1] = o.hardware
  end

  if #e.upnp_order > 0 then
    kinds.upnp = true
    local u = { targets = {}, locations = {} }
    for _, key in ipairs(e.upnp_order) do
      local r = e.upnp[key]
      u.server = u.server or r.server
      union(u.targets, { r.st })
      union(u.locations, { r.location })
    end
    words[#words + 1] = u.server
    d.upnp = u
    d.urls.description = u.locations[1]
  end

  for _, key in ipairs(e.desc_order) do
    local desc = e.descriptions[key]
    kinds.upnp = true
    d.upnp = d.upnp or { targets = {}, locations = { desc.location } }
    d.upnp.device_type = d.upnp.device_type or desc.device_type
    d.urls.description = d.urls.description or desc.location
    d.urls.web = d.urls.web or desc.presentation_url
    name.offer(desc.friendly_name, 3)
    maker.offer(desc.manufacturer, 3)
    model.offer(desc.model_name or desc.model_number, 3)
    words[#words + 1] = desc.manufacturer
    words[#words + 1] = desc.model_name
    words[#words + 1] = desc.friendly_name
  end

  if #e.mdns_order > 0 then
    d.mdns = {}
    for _, key in ipairs(e.mdns_order) do
      local m = e.mdns[key]
      d.mdns[#d.mdns + 1] = copy(m)
      kinds["mdns:" .. m.service] = true
      local s = self.services[m.service] or {}
      name.offer(s.name and m.txt[s.name], 3)
      name.offer(m.instance, 2)
      model.offer(s.model and m.txt[s.model], 2)
      words[#words + 1] = m.instance
      if s.url and not d.urls[s.url] then
        local base = s.base and type(m.txt[s.base]) == "string" and m.txt[s.base] or nil
        if base and base:match("^%a[%w+.-]*://") then
          d.urls[s.url] = base
        elseif s.scheme then
          local path = s.path and type(m.txt[s.path]) == "string" and m.txt[s.path] or ""
          if path ~= "" and path:sub(1, 1) ~= "/" then path = "/" .. path end
          d.urls[s.url] = s.scheme .. "://" .. e.ip .. ":" .. tostring(m.port) .. path
        end
      end
    end
  end

  local haystack = {}
  for _, w in ipairs(words) do if type(w) == "string" then haystack[#haystack + 1] = w end end
  local cam = Devices.vendor(self.cameras, table.concat(haystack, " "))
  if cam then
    maker.offer(cam.vendor, 1)
    d.rtsp_guess = guess(cam, e.ip)
  end

  d.name, d.manufacturer, d.model = name.value, maker.value, model.value
  for kind in pairs(kinds) do d.kinds[#d.kinds + 1] = kind end
  table.sort(d.kinds)
  return d
end

local function ip_key(ip)
  local a, b, c, dd = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then return string.format("~%s", ip) end
  return string.format("%03d.%03d.%03d.%03d", tonumber(a), tonumber(b), tonumber(c), tonumber(dd))
end

--- Every device, sorted by address. Fresh tables: the caller may keep or change them.
function Devices:list()
  local ips = {}
  for ip in pairs(self.by_ip) do ips[#ips + 1] = ip end
  table.sort(ips, function(x, y) return ip_key(x) < ip_key(y) end)
  local out = {}
  for i, ip in ipairs(ips) do out[i] = derive(self, self.by_ip[ip]) end
  return out
end

return Devices
