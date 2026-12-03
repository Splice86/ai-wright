local Commands = require("modules.core.commands")
local Lockstep = require("modules.core.lockstep")
local Net = require("modules.core.net")
local RNG = require("modules.core.rng")
local Replay = require("modules.core.replay")
local json = require("modules.core.json")

--- One machine: its own simulation, a session and an endpoint.
local function machine(hub, player, players, opts)
  opts = opts or {}
  local state = { x = 0, log = {} }
  local rng = RNG.new(99):stream("world")
  local commands = Commands.new({ state = state })
  commands:define("push", { apply = function(s, p) s.x = s.x + p.amount; s.log[#s.log + 1] = p.tag end })
  local endpoint = hub:endpoint(player)
  local self = { state = state, endpoint = endpoint, steps = 0, stalls = 0 }
  self.session = Lockstep.new({ player = player, players = players, delay = opts.delay or 2,
    send = function(message) endpoint:send(message) end })
  function self:frame()
    for _, message in ipairs(endpoint:receive()) do self.session:receive(message) end
    local list = self.session:advance()
    if not list then self.stalls = self.stalls + 1 return false end
    for _, c in ipairs(list) do commands:dispatch(c.name, c.payload, { source = "player:" .. c.player, tick = c.tick }) end
    state.x = state.x + rng:int(0, 3) + (opts.cheat and self.steps == 20 and 1 or 0)
    self.steps = self.steps + 1
    if self.steps % 10 == 0 then self.session:hash(self.steps, Replay.hash({ x = state.x, log = state.log })) end
    return true
  end
  return self
end

return function(t)
  t.test("two machines that share only commands end in the same state", function()
    local hub = Net.loopback()
    local a, b = machine(hub, 1, { 1, 2 }), machine(hub, 2, { 1, 2 })
    for frame = 1, 80 do
      if frame == 5 then a.session:queue("push", { amount = 10, tag = "a5" }) end
      if frame == 5 then b.session:queue("push", { amount = 3, tag = "b5" }) end
      if frame == 30 then b.session:queue("push", { amount = -4, tag = "b30" }) end
      a:frame(); b:frame()
    end
    t.ok(a.steps > 60 and b.steps > 60, "they advanced: " .. a.steps .. ", " .. b.steps)
    local steps = math.min(a.steps, b.steps)
    t.ok(math.abs(a.steps - b.steps) <= 1)
    t.eq(table.concat(a.state.log, ","), "a5,b5,b30", "same tick: ordered by player id on both machines")
    t.eq(table.concat(b.state.log, ","), "a5,b5,b30")
    t.eq(a.session.desync, nil); t.eq(b.session.desync, nil)
    t.ok(steps > 0)
  end)

  t.test("a command applies exactly `delay` ticks after it was queued", function()
    local sent = {}
    local session = Lockstep.new({ player = 1, players = { 1 }, delay = 3, send = function(message) sent[#sent + 1] = message end })
    session:queue("go", { n = 1 })
    local applied_at
    for _ = 1, 6 do
      for _, command in ipairs(session:advance()) do applied_at = command.tick end
    end
    t.eq(applied_at, 3)
    t.eq(sent[1].tick, 3); t.eq(#sent[1].commands, 1); t.eq(#sent[2].commands, 0, "an empty tick is still announced")
  end)

  t.test("a machine waits, without stepping, for the player it has not heard from", function()
    local hub = Net.loopback({ latency = 4 })
    local a, b = machine(hub, 1, { 1, 2 }, { delay = 2 }), machine(hub, 2, { 1, 2 }, { delay = 2 })
    for _ = 1, 40 do a:frame(); b:frame() end
    t.ok(a.stalls > 0, "with more latency than delay, it had to wait")
    t.ok(a.steps > 5, "but it still made progress")
    local _, waiting = Lockstep.new({ player = 1, players = { 1, 2, 3 }, delay = 1, send = function() end }):advance()
    t.eq(waiting, nil, "tick 0 needs nobody: nothing could have been queued yet")
    local alone = Lockstep.new({ player = 1, players = { 1, 2, 3 }, delay = 1, send = function() end })
    alone:advance()
    local list, missing = alone:advance()
    t.eq(list, nil); t.eq(table.concat(missing, ","), "2,3")
    alone:drop(2); alone:drop(3)
    t.ok(alone:advance(), "after the others are dropped it runs alone")
  end)

  t.test("machines that disagree find out, and on which tick", function()
    local hub = Net.loopback()
    local a, b = machine(hub, 1, { 1, 2 }), machine(hub, 2, { 1, 2 }, { cheat = true })
    for _ = 1, 60 do a:frame(); b:frame() end
    t.ok(a.session.desync or b.session.desync, "nobody noticed the divergence")
    local desync = a.session.desync or b.session.desync
    t.eq(desync.tick, 30, "state first differs after step 21; the first hash after that is tick 30")
    t.ok(desync.mine ~= desync.theirs)
  end)

  -- The queueing machine and the others must apply the same table: applying the Lua one while
  -- they get its JSON copy ({ [7] = true } arriving as { ["7"] = true }) is a desync.
  t.test("a payload that JSON would change is refused when queued, naming the part", function()
    local session = Lockstep.new({ player = 1, players = { 1, 2 }, send = function() end })
    local ok, err = pcall(session.queue, session, "select", { units = { [7] = true, [12] = true } })
    t.eq(ok, false)
    t.contains(tostring(err), "payload.units.")
    t.contains(tostring(err), "does not survive JSON")
    t.eq(pcall(session.queue, session, "bad", { value = 0 / 0 }), false, "NaN arrives as null")
    t.eq(pcall(session.queue, session, "ok", { ids = { 7, 12 }, name = "x", at = { x = 1.25 } }), true)
  end)

  t.test("every machine, the queueing one included, applies the same payload", function()
    local hub = Net.loopback()
    local ea, eb = hub:endpoint(1), hub:endpoint(2)
    local a = Lockstep.new({ player = 1, players = { 1, 2 }, delay = 1, send = function(m) ea:send(m) end })
    local b = Lockstep.new({ player = 2, players = { 1, 2 }, delay = 1, send = function(m) eb:send(m) end })
    local payload = { ids = { 7, 12 }, pos = { x = 0.1 } }
    a:queue("select", payload)
    payload.ids[1] = 99                                  -- changed after queueing: nobody sees it
    local seen = {}
    for _ = 1, 4 do
      for _, m in ipairs(ea:receive()) do a:receive(m) end
      for _, m in ipairs(eb:receive()) do b:receive(m) end
      for name, session in pairs({ a = a, b = b }) do
        for _, c in ipairs(session:advance() or {}) do seen[name] = json.encode(c.payload) end
      end
    end
    t.ok(seen.a ~= nil and seen.b ~= nil, "both applied it")
    t.eq(seen.a, seen.b)
    t.eq(seen.a, '{"ids":[7,12],"pos":{"x":0.1}}')
  end)

  -- Early peer hashes are kept per player, not one per tick: with three players the second
  -- peer's hash must not overwrite the first's and hide a desync against the first.
  t.test("with three players, an early hash from each peer is compared", function()
    local session = Lockstep.new({ player = 1, players = { 1, 2, 3 }, send = function() end })
    session:receive({ type = "hash", tick = 10, player = 2, hash = "bad" })
    session:receive({ type = "hash", tick = 10, player = 3, hash = "good" })
    t.eq(session:hash(10, "good"), false)
    t.eq(session.desync and session.desync.player, 2)
    t.eq(session.desync and session.desync.theirs, "bad")
  end)

  t.test("a loopback endpoint delivers to the others only, and stops when closed", function()
    local hub = Net.loopback()
    local a, b, c = hub:endpoint(1), hub:endpoint(2), hub:endpoint(3)
    a:send({ type = "chat", text = "hi" })
    t.eq(#a:receive(), 0); t.eq(b:receive()[1].text, "hi"); t.eq(c:receive()[1].text, "hi")
    t.eq(table.concat(a:players(), ","), "1,2,3")
    c:close()
    a:send({ type = "chat", text = "again" })
    t.eq(#b:receive(), 1); t.eq(#c:receive(), 0)
    t.eq(c:send({}), false)
  end)

  t.test("two real ENet endpoints on this machine exchange messages through the host", function()
    if not pcall(require, "enet") then t.skip("needs LÖVE's enet module") end
    if not (love and love.timer) then t.skip("needs love.timer") end
    local host, why = Net.host({ port = 28431, bind = "127.0.0.1", max_players = 3 })
    if not host then t.skip("could not listen on port 28431: " .. tostring(why)) end
    local one = assert(Net.join({ address = "127.0.0.1:28431" }))
    local two = assert(Net.join({ address = "127.0.0.1:28431" }))
    local heard = { host = {}, one = {}, two = {} }
    local function has(list, kind) for _, m in ipairs(list) do if m.type == kind then return m end end end
    -- Pump until `done()` says so: the limit is only for when something is wrong.
    local function pump(limit, done)
      local stop = love.timer.getTime() + limit
      while love.timer.getTime() < stop do
        for _, m in ipairs(host:receive()) do heard.host[#heard.host + 1] = m end
        for _, m in ipairs(one:receive()) do heard.one[#heard.one + 1] = m end
        for _, m in ipairs(two:receive()) do heard.two[#heard.two + 1] = m end
        if done() then break end
        love.timer.sleep(0.001)
      end
    end
    pump(3, function() return one.player and two.player and #host:players() == 3 end)
    t.eq(host.player, 1)
    t.ok(one.player and two.player and one.player ~= two.player, "each client was given its own number")
    t.eq(#host:players(), 3)
    heard.host, heard.one, heard.two = {}, {}, {}
    one:send({ type = "input", tick = 9, player = one.player, commands = {} })
    host:send({ type = "chat", text = "from host" })
    pump(3, function() return has(heard.host, "input") and has(heard.two, "input") and has(heard.one, "chat") and has(heard.two, "chat") end)
    t.ok(has(heard.host, "input"), "the host heard the client")
    t.ok(has(heard.two, "input"), "and relayed it to the other client")
    t.eq(has(heard.one, "input"), nil, "but not back to the sender")
    t.eq(has(heard.one, "chat").text, "from host"); t.eq(has(heard.two, "chat").text, "from host")
    one:close(); two:close(); host:close()
  end)
end
