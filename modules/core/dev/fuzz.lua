-- Fuzz: random legal commands against a command layer, an invariant after each, a replay at
-- the end, and the shortest failing sequence when something breaks.
--
--   local Fuzz = require("modules.core.dev.fuzz")
--   local result = Fuzz.run({
--     make = function()                          -- a fresh session: a Commands with its state
--       local commands = Commands.new({ state = Store.new({ defaults = { items = {} } }) })
--       Rules.define(commands)
--       return commands
--     end,
--     commands = {                               -- a generator per command name
--       add = function(rng, state) return { item = rng:pick({ "sword", "shield" }) } end,
--       remove = function(rng, state) if #state:get("items") > 0 then return {} end end,
--     },
--     check = function(state) return #state:get("items") <= 10, "more than ten items" end,
--   })
--   t.ok(result.ok, result.message)
--
-- A session is what `make()` returns: a `modules.core.commands` instance (its `state` is what
-- generators, `check` and the fingerprint see), or a table `{ commands = <Commands>, state = ? }`.
-- Every command goes through `commands:dispatch`, the same path a person and an agent use.
--
-- A generator is `function(rng, state) -> args | nil`; nil means "not legal now". When the
-- command has a `validate`, a candidate it refuses is discarded too, so a generator may be
-- loose. Each step tries the generators in a random order and dispatches the first legal
-- one; a step with no legal command ends the run.
--
-- A failure is one of: `error` (validate or apply raised), `invariant` (`check` returned
-- false or raised), `nondeterministic` (the recorded sequence, replayed on a fresh session,
-- ends in a different state). An apply that refuses with `nil, reason` is not a failure.
--
-- On failure the sequence is shrunk (drop halves, quarters, ... then single commands; keep
-- each cut that still fails the same way) and returned as plain data with a message that
-- prints it as a Lua table, ready to paste into a regression test and run with `Fuzz.play`.
--
-- Boundaries: pure Lua, no love.*. Randomness is `modules.core.rng` only, so the same seed
-- gives the same result.
local RNG = require("modules.core.rng")

local Fuzz = {}

local MOD = 2147483647
local SHRINK_LIMIT = 2000   -- sequence executions spent on shrinking, at most

local function copy(value, seen)
  if type(value) ~= "table" then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end
  local out = {}
  seen[value] = out
  for key, item in pairs(value) do out[copy(key, seen)] = copy(item, seen) end
  return out
end

local function sorted_keys(value)
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
  end)
  return keys
end

local function number_text(value)
  if value ~= value then return "nan" end
  if value == math.huge then return "inf" end
  if value == -math.huge then return "-inf" end
  if value == math.floor(value) and math.abs(value) < 2 ^ 53 then return string.format("%d", value) end
  return string.format("%.17g", value)
end

