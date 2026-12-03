local Commands = require("modules.core.commands")
local Fuzz = require("modules.core.dev.fuzz")
local Store = require("modules.core.store")

-- An inventory: a list of items and a count that must always equal its length. With `bug`,
-- `remove` forgets the count when it comes straight after `add` straight after `clear`.
local function inventory(bug)
  return function()
    local state = { items = {}, count = 0, trail = {} }
    local commands = Commands.new({ state = state })
    local function note(s, name)
      s.trail[1], s.trail[2] = s.trail[2], name
    end
    commands:define("add", {
      validate = function(_, p) return type(p.item) == "string", "item must be a string" end,
      apply = function(s, p)
        s.items[#s.items + 1] = p.item
        s.count = s.count + 1
        note(s, "add")
      end,
    })
    commands:define("remove", {
      validate = function(s) return #s.items > 0, "nothing to remove" end,
      apply = function(s)
        s.items[#s.items] = nil
        if not (bug and s.trail[1] == "clear" and s.trail[2] == "add") then s.count = s.count - 1 end
        note(s, "remove")
      end,
    })
    commands:define("clear", {
      apply = function(s)
        s.items, s.count = {}, 0
        note(s, "clear")
      end,
    })
    return commands
  end
end

local GENERATORS = {
  add = function(rng) return { item = rng:pick({ "sword", "shield", "potion" }) } end,
  -- deliberately loose: validate refuses a remove from an empty inventory
  remove = function() return {} end,
  clear = function(rng) if rng:chance(0.3) then return {} end end,
}

local function counted(state)
  if state.count ~= #state.items then
    return false, "count " .. state.count .. " but " .. #state.items .. " items"
  end
  return true
end

return function(t)
  t.test("a bug behind a three-command sequence is found and shrunk to exactly those three", function()
    local result = Fuzz.run({ make = inventory(true), commands = GENERATORS, check = counted, seed = 30 })
    t.eq(result.ok, false)
    t.eq(result.kind, "invariant")
    t.eq(#result.sequence, 3, result.message)
    t.eq(result.sequence[1].name, "clear")
    t.eq(result.sequence[2].name, "add")
    t.eq(result.sequence[3].name, "remove")
    t.eq(result.step, 3)
    t.contains(result.reason, "count 1 but 0 items")
    t.ok(result.found_after > 3, "the run found it straight away; nothing was shrunk")
    t.contains(result.message, "shortest failing sequence")
    t.contains(result.message, '{ name = "clear", args = {} },')
    t.contains(result.message, "seed " .. result.seed)
  end)

  t.test("every seed shrinks the bug to the same three commands", function()
    for seed = 1, 20 do
      local result = Fuzz.run({ make = inventory(true), commands = GENERATORS, check = counted, seed = seed })
      t.eq(#result.sequence, 3, result.message)
    end
  end)

  t.test("the printed sequence is Lua that replays the failure, and the fix passes it", function()
    local result = Fuzz.run({ make = inventory(true), commands = GENERATORS, check = counted, seed = 30 })
    local text = result.message:match("shortest failing sequence:\n(.*)$")
    local sequence = assert(loadstring("return " .. text))()
    local again = Fuzz.play({ make = inventory(true), check = counted }, sequence)
    t.eq(again.ok, false)
    t.eq(again.kind, "invariant")
    t.eq(again.step, 3)
    t.eq(Fuzz.play({ make = inventory(false), check = counted }, sequence).ok, true)
  end)

  t.test("the failing seed alone repeats the failing run", function()
    local opts = { make = inventory(true), commands = GENERATORS, check = counted, seed = 30, steps = 3, runs = 200 }
    local first = Fuzz.run(opts)
    t.eq(first.ok, false)
    t.ok(first.run > 1, "the failure should come from a derived seed")
    local again = Fuzz.run({ make = opts.make, commands = GENERATORS, check = counted, seed = first.seed, steps = 3, runs = 1 })
    t.eq(again.ok, false)
    t.eq(again.run, 1)
    t.eq(again.message:match("shortest failing sequence:.*$"), first.message:match("shortest failing sequence:.*$"))
  end)

  t.test("the same seed gives the same result", function()
    local a = Fuzz.run({ make = inventory(true), commands = GENERATORS, check = counted, seed = 99 })
    local b = Fuzz.run({ make = inventory(true), commands = GENERATORS, check = counted, seed = 99 })
    t.eq(a.message, b.message)
    t.eq(a.seed, b.seed)
    t.eq(a.run, b.run)
  end)

  t.test("a clean domain passes every run", function()
    local result = Fuzz.run({ make = inventory(false), commands = GENERATORS, check = counted, seed = 3 })
    t.eq(result.ok, true, result.message)
    t.eq(result.runs, 20)
    t.eq(result.steps, 20 * 200)
  end)

  t.test("an apply that reads an unseeded random number is reported as not deterministic", function()
    local function make()
      local commands = Commands.new({ state = Store.new({ defaults = { total = 0 } }) })
      commands:define("tick", { apply = function(s) s:set("total", s:get("total") + 1) end })
      commands:define("roll", { apply = function(s) s:set("total", s:get("total") + math.random(1, 1000000)) end })
      return commands
    end
    local result = Fuzz.run({
      make = make, steps = 20,
      commands = { tick = function() return {} end, roll = function() return {} end },
    })
    t.eq(result.ok, false)
    t.eq(result.kind, "nondeterministic")
    t.contains(result.reason, "not deterministic")
    t.contains(result.message, "not deterministic")
    t.eq(#result.sequence, 1, result.message)
    t.eq(result.sequence[1].name, "roll")
  end)

  t.test("an apply that reads the CPU clock is reported as not deterministic", function()
    local function make()
      local state = { stamps = {} }
      local commands = Commands.new({ state = state })
      commands:define("stamp", { apply = function(s)
        local start = os.clock()
        repeat until os.clock() > start      -- every stamp is a later CPU time than the last
        s.stamps[#s.stamps + 1] = os.clock()
      end })
      return { commands = commands, state = state }
    end
    local result = Fuzz.run({ make = make, steps = 3, runs = 1, commands = { stamp = function() return {} end } })
    t.eq(result.ok, false)
    t.eq(result.kind, "nondeterministic")
  end)

  t.test("an apply that raises is a failure, and a refusal is not", function()
    local function make()
      local commands = Commands.new({ state = { n = 0 } })
      commands:define("up", { apply = function(s) s.n = s.n + 1 end })
      commands:define("refuse", { apply = function() return nil, "not now" end })
      commands:define("crash", { apply = function(s) if s.n >= 2 then error("boom at " .. s.n) end end })
      return commands
    end
    local up_and_refuse = Fuzz.run({ make = make, steps = 30, runs = 3,
      commands = { up = function() return {} end, refuse = function() return {} end } })
    t.eq(up_and_refuse.ok, true, up_and_refuse.message)
    local result = Fuzz.run({ make = make, steps = 50,
      commands = { up = function() return {} end, crash = function() return {} end } })
    t.eq(result.ok, false)
    t.eq(result.kind, "error")
    t.contains(result.reason, "boom at 2")
    t.eq(#result.sequence, 3, result.message)
  end)

  t.test("the fingerprint ignores the order a table was filled in", function()
    local a, b = {}, {}
    for index = 1, 50 do a["k" .. index] = index end
    for index = 50, 1, -1 do b["k" .. index] = index end
    t.eq(Fuzz.fingerprint(a), Fuzz.fingerprint(b))
    t.ok(Fuzz.fingerprint({ x = 1 }) ~= Fuzz.fingerprint({ x = 2 }))
    local store = Store.new({ defaults = { x = 1 } })
    t.eq(Fuzz.fingerprint(store), Fuzz.fingerprint({ x = 1 }))
  end)
end
