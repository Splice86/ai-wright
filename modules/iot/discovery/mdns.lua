-- Mdns: browse DNS-SD services over multicast DNS (what Bonjour / Avahi / Zeroconf
-- advertise: printers, Chromecasts, HomeKit, Home Assistant, MQTT brokers, web UIs).
--
--   local Mdns = require("modules.iot.discovery.mdns")
--   local browser = Mdns.browser({ "_http._tcp", "_googlecast._tcp" })
--   socket:sendto(browser:query(id), Mdns.ADDRESS, Mdns.PORT)       -- from any port: "legacy unicast"
--   for _, found in ipairs(browser:feed(Dns.decode(reply), from_ip)) do ... end
--   for _, q in ipairs(browser:follow_up()) do socket:sendto(Dns.query(id, q), ...) end
--   browser:flush()                      -- at the end: instances still missing an address
--
-- A query sent from an ephemeral port is answered by unicast to that port (RFC 6762 6.7),
-- so no socket on 5353 is needed. A responder usually puts the SRV, TXT and A records in the
-- same reply; when it does not, `follow_up` names the questions still to ask.
--
-- What `feed` returns, once per instance and again when it learns more:
--   { service = "_http._tcp", instance = "Room1 display", host = "room1.local",
--     port = 80, ip = "192.168.1.30", txt = { path = "/" } }
--
-- Boundaries: pure. Decoded messages in, plain tables out; the browser's state is its own.
local Dns = require("modules.iot.discovery.dns")

local Mdns = {}
Mdns.__index = Mdns

Mdns.ADDRESS = "224.0.0.251"
Mdns.PORT = 5353

--- The services browsed when none are named.
Mdns.DEFAULT_SERVICES = { "_http._tcp", "_rtsp._tcp", "_hap._tcp", "_home-assistant._tcp", "_mqtt._tcp",
  "_googlecast._tcp" }

local function lower(s) return s and s:lower() end

--- A browser for `services` (names without ".local"; default Mdns.DEFAULT_SERVICES).
function Mdns.browser(services)
  local self = setmetatable({
    services = {}, instances = {}, hosts = {}, asked = {}, emitted = {}, order = {},
  }, Mdns)
  for _, s in ipairs(services or Mdns.DEFAULT_SERVICES) do
    self.services[lower(s) .. ".local"] = s
  end
  return self
end

--- The browse query: one PTR question per service, QU bit set.
function Mdns:query(id)
  local names = {}
  for full in pairs(self.services) do names[#names + 1] = full end
  table.sort(names)
  return Dns.query(id or 0, names, true)
end

-- The service ("_http._tcp") an instance name belongs to, and the instance label.
function Mdns:split(instance_name)
  local labels = Dns.labels(instance_name)
  if #labels < 4 then return nil end
  local service_full = Dns.join({ unpack(labels, 2) }):lower()
  local service = self.services[service_full]
  if not service then return nil end
  return service, labels[1]
end

local function instance_of(self, name)
  local key = name:lower()
  local inst = self.instances[key]
  if not inst then
    local service, label = self:split(name)
    if not service then return nil end
    inst = { key = key, name = name, service = service, instance = label }
    self.instances[key] = inst
    self.order[#self.order + 1] = inst
  end
  return inst
end

local function snapshot(self, inst, fallback)
  local host = inst.host and self.hosts[inst.host:lower()]
  local ip = (host and host.ipv4) or fallback
  if not ip or not inst.port then return nil end
  local txt = {}
  for k, v in pairs(inst.txt or {}) do txt[k] = v end
  return { service = inst.service, instance = inst.instance, host = inst.host, port = inst.port, ip = ip, txt = txt }
end

local function signature(found)
  local keys = {}
  for k, v in pairs(found.txt) do keys[#keys + 1] = k .. "=" .. tostring(v) end
  table.sort(keys)
  return table.concat({ found.ip, tostring(found.port), found.host or "", table.concat(keys, ";") }, "|")
end

--- Feed one decoded message (nil is ignored) received from `from_ip`. Returns the instances
--- that became complete or changed.
function Mdns:feed(message, from_ip)
  local out = {}
  if not message or not message.qr then return out end
  local touched = {}
  for _, rr in ipairs(Dns.records(message)) do
    local name = rr.name
    if rr.type == "PTR" and self.services[name:lower()] and rr.target then
      local inst = instance_of(self, rr.target)
      if inst then touched[inst.key] = inst; inst.from = inst.from or from_ip end
    elseif rr.type == "SRV" then
      local inst = instance_of(self, name)
      if inst then
        inst.host, inst.port, inst.from = rr.target, rr.port, inst.from or from_ip
        touched[inst.key] = inst
      end
    elseif rr.type == "TXT" then
      local inst = instance_of(self, name)
      if inst then inst.txt = rr.txt; touched[inst.key] = inst end
    elseif rr.type == "A" or rr.type == "AAAA" then
      local host = self.hosts[name:lower()] or {}
      self.hosts[name:lower()] = host
      if rr.type == "A" then host.ipv4 = rr.address else host.ipv6 = host.ipv6 or rr.address end
      for _, inst in ipairs(self.order) do
        if inst.host and inst.host:lower() == name:lower() then touched[inst.key] = inst end
      end
    end
  end
  for _, inst in ipairs(self.order) do
    if touched[inst.key] then
      local found = snapshot(self, inst)
      if found then
        local sig = signature(found)
        if self.emitted[inst.key] ~= sig then
          self.emitted[inst.key] = sig
          out[#out + 1] = found
        end
      end
    end
  end
  return out
end

--- The questions still worth asking, each asked once: SRV and TXT for an instance seen only
--- by its PTR, A for a host with no address yet.
function Mdns:follow_up()
  local out = {}
  local function ask(name, t)
    local key = t .. " " .. name:lower()
    if self.asked[key] then return end
    self.asked[key] = true
    out[#out + 1] = { name = name, type = t, unicast = true }
  end
  for _, inst in ipairs(self.order) do
    if not inst.port then ask(inst.name, "SRV") end
    if not inst.txt then ask(inst.name, "TXT") end
    if inst.host and not (self.hosts[inst.host:lower()] or {}).ipv4 then ask(inst.host, "A") end
  end
  return out
end

--- At the end of a scan: instances that have a port but no address record, placed at the
--- address their answer came from.
function Mdns:flush()
  local out = {}
  for _, inst in ipairs(self.order) do
    if not self.emitted[inst.key] then
      local found = snapshot(self, inst, inst.from)
      if found then
        self.emitted[inst.key] = signature(found)
        out[#out + 1] = found
      end
    end
  end
  return out
end

return Mdns
