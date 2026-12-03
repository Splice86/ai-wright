local FSM = require("modules.core.fsm")

return function(t)
  t.test("transitions, guards and errors", function()
    local log = {}
    local fsm = FSM.new({
      initial = "idle",
      states = {
        idle = { enter = function() log[#log + 1] = "idle+" end, update = function(_, dt) log[#log + 1] = "u" .. dt end },
        run = { enter = function() log[#log + 1] = "run+" end },
      },
      transitions = {
        { from = "idle", on = "start", to = "run", guard = function() return true end },
        { from = "run", on = "stop", to = "idle" },
      },
    })
    t.eq(fsm:state(), "idle")
    t.eq(fsm:fire("start"), true)
    t.eq(fsm:state(), "run")
    fsm:update(0.5)
    local ok, why = fsm:fire("start")
    t.eq(ok, false)
    t.contains(why, "no transition")
    t.eq(fsm:fire("stop"), true)
    t.eq(fsm:state(), "idle")
    t.contains(table.concat(log, ","), "idle+")
  end)

  t.test("push and pop return to the previous state", function()
    local fsm = FSM.new({
      initial = "play",
      states = { play = {}, pause = {}, settings = {} },
      transitions = {},
    })
    fsm:push("pause")
    t.eq(fsm:state(), "pause")
    fsm:push("settings")
    t.eq(fsm:state(), "settings")
    t.eq(fsm:pop(), true)
    t.eq(fsm:state(), "pause")
    t.eq(fsm:pop(), true)
    t.eq(fsm:state(), "play")
    t.eq(fsm:pop(), false)
  end)
  t.test("push pauses the state beneath (no exit) and pop resumes it", function()
    local calls = {}
    local function log(name) return function() calls[#calls + 1] = name end end
    local fsm = FSM.new({
      initial = "play",
      states = {
        play = { enter = log("play.enter"), exit = log("play.exit"), pause = log("play.pause"), resume = log("play.resume") },
        menu = { enter = log("menu.enter"), exit = log("menu.exit") },
      },
    })
    calls = {}
    fsm:push("menu")
    fsm:pop()
    t.eq(table.concat(calls, ","), "play.pause,menu.enter,menu.exit,play.resume")
  end)

  t.test("can passes the payload to the guard, as fire does", function()
    local fsm = FSM.new({
      initial = "idle",
      states = { idle = {}, run = {} },
      transitions = {
        { from = "idle", on = "go", to = "run", guard = function(_, _, _, payload) return payload ~= nil and payload.ok == true end },
      },
    })
    t.eq(fsm:can("go", { ok = true }), true)
    t.eq(fsm:can("go", { ok = false }), false)
    t.eq(fsm:can("go"), false)
    t.eq(fsm:fire("go", { ok = true }), true)
  end)

  -- A transition to a state that does not exist must not assert inside `fire` (it promises
  -- false and a reason).
  t.test("a transition to an unknown state is refused where it is added, and fire never raises", function()
    local ok, err = pcall(FSM.new, { states = { idle = {} }, initial = "idle",
      transitions = { { from = "idle", on = "go", to = "nowhere" } } })
    t.eq(ok, false)
    t.contains(tostring(err), "unknown state: nowhere")
    local fsm = FSM.new({ states = { idle = {}, run = {} }, initial = "idle", transitions = { { from = "idle", on = "go", to = "run" } } })
    fsm.states.run = nil                                  -- removed later (a reload)
    local fired, why = fsm:fire("go")
    t.eq(fired, false)
    t.contains(tostring(why), "unknown state: run")
    t.eq(fsm:state(), "idle")
  end)
end
