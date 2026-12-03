local Commands = require("modules.core.commands")
local Events = require("modules.core.events")
local Replay = require("modules.core.replay")
local RNG = require("modules.core.rng")
local json = require("modules.core.json")

--- A small deterministic simulation: a walker pushed by commands and by seeded noise.
local function sim(seed, opts)
  opts = opts or {}
  local rng = RNG.new(seed):stream("drift")
  local state = { x = 0, speed = 0, ticks = 0 }
  local bus = Events.new()
  local commands = Commands.new({ state = state, events = bus })
  commands:define("speed", { validate = function(_, p) return type(p.value) == "number", "value must be a number" end,
    apply = function(s, p) s.speed = p.value end })
  if not opts.forget_stop then commands:define("stop", { apply = function(s) s.speed = 0 end }) end
  return {
    bus = bus, state = state,
    dispatch = function(name, payload, o) return commands:dispatch(name, payload, o) end,
    step = function(dt)
      state.x = state.x + state.speed * dt + rng:range(-1, 1) * (opts.bug and 1.5 or 1)
      state.ticks = state.ticks + 1
    end,
    snapshot = function() return { x = state.x, speed = state.speed, ticks = state.ticks } end,
  }
end

local function play(seed)
  local program = sim(seed)
  local recorder = Replay.recorder({ seed = seed, step = 0.1, content = "v1" })
  recorder:watch(program.bus)
  for tick = 0, 59 do
    if tick == 5 then program.dispatch("speed", { value = 10 }, { tick = tick }) end
    if tick == 30 then program.dispatch("stop", nil, { tick = tick }) end
    if tick == 31 then program.dispatch("speed", { value = "fast" }, { tick = tick }) end      -- refused: not recorded
    program.step(0.1)
    if (tick + 1) % 20 == 0 then recorder:checkpoint(tick + 1, Replay.hash(program.snapshot())) end
  end
  return recorder:finish(60, Replay.hash(program.snapshot())), program
end

