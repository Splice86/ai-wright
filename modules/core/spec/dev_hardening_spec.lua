-- The dev platform keeps the human's secrets, its channel and its clocks honest: what is typed into a
-- password field, a cursor across a restart, an idle on-demand program, the channel files' size and owner,
-- main-thread tests, calls known to block, the wall clock after a sleep, and the task/package scripts.
local helpers = require("modules.core.spec.helpers")
local Testkit = require("modules.core.dev.testkit")
local Audit = require("modules.core.audit")
local Clocks = require("modules.core.dev.clocks")
local Protocol = require("modules.core.dev.protocol")
local Bridge = require("modules.core.dev.bridge")
local Ledger = require("modules.core.dev.ledger")
local Guard = require("modules.core.guard")
local Dev = require("modules.core.dev")
local field = require("modules.core.field")
local filedialog = require("modules.core.filedialog")
local fileio = require("modules.core.fileio")
local rect = require("modules.core.rect")
local json = require("modules.core.json")

local function now() return love.timer.getTime() end

local function fresh(name)
  local dir = helpers.tmp_path(name)
  fileio.ensure_dir(dir)
  for _, file in ipairs({ "to_program.jsonl", "to_bridge.jsonl", "to_program.jsonl.1", "to_bridge.jsonl.1", "watch.jsonl",
    "ledger.jsonl", "status.json" }) do os.remove(dir .. "/" .. file) end
  os.execute("rm -rf '" .. dir .. "/pins'")
  return dir
end

local function request(dir, id, name, args)
  local handle = assert(io.open(dir .. "/to_program.jsonl", "ab"))
  handle:write(json.encode({ type = "request", id = id, name = name, args = args or json.object() }) .. "\n")
  handle:close()
end

local function response(dir, id)
  local found
  for line in (fileio.read_all(dir .. "/to_bridge.jsonl") or ""):gmatch("[^\n]+") do
    local ok, record = pcall(json.decode, line)
    if ok and type(record) == "table" and record.type == "response" and record.id == id then found = record end
  end
  return found
end

-- A loop the JIT cannot compile, so the guard's count hook runs in it.
local function spin(seconds)
  local stop = now() + seconds
  while now() < stop do local _ = function() end end
end

local function shell_ok(...)
  for _, tool in ipairs({ ... }) do
    local probe = io.popen("command -v " .. tool .. " >/dev/null 2>&1 && echo yes")
    local found = probe and probe:read("*l")
    if probe then probe:close() end
    if found ~= "yes" then return false end
  end
  return true
end

