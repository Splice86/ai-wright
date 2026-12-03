-- List the devices on this LAN as JSON, for an agent or a person at a terminal.
--
--   love tools/discover                          every protocol, 3 s
--   love tools/discover --timeout 5              listen longer
--   love tools/discover --protocols onvif,mdns   some of them (onvif, upnp, mdns)
--   love tools/discover --no-describe            skip fetching UPnP description XML
--
-- Prints { devices = [...], summary = {...}, seconds } on stdout and exits 0 (1 when the
-- scan failed). The device shape is in modules/iot/discovery/devices.lua. It is a tool, not
-- a suite: `love . --test` never loads it. It sends only the discovery multicasts.

local source = love.filesystem.getSource()
local root = source:gsub("[/\\]tools[/\\]discover[/\\]?$", "")
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Discovery = require("modules.iot.discovery")
local json = require("modules.core.json")

local function option(args, name)
  for i = 1, #args do if args[i] == name then return args[i + 1] end end
  return nil
end

local function flag(args, name)
  for i = 1, #args do if args[i] == name then return true end end
  return false
end

-- Tables that are objects in JSON even when empty.
local OBJECTS = { urls = true, txt = true, sent = true, received = true, listening = true }
local function mark(value)
  if type(value) ~= "table" then return value end
  for k, v in pairs(value) do
    if type(v) == "table" then
      mark(v)
      if OBJECTS[k] then json.object(v) end
    end
  end
  return value
end

function love.load(args)
  args = args or arg or {}
  local protocols = nil
  local list = option(args, "--protocols")
  if list then
    protocols = {}
    for p in list:gmatch("[^,%s]+") do protocols[#protocols + 1] = p end
  end
  local devices, handle = Discovery.scan_blocking({
    timeout = tonumber(option(args, "--timeout")) or 3,
    protocols = protocols, describe = not flag(args, "--no-describe"),
  })
  if not devices then
    io.stderr:write("discover: " .. tostring(handle) .. "\n")
    love.event.quit(1)
    return
  end
  io.write(json.encode({
    devices = json.array(mark(devices)), summary = mark({ handle.summary or {} })[1], error = handle.error,
    failed_descriptions = json.array(handle.failed_descriptions), seconds = handle.seconds,
  }), "\n")
  io.flush()
  love.event.quit(handle.error and 1 or 0)
end
