local json = require("modules.core.json")
local procwindow = require("modules.core.procwindow")
local helpers = require("modules.core.spec.helpers")

return function(t)
  local function clean(path)
    os.remove(path)
    os.remove(path .. ".tmp")
    os.remove(path .. ".claim")
  end

  t.test("builds a safe child command and parses its arguments", function()
    local command = procwindow.command({
      platform = "posix",
      binary = "/opt/love/love", source = "/tmp/a b", id = "two",
      state = "/tmp/two state.json", actions = "/tmp/two actions.jsonl",
      lease = "/tmp/two.lease", args = { "--setup-only" },
    })
    t.ok(command:find("/opt/love/love", 1, true), "a safe path stays unquoted")
    t.ok(command:find("'/tmp/a b'", 1, true), "a source with a space is single-quoted")
    t.ok(command:find("--window two", 1, true))
    t.ok(command:find("--lease /tmp/two.lease", 1, true))
    t.ok(command:find("--setup-only", 1, true))
    local parsed = procwindow.parse_args({
      "--window", "two", "--state", "/tmp/s.json", "--actions", "/tmp/a.jsonl",
      "--lease", "/tmp/two.lease",
    })
    t.eq(parsed.id, "two")
    t.eq(parsed.state, "/tmp/s.json")
    t.eq(parsed.actions, "/tmp/a.jsonl")
    t.eq(parsed.lease, "/tmp/two.lease")
  end)

  t.test("a path cannot become a command: POSIX quoting is inert", function()
    -- Inside single quotes nothing expands. Double quotes would still expand `$(...)` and backticks.
    local q = function(value) return procwindow.quote(value, "posix") end
    t.eq(q("/plain/path-1.love"), "/plain/path-1.love")
    t.eq(q("$(touch /tmp/pwned)"), "'$(touch /tmp/pwned)'")
    t.eq(q("`id`"), "'`id`'")
    t.eq(q("a;b"), "'a;b'")
    t.eq(q("a b"), "'a b'")
    t.eq(q("it's"), "'it'\\''s'", "an embedded quote is closed, escaped and reopened")
    t.eq(q("a\\b"), "'a\\b'", "a bare backslash escapes the next character, so it is quoted")
    t.eq(q(""), "''")
  end)

  t.test("the Windows branch is a placeholder: double quotes, as before", function()
    t.eq(procwindow.quote("C:\\Program Files\\love", "windows"), '"C:\\Program Files\\love"')
    t.eq(procwindow.quote("C:\\love\\love.exe", "windows"), "C:\\love\\love.exe")
  end)

  t.test("spawn delegates to an injectable runner", function()
    local seen
    local ok, command = procwindow.spawn({
      source = "/src", id = "one", run = function(cmd) seen = cmd return true end,
    })
    t.ok(ok)
    t.eq(seen, command)
    t.ok(command:find("--window one", 1, true))
  end)

  t.test("state and actions round-trip through files", function()
    local state_path = helpers.tmp_path("pw-state")
    local action_path = helpers.tmp_path("pw-actions")
    clean(state_path)
    clean(action_path)
    procwindow.write_state(state_path, { title = "One", width = 320 })
    local state = procwindow.read_state(state_path)
    t.eq(state.title, "One")
    t.eq(state.width, 320)
    procwindow.append_action(action_path, "ok", "press")
    procwindow.append_action(action_path, "name", "set_value", "Ada")
    local actions = procwindow.read_actions(action_path)
    t.eq(#actions, 2)
    t.eq(actions[1].id, "ok")
    t.eq(actions[2].value, "Ada")
    t.eq(#procwindow.read_actions(action_path), 0, "reading consumes the queue")
    clean(state_path)
    clean(action_path)
  end)

  t.test("a lease locks the parent and releases only its owner", function()
    local path = helpers.tmp_path("pw-lease")
    clean(path)
    local lease = procwindow.lease(path, { owner = "child", label = "Setup" })
    local seen = procwindow.locked(path, os.time(), 8)
    t.eq(seen.owner, "child")
    t.eq(seen.label, "Setup")
    local other = procwindow.lease(path, { owner = "other", label = "Other" })
    lease:release()
    t.ok(procwindow.locked(path, os.time(), 8), "a non-owner release is ignored")
    other:release()
    t.eq(procwindow.locked(path, os.time(), 8), nil)
    clean(path)
  end)

  t.test("a stale lease unlocks after the timeout", function()
    local path = helpers.tmp_path("pw-stale")
    clean(path)
    procwindow.write_state(path, {
      owner = "crashed", label = "Setup", heartbeat = os.time() - 100,
    })
    t.eq(procwindow.locked(path, os.time(), 8), nil)
    clean(path)
  end)

  t.test("the parent gate is up while the lease is fresh and drops on release", function()
    local path = helpers.tmp_path("pw-gate")
    clean(path)
    local lease = procwindow.lease(path, { owner = "child", label = "Setup" })
    local program = {}
    local screen = helpers.screen(function(ui, state)
      state.locked = procwindow.parent_gate(ui, path, { timeout = 8 })
    end, { program = program })
    screen:frame()
    t.eq(program.locked, true)
    t.ok(screen:zone("procwindow:gate:" .. path), "the gate owns a full-screen zone")
    lease:release()
    screen:frame()
    t.eq(program.locked, false)
    clean(path)
  end)

  t.test("clicking the parent gate runs the focus callback", function()
    local path = helpers.tmp_path("pw-click")
    clean(path)
    local lease = procwindow.lease(path, { owner = "child", label = "Setup" })
    local clicked = false
    local program = {}
    local screen = helpers.screen(function(ui, state)
      state.locked = procwindow.parent_gate(ui, path, {
        on_click = function() clicked = true end,
      })
    end, { program = program })
    screen:frame()
    t.eq(program.locked, true)
    screen:click("procwindow:gate:" .. path)
    t.eq(clicked, true)
    lease:release()
    clean(path)
  end)

  t.test("a state file is never read half-written", function()
    -- write_state goes through write_atomic: the reader sees the old value or the new, never nothing.
    local path = helpers.tmp_path("pw-whole")
    clean(path)
    procwindow.write_state(path, { n = 1 })
    for n = 2, 20 do
      procwindow.write_state(path, { n = n })
      t.eq(procwindow.read_state(path).n, n)
    end
    t.eq(json.decode(require("modules.core.fileio").read_all(path)).n, 20)
    clean(path)
  end)
end
