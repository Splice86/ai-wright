local Commands = require("modules.core.commands")
local Events = require("modules.core.events")
local History = require("modules.core.history")
local Replay = require("modules.core.replay")
local Store = require("modules.core.store")

--- A tiny editor: units in a store, a spawn/despawn pair that inverts, a set that snapshots.
local function editor(opts)
  opts = opts or {}
  local now = 0
  local store = Store.new({ defaults = { units = {}, next_id = 1, color = "gray" } })
  local bus = Events.new()
  local commands = Commands.new({ state = store, events = bus })
  local history = History.new({ commands = commands, depth = opts.depth, merge_window = opts.merge_window,
    clock = function() return now end })
  history:define("spawn", {
    label = "Add unit",
    validate = function(_, p) return type(p.x) == "number", "x must be a number" end,
    apply = function(s, p)
      local id = "u" .. s:get("next_id")
      s:set("next_id", s:get("next_id") + 1)
      s:set("units." .. id, { x = p.x })
      return id
    end,
    invert = function(_, _, id) return "despawn", { id = id } end,
  })
  commands:define("despawn", {
    validate = function(s, p) return s:get("units." .. p.id) ~= nil, "no such unit" end,
    apply = function(s, p) s:set("units." .. p.id, nil) end,
  })
  history:define("move", {
    label = function(p) return "Move " .. p.id end,
    merge = function(p) return "move:" .. p.id end,
    apply = function(s, p)
      local from = s:get("units." .. p.id .. ".x")
      s:set("units." .. p.id .. ".x", p.x)
      return from
    end,
    invert = function(_, p, from) return { id = p.id, x = from } end,       -- same command
  })
  history:define("color", {
    label = "Change color",
    merge = "color",
    touches = function() return { "color" } end,
    apply = function(s, p) s:set("color", p.value) end,
  })
  return {
    store = store, bus = bus, commands = commands, history = history,
    advance = function(seconds) now = now + seconds end,
  }
end

