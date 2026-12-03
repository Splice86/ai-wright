-- Working alongside the human: their steps with a cursor, one clock block everywhere, and
-- watches that wake the agent (watch.jsonl and program_wait).
local helpers = require("modules.core.spec.helpers")
local Testkit = require("modules.core.dev.testkit")
local Audit = require("modules.core.audit")
local Clocks = require("modules.core.dev.clocks")
local Watches = require("modules.core.dev.watches")
local Act = require("modules.core.dev.act")
local Dev = require("modules.core.dev")
local widgets = require("modules.core.widgets")
local dialog = require("modules.core.dialog")
local rect = require("modules.core.rect")
local json = require("modules.core.json")

local function screen(program)
  return Testkit.screen(function(ui, a)
    if widgets.button(ui, { id = "save", rect = rect.new(20, 20, 100, 30), label = "Save" }) then a.saved = (a.saved or 0) + 1 end
    a.sound = widgets.checkbox(ui, { id = "sound", rect = rect.new(20, 60, 160, 24), label = "Sound", value = a.sound })
    a.volume = widgets.slider(ui, { id = "volume", rect = rect.new(20, 100, 200, 24), label = "Volume", value = a.volume or 0 })
    ui:zone({ id = "map", rect = rect.new(20, 300, 400, 200), role = "canvas", label = "Map", gestures = true })
    dialog.draw(ui, "confirm")
  end, { program = program or {} })
end

-- The person's own input: host events carry no source.
local function human_click(s, id)
  local zone = assert(s.ui:find_zone(id), "no zone " .. id)
  local x, y = zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h / 2
  s.ui:queue_event({ type = "pointer_move", x = x, y = y })
  s.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1 })
  s.frame()
  s.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1 })
  s.frame(2)
end

local function finger(s, kind, id, x, y) s.ui:queue_event({ type = kind, id = id, x = x, y = y, touch = true }) end

