-- modules.iot: connect a program to devices. Optional, and a sibling of `modules/core`, not part
-- of it: a program that talks to sensors, lights or switches copies `modules/iot` beside `core`;
-- a program that does not carries nothing.
--
--   local IoT = require("modules.iot")
--   local mqtt = IoT.mqtt.Client.new({ jobs = jobs, host = "192.168.1.10", client_id = "panel" })
--   local scan = IoT.discovery.scan({ jobs = jobs, timeout = 3 })   -- devices on the LAN
--
-- The pieces (see docs/IOT.md):
--   mqtt.Packet, mqtt.Topic, mqtt.Session, mqtt.Broker   pure Lua
--   mqtt.Link, mqtt.Client                               the host edge (socket, worker thread)
--   discovery (ONVIF, SSDP, mDNS)                        modules/iot/discovery/init.lua
--
-- Boundaries: this file only gives lazy access to the pieces. It holds no state.
local IoT = {}

local MQTT = {
  Packet = "modules.iot.mqtt.packet", Topic = "modules.iot.mqtt.topic", Session = "modules.iot.mqtt.session",
  Broker = "modules.iot.mqtt.broker", Link = "modules.iot.mqtt.link", Client = "modules.iot.mqtt.client",
}

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
IoT.mqtt = setmetatable({}, { __index = function(self, name)
  local path = MQTT[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })

-- `IoT.discovery` is modules/iot/discovery, loaded on first use like the rest.
setmetatable(IoT, { __index = function(self, name)
  if name ~= "discovery" then return nil end
  local module = require("modules.iot.discovery")
  rawset(self, name, module)
  return module
end })

return IoT