return function(t)
  t.test("a hash is stable and does not depend on the order keys were written", function()
    local a = { x = 1, y = { 3, 4 }, name = "n" }
    local b = {}
    b.name = "n"; b.y = { 3, 4 }; b.x = 1
    t.eq(Replay.hash(a), Replay.hash(b))
    t.ok(Replay.hash(a) ~= Replay.hash({ x = 1, y = { 4, 3 }, name = "n" }))
    t.eq(#Replay.hash(a), 16)
  end)

  t.test("diff names the paths that changed", function()
    local changes = Replay.diff({ hp = 10, pos = { x = 1, y = 2 }, tags = { "a" } }, { hp = 7, pos = { x = 1, y = 5 }, tags = { "a" }, new = true })
    local paths = {}
    for index, change in ipairs(changes) do paths[index] = change.path end
    t.eq(table.concat(paths, ","), "hp,new,pos.y")
    t.eq(#Replay.diff({ 1, 2, 3 }, { 1, 2, 3 }), 0)
    t.eq(#Replay.diff({ a = 1, b = 2, c = 3 }, {}, 2), 2, "the list is bounded")
  end)

  t.test("a recorded session replays to the same state, after a JSON round trip", function()
    local recording, program = play(42)
    t.eq(#recording.commands, 2, "only accepted commands are recorded")
    local result = Replay.run(json.decode(json.encode(recording)), { setup = function(seed) return sim(seed) end })
    t.eq(result.ok, true, json.encode(result.mismatches))
    t.eq(result.ticks, 60)
    t.eq(result.hash, Replay.hash(program.snapshot()))
    t.eq(result.sim.state.speed, 0)
  end)

  t.test("a change in the rules is caught at the first checkpoint that differs", function()
    local recording = play(42)
    local result = Replay.run(recording, { setup = function(seed) return sim(seed, { bug = true }) end })
    t.eq(result.ok, false)
    t.eq(result.first_mismatch, 20)
    t.eq(#result.mismatches, 3)
    t.eq(Replay.run(recording, { setup = function(seed) return sim(seed + 1) end }).ok, false, "another seed is another program")
  end)

  t.test("a command the program no longer accepts is reported, not skipped silently", function()
    local recording = play(7)
    local result = Replay.run(recording, { setup = function(seed) return sim(seed, { forget_stop = true }) end })
    t.eq(result.ok, false)
    t.eq(result.refused[1].name, "stop"); t.eq(result.refused[1].tick, 30)
    t.contains(result.refused[1].reason, "unknown command")
  end)

  t.test("a recording can be built from a command history, and replayed part-way", function()
    local program = sim(3)
    program.dispatch("speed", { value = 2 }, { tick = 0 })
    program.dispatch("speed", { value = 4 }, { tick = 0 })
    for _ = 1, 10 do program.step(0.1) end
    local history = { { ok = true, tick = 0, name = "speed", payload = { value = 2 } }, { ok = true, tick = 0, name = "speed", payload = { value = 4 } },
      { ok = false, tick = 3, name = "speed", payload = {} }, { ok = true, name = "speed", payload = { value = 9 } } }
    local recording = Replay.from_history(history, { seed = 3, step = 0.1, ticks = 10, final = Replay.hash(program.snapshot()) })
    t.eq(#recording.commands, 2, "failed commands and commands with no tick are left out")
    local seen = 0
    local result = Replay.run(recording, { setup = function(seed) return sim(seed) end, on_tick = function() seen = seen + 1 end })
    t.eq(result.ok, true); t.eq(seen, 10)
    t.eq(result.sim.state.speed, 4, "commands on one tick keep their recorded order")
    t.eq(Replay.run(recording, { setup = function(seed) return sim(seed) end, ticks = 4 }).ticks, 4)
  end)

  -- The recorder must not keep the payload table it heard: reusing that table after the dispatch
  -- would rewrite the recording, and the replay would differ from the session.
  t.test("a recording keeps its own copy of each payload", function()
    local bus = Events.new()
    local state = { x = 0 }
    local commands = Commands.new({ state = state, events = bus })
    commands:define("move", { apply = function(s, p) s.x = s.x + p.dx end })
    local recorder = Replay.recorder({ seed = 1 }):watch(bus)
    local input = { dx = 0 }
    for tick, dx in ipairs({ 1, 2, 3 }) do input.dx = dx; commands:dispatch("move", input, { tick = tick }) end
    local direct = { dx = 5 }
    recorder:command(4, "move", direct); direct.dx = 50
    local recording = recorder:finish(5, nil)
    local again = { x = 0 }
    local sim = Commands.new({ state = again })
    sim:define("move", { apply = function(s, p) s.x = s.x + p.dx end })
    Replay.run(recording, { setup = function()
      return { dispatch = function(...) return sim:dispatch(...) end, step = function() end, snapshot = function() return again end }
    end })
    t.eq(state.x, 6)
    t.eq(again.x, 11, "1 + 2 + 3 + 5: what was dispatched, not what the tables hold now")
  end)

  -- A checkpoint describes the moment after N steps, before the commands of tick N; the final
  -- hash is after them. Both are checked.
  t.test("a checkpoint at tick N is before tick N's commands; the final hash is after them", function()
    local function run_session()
      local program = sim(3)
      local recorder = Replay.recorder({ seed = 3, step = 0.1 })
      recorder:watch(program.bus)
      for tick = 0, 9 do
        if tick == 5 then program.dispatch("speed", { value = 4 }, { tick = tick }) end
        program.step(0.1)
        if tick + 1 == 5 then recorder:checkpoint(5, Replay.hash(program.snapshot())) end   -- right after the step
      end
      recorder:checkpoint(10, Replay.hash(program.snapshot()))                             -- after the last step
      program.dispatch("stop", nil, { tick = 10 })                                          -- a command at the last tick
      return recorder:finish(10, Replay.hash(program.snapshot()))
    end
    local recording = run_session()
    local result = Replay.run(recording, { setup = function(seed) return sim(seed) end })
    t.eq(result.ok, true, json.encode(result.mismatches))
    t.eq(result.sim.state.speed, 0, "the command at the last tick was applied before the final hash")
    recording.final = "not-the-hash"
    result = Replay.run(recording, { setup = function(seed) return sim(seed) end })
    t.eq(#result.mismatches, 1, "a checkpoint at the last tick does not stop the final hash being checked")
    t.eq(result.mismatches[1] and result.mismatches[1].expected, "not-the-hash")
  end)
end
