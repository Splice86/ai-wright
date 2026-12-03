local Commands = require("modules.core.commands")
local Events = require("modules.core.events")

return function(t)
  t.test("dispatch validates and applies", function()
    local state = { x = 0 }
    local bus = Events.new()
    local commands = Commands.new({ state = state, events = bus })
    bus:on("command", function() end)
    commands:define("move", {
      validate = function(_, p) return type(p.x) == "number", "x must be a number" end,
      apply = function(s, p) s.x = p.x return s.x end,
    })
    local result = commands:dispatch("move", { x = 5 })
    t.eq(result, 5)
    t.eq(state.x, 5)
    local _, err = commands:dispatch("move", { x = "no" })
    t.contains(err, "x must")
    t.eq(#commands:history(), 2)
    t.eq(commands:history()[1].source, "human")
    t.eq(bus:coverage().heard[1], "command")
  end)

  t.test("queue, drain and replay", function()
    local state = { n = 0 }
    local commands = Commands.new({ state = state })
    commands:define("add", { apply = function(s, p) s.n = s.n + (p.n or 1) end })
    commands:enqueue("add", { n = 2 })
    commands:enqueue("add", { n = 3 })
    local applied = commands:drain()
    t.eq(applied, 2)
    t.eq(state.n, 5)
    local adds = { commands:history()[1], commands:history()[2] }
    commands:define("reset", { apply = function(s) s.n = 0 end })
    commands:dispatch("reset")
    t.eq(state.n, 0)
    local ok, failed = commands:replay(adds)
    t.eq(ok, 2)
    t.eq(failed, 0)
    t.eq(state.n, 5)
  end)

  t.test("unknown and failing commands are recorded", function()
    local commands = Commands.new({ state = {} })
    local result, err = commands:dispatch("missing")
    t.eq(result, nil)
    t.contains(err, "unknown")
    commands:define("boom", { apply = function() error("bad") end })
    local _, err2 = commands:dispatch("boom")
    t.contains(err2, "bad")
    t.eq(commands:history()[2].ok, false)
  end)
  t.test("replay skips records that failed originally and reproduces the outcome", function()
    local state = { n = 0 }
    local commands = Commands.new({ state = state })
    commands:define("add", {
      validate = function(_, p) if type(p.n) ~= "number" then return false, "n must be a number" end return true end,
      apply = function(s, p) s.n = s.n + p.n end,
    })
    commands:dispatch("add", { n = 2 })
    t.eq(commands:dispatch("add", { n = "x" }), nil, "refused when recorded")
    commands:dispatch("add", { n = 3 })
    local records = {}
    for index, entry in ipairs(commands:history()) do records[index] = entry end
    state.n = 0
    local applied, failed, skipped = commands:replay(records)
    t.eq(applied, 2, "the later success is not cut off by the earlier failure")
    t.eq(failed, 0)
    t.eq(skipped, 1)
    t.eq(state.n, 5)
    commands:define("add", { apply = function() return nil, "now refused" end })
    applied, failed = commands:replay(records)
    t.eq(applied, 0); t.eq(failed, 1, "a record that succeeded but now fails still stops the replay")
  end)

  -- A record must not keep the caller's payload table: an input adapter reusing one table
  -- would rewrite every earlier record (and the replay of them).
  t.test("a record keeps its own copy of the payload", function()
    local state = { x = 0 }
    local commands = Commands.new({ state = state })
    commands:define("move", { apply = function(s, p) s.x = s.x + p.dx end })
    local input = { dx = 0, nested = { n = 0 } }
    for _, dx in ipairs({ 1, 2, 3 }) do
      input.dx = dx; input.nested.n = dx
      commands:dispatch("move", input)
    end
    local records = commands:history()
    t.eq(records[1].payload.dx, 1); t.eq(records[2].payload.dx, 2); t.eq(records[3].payload.dx, 3)
    t.eq(records[1].payload.nested.n, 1, "the copy is deep")
    local again = { x = 0 }
    local replaying = Commands.new({ state = again })
    replaying:define("move", { apply = function(s, p) s.x = s.x + p.dx; p.dx = 99 end })   -- an apply that edits its payload
    replaying:replay(records)
    t.eq(again.x, 6, "the replay applied what was recorded")
    t.eq(records[1].payload.dx, 1, "and editing the payload during the replay did not change the record")
  end)

  t.test("the default clock is wall time, not CPU time", function()
    local commands = Commands.new()
    commands:define("noop", { apply = function() end })
    commands:dispatch("noop")
    local at = commands:last().at
    t.ok(math.abs(at - os.time()) < 5, "at = " .. tostring(at) .. ", wall = " .. tostring(os.time()))
  end)
end