local function steps_of(audit, action)
  local out = {}
  for _, step in ipairs(audit.steps) do if step.action == action then out[#out + 1] = step end end
  return out
end

local function act(s, args, opts)
  local ticket = assert(Act.start(s.ui, args, opts))
  for _ = 1, 200 do
    local result, err = Act.settle(s.ui, ticket)
    if result or err then return result, err end
    s.frame()
  end
end

return function(t)
  t.test("clocks: local ISO wall time with milliseconds and offset, uptime, frame, program", function()
    local mono, epoch = 100, 1700000000
    local clocks = Clocks.new({ mono = function() return mono end, time = function() return epoch end,
      frame = function() return 42 end, program = function() return { tick = 7, time = 0.5, paused = false } end })
    local stamp = clocks:stamp()
    t.ok(stamp.wall:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d%d%d") ~= nil, stamp.wall)
    t.ok(stamp.wall:match("Z$") or stamp.wall:match("[+-]%d%d:%d%d$"), "an offset: " .. stamp.wall)
    t.eq(stamp.uptime, 0); t.eq(stamp.frame, 42); t.eq(stamp.program.tick, 7); t.eq(stamp.program.paused, false)
    -- the second ticks over: from then on the milliseconds count from that boundary
    mono, epoch = 100.3, 1700000001
    clocks:stamp()
    mono = 100.55
    local later = clocks:stamp()
    t.eq(later.wall:match("%.(%d%d%d)"), "250")
    t.eq(later.uptime, 0.55)
    t.eq(os.date("%S", 1700000001), later.wall:match(":(%d%d)%.%d%d%d"), "the whole seconds are the wall clock's")
    t.ok(Clocks.offset(0):match("^Z$") or Clocks.offset(0):match("^[+-]%d%d:%d%d$"))
  end)

  t.test("steps: a press with role and label, the change it made, the source, a clock, a growing seq", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui, stamp = function() return { frame = s.ui.frame, uptime = 1 } end }):install()
    s.frame()
    human_click(s, "sound")
    local click = steps_of(audit, "click")[1]
    t.eq(click.target, "sound"); t.eq(click.role, "checkbox"); t.eq(click.label, "Sound"); t.eq(click.source, "human")
    t.ok(click.clock and click.clock.frame, "the clock block")
    local change = steps_of(audit, "change")[1]
    t.eq(change.target, "sound"); t.eq(change.value, true); t.eq(change.from, false); t.eq(change.source, "human")
    t.ok(change.seq > click.seq)
    -- the agent's press is the agent's
    assert(act(s, { action = "press", target = "sound" }, { audit = audit }))
    local last = steps_of(audit, "change")
    t.eq(last[#last].source, "agent"); t.eq(last[#last].value, false)
  end)

  t.test("steps: a slider dragged is one change; a program's own change says program; layers open and close", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    s.ui:queue_event({ type = "pointer_move", x = 22, y = 112 })
    s.ui:queue_event({ type = "pointer_down", x = 22, y = 112, button = 1 })
    s.frame()
    for x = 40, 220, 30 do
      s.ui:queue_event({ type = "pointer_move", x = x, y = 112 })
      s.frame()
    end
    s.ui:queue_event({ type = "pointer_up", x = 220, y = 112, button = 1 })
    s.frame(2)
    local changes = steps_of(audit, "change")
    t.eq(#changes, 1, "one step for the drag")
    t.eq(changes[1].from, 0); t.near(changes[1].value, 1, 0.01)
    for _ = 1, 10 do s.frame() end
    s.program.volume = 0.25
    s.frame(2)
    changes = steps_of(audit, "change")
    t.eq(changes[#changes].source, "program", "nobody touched it")
    dialog.confirm(s.ui, "confirm", { title = "Sure?" })
    s.frame(3)
    t.eq(steps_of(audit, "layer_open")[1].target, "dialog:confirm")
    t.eq(steps_of(audit, "layer_open")[1].modal, true)
    s.ui:queue_event({ type = "key", key = "escape", mods = {} })
    s.frame(30)
    t.eq(steps_of(audit, "layer_close")[1].target, "dialog:confirm")
  end)

  t.test("steps: the person's fingers as gestures: tap, swipe, touch_drag, long_press, pinch, rotate", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    local function gesture() local list = steps_of(audit, "gesture") return list[#list] end
    finger(s, "touch_down", 1, 100, 400); s.frame(); finger(s, "touch_up", 1, 100, 400); s.frame()
    t.eq(gesture().gesture, "tap"); t.eq(gesture().target, "map"); t.eq(gesture().source, "human")
    finger(s, "touch_down", 1, 300, 400); s.frame()
    finger(s, "touch_move", 1, 200, 400); s.frame()
    finger(s, "touch_up", 1, 150, 400); s.frame()
    t.eq(gesture().gesture, "swipe"); t.eq(gesture().dx, -150)
    finger(s, "touch_down", 1, 100, 400); s.frame()
    for x = 110, 200, 10 do finger(s, "touch_move", 1, x, 400); s.frame(3) end
    finger(s, "touch_up", 1, 200, 400); s.frame()
    t.eq(gesture().gesture, "touch_drag")
    finger(s, "touch_down", 1, 100, 400); s.frame(50); finger(s, "touch_up", 1, 100, 400); s.frame()
    t.eq(gesture().gesture, "long_press"); t.ok(gesture().seconds >= 0.55)
    finger(s, "touch_down", 1, 200, 400); finger(s, "touch_down", 2, 260, 400); s.frame()
    finger(s, "touch_move", 1, 150, 400); finger(s, "touch_move", 2, 310, 400); s.frame()
    finger(s, "touch_up", 1, 150, 400); finger(s, "touch_up", 2, 310, 400); s.frame()
    t.eq(gesture().gesture, "pinch"); t.eq(gesture().fingers, 2)
    finger(s, "touch_down", 1, 200, 400); finger(s, "touch_down", 2, 300, 400); s.frame()
    finger(s, "touch_move", 1, 210, 360); finger(s, "touch_move", 2, 290, 440); s.frame()
    finger(s, "touch_up", 1, 210, 360); finger(s, "touch_up", 2, 290, 440); s.frame()
    t.eq(gesture().gesture, "rotate")
    assert(act(s, { action = "swipe", target = "map", dx = 0, dy = -150 }, { audit = audit }))
    t.eq(gesture().source, "agent", "the agent's swipe is the agent's")
  end)

  t.test("since: every step after the cursor exactly once, in pages, and a reset after clear", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    local page = audit:since(0)
    local cursor = page.cursor
    t.eq(page.steps[1].action, "session")
    human_click(s, "save")
    human_click(s, "save")
    page = audit:since(cursor, 1)
    t.eq(#page.steps, 1); t.eq(page.more, true)
    local seen, all = {}, {}
    local function take(list_)
      for _, step in ipairs(list_) do
        t.eq(all[step.seq], nil, "never twice")
        all[step.seq] = true
        if step.action == "click" then seen[#seen + 1] = step.seq end
      end
    end
    take(page.steps)
    cursor = page.cursor
    repeat
      page = audit:since(cursor, 1)
      take(page.steps)
      cursor = page.cursor
    until not page.more
    t.eq(#seen, 2, "two clicks, no repeats")
    t.ok(seen[2] > seen[1])
    t.eq(#audit:since(cursor).steps, 0, "nothing new")
    human_click(s, "save")
    t.eq(steps_of({ steps = audit:since(cursor).steps }, "click")[1].target, "save")
    audit:clear()
    page = audit:since(cursor)
    t.eq(page.reset, true)
  end)

  t.test("watch: match by id, action (press), label, value; once; cooldown; the agent's steps ignored", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    local hits = {}
    audit:watch({ id = "sound", action = "press" }, function(step) hits[#hits + 1] = "press:" .. step.target end)
    audit:watch({ label = "soun", action = "change", value = true }, function(step) hits[#hits + 1] = "on" end)
    audit:watch({ id_prefix = "sa" }, function() hits[#hits + 1] = "save" end, { once = true })
    human_click(s, "sound")
    t.eq(table.concat(hits, ","), "press:sound,on")
    human_click(s, "sound")
    t.eq(table.concat(hits, ","), "press:sound,on,press:sound", "turned off: the value does not match")
    human_click(s, "save"); human_click(s, "save")
    t.eq(hits[#hits], "save"); t.eq(#hits, 4, "once")
    hits = {}
    assert(act(s, { action = "press", target = "sound" }, { audit = audit }))
    t.eq(#hits, 0, "the agent's own press does not hit")
    local mine = audit:watch({ id = "sound", action = "press" }, function() hits[#hits + 1] = "mine" end, { agent = true })
    assert(act(s, { action = "press", target = "sound" }, { audit = audit }))
    t.eq(table.concat(hits, ","), "mine", "unless the watch asks for it")
    t.eq(audit:unwatch(mine), true)
    local cool = {}
    local clock = 0
    audit.stamp = function() return { uptime = clock } end
    audit:watch({ id = "save", action = "press" }, function() cool[#cool + 1] = clock end, { cooldown = 5 })
    human_click(s, "save"); clock = 2; human_click(s, "save"); clock = 6; human_click(s, "save")
    t.eq(table.concat(cool, ","), "0,6")
    t.ok(Audit.matches({ action = "press" }, { action = "click" }))
    t.ok(not Audit.matches({ role = "button" }, { action = "click", role = "checkbox" }))
  end)

  t.test("Watches: a hit is a line in the file and the answer to a wait; nothing is missed between waits", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    local dir = helpers.tmp_path("dev-watch")
    os.remove(dir .. "/watch.jsonl")
    require("modules.core.fileio").ensure_dir(dir)
    local now = 0
    local watches = Watches.new({ audit = audit, path = dir .. "/watch.jsonl", mono = function() return now end,
      stamp = function() return { uptime = now } end })
    local w = assert(watches:add({ match = { id = "sound", action = "press" }, note = "sound toggled" }))
    t.eq(w.id ~= nil, true); t.eq(#watches:list(), 1)
    local _, err = watches:add({ match = { idd = "x" } })
    t.contains(err, "unknown match field idd")
    local answers = {}
    watches:wait("r1", nil, 10, function(result) answers[#answers + 1] = result end)
    t.eq(#answers, 0, "nothing yet")
    human_click(s, "sound")
    t.eq(#answers, 1); t.eq(answers[1].hits[1].watch, w.id); t.eq(answers[1].hits[1].note, "sound toggled")
    t.eq(answers[1].hits[1].step.target, "sound")
    human_click(s, "sound")                    -- nobody waiting: kept for the next wait
    watches:wait("r2", w.id, 10, function(result) answers[#answers + 1] = result end)
    t.eq(#answers, 2); t.eq(answers[2].hits[1].hit, 2, "answered at once with the hit it had not given")
    watches:wait("r3", nil, 5, function(result) answers[#answers + 1] = result end)
    now = 6
    watches:serve()
    t.eq(answers[3].timed_out, true); t.eq(#answers[3].hits, 0)
    local lines = {}
    for line in io.lines(dir .. "/watch.jsonl") do lines[#lines + 1] = json.decode(line) end
    t.eq(#lines, 2); t.eq(lines[1].watch, w.id); t.eq(lines[1].step.action, "click"); t.eq(lines[2].hit, 2)
    t.eq(watches:remove(w.id), true); t.eq(#watches:list(), 0)
    human_click(s, "sound")
    t.eq(#watches.hits, 2, "a removed watch no longer hits")
    watches:wait("r4", "nope", 1, function(result, why) answers[#answers + 1] = why end)
    t.contains(answers[#answers], "there is no watch nope")
  end)

  t.test("the dev layer: an audit by default, and program_ui, program_act, program_steps, program_watch, program_wait end to end", function()
    local s = screen()
    local dir = helpers.tmp_path("dev-ui-bridge")
    for _, name in ipairs({ "to_program.jsonl", "to_bridge.jsonl", "watch.jsonl" }) do os.remove(dir .. "/" .. name) end
    local dev = Dev.new({ backend = s.backend, ui = s.ui, dir = dir, title = "Spec", safe = false })
    t.ok(dev.audit ~= nil, "a dev run with a Ui has an audit without asking")
    s.frame()
    local function request(id, name, args)
      local handle = assert(io.open(dir .. "/to_program.jsonl", "ab"))
      handle:write(json.encode({ type = "request", id = id, name = name, args = args or json.object() }) .. "\n")
      handle:close()
    end
    local function response(id)
      local handle = io.open(dir .. "/to_bridge.jsonl", "rb")
      if not handle then return nil end
      local found
      for line in handle:lines() do
        local ok, record = pcall(json.decode, line)
        if ok and type(record) == "table" and record.type == "response" and record.id == id then found = record end
      end
      handle:close()
      return found
    end
    local function frame() dev:update(1 / 60); s.frame() end
    local function until_answered(id)
      for _ = 1, 100 do
        local r = response(id)
        if r then return r end
        frame()
      end
    end

    request("u1", "ui", { roles = { "checkbox" } })
    frame()
    local u1 = assert(response("u1"))
    t.eq(u1.ok, true); t.eq(u1.result.nodes[1].id, "sound"); t.eq(u1.result.nodes[1].checked, false)
    t.ok(u1.result.clock.wall and u1.result.clock.uptime and u1.result.clock.frame, "program_ui carries the clock")

    request("a1", "act", { action = "press", target = "label=Sound", shot = true })
    t.eq(dev:wants_frame(), true)
    dev:update(1 / 60)
    t.eq(response("a1"), nil, "answered after the frames that take it")
    local a1 = assert(until_answered("a1"))
    t.eq(a1.ok, true); t.eq(s.program.sound, true); t.eq(a1.result.changed[1].id, "sound")
    t.ok(a1.result.clock.wall, "program_act carries the clock")
    t.ok(a1.result.shot and a1.result.shot.path:match("%.png$"), "shot = true: a screenshot after the step")
    t.ok(a1.result.shot.clock and a1.result.shot.clock.frame, "the screenshot descriptor carries the clock")

    request("a2", "act", { action = "press", target = "svae" })
    local a2 = assert(until_answered("a2"))
    t.eq(a2.ok, false); t.contains(a2.error, "save (Save)")

    request("w1", "watch", { match = { id = "sound", action = "press" }, note = "the human toggled sound" })
    frame()
    local w1 = assert(response("w1"))
    t.eq(w1.ok, true); t.eq(w1.result.file, dir .. "/watch.jsonl")
    local watch_id = w1.result.watch.id

    request("s0", "steps", { agent = true })
    frame()
    local s0 = assert(response("s0"))
    local cursor = s0.result.cursor
    local agent_click
    for _, step in ipairs(s0.result.steps) do if step.action == "click" then agent_click = step end end
    t.eq(agent_click.source, "agent", "agent=true shows the agent's own steps")

    request("q1", "wait", { timeout = 30 })
    frame()
    t.eq(response("q1"), nil, "waiting")
    request("a3", "act", { action = "press", target = "sound" })
    until_answered("a3")
    t.eq(response("q1"), nil, "the agent's own press does not wake it")
    human_click(s, "sound")                  -- the person
    local q1 = assert(until_answered("q1"))
    t.eq(q1.ok, true); t.eq(q1.result.hits[1].watch, watch_id); t.eq(q1.result.hits[1].step.source, "human")
    t.eq(q1.result.hits[1].note, "the human toggled sound")
    t.ok(q1.result.hits[1].clock.wall)
    local line
    for text in io.lines(dir .. "/watch.jsonl") do line = json.decode(text) end
    t.eq(line.watch, watch_id); t.eq(line.step.target, "sound"); t.eq(line.step.label, "Sound")

    request("s1", "steps", { since = cursor })
    frame()
    local s1 = assert(response("s1"))
    local press
    for _, step in ipairs(s1.result.steps) do
      t.ok(step.source ~= "agent", "the agent's steps are left out by default")
      if step.action == "click" then press = step end
    end
    t.eq(press.target, "sound"); t.ok(press.clock.wall and press.clock.uptime and press.clock.frame)
    local function seq_of(c) return tonumber(tostring(c):match(":(%d+)$")) end
    t.ok(seq_of(s1.result.cursor) > seq_of(cursor), "the cursor moved on"); t.ok(s1.result.now.wall)

    request("l1", "watches", {})
    frame()
    t.eq(assert(response("l1")).result.watches[1].hits, 1)
    request("x1", "unwatch", { id = watch_id })
    frame()
    t.eq(assert(response("x1")).result.removed, true)

    request("st", "state", {})
    frame()
    t.ok(assert(response("st")).result.now.wall, "program_state has now")
    request("cx", "context", {})
    frame()
    t.ok(assert(response("cx")).result.now.uptime ~= nil, "program_context has now")
    local record = dev.ledger:recent(1)[1]
    t.ok(record.clock and record.clock.wall, "every ledger record carries the clock")
  end)

  t.test("program_act host = true: the person's input path, so watches hit and a lock blocks it", function()
    local s = screen()
    local audit = Audit.new({ ui = s.ui }):install()
    s.frame()
    local pushed = {}
    -- The program's LÖVE callbacks, as the gallery's main.lua has them: host events carry no source.
    local function push(name, a, b, c)
      pushed[#pushed + 1] = name
      if name == "mousemoved" then s.ui:queue_event({ type = "pointer_move", x = a, y = b })
      elseif name == "mousepressed" then s.ui:queue_event({ type = "pointer_down", x = a, y = b, button = c })
      elseif name == "mousereleased" then s.ui:queue_event({ type = "pointer_up", x = a, y = b, button = c }) end
    end
    local hits = 0
    audit:watch({ id = "sound", action = "press" }, function() hits = hits + 1 end)
    local ticket = assert(Act.start(s.ui, { action = "press", target = "sound", host = true }, { audit = audit, push = push }))
    for _ = 1, 20 do if Act.settle(s.ui, ticket) then break end s.frame() end
    t.eq(s.program.sound, true); t.eq(hits, 1, "the watch took it as the person's")
    t.eq(table.concat(pushed, ","), "mousemoved,mousepressed,mousereleased")
    local click = steps_of(audit, "click")[1]
    t.eq(click.source, "human")
    local note = steps_of(audit, "note")[1]
    t.eq(note.data.host, true, "the audit still notes that the agent asked for it")
    require("modules.core.control").new({ ui = s.ui, mode = "locked" }):install()
    ticket = assert(Act.start(s.ui, { action = "press", target = "sound", host = true }, { push = push }))
    for _ = 1, 20 do if Act.settle(s.ui, ticket) then break end s.frame() end
    t.eq(s.program.sound, true, "a locked window keeps the person (and host input) out")
    ticket = assert(Act.start(s.ui, { action = "key", key = "ctrl+s", host = true }, { push = push }))
    local _, err = Act.settle(s.ui, ticket)
    t.contains(err, "cannot hold a modifier")
    local _, why = Act.start(s.ui, { action = "set_value", target = "volume", value = 1, host = true }, { push = push })
    t.contains(why, "not input a person makes")
  end)

  t.test("an error the program stops on is a step a watch can wake on", function()
    local s = screen()
    local dir = helpers.tmp_path("dev-watch-error")
    os.remove(dir .. "/watch.jsonl")
    local dev = Dev.new({ backend = s.backend, ui = s.ui, dir = dir, title = "Spec", safe = { watchdog = false } })
    s.frame()
    local hit
    dev.audit:watch({ action = "error" }, function(step) hit = step end)
    dev:run_program("update", function() error("boom") end)
    t.ok(hit, "the error reached the watch"); t.contains(hit.message, "boom"); t.eq(hit.source, "system")
    t.eq(Dev.new({ backend = s.backend, ui = screen().ui, dir = dir, audit = false }).audit, nil, "audit = false: none")
  end)
end
