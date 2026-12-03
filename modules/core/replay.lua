-- Replay: record what was done, do it again with no window, and prove it came out the same.
--
-- A deterministic program is a function of its seed and its commands. Record those two things
-- and any session can be re-run headlessly: to reproduce a bug the human just hit, to check
-- that a change did not alter an old playthrough, or to test a whole level in milliseconds.
--
--   local Replay = require("modules.core.replay")
--
--   -- while playing: every command is dispatched with the tick it applies on
--   local recorder = Replay.recorder({ seed = seed, step = 1 / 60, content = "v12" })
--   recorder:watch(bus)                               -- hears the "command" fact that Commands emits
--   recorder:checkpoint(clock.ticks, Replay.hash(program:snapshot()))   -- now and then
--   Persist.write(path, recorder:finish(clock.ticks, Replay.hash(program:snapshot())))
--
--   -- later, anywhere, with no window
--   local result = Replay.run(recording, {
--     setup = function(seed) return Sim.new(seed) end,   -- a fresh simulation
--   })
--   -- result = { ok, ticks, hash, mismatches = { { tick, expected, actual } }, refused = { ... } }
--
-- The simulation is whatever `setup(seed, recording)` returns, as three functions:
--   sim.dispatch(name, payload, opts) -> result | nil, reason     (Commands:dispatch)
--   sim.step(dt)                                                  one fixed step
--   sim.snapshot() -> plain data                                  what gets hashed
--
-- A tick is "the number of steps taken so far". A command recorded at tick 40 is applied
-- after 40 steps and before the 41st, exactly as it was when it was played.
--
-- The moment a hash describes: a checkpoint at tick N is the state right after the Nth step,
-- before the commands recorded at tick N are applied (take it straight after stepping, as
-- the loop above does). The final hash given to `finish` is the state after the last step
-- and after the commands recorded at that last tick.
--
-- Boundaries: pure Lua, no love.*, no files (saving a recording is `persist`'s job). It
-- knows nothing about the program: the simulation is passed in. It can only promise what the
-- simulation promises: rules that read a wall clock, `math.random`, a hash table's order
-- or a physics engine will diverge, and a mismatch is how you find out.
local json = require("modules.core.json")

local Replay = {}

-- A recording keeps its own copy of each payload: the caller's table may be reused or edited
-- after the command was recorded, and a sim's apply may edit what it is given on a replay.
local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = copy(item) end
  local mark = getmetatable(value)
  if type(mark) == "table" then setmetatable(out, mark) end
  return out
end

--- A short stable fingerprint of plain data: the same value gives the same string on every
--- run and platform. Keys are sorted and numbers are written the way `json` writes them.
function Replay.hash(value)
  local text = json.encode(value)
  local a, b = 7, 13
  for index = 1, #text do
    local byte = text:byte(index)
    a = (a * 31 + byte) % 4294967291
    b = (b * 131 + byte + index) % 4294967279
  end
  return string.format("%08x%08x", a, b)
end

local function describe(value)
  if type(value) == "table" then return "table" end
  return tostring(value)
end

--- Where two plain values differ: a list of { path, a, b }, at most `limit` (default 20).
--- For an agent asking "what changed?" between two snapshots, or a replay asking where it
--- went wrong.
function Replay.diff(a, b, limit)
  limit = limit or 20
  local out = {}
  local function walk(x, y, path)
    if #out >= limit then return end
    if type(x) == "table" and type(y) == "table" then
      local keys, seen = {}, {}
      for key in pairs(x) do keys[#keys + 1] = key; seen[key] = true end
      for key in pairs(y) do if not seen[key] then keys[#keys + 1] = key end end
      table.sort(keys, function(k1, k2) return tostring(k1) < tostring(k2) end)
      for _, key in ipairs(keys) do walk(x[key], y[key], path == "" and tostring(key) or (path .. "." .. tostring(key))) end
    elseif x ~= y then
      out[#out + 1] = { path = path, a = describe(x), b = describe(y) }
    end
  end
  walk(a, b, "")
  return out
end

local Recorder = {}
Recorder.__index = Recorder

--- Start a recording. opts.seed (required), opts.step (seconds per tick, default 1/60),
--- opts.content (a version string for the content it was played against), opts.meta.
function Replay.recorder(opts)
  opts = opts or {}
  assert(opts.seed ~= nil, "Replay.recorder needs the seed the session started from")
  return setmetatable({
    data = { version = 1, seed = opts.seed, step = opts.step or (1 / 60), content = opts.content,
      meta = opts.meta, commands = {}, checkpoints = {} },
    watching = {},
  }, Recorder)
end

--- Record one command. `tick` is the number of steps taken when it was dispatched. The
--- payload is copied (plain data: a cycle is not), so changing it afterwards changes nothing.
function Recorder:command(tick, name, payload, source)
  assert(type(tick) == "number", "a recorded command needs the tick it applied on")
  local commands = self.data.commands
  commands[#commands + 1] = { tick = tick, name = name, payload = copy(payload), source = source }
  return self
end

--- Record every successful command a `Commands` instance emits on `bus` (it must have been
--- created with `events = bus`, and each dispatch must carry `{ tick = ... }`).
function Recorder:watch(bus)
  bus:on("command", function(entry)
    if entry.tick ~= nil then self:command(entry.tick, entry.name, entry.payload, entry.source) end
  end, { scope = self })
  self.watching[#self.watching + 1] = bus
  return self
end

--- Note what the state hashed to at a tick, so a replay can say where it first went wrong.
--- `tick` steps have been taken and the commands of tick `tick` have not been applied yet:
--- call it right after a step, before dispatching that tick's commands.
function Recorder:checkpoint(tick, hash)
  local checkpoints = self.data.checkpoints
  checkpoints[#checkpoints + 1] = { tick = tick, hash = hash }
  return self
end

--- Close the recording at `tick` with the final state's hash. Returns the recording: a
--- JSON-safe table to hand to `persist`.
function Recorder:finish(tick, hash)
  for _, bus in ipairs(self.watching) do bus:clear(nil, self) end
  self.watching = {}
  self.data.ticks = tick
  self.data.final = hash
  return self.data
end

--- The recording so far, as plain data.
function Recorder:to_table() return self.data end

--- Build a recording from a `Commands` history after the fact (successful commands that
--- carry a tick). opts as for `Replay.recorder`, plus opts.ticks and opts.final.
function Replay.from_history(history, opts)
  local recorder = Replay.recorder(opts)
  for _, entry in ipairs(history) do
    if entry.ok and entry.tick ~= nil then recorder:command(entry.tick, entry.name, entry.payload, entry.source) end
  end
  return recorder:finish(opts.ticks, opts.final)
end

--- Re-run a recording. opts.setup(seed, recording) -> sim (required);
--- opts.ticks (default: the recording's); opts.on_tick(tick, sim): called after each step.
--- Returns { ok, ticks, hash, mismatches, refused, first_mismatch }:
---   mismatches  checkpoints (and the final hash) that did not match: { tick, expected, actual }
---   refused     recorded commands the simulation now refuses: { tick, name, reason }
--- `ok` is true when nothing was refused and every recorded hash matched.
function Replay.run(recording, opts)
  assert(type(recording) == "table" and type(recording.commands) == "table", "Replay.run needs a recording")
  assert(type(opts) == "table" and type(opts.setup) == "function", "Replay.run needs opts.setup(seed) -> sim")
  local sim = opts.setup(recording.seed, recording)
  local step = recording.step or (1 / 60)

  local commands = {}
  for index, command in ipairs(recording.commands) do commands[index] = command end
  -- Lua's sort is not stable: keep the recorded order inside a tick.
  local order = {}
  for index, command in ipairs(recording.commands) do order[command] = index end
  table.sort(commands, function(x, y)
    if x.tick ~= y.tick then return x.tick < y.tick end
    return order[x] < order[y]
  end)

  local expected = {}
  for _, checkpoint in ipairs(recording.checkpoints or {}) do expected[checkpoint.tick] = checkpoint.hash end
  local total = opts.ticks or recording.ticks or 0
  for _, command in ipairs(commands) do if command.tick > total then total = command.tick end end

  local result = { ok = true, mismatches = {}, refused = {} }
  local at = 1
  local function apply(tick)
    while commands[at] and commands[at].tick == tick do
      local command = commands[at]
      at = at + 1
      local done, reason = sim.dispatch(command.name, copy(command.payload), { source = command.source, tick = tick })
      if done == nil then
        result.refused[#result.refused + 1] = { tick = tick, name = command.name, reason = tostring(reason) }
      end
    end
  end
  local function check(tick, hash)
    if hash == nil then return end
    local actual = Replay.hash(sim.snapshot())
    if actual ~= hash then
      result.mismatches[#result.mismatches + 1] = { tick = tick, expected = hash, actual = actual }
    end
  end

  check(0, expected[0])
  for tick = 0, total - 1 do
    apply(tick)
    sim.step(step)
    if opts.on_tick then opts.on_tick(tick + 1, sim) end
    check(tick + 1, expected[tick + 1])
  end
  apply(total)                                    -- commands given after the last step
  result.ticks = total
  result.hash = Replay.hash(sim.snapshot())
  -- The final hash is after tick `total`'s commands, a checkpoint at `total` before them, so
  -- both are checked; the same expected hash failing twice at one tick is reported once.
  local last = result.mismatches[#result.mismatches]
  local reported = last and last.tick == total and last.expected == recording.final
  if recording.final and recording.final ~= result.hash and not reported then
    result.mismatches[#result.mismatches + 1] = { tick = total, expected = recording.final, actual = result.hash }
  end
  result.first_mismatch = result.mismatches[1] and result.mismatches[1].tick or nil
  result.ok = #result.mismatches == 0 and #result.refused == 0
  result.sim = sim
  return result
end

return Replay