-- A canonical text for plain data: keys sorted, so two tables with the same contents give the
-- same text whatever order they were filled in. A cycle is written as a back reference.
local function canonical(value, seen, depth)
  local kind = type(value)
  if kind == "number" then return number_text(value) end
  if kind == "string" then return string.format("%q", value) end
  if kind ~= "table" then return kind == "boolean" and tostring(value) or kind == "nil" and "nil" or "<" .. kind .. ">" end
  seen = seen or {}
  if seen[value] then return "<cycle>" end
  seen[value] = true
  local parts = {}
  for _, key in ipairs(sorted_keys(value)) do
    parts[#parts + 1] = "[" .. canonical(key, seen) .. "]=" .. canonical(value[key], seen)
  end
  seen[value] = nil
  return "{" .. table.concat(parts, ",") .. "}"
end

--- A fingerprint of a state: a Store (anything with `snapshot()`) is fingerprinted through its
--- snapshot, anything else directly. Deep and independent of table order: two states with the
--- same contents give the same string.
function Fuzz.fingerprint(state)
  if type(state) == "table" and type(state.snapshot) == "function" then state = state:snapshot() end
  return canonical(state)
end

local IDENT = "^[%a_][%w_]*$"
local KEYWORDS = {}
for word in ("and break do else elseif end false for function if in local nil not or repeat return then true until while"):gmatch("%a+") do
  KEYWORDS[word] = true
end

-- A value as a Lua literal on one line, keys sorted; an array as a list.
local function literal(value, seen)
  local kind = type(value)
  if kind == "string" then return string.format("%q", value) end
  if kind == "number" then
    if value ~= value then return "0/0" end
    if value == math.huge then return "math.huge" end
    if value == -math.huge then return "-math.huge" end
    return number_text(value)
  end
  if kind ~= "table" then return kind == "boolean" and tostring(value) or "nil --[[" .. kind .. "]]" end
  seen = seen or {}
  if seen[value] then return "nil --[[cycle]]" end
  seen[value] = true
  local parts, count = {}, #value
  for index = 1, count do parts[#parts + 1] = literal(value[index], seen) end
  for _, key in ipairs(sorted_keys(value)) do
    local array = type(key) == "number" and key >= 1 and key <= count and key == math.floor(key)
    if not array then
      local name = (type(key) == "string" and key:match(IDENT) and not KEYWORDS[key]) and key
        or "[" .. literal(key, seen) .. "]"
      parts[#parts + 1] = name .. " = " .. literal(value[key], seen)
    end
  end
  seen[value] = nil
  if #parts == 0 then return "{}" end
  return "{ " .. table.concat(parts, ", ") .. " }"
end

--- A sequence ({ { name, args }, ... }) as Lua source, one command per line, to paste into a
--- regression test: `local sequence = <this>` and `Fuzz.play(opts, sequence)`.
function Fuzz.format(sequence)
  local lines = { "{" }
  for _, entry in ipairs(sequence or {}) do
    lines[#lines + 1] = "  { name = " .. literal(entry.name) .. ", args = " .. literal(entry.args) .. " },"
  end
  lines[#lines + 1] = "}"
  return table.concat(lines, "\n")
end

local function open(opts)
  local session = opts.make()
  local commands = session
  if type(session) == "table" and type(session.commands) == "table" then commands = session.commands end
  assert(type(commands) == "table" and type(commands.dispatch) == "function",
    "Fuzz: make() must return a modules.core.commands instance or { commands = <Commands>, state = ? }")
  local state = commands.state
  if commands ~= session and session.state ~= nil then state = session.state end
  return { commands = commands, state = state }
end

-- One command through the command layer. Returns a failure { kind, reason } or nil.
local function dispatch(session, name, args)
  local commands = session.commands
  local raised
  local outer = commands.on_error
  -- Commands reports a raising validate or apply through on_error, and a refusal without it:
  -- that is how a crash is told apart from "not legal".
  commands.on_error = function(command, err, entry)
    raised = err
    if outer then return outer(command, err, entry) end
  end
  local ok, err = pcall(commands.dispatch, commands, name, copy(args), { source = "agent", silent = true })
  commands.on_error = outer
  if not ok then return { kind = "error", reason = name .. " raised: " .. tostring(err) } end
  if raised then return { kind = "error", reason = name .. " raised: " .. tostring(raised) } end
  return nil
end

local function check(opts, session)
  if not opts.check then return nil end
  local ok, good, why = pcall(opts.check, session.state)
  if not ok then return { kind = "invariant", reason = "check raised: " .. tostring(good) } end
  if not good then return { kind = "invariant", reason = tostring(why or "invariant failed") } end
  return nil
end

local function fingerprint(opts, session)
  if opts.fingerprint then return opts.fingerprint(session.state) end
  return Fuzz.fingerprint(session.state)
end

local function replay(opts, sequence)
  local session = open(opts)
  for index, entry in ipairs(sequence) do
    local failure = dispatch(session, entry.name, entry.args) or check(opts, session)
    if failure then
      failure.step = index
      return nil, failure
    end
  end
  return session
end

-- Run the sequence, then once more on a fresh session and compare. A failure, or nil.
local function execute(opts, sequence)
  local first, failure = replay(opts, sequence)
  if not first then return failure end
  local second, again = replay(opts, sequence)
  if not second then
    again.kind, again.reason = "nondeterministic",
      "a replay of the same commands failed where the first run did not: " .. again.reason
    return again
  end
  local a, b = fingerprint(opts, first), fingerprint(opts, second)
  if a ~= b then
    return { kind = "nondeterministic", step = #sequence,
      reason = "not deterministic: the same " .. #sequence .. " commands on a fresh session ended in a different state" }
  end
  return nil
end

--- Run `sequence` ({ { name, args }, ... }, as a failure returned it) on a fresh session, check
--- after each command, and replay it once more to compare. Returns { ok = true } or
--- { ok = false, kind, step, reason }: the regression test for a sequence Fuzz.run found.
function Fuzz.play(opts, sequence)
  local failure = execute(opts, sequence or {})
  if not failure then return { ok = true } end
  return { ok = false, kind = failure.kind, step = failure.step, reason = failure.reason }
end

local function without(sequence, from, to)
  local out = {}
  for index, entry in ipairs(sequence) do
    if index < from or index > to then out[#out + 1] = entry end
  end
  return out
end

-- Delta debugging, simplified: cut chunks of halving size, keeping each cut that still fails
-- the same way, then single commands until no single cut helps.
local function shrink(opts, sequence, failure)
  local budget = SHRINK_LIMIT
  local best = failure
  local function still(candidate)
    if budget <= 0 then return nil end
    budget = budget - 1
    local found = execute(opts, candidate)
    if found and found.kind == failure.kind then return found end
    return nil
  end
  local chunk = math.max(1, math.floor(#sequence / 2))
  while true do
    local cut = false
    local index = 1
    while index <= #sequence and #sequence > 1 do
      local to = math.min(#sequence, index + chunk - 1)
      local candidate = without(sequence, index, to)
      local found = #candidate > 0 and still(candidate)
      if found then
        sequence, best, cut = candidate, found, true
        -- a shorter failing prefix is all that is needed
        if found.step < #sequence then
          local prefix = {}
          for position = 1, found.step do prefix[position] = sequence[position] end
          sequence = prefix
        end
      else
        index = index + chunk
      end
    end
    if chunk == 1 then
      if not cut or budget <= 0 then break end
    else
      chunk = math.max(1, math.floor(chunk / 2))
    end
  end
  return sequence, best
end

local function names_of(generators)
  local names = {}
  for name, generator in pairs(generators) do
    assert(type(generator) == "function", "Fuzz: the generator for " .. tostring(name) .. " must be a function")
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

-- One random run. Returns the recorded sequence and a failure (or nil).
local function random_run(opts, names, seed, steps)
  local rng = RNG.new(seed)
  local session = open(opts)
  local commands = session.commands
  local sequence = {}
  for _ = 1, steps do
    local order = {}
    for index, name in ipairs(names) do order[index] = name end
    rng:shuffle(order)
    local chosen, args
    for _, name in ipairs(order) do
      local ok, made = pcall(opts.commands[name], rng, session.state)
      if not ok then error("Fuzz: the generator for " .. name .. " raised: " .. tostring(made), 0) end
      if made ~= nil then
        local spec = commands.get and commands:get(name) or (commands.definitions or {})[name]
        assert(spec, "Fuzz: no command named " .. name .. " is defined")
        local legal = true
        if spec.validate then
          local called, valid = pcall(spec.validate, session.state, copy(made), commands)
          -- a raising validate is left to dispatch, which reports it as an error
          legal = not called or valid
        end
        if legal then chosen, args = name, made break end
      end
    end
    if not chosen then break end
    sequence[#sequence + 1] = { name = chosen, args = copy(args) }
    local failure = dispatch(session, chosen, args) or check(opts, session)
    if failure then
      failure.step = #sequence
      return sequence, failure
    end
  end
  -- The same commands on a fresh session must end in the same state.
  local again, failure = replay(opts, sequence)
  if not again then
    failure.kind, failure.reason = "nondeterministic",
      "not deterministic: a replay failed where the run did not: " .. failure.reason
    return sequence, failure
  end
  if fingerprint(opts, session) ~= fingerprint(opts, again) then
    return sequence, { kind = "nondeterministic", step = #sequence,
      reason = "not deterministic: the same " .. #sequence .. " commands on a fresh session ended in a different state" }
  end
  return sequence, nil
end

--- Run random legal commands and check an invariant after each. opts:
--- `make()` -> a fresh session (a Commands, or { commands, state }); `commands` = { name =
--- function(rng, state) -> args | nil }; `check(state)` -> true | false, reason (optional);
--- `seed` (default 1), `runs` (default 20; run 1 uses `seed`, later runs derived seeds),
--- `steps` (default 200), `fingerprint(state)` (default `Fuzz.fingerprint`).
--- Returns { ok = true, runs, steps } or { ok = false, kind, seed, run, step, reason,
--- sequence = { { name, args } }, found_after, message }. `step` is within `sequence`;
--- `Fuzz.run{ seed = result.seed, runs = 1 }` repeats the failing run.
function Fuzz.run(opts)
  assert(type(opts) == "table" and type(opts.make) == "function", "Fuzz.run needs opts.make")
  assert(type(opts.commands) == "table", "Fuzz.run needs opts.commands (a generator per command name)")
  local names = names_of(opts.commands)
  assert(#names > 0, "Fuzz.run needs at least one generator")
  local seed = math.floor(tonumber(opts.seed) or 1)
  local runs = math.max(1, math.floor(tonumber(opts.runs) or 20))
  local steps = math.max(1, math.floor(tonumber(opts.steps) or 200))
  local seeds = RNG.new(seed):stream("fuzz")
  local total = 0
  for run = 1, runs do
    local run_seed = run == 1 and seed or seeds:int(1, MOD - 1)
    local sequence, failure = random_run(opts, names, run_seed, steps)
    total = total + #sequence
    if failure then
      local found_after = #sequence
      if failure.step < #sequence then
        local prefix = {}
        for index = 1, failure.step do prefix[index] = sequence[index] end
        sequence = prefix
      end
      local shortest, last = shrink(opts, sequence, failure)
      local message = string.format(
        "fuzz: %s at step %d of %d (seed %d, run %d; found after %d commands): %s\nshortest failing sequence:\n%s",
        last.kind, last.step, #shortest, run_seed, run, found_after, last.reason, Fuzz.format(shortest))
      return {
        ok = false, kind = last.kind, seed = run_seed, run = run, step = last.step,
        reason = last.reason, sequence = copy(shortest), found_after = found_after, message = message,
      }
    end
  end
  return { ok = true, runs = runs, steps = total }
end

return Fuzz