return function(t)
  -- 1. Secrets ---------------------------------------------------------------------------------

  t.test("what the human types into a password field reaches no step, program_steps, context, pin or watch", function()
    local s = Testkit.screen(function(ui, program)
      program.pw = field.widget(ui, { id = "pw", rect = rect.new(20, 20, 240, 30), value = program.pw or "", password = true })
      program.name = field.widget(ui, { id = "name", rect = rect.new(20, 70, 240, 30), value = program.name or "" })
    end)
    local dir = fresh("hardening-secret")
    local dev = Dev.new({ backend = s.backend, ui = s.ui, dir = dir, title = "Spec", safe = false })
    s.frame()
    assert(dev.watches:add({ match = { action = "type" } }))
    assert(dev.watches:add({ match = { action = "key" } }))
    local function click(id)
      local zone = assert(s.ui:find_zone(id))
      local x, y = zone.rect.x + 5, zone.rect.y + 5
      s.ui:queue_event({ type = "pointer_move", x = x, y = y })
      s.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1 })
      s.frame()
      s.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1 })
      s.frame(2)
    end
    local function type_text(text)
      for char in text:gmatch(".") do
        s.ui:queue_event({ type = "key", key = char, mods = {} })
        s.ui:queue_event({ type = "text", text = char })
        s.frame()
      end
    end
    click("pw"); type_text("hunter2")
    click("name"); type_text("bob")
    t.eq(s.program.pw, "hunter2", "the field took the typing")
    t.eq(s.program.name, "bob")

    local typed, keys = {}, {}
    for _, step in ipairs(dev.audit.steps) do
      if step.action == "type" then typed[#typed + 1] = step.target .. "=" .. step.text end
      if step.action == "key" and step.target == "pw" then keys[#keys + 1] = step.key end
    end
    t.eq(table.concat(typed, ","), "pw=<secret>,pw=<secret>,pw=<secret>,pw=<secret>,pw=<secret>,pw=<secret>,"
      .. "pw=<secret>,name=b,name=o,name=b", "another field is recorded as typed")
    t.eq(table.concat(keys, ""), "*******", "a character key in the password field is a star")

    request(dir, "st", "steps", { limit = 200 })
    request(dir, "cx", "context", {})
    dev:update(1 / 60)
    local pinned
    dev:pin("look", function(pin) pinned = pin end)
    t.ok(pinned and pinned.path, "pinned")
    local exits = {
      steps = json.encode(dev.audit.steps),
      program_steps = json.encode(assert(response(dir, "st")).result),
      context = json.encode(assert(response(dir, "cx")).result.user_steps),
      pin = fileio.read_all(pinned.path),
      watch_hits = json.encode(dev.watches.hits),
      watch_file = fileio.read_all(dir .. "/watch.jsonl"),
      bridge_events = fileio.read_all(dir .. "/to_bridge.jsonl"),
      ledger = fileio.read_all(dir .. "/ledger.jsonl"),
    }
    for exit, text in pairs(exits) do
      t.ok(type(text) == "string" and text ~= "", exit .. " was written")
      t.eq(text:find("hunter", 1, true), nil, "the password is not in " .. exit)
      t.eq(text:find('"key":"h"', 1, true), nil, "nor its first key in " .. exit)
    end
    t.ok(exits.watch_file:find("<secret>", 1, true), "the watch saw the typing, as <secret>")
  end)

  t.test("a tool request is logged with its arguments' names, never their values", function()
    local dir = fresh("hardening-ledger")
    local ledger = Ledger.new({ dir = dir })
    local program = Bridge.new({ dir = dir, log = function(level, event, data) ledger:emit("agent", event, data,
      { level = level }) end })
    program:tool("text_edit", function() return nil, "pw is a secret (password) field" end)
    local bridge = Protocol.new({ dir = dir, side = "bridge" })
    bridge:send({ type = "request", id = "r1", name = "text_edit", args = { op = "set_text", id = "pw", text = "hunter2" } })
    program:poll()
    local text = fileio.read_all(dir .. "/ledger.jsonl") or ""
    t.eq(text:find("hunter2", 1, true), nil, "the text is not in ledger.jsonl")
    local logged
    for _, record in ipairs(ledger:recent(10)) do if record.event == "tool_request" then logged = record end end
    t.eq(logged.data.args, "id,op,text", "the names say what was asked")
  end)

  -- 2. An idle on-demand program --------------------------------------------------------------------

  t.test("an on-demand program that draws nothing keeps its heartbeat; a wait whose time is up asks for a frame", function()
    local s = Testkit.screen(function() end)
    local dir = fresh("hardening-idle")
    local dev = Dev.new({ backend = s.backend, ui = s.ui, dir = dir, title = "Spec", safe = false })
    os.remove(dir .. "/status.json")
    dev.heartbeat_at = -math.huge
    t.eq(dev:wants_frame(), false, "nothing to do")
    t.ok(fileio.read_all(dir .. "/status.json"), "asking wrote the heartbeat")
    local clock = 0
    dev.watches.mono = function() return clock end
    local answered
    dev.watches:wait("q1", nil, 5, function(result) answered = result end)
    t.eq(dev:wants_frame(), false, "a wait still waiting needs no frame")
    clock = 6
    t.eq(dev:wants_frame(), true, "its time is up: a frame answers it")
    dev:update(1 / 60)
    t.eq(answered and answered.timed_out, true)
  end)

  -- 3. A cancelled wait (the program side) -----------------------------------------------------------

  t.test("a cancel record drops the program's waiter; a hit past the agent's `after` is given again", function()
    local dir = fresh("hardening-cancel")
    local Watches = require("modules.core.dev.watches")
    local audit = { watch = function(self, _, fn) self.fn = fn return "w1" end }
    local watches = Watches.new({ audit = audit, mono = function() return 0 end })
    local program = Bridge.new({ dir = dir })
    local answers = {}
    program:tool("wait", function(args, id)
      watches:wait(id, nil, 60, function(result) answers[#answers + 1] = { id = id, result = result } end, args.after)
      return nil, nil, true
    end, function(id) watches:cancel(id) end)
    assert(watches:add({ match = { id = "save" } }))
    local bridge = Protocol.new({ dir = dir, side = "bridge" })
    bridge:send({ type = "request", id = "r1", name = "wait", args = {} })
    program:poll()
    bridge:send({ type = "cancel", id = "r1" })
    program:poll()
    t.eq(#watches.waiters, 0, "dropped")
    audit.fn({ action = "click", target = "save" }, { id = "w1" })
    t.eq(#answers, 0, "nobody answered for the cancelled wait")
    watches:wait("r2", nil, 60, function(result) answers[#answers + 1] = result end)
    t.eq(#answers[1].hits, 1, "the hit was kept")
    watches:wait("r3", nil, 60, function(result) answers[#answers + 1] = result end, 0)
    t.eq(#answers[2].hits, 1, "after = 0: the agent never got hit 1, so it comes again")
  end)

  -- 7. The steps cursor across a restart ----------------------------------------------------------

  t.test("a program_steps cursor names its run: one from before a restart starts over with reset", function()
    local function screen() return Testkit.screen(function(ui) ui:zone({ id = "z", rect = rect.new(0, 0, 10, 10) }) end) end
    local s1 = screen()
    local first = Audit.new({ ui = s1.ui }):install()
    first:mark("program", "one")
    local page = first:since(0)
    t.ok(tostring(page.cursor):match("^.+:2$"), "run:seq, " .. tostring(page.cursor))
    t.eq(#first:since(page.cursor).steps, 0, "nothing new")
    -- The program restarts: a new audit, which by now has more steps than the old cursor's seq.
    local second = Audit.new({ ui = screen().ui }):install()
    for index = 1, 5 do second:mark("program", "step " .. index) end
    local after = second:since(page.cursor)
    t.eq(after.reset, true, "another run's cursor is a reset")
    t.eq(#after.steps, 6, "every step of the new run, none skipped")
    t.eq(after.steps[1].action, "session")
    t.eq(second:since(3).steps[1].seq, 4, "a bare seq is this run's")
  end)

  -- 8. The channel files rotate ------------------------------------------------------------------

  t.test("past max_bytes the writer moves its file aside and the reader misses and repeats nothing", function()
    local dir = fresh("hardening-rotate")
    local reader = Protocol.new({ dir = dir, side = "program" })
    local writer = Protocol.new({ dir = dir, side = "bridge", max_bytes = 600 })
    local got = {}
    local function take() for _, record in ipairs(reader:poll()) do got[#got + 1] = record.n end end
    for n = 1, 60 do
      writer:send({ type = "request", n = n, pad = string.rep("x", 40) })
      if n % 3 == 1 then take() end           -- a poll for every few records, as a frame would
    end
    take()
    t.ok(fileio.read_all(dir .. "/to_program.jsonl.1"), "it rotated")
    t.ok(#(fileio.read_all(dir .. "/to_program.jsonl") or "") <= 600 + 200, "the live file stays small")
    local want = {}
    for n = 1, 60 do want[n] = n end
    t.eq(table.concat(got, ","), table.concat(want, ","))
    t.eq(#reader:poll(), 0)
  end)

  -- 10. One program per run directory ----------------------------------------------------------------

  t.test("a second program on a run directory another live program owns does not serve it until that one is gone", function()
    if not Protocol.pid() or Protocol.alive(1) == nil then t.skip("needs process ids (LuaJIT FFI, POSIX)") end
    local dir = fresh("hardening-owner")
    local function status(pid)
      local handle = assert(io.open(dir .. "/status.json", "wb"))
      handle:write(json.encode({ pid = pid, at = os.date("!%Y-%m-%dT%H:%M:%SZ"), name = "program" }))
      handle:close()
    end
    status(1)                              -- a process that is always alive
    local logged = {}
    local program = Bridge.new({ dir = dir, log = function(_, event, data) logged[#logged + 1] = { event, data } end })
    local ran = 0
    program:tool("state", function() ran = ran + 1 return {} end)
    t.eq(program.serving, false)
    t.eq(logged[1][1], "run_dir_taken"); t.eq(logged[1][2].pid, 1)
    t.contains(logged[1][2].error, "will not answer")
    request(dir, "r1", "state")
    t.eq(program:has_input(), false); program:poll()
    t.eq(ran, 0, "it did not execute the request")
    t.eq(response(dir, "r1"), nil, "nor answer it")
    t.eq(program:heartbeat({ frame = 1 }), false, "nor write the owner's heartbeat")
    t.eq(json.decode(fileio.read_all(dir .. "/status.json")).pid, 1)
    status(99999999)                       -- the owner has gone
    program:heartbeat({ frame = 2 })
    t.eq(program.serving, true, "it takes over")
    t.eq(json.decode(fileio.read_all(dir .. "/status.json")).pid, Protocol.pid())
    request(dir, "r2", "state")
    program:poll()
    t.eq(ran, 1); t.ok(response(dir, "r2"))
    t.eq(Bridge.new({ dir = dir }).serving, true, "the same process may open it again")
  end)

  -- 9. Main-thread tests run contained ----------------------------------------------------------

  t.test("a thread = false suite runs under the guard: a hang fails its case; a long suite stays alive", function()
    local s = Testkit.screen(function() end)
    local dir = fresh("hardening-tests")
    local dev = Dev.new({ backend = s.backend, ui = s.ui, dir = dir, title = "Spec",
      safe = { watchdog = false, hang_seconds = 0.2 } })
    local name = "ai-wright_spec_main_thread_suite"
    package.preload[name] = function()
      return function(t2)
        t2.test("slow one", function() spin(0.12) end)
        t2.test("slow two", function() spin(0.12) end)
        t2.test("stuck", function() spin(0.8) end)
        t2.test("after", function() end)
      end
    end
    os.remove(dir .. "/status.json")
    dev.heartbeat_at = -math.huge
    local job = dev.testing:run(name, { thread = false })
    package.preload[name] = nil
    t.ok(job.done)
    local by = {}
    for _, case in ipairs(job.report.cases) do by[case.name] = case end
    t.eq(by["slow one"].ok, true); t.eq(by["slow two"].ok, true, "the hang timer starts again for each case")
    t.eq(by.stuck.ok, false, "the hang was interrupted"); t.contains(by.stuck.error, "frame exceeded")
    t.eq(by.after.ok, true, "and the suite went on")
    t.ok(fileio.read_all(dir .. "/status.json"), "the heartbeat was written while it ran")
  end)

  -- 12. The wall clock after a sleep ---------------------------------------------------------------

  t.test("the wall clock follows os.time after the machine slept or the time was set", function()
    local mono, epoch = 100, 1700000000
    local clocks = Clocks.new({ mono = function() return mono end, time = function() return epoch end })
    mono, epoch = 100.5, 1700000001
    clocks:stamp()
    clocks.zone = "+99:00"                 -- what the offset was before (a DST change, say)
    mono, epoch = 101.5, 1700000002
    t.eq(clocks:stamp().wall:sub(-6), "+99:00", "no drift: nothing is read again")
    mono, epoch = 102.0, 1700003600       -- an hour of sleep; the monotonic clock saw half a second
    local wall = clocks:stamp().wall
    t.eq(wall:sub(1, 19), os.date("%Y-%m-%dT%H:%M:%S", 1700003600), "the wall clock's time: " .. wall)
    t.ok(wall:sub(-6) ~= "+99:00", "and the UTC offset read again")
    mono, epoch = 103.0, 1700003601
    t.eq(clocks:stamp().wall:sub(1, 19), os.date("%Y-%m-%dT%H:%M:%S", 1700003601))
  end)

  -- 13. Calls known to block -------------------------------------------------------------------------

  t.test("Guard.blocking stands the hang check down; the native file dialog uses it", function()
    local guard = Guard.new({ hang_seconds = 0.1 })
    local blocks = {}
    guard.on_block = function(on) blocks[#blocks + 1] = on end
    local ok, failure = guard:call("update", function()
      Guard.blocking(spin, 0.35)
      spin(0.05)
    end)
    t.ok(ok, failure and failure.message)
    t.eq(table.concat({ tostring(blocks[1]), tostring(blocks[2]) }, ","), "true,false")
    t.eq(Guard.current, nil, "no call is running now")
    t.eq(Guard.blocking(function(a, b) return a + b, "x" end, 2, 3), 5, "outside a call it is a plain call")
    local ok2, failure2 = guard:call("update", function() spin(0.35) end)
    t.eq(ok2, false, "without it the same wait is a hang"); t.ok(failure2.hang)
    -- The native dialog, in a guarded frame.
    local s = Testkit.screen(function() end)
    local hooked
    s.backend.native_file_dialog = function() hooked = debug.gethook() ~= nil; spin(0.3); return "/tmp/x.txt" end
    local result
    local ok3, failure3 = guard:call("draw", function()
      filedialog.open(s.ui, "fd", { native = true, on_result = function(r) result = r end })
    end)
    t.ok(ok3, failure3 and failure3.message)
    t.eq(hooked, false, "no hook while the dialog waits"); t.eq(result.path, "/tmp/x.txt")
  end)

  t.test("the watchdog stands down for a blocking call and does not report it as a hang", function()
    local Watchdog = require("modules.core.dev.watchdog")
    local dir = fresh("hardening-watchdog")
    local dog = Watchdog.start({ dir = dir, run = "spec", hang_seconds = 0.15, grace = 0, exit_seconds = false, poll = 0.03 })
    if not dog then t.skip("needs love.thread") end
    dog:enter("draw")
    dog:stand_down(true)
    love.timer.sleep(0.4)
    dog:stand_down(false)
    love.timer.sleep(0.05)
    dog:leave()
    love.timer.sleep(0.1)
    dog:stop()
    t.eq((fileio.read_all(dir .. "/ledger.jsonl") or ""):find('"hang"', 1, true), nil, "no hang record")
  end)

  -- 15. The task and package scripts ----------------------------------------------------------------

  t.test("task.sh refuses a slug of only dots; package.sh keeps a newline out of the .desktop file", function()
    if not (love.system and love.system.getOS() ~= "Windows" and shell_ok("git", "sh")) then
      t.skip("needs a POSIX shell and git")
    end
    local root = love.filesystem.getSource()
    local dir = helpers.tmp_path("hardening-scripts")
    os.execute("rm -rf '" .. dir .. "'")
    fileio.ensure_dir(dir .. "/repo")
    os.execute("cd '" .. dir .. "/repo' && git init -q . && git -c user.name=s -c user.email=s@s commit -q --allow-empty -m x")
    for _, slug in ipairs({ ".", "..", "..." }) do
      local handle = io.popen(string.format("cd '%s/repo' && TASK_WORKTREES='%s/wt' sh '%s/tools/task.sh' start '%s' "
        .. "2>&1; echo \"exit=$?\"", dir, dir, root, slug))
      local out = handle:read("*a"); handle:close()
      t.contains(out, "exit=2"); t.contains(out, "bad slug")
    end
    t.eq(fileio.read_all(dir .. "/wt/task"), nil)
    local listing = io.popen("ls -a '" .. dir .. "/wt' 2>/dev/null | wc -l"):read("*a")
    t.ok(tonumber(listing) == nil or tonumber(listing) <= 2, "no worktree was made")
    if not shell_ok("zip", "tar") then t.skip("package.sh needs zip and tar") end
    fileio.ensure_dir(dir .. "/program")
    local main = assert(io.open(dir .. "/program/main.lua", "wb")); main:write("-- program\n"); main:close()
    fileio.ensure_dir(dir .. "/program/modules/core")         -- carries its own (empty) copy: nothing to add
    local name = "Evil\nExec=rm -rf ~"
    local status = os.execute(string.format("sh '%s/tools/package.sh' '%s/program' --platform linux --name '%s' --out '%s/dist' "
      .. ">/dev/null 2>&1", root, dir, name, dir))
    t.ok(status == 0 or status == true, "package.sh ran")
    local desktop
    for _, candidate in ipairs({ "EvilExec=rm-rf", "EvilExecrm-rf" }) do
      desktop = desktop or fileio.read_all(dir .. "/dist/" .. candidate .. "-linux/linux/" .. candidate .. ".desktop")
    end
    if not desktop then
      local find = io.popen("find '" .. dir .. "/dist' -name '*.desktop' | head -1")
      local path = find:read("*l"); find:close()
      desktop = path and fileio.read_all(path)
    end
    t.ok(desktop, "a .desktop file")
    local names, execs = 0, 0
    for line in desktop:gmatch("[^\n]+") do
      if line:match("^Name=") then names = names + 1 end
      if line:match("^Exec=") then execs = execs + 1 end
    end
    t.eq(names, 1); t.eq(execs, 1, "the name did not add an Exec line")
    os.execute("rm -rf '" .. dir .. "'")
  end)
end