return function(t)
  t.test("invert path: undo applies the inverse command, redo applies the original again", function()
    local e = editor()
    local id = e.commands:dispatch("spawn", { x = 3 })
    t.eq(id, "u1")
    t.ok(e.history:can_undo())
    t.eq(e.history:undo_label(), "Add unit")
    t.eq(e.history:undo(), "Add unit")
    t.eq(e.store:get("units.u1"), nil)
    t.ok(e.history:can_redo()); t.eq(e.history:can_undo(), false)
    t.eq(e.history:redo_label(), "Add unit")
    t.eq(e.history:redo(), "Add unit")
    t.eq(e.store:get("units.u2.x"), 3, "redo applied spawn again, which chose a new id")
    e.history:undo()
    t.eq(e.store:get("units.u2"), nil, "the inverse was computed afresh on redo")
  end)

  t.test("snapshot path: touched paths go back to their before and after values", function()
    local e = editor()
    e.commands:dispatch("color", { value = "red" })
    t.eq(e.store:get("color"), "red")
    e.history:undo()
    t.eq(e.store:get("color"), "gray")
    e.history:redo()
    t.eq(e.store:get("color"), "red")
  end)

  t.test("undo and redo are recorded commands; refusals say why", function()
    local e = editor()
    local done, why = e.history:undo()
    t.eq(done, nil); t.contains(why, "nothing to undo")
    local _, why2 = e.history:redo()
    t.contains(why2, "nothing to redo")
    e.commands:dispatch("spawn", { x = 1 })
    e.history:undo({ source = "agent" })
    t.eq(e.commands:last().name, "history.undo")
    t.eq(e.commands:last().source, "agent")
    local _, bad = e.commands:dispatch("spawn", { x = "no" })
    t.contains(bad, "x must")
    t.eq(e.history:can_undo(), false, "a refused command records nothing")
    t.eq(e.history:can_redo(), true, "and does not discard the redo branch")
  end)

  t.test("merge window: consecutive same-key edits collapse into one step", function()
    local e = editor({ merge_window = 0.5 })
    e.commands:dispatch("spawn", { x = 0 })
    for x = 1, 10 do e.advance(0.1); e.commands:dispatch("move", { id = "u1", x = x }) end
    t.eq(e.history:summary().undo, 2, "spawn, and one drag")
    t.eq(e.history:undo_label(), "Move u1")
    e.history:undo()
    t.eq(e.store:get("units.u1.x"), 0)
    e.history:redo()
    t.eq(e.store:get("units.u1.x"), 10)
    -- past the window, or after an undo, a new step starts
    e.advance(1); e.commands:dispatch("move", { id = "u1", x = 20 })
    t.eq(e.history:summary().undo, 3)
    e.history:undo(); e.commands:dispatch("move", { id = "u1", x = 30 })
    t.eq(e.history:summary().undo, 3, "the undone step is not extended")
    -- snapshot entries collapse: one before, the latest after
    for _, value in ipairs({ "red", "green", "blue" }) do e.commands:dispatch("color", { value = value }) end
    t.eq(e.history:summary().undo, 4)
    e.history:undo(); t.eq(e.store:get("color"), "gray")
    e.history:redo(); t.eq(e.store:get("color"), "blue")
  end)

  t.test("groups: begin/end make one step, nested groups join the outer one", function()
    local e = editor()
    e.history:begin_group("Paste")
    t.eq(e.history:can_undo(), false)
    e.commands:dispatch("spawn", { x = 1 })
    e.history:begin_group("inner")
    e.commands:dispatch("spawn", { x = 2 })
    e.commands:dispatch("color", { value = "red" })
    e.history:end_group()
    t.ok(e.history:summary().grouping)
    local _, why = e.history:undo()
    t.contains(why, "group is open")
    e.history:end_group()
    t.eq(e.history:summary().undo, 1)
    t.eq(e.history:undo_label(), "Paste")
    e.history:undo()
    t.eq(e.store:get("units.u1"), nil); t.eq(e.store:get("units.u2"), nil); t.eq(e.store:get("color"), "gray")
    e.history:redo()
    t.eq(e.store:get("units.u3.x"), 1); t.eq(e.store:get("units.u4.x"), 2); t.eq(e.store:get("color"), "red")
    -- an empty group is no step; end without begin is refused
    e.history:begin_group("nothing"); e.history:end_group()
    t.eq(e.history:summary().undo, 1)
    local _, none = e.history:end_group()
    t.contains(none, "no group")
    -- a group without a label takes its first change's
    e.history:begin_group(); e.commands:dispatch("color", { value = "blue" }); e.history:end_group()
    t.eq(e.history:undo_label(), "Change color")
  end)

  t.test("a refused inverse leaves the step and the state as they were", function()
    local e = editor()
    e.history:begin_group("Two")
    e.commands:dispatch("color", { value = "red" })
    e.commands:dispatch("spawn", { x = 1 })
    e.history:end_group()
    e.store:set("units.u1", nil)             -- removed behind the history's back
    local done, why = e.history:undo()
    t.eq(done, nil); t.contains(why, "no such unit")
    t.eq(e.history:summary().undo, 1)
    t.eq(e.store:get("color"), "red")
  end)

  t.test("depth bound drops the oldest steps", function()
    local e = editor({ depth = 3 })
    for x = 1, 5 do e.commands:dispatch("spawn", { x = x }) end
    t.eq(e.history:summary().undo, 3)
    while e.history:can_undo() do e.history:undo() end
    t.eq(e.store:get("units.u2.x"), 2, "the first two are beyond undo")
    t.eq(e.store:get("units.u3"), nil)
  end)

  t.test("a new change after undo discards the redo branch", function()
    local e = editor()
    e.commands:dispatch("color", { value = "red" })
    e.commands:dispatch("color", { value = "blue" })
    e.history:undo()
    t.ok(e.history:can_redo())
    e.commands:dispatch("spawn", { x = 1 })
    t.eq(e.history:can_redo(), false)
    t.eq(e.history:redo(), nil)
  end)

  t.test("clear empties both stacks; history_changed carries the summary", function()
    local e = editor()
    local facts = {}
    e.bus:on("history_changed", function(p) facts[#facts + 1] = p end)
    e.commands:dispatch("spawn", { x = 1 })
    e.history:undo()
    e.history:clear()
    t.eq(e.history:can_undo(), false); t.eq(e.history:can_redo(), false)
    t.eq(#facts, 3)
    t.eq(facts[1].reason, "record"); t.eq(facts[1].undo, 1); t.eq(facts[1].undo_label, "Add unit")
    t.eq(facts[2].reason, "undo"); t.eq(facts[2].redo, 1)
    t.eq(facts[3].reason, "clear"); t.eq(facts[3].undo, 0)
  end)

  t.test("a recorded session with undo and redo replays to the same state", function()
    local function sim()
      local e = editor({ merge_window = 0.25 })
      local ticks = 0
      -- the history's clock is simulation time, so a replay merges exactly as the session did
      e.history.clock = function() return ticks * 0.1 end
      return {
        bus = e.bus, e = e,
        dispatch = function(name, payload, o) return e.commands:dispatch(name, payload, o) end,
        step = function() ticks = ticks + 1 end,
        snapshot = function() return e.store:snapshot() end,
      }
    end
    local program = sim()
    local recorder = Replay.recorder({ seed = 1, step = 0.1 })
    recorder:watch(program.bus)
    local plan = {
      [0] = { "spawn", { x = 0 } }, [1] = { "move", { id = "u1", x = 1 } }, [2] = { "move", { id = "u1", x = 2 } },
      [6] = { "move", { id = "u1", x = 3 } }, [7] = { "history.undo", {} }, [8] = { "history.undo", {} },
      [9] = { "history.redo", {} }, [10] = { "history.begin", { label = "g" } }, [11] = { "color", { value = "red" } },
      [12] = { "spawn", { x = 9 } }, [13] = { "history.end", {} }, [14] = { "history.undo", {} },
    }
    for tick = 0, 19 do
      if plan[tick] then program.dispatch(plan[tick][1], plan[tick][2], { tick = tick }) end
      program.step()
    end
    t.eq(program.e.store:get("units.u1.x"), 2, "two undos took back the late move and the drag; redo the drag")
    local recording = recorder:finish(20, Replay.hash(program.snapshot()))
    local result = Replay.run(recording, { setup = sim })
    t.ok(result.ok, "replay diverged")
    t.eq(#result.refused, 0)
    t.eq(result.sim.e.history:summary().redo, 1)
    -- the inverses undo applied were not dispatched, so they are not in the recording
    for _, command in ipairs(recording.commands) do t.ok(command.name ~= "despawn") end
  end)

  t.test("without a history, definitions with invert/touches work as plain commands", function()
    local store = Store.new({ defaults = { color = "gray" } })
    local commands = Commands.new({ state = store })
    commands:define("color", { touches = function() return { "color" } end, merge = "color",
      invert = function() return { value = "gray" } end, apply = function(s, p) s:set("color", p.value) end })
    t.eq(commands:dispatch("color", { value = "red" }), true)
    t.eq(store:get("color"), "red")
    t.eq(commands:get("history.undo"), nil)
  end)

  t.test("track asks for a way back and wraps a command only once", function()
    local commands = Commands.new({ state = Store.new() })
    local history = History.new({ commands = commands })
    commands:define("noop", { apply = function() end })
    t.eq(pcall(history.track, history, "noop"), false)
    t.eq(pcall(history.track, history, "missing"), false)
    commands:define("set", { touches = function() return { "v" } end, apply = function(s, p) s:set("v", p.v) end })
    history:track("set"); history:track("set")
    commands:dispatch("set", { v = 1 })
    t.eq(history:summary().undo, 1)
    history:undo()
    t.eq(commands.state:get("v"), nil)
  end)

  -- A store subscriber that mirrors `a` into `b` with a tracked command fires during undo; it
  -- must not record a new step, clear redo, or make undo pop that step instead of its own.
  t.test("a tracked dispatch made by a reaction during undo/redo is applied, not recorded", function()
    local store = Store.new({ defaults = { a = 0, b = 0 } })
    local commands = Commands.new({ state = store })
    local history = History.new({ commands = commands, clock = function() return 0 end })
    history:define("set_a", { touches = function() return { "a" } end, apply = function(s, p) s:set("a", p.v) end })
    history:define("set_b", { touches = function() return { "b" } end, apply = function(s, p) s:set("b", p.v) end })
    local busy = false
    store:subscribe(function(path, value)
      if path == "a" and not busy then busy = true; commands:dispatch("set_b", { v = value }); busy = false end
    end)
    commands:dispatch("set_a", { v = 5 })
    t.eq(store:get("b"), 5)
    local before = history:summary().undo
    t.eq(history:undo(), "set_a")
    t.eq(store:get("a"), 0); t.eq(store:get("b"), 0, "the reaction still ran")
    t.eq(history:summary().undo, before - 1, "exactly the undone step left the undo list")
    t.eq(history:summary().redo, 1, "and it is the one redo offers")
    t.eq(history:redo_label(), "set_a")
    t.eq(history:redo(), "set_a")
    t.eq(store:get("a"), 5); t.eq(store:get("b"), 5)
    t.eq(history:summary().undo, before); t.eq(history:summary().redo, 0)
  end)

  -- A live reload defines its commands again; the new apply must still be tracked.
  t.test("redefining a tracked command wraps the new definition", function()
    local store = Store.new({ defaults = { a = 0 } })
    local commands = Commands.new({ state = store })
    local history = History.new({ commands = commands })
    history:define("set_a", { touches = function() return { "a" } end, apply = function(s, p) s:set("a", p.v) end })
    history:define("set_a", { touches = function() return { "a" } end, apply = function(s, p) s:set("a", p.v * 10) end })
    commands:dispatch("set_a", { v = 1 })
    t.eq(store:get("a"), 10, "the new apply runs")
    t.eq(history:can_undo(), true, "and is still undoable")
    history:undo()
    t.eq(store:get("a"), 0)
    history:redo()
    t.eq(store:get("a"), 10, "redo uses the new definition too")
  end)

  -- The default clock is not os.clock (CPU time), and a replay honours the recorded `at`.
  t.test("without opts.clock, merging reads the dispatch's time, so a replay merges the same", function()
    local function session()
      local store = Store.new({ defaults = { color = "gray" } })
      local commands = Commands.new({ state = store, clock = function() return 1000 end })
      local history = History.new({ commands = commands, merge_window = 1 })
      history:define("color", { touches = function() return { "color" } end, merge = "color",
        apply = function(s, p) s:set("color", p.value) end })
      return commands, history
    end
    local commands, history = session()
    commands:dispatch("color", { value = "red" }, { now = 0 })
    commands:dispatch("color", { value = "blue" }, { now = 0.5 })
    commands:dispatch("color", { value = "green" }, { now = 5 })
    t.eq(history:summary().undo, 2, "0 and 0.5 merge; 5 is a new step")
    local again_commands, again = session()
    again_commands:replay(commands:history())
    t.eq(again:summary().undo, 2, "the replay merged by the recorded times, not by when it ran")
  end)
end
