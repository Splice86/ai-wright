-- modules.proc against ordinary system programs: arguments, results, streams, limits, ending a
-- program and everything it started. Linux only. Runs on a worker thread.
local proc = require("modules.proc")
local posix = require("modules.proc.posix")

local function sh(script, extra)
  local options = { argv = { "/bin/sh", "-c", script }, timeout = 20 }
  for key, value in pairs(extra or {}) do options[key] = value end
  return options
end

local function read(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

-- A fresh directory, made by a program this suite runs.
local function scratch()
  local made = proc.run({ argv = { "mktemp", "-d" } })
  assert(made.ok, made.message)
  return (made.out:gsub("%s+$", ""))
end

local function remove(dir) proc.run({ argv = { "rm", "-rf", dir } }) end

local function alive(pid)
  -- A process that has exited but not been collected by its new parent is not running.
  local status = read("/proc/" .. pid .. "/stat")
  if not status then return false end
  return status:match("%)%s+(%a)") ~= "Z"
end

local function nap(ms) posix.wait({}, ms) end

-- Whether `pid` is still a process at all, a zombie included: false once it has been collected.
local function exists(pid) return read("/proc/" .. pid .. "/stat") ~= nil end

-- Replace functions of the posix layer for one program's number while `fn` runs, so a test can
-- play a process that outlives SIGKILL or whose exit something else collected.
local function pretend(pid, replacements, fn)
  local saved = {}
  for name, replacement in pairs(replacements) do
    saved[name] = posix[name]
    posix[name] = function(who, ...)
      if who == pid then return replacement(who, ...) end
      return saved[name](who, ...)
    end
  end
  local ok, why = pcall(fn)
  for name, original in pairs(saved) do posix[name] = original end
  assert(ok, why)
end

local function gone(pid, within_ms)
  local deadline = posix.now() + within_ms
  while alive(pid) do
    if posix.now() > deadline then return false end
    nap(10)
  end
  return true
end

return function(t)
  local ok, why = proc.available()
  if not ok then
    t.test("running programs", function() t.skip(why) end)
    return
  end

  t.test("a program that succeeds: code, output on both streams, time", function()
    local result = proc.run(sh("echo out; echo err >&2"))
    t.eq(result.status, "exited"); t.eq(result.code, 0); t.eq(result.ok, true)
    t.eq(result.out, "out\n"); t.eq(result.err, "err\n")
    t.eq(result.out_truncated, false); t.eq(result.unread_input, false)
    t.ok(result.ms >= 0 and result.ms < 10000, tostring(result.ms))
    t.contains(result.message, "code 0")
  end)

  t.test("a program that fails keeps its code, and is not ok", function()
    local result = proc.run(sh("exit 42"))
    t.eq(result.status, "exited"); t.eq(result.code, 42); t.eq(result.ok, false)
  end)

  t.test("arguments arrive exactly as given: no shell reads them", function()
    local odd = { "a b", "$HOME", "`id`", "; rm -rf /nowhere", "quote\"'", "*", "", "new\nline", "h\195\169" }
    local argv = { "printf", "[%s]" }
    local expected = {}
    for _, value in ipairs(odd) do
      argv[#argv + 1] = value
      expected[#expected + 1] = "[" .. value .. "]"
    end
    local result = proc.run({ argv = argv })
    t.eq(result.out, table.concat(expected))
  end)

  t.test("a program that cannot be started says so and why", function()
    local result = proc.run({ argv = { "/no/such/program" } })
    t.eq(result.status, "not_started"); t.eq(result.ok, false); t.eq(result.code, nil)
    t.contains(result.message, "/no/such/program")
    local handle, failed = proc.start({ argv = { "no-such-program-on-the-path-7d1f" } })
    t.eq(handle, nil); t.eq(failed.status, "not_started")
    local dir = scratch()
    local plain = dir .. "/plain"
    local file = assert(io.open(plain, "wb")); file:write("#!/bin/sh\n"); file:close()
    t.eq(proc.run({ argv = { plain } }).status, "not_started", "not executable")
    t.eq(proc.run(sh("true", { cwd = dir .. "/missing" })).status, "not_started", "no such directory")
    remove(dir)
  end)

  t.test("options that cannot be right raise", function()
    for name, options in pairs({
      ["no argv"] = {}, ["empty argv"] = { argv = {} }, ["empty program"] = { argv = { "" } },
      ["a number"] = { argv = { "echo", 1 } }, ["a NUL"] = { argv = { "echo", "a\0b" } },
      ["a hole"] = { argv = { "echo", nil, "x" } }, ["a typo"] = { argv = { "true" }, timout = 1 },
      ["negative time"] = { argv = { "true" }, timeout = -1 }, ["endless grace"] = { argv = { "true" }, grace = math.huge },
      ["bad env name"] = { argv = { "true" }, env = { ["A=B"] = "x" } },
      ["bad env value"] = { argv = { "true" }, env = { A = 1 } },
      ["bad input"] = { argv = { "true" }, input = 5 }, ["bad limit"] = { argv = { "true" }, max_output = -1 },
      ["bad callback"] = { argv = { "true" }, on_output = true },
      ["env not a table"] = { argv = { "true" }, env = "A=1" },
      ["clear_env not a boolean"] = { argv = { "true" }, clear_env = "yes" },
      ["a fractional limit"] = { argv = { "true" }, max_output = 10.5 },
      ["a limit that is not a number"] = { argv = { "true" }, max_output = 0 / 0 },
    }) do
      local ok, why = pcall(proc.run, options)
      t.ok(not ok, name)
      t.contains(tostring(why), "proc: ")
    end
  end)

  t.test("poll refuses a wait that is not a number of seconds", function()
    local handle = assert(proc.start({ argv = { "true" } }))
    for _, wait in ipairs({ -1, 0 / 0, "1" }) do
      t.ok(not pcall(handle.poll, handle, wait), tostring(wait))
    end
    t.eq(handle:wait().status, "exited")
  end)

  t.test("the working directory is the one asked for", function()
    local dir = scratch()
    local result = proc.run(sh("pwd -P", { cwd = dir }))
    local real = proc.run({ argv = { "readlink", "-f", dir } })
    t.eq(result.out, real.out)
    remove(dir)
  end)

  t.test("a relative program path is found from the working directory", function()
    local result = proc.run({ argv = { "./sh", "-c", "exit 7" }, cwd = "/bin" })
    t.eq(result.status, "exited"); t.eq(result.code, 7)
  end)

  t.test("a program without a slash is looked up on this process's PATH, not the child's", function()
    t.eq(proc.run({ argv = { "true" }, clear_env = true }).status, "exited")
    t.eq(proc.run({ argv = { "true" }, env = { PATH = "/nowhere" } }).status, "exited")
  end)

  t.test("the environment is inherited, changed, removed from, or cleared", function()
    local script = "printf '%s|%s|%s' \"${HOME-unset}\" \"${AI_PROC_A-unset}\" \"${PATH:+path}\""
    local home = os.getenv("HOME") or "unset"
    t.eq(proc.run(sh(script)).out, home .. "|unset|path")
    t.eq(proc.run(sh(script, { env = { AI_PROC_A = "x = y", HOME = false } })).out, "unset|x = y|path")
    local bare = proc.run({ argv = { "/usr/bin/env" }, clear_env = true, env = { ONLY = "this" } })
    t.eq(bare.out, "ONLY=this\n")
  end)

  t.test("stdin is empty without input, so a program that reads does not wait", function()
    local result = proc.run({ argv = { "cat" }, timeout = 10 })
    t.eq(result.status, "exited"); t.eq(result.out, "")
  end)

  t.test("input much larger than a pipe goes in while output comes out, byte for byte", function()
    local block = {}
    for index = 0, 255 do block[#block + 1] = string.char(index) end
    local input = table.concat(block):rep(12000)           -- about 3 MB
    local result = proc.run({ argv = { "cat" }, input = input, max_output = #input })
    t.eq(result.status, "exited")
    t.eq(#result.out, #input)
    t.ok(result.out == input, "the same bytes")
    t.eq(result.unread_input, false)
  end)

  t.test("a program that ends without reading its input does not harm this one", function()
    local result = proc.run(sh("exit 0", { input = string.rep("x", 4 * 1024 * 1024) }))
    t.eq(result.status, "exited"); t.eq(result.code, 0)
    t.eq(result.unread_input, true)
    result = proc.run(sh("exec <&-; sleep 0.2; echo still", { input = string.rep("x", 4 * 1024 * 1024) }))
    t.eq(result.out, "still\n"); t.eq(result.unread_input, true)
  end)

  t.test("output past the limit is dropped, marked, and does not stall the program", function()
    local result = proc.run(sh("head -c 3000000 /dev/zero; head -c 10 /dev/zero >&2", { max_output = 1000 }))
    t.eq(result.status, "exited"); t.eq(result.code, 0)
    t.eq(#result.out, 1000); t.eq(result.out_truncated, true)
    t.eq(#result.err, 10); t.eq(result.err_truncated, false)
    result = proc.run(sh("echo hi", { max_output = 0 }))
    t.eq(result.out, ""); t.eq(result.out_truncated, true)
  end)

  t.test("a time limit ends the program, and says so", function()
    local started = posix.now()
    local result = proc.run(sh("echo before; sleep 30", { timeout = 0.3 }))
    t.eq(result.status, "timed_out"); t.eq(result.ok, false)
    t.eq(result.out, "before\n", "what it had written is kept")
    t.ok(posix.now() - started < 5000, "ended near the limit")
    t.contains(result.message, "0.3 s")
  end)

  t.test("a program that ignores the polite signal is forced after the grace", function()
    local started = posix.now()
    local result = proc.run(sh("trap '' TERM; while :; do sleep 0.05; done", { timeout = 0.2, grace = 0.3 }))
    t.eq(result.status, "timed_out"); t.eq(result.signal, 9)
    local took = posix.now() - started
    t.ok(took >= 450 and took < 5000, "took " .. took)
  end)

  t.test("a program that catches the polite signal and exits 0 is still not ok", function()
    local result = proc.run(sh("trap 'exit 0' TERM; while :; do sleep 0.05; done", { timeout = 0.3 }))
    t.eq(result.status, "timed_out"); t.eq(result.ok, false)
  end)

  t.test("a stopped program is woken to hear the polite signal", function()
    local result = proc.run(sh("trap 'echo heard; exit 3' TERM; kill -STOP $$; sleep 30", { timeout = 0.3, grace = 5 }))
    t.eq(result.status, "timed_out"); t.eq(result.code, 3); t.eq(result.out, "heard\n")
  end)

  t.test("a program that ended before kill is reported as it ended, not as cancelled", function()
    local handle = assert(proc.start({ argv = { "true" } }))
    local pid = handle.pid
    local deadline = posix.now() + 3000
    while alive(pid) and posix.now() < deadline do nap(10) end      -- ended, not yet collected
    handle:kill()
    local result = handle:wait()
    t.eq(result.status, "exited"); t.eq(result.code, 0); t.eq(result.ok, true)
  end)

  t.test("a program that outlives SIGKILL is not waited for forever, and says so", function()
    local handle = assert(proc.start(sh("sleep 30", { timeout = 0, grace = 0 })))
    local pid, result = handle.pid, nil
    local started = posix.now()
    pretend(pid, { reap = function() return nil end, signal_group = function() return true end }, function()
      result = handle:wait()
    end)
    local took = posix.now() - started
    t.eq(result.status, "timed_out"); t.eq(result.ok, false); t.eq(result.still_running, true)
    t.eq(result.code, nil); t.eq(result.signal, nil)
    t.contains(result.message, "may still be running")
    t.ok(took >= 4900 and took < 8000, "took " .. took)
    t.ok(exists(pid), "it is left alone, and its number stays taken")
    posix.signal_group(pid, posix.SIGKILL)
    local until_ms = posix.now() + 3000
    while posix.sweep() > 0 and posix.now() < until_ms do nap(10) end
    t.ok(not exists(pid), "collected once it ends")
  end)

  t.test("when something else collected the program, its group is not signalled again", function()
    local handle = assert(proc.start(sh("sleep 30")))
    local pid, kills, asked = handle.pid, 0, 0
    local result
    pretend(pid, {
      reap = function()                    -- running when kill looks; collected elsewhere after
        asked = asked + 1
        if asked > 1 then return { lost = "the exit status was collected elsewhere" } end
      end,
      signal_group = function(_, signal) if signal == posix.SIGKILL then kills = kills + 1 end return true end,
    }, function()
      handle:kill()
      result = handle:wait()
    end)
    t.eq(result.status, "cancelled"); t.eq(result.ok, false)
    t.eq(kills, 0)
    posix.destroy(pid, 3000)
    t.ok(not exists(pid))
  end)

  t.test("a program that never stops writing is still held to its time limit", function()
    local result = proc.run({ argv = { "yes" }, timeout = 0.5, max_output = 4096 })
    t.eq(result.status, "timed_out"); t.eq(#result.out, 4096); t.eq(result.out_truncated, true)
  end)

  t.test("ending a program ends what it started, even a child that ignores the signal", function()
    local dir = scratch()
    local script = "(trap '' TERM; exec sleep 30) & echo $! > " .. dir .. "/child; wait"
    local result = proc.run(sh(script, { timeout = 0.5, grace = 0.2 }))
    t.eq(result.status, "timed_out")
    local pid = tonumber(read(dir .. "/child"))
    t.ok(pid, "the child said its number")
    t.ok(gone(pid, 3000), "the grandchild is gone")
    remove(dir)
  end)

  t.test("a program that leaves something running behind it does not keep the caller waiting", function()
    local dir = scratch()
    local started = posix.now()
    local result = proc.run(sh("sleep 5 & echo $! > " .. dir .. "/child; echo done"))
    t.eq(result.status, "exited"); t.eq(result.out, "done\n")
    t.ok(posix.now() - started < 3000, "did not wait for the background program")
    local pid = tonumber(read(dir .. "/child"))
    t.ok(alive(pid), "what it meant to leave running is left running")
    proc.run({ argv = { "kill", tostring(pid) } })
    remove(dir)
  end)

  t.test("a program ended by a signal of its own", function()
    local result = proc.run(sh("kill -KILL $$"))
    t.eq(result.status, "signalled"); t.eq(result.signal, 9); t.eq(result.code, nil); t.eq(result.ok, false)
  end)

  t.test("signals the host may have changed are back to normal in the child", function()
    local result = proc.run(sh("yes | head -n 1 > /dev/null; echo $?; grep -E '^Sig(Blk|Ign)' /proc/self/status"))
    t.eq(result.status, "exited")
    t.contains(result.out, "SigBlk:\t0000000000000000")
    t.contains(result.out, "SigIgn:\t0000000000000000")
  end)

  t.test("the child gets its three streams and no other descriptor of ours", function()
    if not posix.closes_descriptors() then return t.skip("needs glibc 2.34 or newer") end
    local dir = scratch()
    local held = assert(io.open(dir .. "/held", "wb"))
    local result = proc.run(sh("ls -l /proc/self/fd"))
    t.ok(not result.out:find(dir, 1, true), result.out)
    held:close()
    remove(dir)
  end)

  t.test("start, poll and kill: nothing waits, and the result stays", function()
    local handle = assert(proc.start(sh("echo ready; sleep 30")))
    local started = posix.now()
    t.eq(handle:poll(), nil)
    t.ok(posix.now() - started < 500, "poll did not wait")
    t.eq(handle:running(), true)
    t.eq(handle:poll(0.1), nil)
    handle:kill()
    handle:kill()
    local result = handle:wait()
    t.eq(result.status, "cancelled"); t.eq(result.ok, false); t.eq(result.out, "ready\n")
    t.eq(handle:running(), false)
    t.ok(handle:poll() == result and handle:close() == result, "the same result from then on")
  end)

  t.test("close ends a running program and waits for it", function()
    local handle = assert(proc.start(sh("sleep 30", { timeout = false })))
    local pid = handle.pid
    t.eq(handle:close().status, "cancelled")
    t.ok(not alive(pid))
  end)

  t.test("a thrown-away handle whose program will not die does not hold up the collector", function()
    local pid
    do
      local handle = assert(proc.start(sh("sleep 30")))
      pid = handle.pid
    end
    local took
    pretend(pid, { reap = function() return nil end, signal_group = function() return true end }, function()
      local started = posix.now()
      collectgarbage(); collectgarbage()
      took = posix.now() - started
    end)
    t.ok(took < 1000, "took " .. took)
    t.ok(alive(pid), "it was left to be collected later")
    posix.signal_group(pid, posix.SIGKILL)
    local until_ms = posix.now() + 3000
    while posix.sweep() > 0 and posix.now() < until_ms do nap(10) end
    t.ok(not exists(pid), "collected once it ended")
  end)

  t.test("a handle that is thrown away takes its program with it", function()
    local pid
    do
      local handle = assert(proc.start(sh("sleep 30")))
      pid = handle.pid
    end
    collectgarbage(); collectgarbage()
    t.ok(gone(pid, 3000), "ended by the collector")
  end)

  t.test("on_output hears the output as it arrives", function()
    local heard = { out = "", err = "" }
    local handle = assert(proc.start(sh("echo one; sleep 0.3; echo two; echo bad >&2", {
      on_output = function(stream, text) heard[stream] = heard[stream] .. text end,
    })))
    local deadline = posix.now() + 5000
    while heard.out == "" and posix.now() < deadline do handle:poll(0.02) end
    t.eq(heard.out, "one\n"); t.eq(handle:running(), true)
    handle:wait()
    t.eq(heard.out, "one\ntwo\n"); t.eq(heard.err, "bad\n")
  end)

  t.test("an on_output that raises is reported, and the program is still seen to its end", function()
    local result = proc.run(sh("echo one; sleep 0.1; echo two", { on_output = function() error("mine") end }))
    t.eq(result.status, "exited"); t.eq(result.ok, false); t.eq(result.out, "one\ntwo\n")
    t.contains(result.message, "mine")
  end)

  t.test("close or wait from inside on_output raises there instead of hanging", function()
    local handle
    handle = assert(proc.start(sh("echo hi; sleep 30", { on_output = function() handle:close() end })))
    local result = handle:wait()
    t.eq(result.status, "cancelled"); t.eq(result.ok, false)
    t.contains(result.message, "on_output failed")
  end)

  t.test("many programs at once, each with its own output", function()
    local handles = {}
    for index = 1, 40 do
      handles[index] = assert(proc.start(sh("sleep 0.1; echo " .. index .. "; exit " .. (index % 7))))
    end
    for index, handle in ipairs(handles) do
      local result = handle:wait()
      t.eq(result.out, index .. "\n"); t.eq(result.code, index % 7)
    end
  end)

  t.test("cancelling the job ends the program it is running", function()
    local calls = 0
    local result = proc.run(sh("sleep 30"), { cancelled = function() calls = calls + 1; return calls > 2 end })
    t.eq(result.status, "cancelled")
  end)

  t.test("polling from inside on_output does nothing", function()
    local handle, inner
    handle = assert(proc.start(sh("echo hi", { on_output = function() inner = { handle:poll(1) } end })))
    t.eq(handle:wait().out, "hi\n")
    t.eq(inner[1], nil)
  end)

  t.test("it runs on a worker through jobs, with plain data both ways", function()
    local Jobs = require("modules.core.jobs")
    local jobs = Jobs.new({ threads = 2 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local job = jobs:run("modules.proc", "run", sh("echo from a worker"))
    t.ok(jobs:wait(job, 20), "finished")
    t.eq(job.result.out, "from a worker\n")
    jobs:shutdown()
  end)

  t.test("several workers run programs at the same time, each getting only its own", function()
    local Jobs = require("modules.core.jobs")
    local jobs = Jobs.new({ threads = 4 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local list = {}
    for index = 1, 12 do
      list[index] = jobs:run("modules.proc", "run",
        sh("i=0; while [ $i -lt 200 ]; do echo " .. index .. "; i=$((i+1)); done; exit " .. index, { input = ("x"):rep(100000) }))
    end
    t.ok(jobs:wait(nil, 30), "all finished")
    for index, job in ipairs(list) do
      t.ok(job.ok, tostring(job.error))
      t.eq(job.result.code, index); t.eq(job.result.out, (index .. "\n"):rep(200))
    end
    jobs:shutdown()
  end)

  t.test("cancelling a job on a worker ends its program", function()
    local Jobs = require("modules.core.jobs")
    local jobs = Jobs.new({ threads = 1 })
    if jobs.limit == 0 then return t.skip("no worker threads here") end
    local dir = scratch()
    local job = jobs:run("modules.proc", "run", sh("echo $$ > " .. dir .. "/pid; exec sleep 30", { timeout = false }))
    local deadline = posix.now() + 5000
    while not read(dir .. "/pid") and posix.now() < deadline do jobs:update(); nap(10) end
    local pid = tonumber(read(dir .. "/pid"))
    t.ok(pid, "it started")
    jobs:cancel(job)
    t.ok(gone(pid, 5000), "the program ended")
    jobs:shutdown(5)
    remove(dir)
  end)
end
