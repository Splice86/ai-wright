-- Scan: the worker side of device discovery. It sends the discovery multicasts (WS-Discovery,
-- SSDP, mDNS), listens for `timeout` seconds and emits each thing it hears as an observation
-- for `modules.iot.discovery.devices`. This is the only file in modules/iot/discovery that
-- opens a socket.
--
-- It runs as a job, started by `modules.iot.discovery` (Discovery.scan):
--
--   jobs:run("modules.iot.discovery.scan", "run", { timeout = 3, protocols = { "onvif", "upnp", "mdns" } },
--     { timeout = 8, on_progress = function(observation) set:add(observation) end })
--
-- Observations arrive through `ctx.emit` while the scan runs, so a list can grow on screen.
-- The job's result is a summary: { sent = { onvif = n, ... }, received = { ... },
-- observations = n, errors = { "mdns: ..." }, listening = { mdns = true|false },
-- rejected = { upnp = n, ... } (replies that could not be read; the first of each protocol
-- is also in errors) }. Every socket is closed before the job returns or raises.
--
-- What it sends, and nothing else: two WS-Discovery Probes (for NetworkVideoTransmitter and
-- Device) to 239.255.255.250:3702, one SSDP M-SEARCH to 239.255.255.250:1900, one mDNS
-- browse query to 224.0.0.251:5353 and the follow-up SRV/TXT/A questions it needs; each
-- probe is sent a second time after `resend` seconds, because UDP may lose the first.
--
-- args: timeout (seconds, default 3), protocols (default all three), services (mDNS service
-- types, default Mdns.DEFAULT_SERVICES), st and mx (the SSDP search target and spread),
-- targets = { onvif = { host, port }, upnp = {...}, mdns = {...} } to send somewhere other
-- than the multicast groups (the suite's fake responders on 127.0.0.1), listen_mdns (also
-- hear multicast mDNS answers on port 5353, default true when mDNS targets the group),
-- resend (seconds, default a third of the timeout, at most 1).
--
-- In-process, for tests: `Scan.run(args, ctx, net)` with `net = { udp, select, now }` faking
-- LuaSocket (see `Scan.socket_net`).
--
-- Boundaries: an adapter. Messages are built and read by the pure modules beside it.
local Dns = require("modules.iot.discovery.dns")
local Mdns = require("modules.iot.discovery.mdns")
local Ssdp = require("modules.iot.discovery.ssdp")
local Wsd = require("modules.iot.discovery.wsd")

local Scan = {}

Scan.PROTOCOLS = { "onvif", "upnp", "mdns" }

local GROUPS = {
  onvif = { host = Wsd.ADDRESS, port = Wsd.PORT },
  upnp = { host = Ssdp.ADDRESS, port = Ssdp.PORT },
  mdns = { host = Mdns.ADDRESS, port = Mdns.PORT },
}

--- The real network: LÖVE's bundled LuaSocket.
function Scan.socket_net()
  local socket = require("socket")
  return {
    -- udp4, not udp: LuaSocket 3.0's udp() makes the OS socket only at bind time, so options
    -- set before that (reuseaddr for the shared 5353 listener) would fail.
    udp = function() return (socket.udp4 or socket.udp)() end,
    select = function(socks, seconds) return socket.select(socks, nil, seconds) end,
    now = socket.gettime,
  }
end

