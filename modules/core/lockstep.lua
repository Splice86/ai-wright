-- Lockstep: several players, one simulation, kept identical by sharing only the commands.
--
-- If every machine starts from the same seed and applies the same commands on the same
-- ticks, every machine has the same program. So the network carries commands, not state: a
-- few bytes per player per tick, however large the world is. This is the same property
-- `modules.core.replay` uses, live.
--
--   local Lockstep = require("modules.core.lockstep")
--   local session = Lockstep.new({ player = my_id, players = { 1, 2 }, delay = 3,
--     send = function(message) endpoint:send(message) end })       -- modules.core.net
--
--   -- input: never dispatch a command directly in a networked program
--   session:queue("move", { unit = 7, x = 120, y = 40 })
--
--   -- each frame
--   for _, message in ipairs(endpoint:receive()) do session:receive(message) end
--   -- each fixed step
--   local commands, waiting = session:advance()
--   if commands then
--     for _, c in ipairs(commands) do program_commands:dispatch(c.name, c.payload, { source = "player:" .. c.player, tick = c.tick }) end
--     sim:step(dt)
--     if session.tick % 60 == 0 then session:hash(session.tick, Replay.hash(sim:snapshot())) end
--   else
--     show("waiting for player " .. waiting[1])      -- do not step: everyone waits together
--   end
--
-- A command queued now applies `delay` ticks later, on every machine at once. That delay
-- is what hides the network: at 60 steps a second a delay of 3 is 50 ms. The simulation
-- only advances a tick when it holds every player's commands for it, so a slow link slows
-- everyone rather than splitting the program.
--
-- `session:hash` compares state fingerprints between machines. A difference sets
-- `session.desync`: the rules are not deterministic somewhere (a wall clock,
-- `math.random`, a hash table's order, a physics engine), and the tick tells you where to
-- start looking.
--
-- Boundaries: pure Lua, no love.*, no sockets. Messages are plain tables handed to a
-- `send` function and fed back through `receive`; `modules.core.net` moves them. It
-- knows nothing about the program's commands.
local json = require("modules.core.json")

local Lockstep = {}
Lockstep.__index = Lockstep

--- Where `a` (the payload) and `b` (its JSON round trip) differ, as a path, or nil.
local function differs(a, b, path)
  if type(a) ~= type(b) then return path end
  if type(a) ~= "table" then
    if a ~= b then return path end
    return nil
  end
  for key, value in pairs(a) do
    local found = differs(value, b[key], path .. "." .. tostring(key))
    if found then return found end
  end
  for key in pairs(b) do
    if a[key] == nil then return path .. "." .. tostring(key) end
  end
  return nil
end

--- The payload as every machine will see it: what JSON carries. Raises when that is not
--- the same value, because the machine that queued it would apply something else.
local function canonical(name, payload)
  if payload == nil then return nil end
  local ok, text = pcall(json.encode, payload)
  if not ok then error("Lockstep:queue(" .. tostring(name) .. "): the payload cannot be sent: " .. tostring(text), 3) end
  local copy = json.decode(text)
  local where = differs(payload, copy, "payload")
  if where then
    error("Lockstep:queue(" .. tostring(name) .. "): " .. where .. " does not survive JSON, so other machines would"
      .. " apply a different payload (string keys or dense lists only; no sparse number keys, NaN or functions)", 3)
  end
  return copy
end

--- opts.player (this machine's id), opts.players (every id in the program, this one
--- included), opts.delay (ticks between queueing and applying, default 2; at least 1),
--- opts.send(message): hand a message to every other player.
function Lockstep.new(opts)
  assert(type(opts) == "table" and opts.player ~= nil and type(opts.players) == "table", "Lockstep.new needs player and players")
  assert(type(opts.send) == "function", "Lockstep.new needs a send(message) function")
  local players = {}
  for index, id in ipairs(opts.players) do players[index] = id end
  table.sort(players)
  return setmetatable({
    player = opts.player, players = players, delay = math.max(1, opts.delay or 2), send = opts.send,
    tick = 0, sealed = -1, pending = {}, inputs = {}, hashes = {}, desync = nil, gone = {},
  }, Lockstep)
end

local function slot(self, tick)
  local entry = self.inputs[tick]
  if not entry then entry = {}; self.inputs[tick] = entry end
  return entry
end

--- Queue a local command. It applies `delay` ticks from now, on every machine. The payload
--- must be plain JSON data (string keys or dense lists): it raises otherwise, naming the
--- part that would change on the way. What is kept, sent and applied locally is the JSON
--- copy, so changing the table afterwards changes nothing.
function Lockstep:queue(name, payload)
  self.pending[#self.pending + 1] = { name = name, payload = canonical(name, payload) }
  return self
end

--- Seal this machine's commands for a tick and send them: once per tick, even when empty,
--- because "I did nothing on tick 40" is what lets the others pass tick 40.
local function seal(self)
  while self.sealed < self.tick do
    self.sealed = self.sealed + 1
    local target = self.sealed + self.delay
    local commands = self.pending
    self.pending = {}
    slot(self, target)[self.player] = commands
    self.send({ type = "input", tick = target, player = self.player, commands = commands })
  end
end

--- Take a message from another player (an "input" or a "hash"). Unknown types are ignored,
--- so a transport may carry its own messages on the same channel.
function Lockstep:receive(message)
  if type(message) ~= "table" then return false end
  if message.type == "input" and message.player ~= self.player then
    if message.tick >= self.tick then slot(self, message.tick)[message.player] = message.commands or {} end
    return true
  elseif message.type == "hash" and message.player ~= self.player then
    local mine = self.hashes[message.tick]
    if mine and mine ~= message.hash and not self.desync then
      self.desync = { tick = message.tick, mine = mine, theirs = message.hash, player = message.player }
    elseif not mine then
      -- Every peer's early hash is kept: with three players, the second may agree and the
      -- third not.
      local key = "peer:" .. message.tick
      local early = self.hashes[key]
      if not early then early = {}; self.hashes[key] = early end
      early[#early + 1] = { hash = message.hash, player = message.player }
    end
    return true
  end
  return false
end

--- The players whose commands for a tick have not arrived, sorted. Empty when ready.
function Lockstep:waiting_for(tick)
  local missing = {}
  if tick < self.delay then return missing end              -- nobody could have queued anything yet
  local entry = self.inputs[tick] or {}
  for _, id in ipairs(self.players) do
    if entry[id] == nil and not (self.gone[id] and tick >= self.gone[id]) then missing[#missing + 1] = id end
  end
  return missing
end

--- Try to advance one tick. Returns the commands to apply now, in an order that is the
--- same on every machine (by player id, then the order queued), each as
--- { name, payload, player, tick }. When a player's commands are missing it returns nil
--- and the list of players being waited for: do not step the simulation.
function Lockstep:advance()
  seal(self)
  local missing = self:waiting_for(self.tick)
  if #missing > 0 then return nil, missing end
  local tick = self.tick
  local out = {}
  local entry = self.inputs[tick] or {}
  for _, id in ipairs(self.players) do
    for _, command in ipairs(entry[id] or {}) do
      out[#out + 1] = { name = command.name, payload = command.payload, player = id, tick = tick }
    end
  end
  self.inputs[tick] = nil
  self.tick = tick + 1
  return out
end

--- Tell the others what this machine's state hashed to after `tick` steps, and compare
--- with what they said. A mismatch sets `session.desync = { tick, mine, theirs, player }`.
function Lockstep:hash(tick, hash)
  self.hashes[tick] = hash
  local early = self.hashes["peer:" .. tick]
  if early then
    self.hashes["peer:" .. tick] = nil
    for _, peer in ipairs(early) do
      if peer.hash ~= hash and not self.desync then
        self.desync = { tick = tick, mine = hash, theirs = peer.hash, player = peer.player }
      end
    end
  end
  self.hashes[tick - 600] = nil                              -- hashes are checked soon or never
  self.send({ type = "hash", tick = tick, player = self.player, hash = hash })
  return self.desync == nil
end

--- A player has left: from `tick` on (default: now), nobody waits for them. Every machine
--- must be told the same tick, or they will disagree about that player's last commands.
function Lockstep:drop(player, tick)
  self.gone[player] = tick or self.tick
  return self
end

return Lockstep
