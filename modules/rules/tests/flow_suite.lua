-- Flows: validation, templating of step outputs, and the async runner with fake actions
-- (ordering, timeouts, errors -> on_error, cancel, concurrency, if, parallel, trace).
local Rules = require("modules.rules")
local Fixture = require("modules.rules.tests.flow_fixture")
local RulesFixture = require("modules.rules.tests.fixture")

local button = Fixture.button_flow

local function codes(problems)
  local out = {}
  for _, p in ipairs(problems or {}) do out[#out + 1] = p.code .. "@" .. tostring(p.path) end
  return table.concat(out, ",")
end

return function(t)
  t.test("a flow validates against the registry, with a reason for each problem", function()
    local program = Fixture.setup()
    local opts = { steps = program.registry }
    t.eq(#Rules.validate({ button("ok", { { id = "a", ["do"] = "echo", with = { x = 1 } },
      { id = "b", ["do"] = "ui.notify", with = { text = "{{steps.a.x}}" } } }) }, opts), 0)
    local problems = Rules.validate({ button("bad", {
      { id = "a", ["do"] = "nope" },
      { id = "b", ["do"] = "ui.notify", with = { text = "{{steps.c.text}}", colour = "red" } },
      { id = "c", ["do"] = "ui.notify" },
      { id = "c", ["do"] = "echo", timeout = -1 },
      { id = "d", ["do"] = "camera.snapshot", with = { camera = "x" } },
    }, { concurrency = "sometimes" }) }, opts)
    local text = codes(problems)
    t.contains(text, "unknown_action@steps[1] (a).do")
    t.contains(text, "bad_template@steps[2] (b).with.text")
    t.contains(text, "unknown_input@steps[2] (b).with.colour")
    t.contains(text, "missing_input@steps[3] (c).with.text")
    t.contains(text, "duplicate_step@steps[4].id")
    t.contains(text, "shape@steps[4] (c).timeout")
    t.contains(text, "shape@concurrency")
    local camera
    for _, p in ipairs(problems) do if p.path == "steps[5] (d).do" then camera = p.message end end
    t.contains(camera, "camera.snapshot is not registered: no cameras configured")
    -- then and steps together; flow fields on a plain rule
    local both = Rules.validate({ button("both", { { id = "a", ["do"] = "echo" } }, { ["then"] = { { action = "x" } } }) }, opts)
    t.contains(codes(both), "shape@then")
    local plain = RulesFixture.door_rule()
    plain.timeout = 3
    t.contains(codes(Rules.validate({ plain }, { actions = RulesFixture.ACTIONS })), "unknown_field@timeout")
    -- the existing rules are untouched
    t.eq(#Rules.validate({ RulesFixture.door_rule() }, { actions = RulesFixture.ACTIONS }), 0)
  end)

  t.test("step outputs feed later steps through templates; a whole placeholder keeps the value", function()
    local program = Fixture.setup()
    program.state.mode = "home"
    local count, problems = program.engine:load({ button("chain", {
      { id = "a", ["do"] = "echo", with = { n = 3, who = "{{fact.id}}" } },
      { id = "b", ["do"] = "echo", with = { n = "{{steps.a.n}}", text = "n={{steps.a.n}} mode={{state.mode}} at {{time}}",
        whole = "{{steps.a}}", run = "{{run.id}}" } },
    }) })
    t.eq(count, 1, codes(problems))
    program.press("chain")
    local run = program.engine:latest("chain")
    t.eq(run.status, "ok")
    t.eq(run.outputs.a.who, "chain")
    t.eq(run.outputs.b.n, 3, "a number stays a number")
    t.eq(run.outputs.b.text, "n=3 mode=home at 00:16")
    t.eq(run.outputs.b.whole.who, "chain", "a table stays a table")
    t.eq(run.outputs.b.run, "chain#1")
  end)

  t.test("async steps run in order across frames, and the frame never waits", function()
    local program = Fixture.setup()
    program.engine:load({ button("slowly", {
      { id = "one", ["do"] = "slow", with = { seconds = 2, value = "first" } },
      { id = "two", ["do"] = "slow", with = { seconds = 1, value = "{{steps.one.value}} then second" } },
      { id = "three", ["do"] = "echo", with = { v = "{{steps.two.value}}" } },
    }) })
    local fires = program.press("slowly")
    t.eq(#fires, 1)
    t.eq(fires[1].run, "slowly#1")
    t.eq(program.order[1], "start one")
    t.eq(#program.order, 1, "two has not started")
    program.step(1)
    t.eq(program.engine:latest("slowly").status, "running")
    program.step(1)
    t.eq(table.concat(program.order, ","), "start one,end one,start two")
    program.step(1)
    t.eq(table.concat(program.order, ","), "start one,end one,start two,end two,echo three")
    local run = program.engine:latest("slowly")
    t.eq(run.status, "ok")
    t.eq(run.outputs.three.v, "first then second")
    t.eq(run.duration, 3)
    local trace = program.engine:runs("slowly")[1]
    t.eq(trace.steps[1].started, 1000); t.eq(trace.steps[1].ended, 1002)
    t.eq(trace.steps[2].started, 1002); t.eq(trace.steps[2].ended, 1003)
    t.eq(trace.steps[2].output, "{value=\"first then second\"}")
    t.eq(trace.steps[2].input, "{seconds=1, value=\"first then second\"}")
  end)

  t.test("a step that times out is cancelled, and on_error runs with the error", function()
    local program = Fixture.setup()
    program.engine:load({ button("late", { { id = "wait", ["do"] = "never", timeout = 5 }, { id = "after", ["do"] = "echo" } },
      { on_error = { { id = "tell", ["do"] = "ui.notify", with = { text = "{{error.step}}: {{error.code}}: {{error.message}}" } } } }) })
    program.press("late")
    program.step(4)
    t.eq(program.engine:latest("late").status, "running")
    program.step(1)
    local run = program.engine:latest("late")
    t.eq(run.status, "failed")
    t.eq(program.cancelled, 1, "the handle was cancelled")
    t.eq(run.error.code, "timeout")
    t.eq(program.display:latest_toast().text, "wait: timeout: never did not finish in 5 s")
    local steps = program.engine:runs("late")[1].steps
    t.eq(#steps, 2, "after never ran")
    t.eq(steps[1].status, "timeout"); t.eq(steps[2].id, "tell"); t.eq(steps[2].phase, "on_error")
  end)

  t.test("a failure or a raise stops the run; continue goes on", function()
    local program = Fixture.setup()
    program.engine:load({
      button("raises", { { id = "b", ["do"] = "boom" }, { id = "n", ["do"] = "echo" } },
        { on_error = { { id = "e", ["do"] = "echo", with = { m = "{{error.message}}" } } } }),
      button("refused", { { id = "s", ["do"] = "slow", with = { fail = "no luck" } }, { id = "n", ["do"] = "echo" } }),
      button("onward", { { id = "s", ["do"] = "slow", with = { fail = "no luck" }, continue = true },
        { id = "n", ["do"] = "echo", with = { saw = "{{steps.s.error.message}}" } } }),
    })
    program.press("raises")
    local run = program.engine:latest("raises")
    t.eq(run.status, "failed")
    t.contains(run.outputs.e.m, "kaboom")
    t.eq(run.outputs.n, nil)
    program.press("refused"); program.press("onward")
    program.step(1)
    t.eq(program.engine:latest("refused").status, "failed")
    t.eq(program.engine:latest("refused").error.message, "no luck")
    local onward = program.engine:latest("onward")
    t.eq(onward.status, "ok")
    t.eq(onward.outputs.n.saw, "no luck")
  end)

  t.test("cancel stops a run and its waiting step; on_error does not run", function()
    local program = Fixture.setup()
    program.engine:load({ button("c", { { id = "w", ["do"] = "never" } }, { on_error = { { id = "e", ["do"] = "ui.notify", with = { text = "x" } } } }) })
    program.press("c")
    t.eq(program.engine:cancel("c"), 1)
    local run = program.engine:latest("c")
    t.eq(run.status, "cancelled")
    t.eq(program.cancelled, 1)
    t.eq(program.display:latest_toast(), nil)
    t.eq(program.engine:cancel("c"), 0, "nothing left to cancel")
  end)

  t.test("concurrency: drop, queue, restart, parallel", function()
    local program = Fixture.setup()
    local function flow(id, policy) return button(id, { { id = "s", ["do"] = "slow", with = { seconds = 2 } } }, { concurrency = policy }) end
    program.engine:load({ flow("drop"), flow("queue", "queue"), flow("restart", "restart"), flow("parallel", "parallel") })
    for _ = 1, 2 do
      for _, id in ipairs({ "drop", "queue", "restart", "parallel" }) do program.press(id) end
      program.step(1)
    end
    local function statuses(id)
      local out = {}
      for _, run in ipairs(program.engine:runs(id)) do out[#out + 1] = run.id .. "=" .. run.status end
      return table.concat(out, " ")
    end
    t.eq(statuses("drop"), "drop#1=ok", "the second press was dropped while running")
    t.contains(program.engine:explain("drop"), "flow dropped (drop: a run is in progress)")
    t.eq(statuses("restart"), "restart#1=cancelled restart#2=running")
    t.eq(statuses("parallel"), "parallel#1=ok parallel#2=running")
    t.eq(statuses("queue"), "queue#1=ok queue#2=running", "the queued press started when the first ended")
    program.step(2)
    t.eq(statuses("queue"), "queue#1=ok queue#2=ok")
    t.eq(statuses("restart"), "restart#1=cancelled restart#2=ok")
  end)

  t.test("a parallel group's timeout caps the timeouts of its steps", function()
    local Actions, Runner, Flow = Rules.Actions, Rules.Runner, Rules.Flow
    local reg = Actions.new()
    reg:define("hang", { async = true, start = function() return Actions.handle() end })
    local now = 0
    local r = Runner.new({ registry = reg, clock = function() return now end })
    local flow = { id = "g", steps = Flow.normalize_steps({ { id = "grp", timeout = 1, parallel = {
      { id = "a", ["do"] = "hang" }, { id = "b", ["do"] = "hang", timeout = 5 } } } }) }
    r:start(flow, {}, 0)
    now = 0.9; r:update(now)
    local run = r:latest("g")
    t.eq(run.status, "running")
    now = 1; r:update(now)
    t.eq(run.status, "failed", "the group's timeout (1 s), not the flow's 60 s or the step's 5 s")
    t.eq(run.steps[1].status, "timeout"); t.eq(run.error.code, "timeout")
  end)

  t.test("a step of a parallel group that fails at once stops the group starting the rest", function()
    local Actions, Runner, Flow = Rules.Actions, Rules.Runner, Rules.Flow
    local started = {}
    local reg = Actions.new()
    reg:define("hang", { async = true, start = function(_, ctx) started[#started + 1] = ctx.step; return Actions.handle() end })
    reg:define("boom", { run = function(_, ctx) started[#started + 1] = ctx.step; return nil, "boom" end })
    local r = Runner.new({ registry = reg, clock = function() return 10 end })
    local failing = { id = "f", steps = Flow.normalize_steps({ { id = "grp", parallel = {
      { id = "x", ["do"] = "hang" }, { id = "bad", ["do"] = "boom" }, { id = "late", ["do"] = "hang" } } } }) }
    r:start(failing, {}, 10)
    t.eq(table.concat(started, ","), "x,bad", "nothing after the failed step was started")
    local f = r:latest("f")
    t.eq(f.status, "failed")
    local by = {}
    for _, e in ipairs(f.steps) do by[e.id] = e.status end
    t.eq(by.x, "cancelled"); t.eq(by.bad, "failed"); t.eq(by.late, "cancelled")
  end)

  t.test("concurrency parallel is capped, and a running run is never forgotten", function()
    local Actions, Runner, Flow = Rules.Actions, Rules.Runner, Rules.Flow
    local reg = Actions.new()
    reg:define("hang", { async = true, start = function() return Actions.handle() end })
    reg:define("echo", { run = function() return {} end })
    local r = Runner.new({ registry = reg, clock = function() return 0 end, max_parallel = 10 })
    local p = { id = "p", concurrency = "parallel", steps = Flow.normalize_steps({ { id = "a", ["do"] = "hang" } }) }
    local first = r:start(p, {}, 0)
    local dropped = 0
    for _ = 1, 20 do
      local run, status = r:start(p, {}, 0)
      if not run then dropped = dropped + 1; t.eq(status, "dropped") end
    end
    t.eq((r:busy("p")), 10, "at most max_parallel at once"); t.eq(dropped, 11)
    t.eq(r:run(first.id), first, "the first run is still found although history keeps 8")
    t.eq(r:cancel(first.id, "x", 0), 1, "and can be cancelled by id")
    t.eq(#r:trace("p"), 10, "the running runs are kept past the history of 8")
    r:start(p, {}, 0)
    t.eq(r:run(first.id), nil)
    t.eq(Runner.new({ registry = reg, clock = function() return 0 end }).max_parallel, 8, "the default cap")
  end)

  t.test("a step with if is skipped when it does not hold; a parallel group waits for all", function()
    local program = Fixture.setup()
    program.engine:load({ button("branch", {
      { id = "both", parallel = {
        { id = "x", ["do"] = "slow", with = { seconds = 1, value = "yes" } },
        { id = "y", ["do"] = "slow", with = { seconds = 3, value = 7 } },
      } },
      { id = "car", ["do"] = "echo", ["if"] = { step = "x.value", op = "==", value = "yes" }, with = { said = "car" } },
      { id = "nocar", ["do"] = "echo", ["if"] = { step = "x.value", op = "==", value = "no" }, with = { said = "no car" } },
      { id = "sum", ["do"] = "echo", with = { y = "{{steps.y.value}}" } },
    }) })
    program.press("branch")
    t.eq(table.concat(program.order, ","), "start x,start y", "both started together")
    program.step(1)
    t.eq(program.engine:latest("branch").status, "running", "waits for y")
    program.step(2)
    local run = program.engine:latest("branch")
    t.eq(run.status, "ok")
    t.eq(run.outputs.car.said, "car")
    t.eq(run.outputs.nocar, nil)
    t.eq(run.outputs.sum.y, 7)
    local steps = program.engine:runs("branch")[1].steps
    t.eq(steps[4].id, "nocar"); t.eq(steps[4].status, "skipped")
    t.contains(steps[4].detail, "steps.x.value == \"no\" is \"yes\"")
  end)

  t.test("the trace: events, flow.step records, explain", function()
    local program = Fixture.setup()
    program.engine:load({ button("t", { { id = "a", ["do"] = "slow", with = { value = "v" } }, { id = "b", ["do"] = "ui.notify", with = { text = "{{steps.a.value}}" } } },
      { name = "Trace me" }) })
    program.press("t")
    program.step(1)
    t.eq(table.concat(program.seen, " "), "flow_started:t#1 rule_fired:t#1 flow_step:t#1:a:ok flow_step:t#1:b:ok flow_finished:t#1:ok")
    local names = {}
    for _, record in ipairs(program.commands:history()) do names[#names + 1] = record.name end
    t.eq(table.concat(names, ","), "flow.step,flows.notify,flow.step")
    local first = program.commands:history()[1]
    t.eq(first.payload.step, "a"); t.eq(first.payload.output.value, "v"); t.eq(first.source, "system")
    local text = program.engine:explain("t")
    t.contains(text, "step 1: a slow {value=\"v\"}")
    t.contains(text, "started: t#1")
    t.contains(text, "t#1 ok at 00:16:40, 1.00 s (fact ui)")
    t.contains(text, "a slow ok 1.00 s -> {value=\"v\"}")
    t.contains(Rules.describe(program.engine:rules()), "steps a slow -> b ui.notify")
  end)

  t.test("start runs a flow now; describe lists the actions and what is missing", function()
    local program = Fixture.setup()
    program.engine:load({ button("now", { { id = "a", ["do"] = "echo", with = { x = "{{fact.x}}" } } }) })
    local run = program.engine:start("now", { type = "manual", x = 5 })
    t.eq(run.outputs.a.x, 5)
    local text = program.registry:describe()
    t.contains(text, "wait (async): Wait, then go on.")
    t.contains(text, "  with: seconds* (how long)")
    t.contains(text, "llm.ask: not available: no model configured")
  end)
  t.test("an agent builds a flow from short lines; Setup wires the usual kit", function()
    local program = Fixture.setup()
    local flow, problems = Rules.build({
      id = "joke", name = "Tell a joke", concurrency = "restart",
      when = "fact ui action=press id=joke",
      steps = { 'ask: echo prompt="Tell me a short joke."', "tell ui.notify text={{steps.ask.prompt}}" },
      on_error = { 'oops ui.notify text="No joke: {{error.message}}"' },
    }, { steps = program.registry })
    t.eq(problems, nil, problems and problems[1].message)
    t.eq(flow.steps[1].id, "ask"); t.eq(flow.steps[1]["do"], "echo")
    t.eq(flow.steps[1].with.prompt, "Tell me a short joke.")
    t.eq(flow.on_error[1].with.text, "No joke: {{error.message}}")
    t.eq(flow["then"], nil)
    local _, bad = Rules.build({ id = "x", when = "fact ui", steps = { "lonely" } })
    t.eq(bad[1].code, "bad_text")
    local kit = Rules.flows({ commands = program.commands, clock = program.clock })
    t.eq(kit.engine:load({ flow }), 0, "echo is not in a fresh kit")
    t.contains(kit.missing["camera.snapshot"], "no cameras configured")
    flow.steps[1]["do"] = "log"
    flow.steps[1].with = { text = "{{fact.id}}" }
    flow.steps[2].with.text = "{{steps.ask.text}}"
    t.eq(kit.engine:load({ flow }), 1)
    kit.engine:feed({ type = "ui", action = "press", id = "joke" })
    t.eq(kit.display:latest_toast().text, "joke")
  end)
end
