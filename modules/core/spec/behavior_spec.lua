local Behavior = require("modules.core.behavior")
local json = require("modules.core.json")

local function ai(log)
  local b = Behavior.new()
  b:condition("flag", function(ctx, params) return ctx[params.name] == true end)
  b:action("say", function(_, params) log[#log + 1] = params.word return params.result or "success" end)
  b:action("work", function(_, params, _, memory)
    memory.done = (memory.done or 0) + 1
    log[#log + 1] = "work" .. memory.done
    return memory.done >= (params.ticks or 2) and "success" or "running"
  end)
  return b
end

return function(t)
  t.test("a selector takes the first branch that works; a sequence stops at the first failure", function()
    local log = {}
    local b = ai(log)
    local tree = { type = "selector", children = {
      { type = "sequence", children = { { type = "condition", name = "flag", params = { name = "danger" } }, { type = "action", name = "say", params = { word = "run" } } } },
      { type = "action", name = "say", params = { word = "patrol" } },
    } }
    t.eq(b:check(tree), true)
    t.eq(b:tick(tree, {}, {}, 0.1), "success")
    t.eq(b:tick(tree, {}, { danger = true }, 0.1), "success")
    t.eq(table.concat(log, ","), "patrol,run")
  end)

  t.test("a running action is resumed where it left off, with its own memory", function()
    local log = {}
    local b = ai(log)
    local tree = { type = "sequence", children = {
      { type = "action", name = "say", params = { word = "start" } },
      { type = "action", name = "work", params = { ticks = 3 } },
      { type = "action", name = "say", params = { word = "end" } },
    } }
    local memory = {}
    t.eq(b:tick(tree, memory, {}, 0.1), "running")
    t.eq(b:tick(tree, memory, {}, 0.1), "running")
    t.eq(b:tick(tree, memory, {}, 0.1), "success")
    t.eq(table.concat(log, ","), "start,work1,work2,work3,end", "the first step was not run again")
    memory["@time"] = nil
    t.eq(next(memory), nil, "a finished tree leaves nothing behind")
    t.eq(b:tick(tree, memory, {}, 0.1), "running")
    t.eq(log[#log], "work1", "and starts fresh the next time")
  end)

  t.test("memory is plain data: a tree in mid-run survives a save", function()
    local log = {}
    local b = ai(log)
    local tree = { type = "sequence", children = { { type = "wait", seconds = 1 }, { type = "action", name = "say", params = { word = "done" } } } }
    local memory = {}
    b:tick(tree, memory, {}, 0.4)
    local restored = json.decode(json.encode(memory))
    t.eq(b:tick(tree, restored, {}, 0.4), "running")
    t.eq(b:tick(tree, restored, {}, 0.4), "success")
    t.eq(log[1], "done")
  end)

  t.test("decorators: invert, succeed, repeat, cooldown and parallel", function()
    local log = {}
    local b = ai(log)
    t.eq(b:tick({ type = "invert", child = { type = "condition", name = "flag", params = { name = "x" } } }, {}, {}, 0), "success")
    t.eq(b:tick({ type = "succeed", child = { type = "action", name = "say", params = { word = "f", result = "failure" } } }, {}, {}, 0), "success")
    local thrice = { type = "repeat", times = 3, child = { type = "action", name = "say", params = { word = "r" } } }
    local memory, statuses = {}, {}
    for index = 1, 3 do statuses[index] = b:tick(thrice, memory, {}, 0.1) end
    t.eq(table.concat(statuses, ","), "running,running,success")
    local guarded = { type = "sequence", children = { { type = "cooldown", seconds = 1, child = { type = "action", name = "say", params = { word = "shot" } } } } }
    memory = {}
    local shots = {}
    for index = 1, 12 do shots[index] = b:tick(guarded, memory, {}, 0.25) end
    t.eq(table.concat(shots, ","), "success,failure,failure,failure,success,failure,failure,failure,success,failure,failure,failure",
      "the cooldown survives its parent finishing, and runs on the tree's clock")
    local both = { type = "parallel", children = { { type = "action", name = "work", params = { ticks = 2 } }, { type = "action", name = "say", params = { word = "p" } } } }
    memory = {}
    t.eq(b:tick(both, memory, {}, 0.1), "running"); t.eq(b:tick(both, memory, {}, 0.1), "success")
    both.success = "any"
    t.eq(b:tick(both, {}, {}, 0.1), "success", "any: one success is enough")
  end)

  t.test("check finds unknown names and malformed nodes before the tree is ever run", function()
    local b = ai({})
    local ok, errors = b:check({ type = "selector", children = {
      { type = "action", name = "teleport" }, { type = "condition", name = "hungry" }, { type = "sequence" },
      { type = "wait" }, { type = "dance" }, { type = "invert" }, "nonsense",
    } })
    t.eq(ok, false); t.eq(#errors, 7)
    t.eq(errors[1].path, "root.1"); t.contains(errors[1].error, "no action named teleport")
    t.contains(errors[5].error, "unknown node type dance")
  end)
end
