-- Net: carry small messages between machines. The transport under `modules.core.lockstep`.
--
-- An endpoint sends plain tables to every other player and hands back what has arrived.
-- It never blocks, so it is safe to pump from the frame.
--
--   local Net = require("modules.core.net")
--
--   -- two machines, over LÖVE's built-in ENet (reliable, ordered UDP)
--   local endpoint, why = Net.host({ port = 22122, max_players = 4 })      -- this machine is player 1
--   local endpoint, why = Net.join({ address = "192.168.1.20:22122" })     -- .player is set once welcomed
--
--   -- each frame
--   for _, message in ipairs(endpoint:receive()) do
--     if message.type == "player_joined" then ... elseif message.type == "player_left" then ...
--     else session:receive(message) end
--   end
--   endpoint:send({ type = "chat", text = "gl hf" })
--   endpoint:close()                                                       -- on quit
--
--   -- one process, for tests and for trying a networked program alone
--   local hub = Net.loopback({ latency = 2 })       -- messages arrive 2 pumps late
--   local a, b = hub:endpoint(1), hub:endpoint(2)
--
-- The host relays: a message from one client goes to the host and to every other client.
-- The host numbers players as they connect (it is 1) and tells each its number.
--
-- This is for a few players on a LAN or a direct connection. It does no matchmaking, NAT
-- traversal or encryption, and it trusts every peer: do not expose a host to the internet
-- as it is.
--
-- Boundaries: an adapter over LÖVE's `enet` module. Messages are JSON-safe tables; it does
-- not look inside them beyond `type`. It moves messages and knows nothing about lockstep
-- or the program.
local json = require("modules.core.json")

local Net = {}

-- -- loopback -----------------------------------------------------------------

--- An in-memory network. opts.latency: how many `receive` calls a message waits (default 0).
function Net.loopback(opts)
  opts = opts or {}
  local hub = { latency = opts.latency or 0, endpoints = {}, sent = 0 }
  function hub:endpoint(player)
    local endpoint = { player = player, inbox = {}, open = true }
    function endpoint:send(message)
      if not self.open then return false end
      hub.sent = hub.sent + 1
      local text = json.encode(message)                  -- through JSON, as a real link would
      for id, other in pairs(hub.endpoints) do
        if id ~= self.player and other.open then
          other.inbox[#other.inbox + 1] = { wait = hub.latency, text = text }
        end
      end
      return true
    end
    function endpoint:receive()
      local out, kept = {}, {}
      for _, item in ipairs(self.inbox) do
        if item.wait <= 0 then out[#out + 1] = json.decode(item.text)
        else item.wait = item.wait - 1; kept[#kept + 1] = item end
      end
      self.inbox = kept
      return out
    end
    function endpoint:close() self.open = false; hub.endpoints[self.player] = nil end
    function endpoint:players()
      local ids = {}
      for id in pairs(hub.endpoints) do ids[#ids + 1] = id end
      table.sort(ids)
      return ids
    end
    hub.endpoints[player] = endpoint
    return endpoint
  end
  return hub
end

-- -- ENet ---------------------------------------------------------------------

local function enet_module()
  local ok, enet = pcall(require, "enet")
  if not ok then return nil, "LÖVE's enet module is not available" end
  return enet
end

local function decode(data)
  local ok, message = pcall(json.decode, data)
  if ok and type(message) == "table" then return message end
  return nil
end

--- Host a program. opts.port (default 22122), opts.max_players (default 4), opts.bind
--- (default "*": every interface; "127.0.0.1" for this machine only).
--- Returns the endpoint (player 1), or nil and why.
function Net.host(opts)
  opts = opts or {}
  local enet, why = enet_module()
  if not enet then return nil, why end
  local max = opts.max_players or 4
  local host = enet.host_create((opts.bind or "*") .. ":" .. tostring(opts.port or 22122), max - 1)
  if not host then return nil, "could not listen on port " .. tostring(opts.port or 22122) .. " (is it in use?)" end
  local endpoint = { player = 1, host = host, peers = {}, next_player = 2, open = true, role = "host" }

  function endpoint:send(message)
    if not self.open then return false end
    host:broadcast(json.encode(message))
    return true
  end

  function endpoint:receive()
    local out = {}
    while self.open do
      local event = host:service(0)
      if not event then break end
      local index = event.peer:index()
      if event.type == "connect" then
        local player = self.next_player
        self.next_player = player + 1
        self.peers[index] = { peer = event.peer, player = player }
        event.peer:send(json.encode({ type = "welcome", player = player, players = self:players() }))
        local joined = { type = "player_joined", player = player }
        host:broadcast(json.encode(joined))
        out[#out + 1] = joined
      elseif event.type == "disconnect" then
        local entry = self.peers[index]
        if entry then
          self.peers[index] = nil
          local left = { type = "player_left", player = entry.player }
          host:broadcast(json.encode(left))
          out[#out + 1] = left
        end
      elseif event.type == "receive" then
        local message = decode(event.data)
        if message then
          -- Relay to every other client, then hand it to the host's own program.
          for other, entry in pairs(self.peers) do
            if other ~= index then entry.peer:send(event.data) end
          end
          out[#out + 1] = message
        end
      end
    end
    return out
  end

  function endpoint:players()
    local ids = { 1 }
    for _, entry in pairs(self.peers) do ids[#ids + 1] = entry.player end
    table.sort(ids)
    return ids
  end

  function endpoint:close()
    if not self.open then return end
    self.open = false
    for _, entry in pairs(self.peers) do entry.peer:disconnect_now() end
    host:flush()
    host:destroy()
  end

  return endpoint
end

--- Join a host. opts.address ("host:port"). The endpoint's `player` is nil until the
--- host's welcome arrives (a `{ type = "welcome", player = n }` message from `receive`).
--- Returns the endpoint, or nil and why.
function Net.join(opts)
  opts = opts or {}
  local enet, why = enet_module()
  if not enet then return nil, why end
  if type(opts.address) ~= "string" then return nil, "Net.join needs opts.address (\"host:port\")" end
  local host = enet.host_create()
  if not host then return nil, "could not create a network host" end
  local ok, server = pcall(host.connect, host, opts.address)
  if not ok or not server then
    host:destroy()
    return nil, "could not connect to " .. opts.address
  end
  local endpoint = { player = nil, host = host, server = server, open = true, connected = false, role = "client", known = {} }

  function endpoint:send(message)
    if not self.open or not self.connected then return false end
    server:send(json.encode(message))
    return true
  end

  function endpoint:receive()
    local out = {}
    while self.open do
      local event = host:service(0)
      if not event then break end
      if event.type == "connect" then
        self.connected = true
      elseif event.type == "disconnect" then
        self.connected = false
        out[#out + 1] = { type = "disconnected" }
      elseif event.type == "receive" then
        local message = decode(event.data)
        if message then
          if message.type == "welcome" then
            self.player = message.player
            self.known = message.players or {}
          elseif message.type == "player_joined" and message.player == self.player then
            message = nil                                  -- our own arrival, echoed by the host
          end
          if message then out[#out + 1] = message end
        end
      end
    end
    return out
  end

  function endpoint:players() return self.known end

  function endpoint:close()
    if not self.open then return end
    self.open = false
    server:disconnect_now()
    host:flush()
    host:destroy()
  end

  return endpoint
end

return Net