local function open(net, bind_port, errors, label)
  local sock, why = net.udp()
  if not sock then errors[#errors + 1] = label .. ": " .. tostring(why); return nil end
  if bind_port then
    pcall(sock.setoption, sock, "reuseaddr", true)
    pcall(sock.setoption, sock, "reuseport", true)
  end
  local ok, err = sock:setsockname("0.0.0.0", bind_port or 0)
  if not ok then
    sock:close()
    errors[#errors + 1] = label .. ": cannot bind: " .. tostring(err)
    return nil
  end
  sock:settimeout(0)
  pcall(sock.setoption, sock, "ip-multicast-ttl", 2)
  return sock
end

--- The job (see the top of this file). `net` defaults to Scan.socket_net().
function Scan.run(args, ctx, net)
  args = args or {}
  ctx = ctx or { emit = function() end, cancelled = function() return false end }
  net = net or Scan.socket_net()
  local timeout = tonumber(args.timeout) or 3
  local resend = tonumber(args.resend) or math.min(1, timeout / 3)
  local targets = args.targets or {}
  math.randomseed(tonumber(args.seed) or math.floor((net.now() % 1) * 1e6 + os.time()))

  local summary = { sent = {}, received = {}, rejected = {}, observations = 0, errors = {}, listening = {} }
  local errors = summary.errors
  local wanted = {}
  for _, p in ipairs(args.protocols or Scan.PROTOCOLS) do wanted[p] = true end

  local function emit(obs)
    summary.observations = summary.observations + 1
    ctx.emit(obs)
  end

  local socks, owner, probes = {}, {}, {}
  local function add_sock(sock, protocol)
    socks[#socks + 1] = sock
    owner[sock] = protocol
  end
  local function send(protocol, sock, bytes)
    local to = targets[protocol] or GROUPS[protocol]
    local ok, why = sock:sendto(bytes, to.host, to.port)
    if ok then summary.sent[protocol] = (summary.sent[protocol] or 0) + 1
    else errors[#errors + 1] = protocol .. ": send failed: " .. tostring(why) end
  end

  -- One socket per protocol, on an ephemeral port: each answer comes back to it.
  local sock_of = {}
  for _, protocol in ipairs(Scan.PROTOCOLS) do
    if wanted[protocol] then
      local sock = open(net, nil, errors, protocol)
      if sock then sock_of[protocol] = sock; add_sock(sock, protocol) end
    end
  end

  -- Everything after the sockets are open runs under pcall, so they are closed whatever
  -- happens, and the error is raised again after.
  local ok, err = pcall(function()
    local browser = Mdns.browser(args.services)
    local mdns_id = math.random(1, 65535)
    if sock_of.onvif then
      probes[#probes + 1] = { "onvif", Wsd.probe(Wsd.message_id(), "NetworkVideoTransmitter") }
      probes[#probes + 1] = { "onvif", Wsd.probe(Wsd.message_id(), "Device") }
    end
    if sock_of.upnp then probes[#probes + 1] = { "upnp", Ssdp.search(args.st, args.mx or math.min(2, timeout)) } end
    if sock_of.mdns then
      probes[#probes + 1] = { "mdns", browser:query(mdns_id) }
      -- Responders that ignore legacy unicast answer the group; hear them too, if we may bind 5353.
      local listen = args.listen_mdns
      if listen == nil then listen = targets.mdns == nil end
      summary.listening.mdns = false
      if listen then
        local sock = open(net, Mdns.PORT, {}, "mdns-listen")
        if sock then
          local ok = pcall(sock.setoption, sock, "ip-add-membership", { multiaddr = Mdns.ADDRESS, interface = "0.0.0.0" })
          if ok then add_sock(sock, "mdns"); summary.listening.mdns = true else sock:close() end
        end
      end
    end

    local function send_probes()
      for _, probe in ipairs(probes) do send(probe[1], sock_of[probe[1]], probe[2]) end
    end

    local seen = {}
    local function once(key)
      if seen[key] then return false end
      seen[key] = true
      return true
    end

    local function handle(protocol, data, ip)
      summary.received[protocol] = (summary.received[protocol] or 0) + 1
      if protocol == "onvif" then
        for _, match in ipairs(Wsd.parse(data)) do
          match.protocol, match.ip, match.relates_to = "onvif", ip, nil
          local key = "onvif|" .. ip .. "|" .. table.concat(match.xaddrs, " ")
          if once(key) then emit(match) end
        end
      elseif protocol == "upnp" then
        local reply = Ssdp.parse(data)
        if reply and (reply.status == 200 or reply.method == "NOTIFY") then
          local key = "upnp|" .. ip .. "|" .. tostring(reply.st) .. "|" .. tostring(reply.location)
          if once(key) then
            emit({ protocol = "upnp", ip = ip, location = reply.location, st = reply.st, server = reply.server })
          end
        end
      elseif protocol == "mdns" then
        local message = Dns.decode(data)
        for _, found in ipairs(browser:feed(message, ip)) do
          found.protocol = "mdns"
          emit(found)
        end
      end
    end

    local start = net.now()
    local deadline = start + timeout
    send_probes()
    local resent = resend <= 0 or resend >= timeout

    while not ctx.cancelled() do
      local now = net.now()
      if now >= deadline then break end
      if not resent and now - start >= resend then send_probes(); resent = true end
      local readable = net.select(socks, math.min(0.05, deadline - now))
      for _, sock in ipairs(readable or {}) do
        local protocol = owner[sock]
        for _ = 1, 64 do
          local data, ip = sock:receivefrom()
          if not data then break end
          if protocol then
            -- One malformed reply is that device's problem, not the scan's: note it, go on.
            local handled, why = pcall(handle, protocol, data, ip)
            if not handled then
              summary.rejected[protocol] = (summary.rejected[protocol] or 0) + 1
              if summary.rejected[protocol] == 1 then
                errors[#errors + 1] = protocol .. ": bad reply from " .. tostring(ip) .. ": " .. tostring(why)
              end
            end
          end
        end
      end
      if sock_of.mdns then
        local questions = browser:follow_up()
        for i = 1, #questions, 16 do
          send("mdns", sock_of.mdns, Dns.query(mdns_id, { unpack(questions, i, math.min(#questions, i + 15)) }))
        end
      end
    end

    for _, found in ipairs(browser:flush()) do
      found.protocol = "mdns"
      emit(found)
    end
  end)
  for _, sock in ipairs(socks) do pcall(sock.close, sock) end
  if not ok then error(err, 0) end
  return summary
end

return Scan
