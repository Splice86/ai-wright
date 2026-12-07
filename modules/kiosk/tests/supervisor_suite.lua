-- tools/kiosk-run.sh against stub programs (shell scripts that exit with chosen codes), in a temporary directory:
-- restart on a crash, doubling backoff, give up after N restarts, stop on 0, a signal, a hang, being stopped,
-- the reason file the next run reads, and the systemd watchdog pings.
local json = require("modules.core.json")

local function q(text) return "'" .. tostring(text):gsub("'", "'\\''") .. "'" end

local function shell(command)
  local handle = io.popen("(" .. command .. ") 2>&1; echo \"exit=$?\"")
  local out = handle:read("*a")
  handle:close()
  return tonumber(out:match("exit=(%d+)%s*$")), (out:gsub("exit=%d+%s*$", ""))
end

local function read(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

local function write(path, text, executable)
  -- An executable is never opened for writing in this process. io.open does not set close-on-exec, so a
  -- process another test thread starts at that moment inherits the write handle and keeps the file "busy"
  -- (ETXTBSY) when it is run. The text goes to a source file; `install` copies it into place in a process
  -- of its own.
  local target = executable and (path .. ".src") or path
  local handle = assert(io.open(target, "wb"))
  handle:write(text)
  handle:close()
  if executable then
    local ok = os.execute("install -m 755 " .. q(target) .. " " .. q(path))
    assert(ok == 0 or ok == true, "install failed")   -- LuaJIT gives 0, or true with 5.2 compatibility
  end
end

local function root()
  local ok, fs = pcall(require, "love.filesystem")
  return ok and fs and fs.getSource and fs.getSource() or "."
end

local SCRIPT = root() .. "/tools/kiosk-run.sh"

-- A fresh directory with a stub program. `body` is sh; $N is this run's number (1, 2, ...).
local function setup(body)
  local _, dir = shell("mktemp -d")
  dir = dir:gsub("%s+$", "")
  write(dir .. "/program.sh", "#!/bin/sh\nD=" .. q(dir) .. "\nN=$(cat \"$D/runs\" 2>/dev/null || echo 0); N=$((N+1)); echo $N > \"$D/runs\"\n"
    .. body .. "\n", true)
  return dir
end

local function run(dir, options, interpreter)
  return shell((interpreter or "") .. " " .. q(SCRIPT) .. " --state " .. q(dir .. "/state") .. " --runtime "
    .. q(dir .. "/run") .. " --poll 0.1 --backoff 0.05 " .. (options or "") .. " --cmd " .. q(dir .. "/program.sh"))
end

local function runs(dir) return tonumber(read(dir .. "/runs") or "0") end
local function reason(dir) return json.decode(read(dir .. "/state/last-exit.json")) end
local function log_of(dir) return read(dir .. "/state/kiosk.log") or "" end
local function cleanup(dir) os.execute("rm -rf " .. q(dir)) end

return function(t)
  t.test("a crash is restarted; the next run can read why; a clean exit stops the supervisor", function()
    local dir = setup([[
if [ $N -eq 2 ]; then cp "$AI_WRIGHT_KIOSK_REASON" "$D/seen.json"; fi
if [ $N -lt 3 ]; then printf '{"ok":false,"exit":70,"error":"boom %s"}\n' $N > "$AI_WRIGHT_ERROR_FILE"; exit 70; fi
exit 0]])
    local code, out = run(dir)
    t.eq(code, 0, out)
    t.eq(runs(dir), 3)
    local seen = json.decode(read(dir .. "/seen.json"))
    t.eq(seen.reason, "crash"); t.eq(seen.exit, 70)
    t.eq(seen.error.error, "boom 1", "the crash handler's error document travels in the reason file")
    t.eq(reason(dir).reason, "clean")
    local log = log_of(dir)
    t.contains(log, "exit=70 reason=crash")
    t.contains(log, "clean exit, supervisor stops")
    cleanup(dir)
  end)

  t.test("the backoff doubles up to --backoff-max", function()
    local dir = setup("[ $N -lt 5 ] && exit 3\nexit 0")
    local code = run(dir, "--backoff-max 0.2")
    t.eq(code, 0)
    local log = log_of(dir)
    t.contains(log, "restart 1/5 in 0.05s")
    t.contains(log, "restart 2/5 in 0.1s")
    t.contains(log, "restart 3/5 in 0.2s")
    t.contains(log, "restart 4/5 in 0.2s", "capped")
    t.contains(log, "reason=failed", "any non-zero exit is a failure")
    cleanup(dir)
  end)

  t.test("more than --max-restarts in the window: it gives up with exit 1", function()
    local dir = setup("exit 70")
    local code = run(dir, "--max-restarts 3 --window 600")
    t.eq(code, 1)
    t.eq(runs(dir), 4, "the first run and three restarts")
    t.eq(reason(dir).reason, "gave up: crash")
    t.eq(reason(dir).restarts, 3)
    t.contains(log_of(dir), "gave up after 3 restarts in 600s")
    cleanup(dir)
  end)

  t.test("a program that is killed is restarted, and the signal is the reason", function()
    local dir = setup("[ $N -eq 1 ] && kill -9 $$\nexit 0")
    t.eq(run(dir), 0)
    t.eq(runs(dir), 2)
    t.contains(log_of(dir), "reason=signal 9")
    cleanup(dir)
  end)

  t.test("exit 0 on the first run: one start, and it stops", function()
    local dir = setup("exit 0")
    t.eq(run(dir), 0)
    t.eq(runs(dir), 1)
    cleanup(dir)
  end)

  t.test("a heartbeat that goes stale is a hang: the program is ended and started again", function()
    local dir = setup([[
if [ $N -eq 1 ]; then date > "$AI_WRIGHT_KIOSK_HEARTBEAT"; trap '' TERM; while :; do sleep 0.1; done; fi
exit 0]])
    local code, out = run(dir, "--stale 1 --grace 0.3")
    t.eq(code, 0, out)
    t.eq(runs(dir), 2)
    local log = log_of(dir)
    t.contains(log, "hang pid=")
    t.contains(log, "reason=hang", "and the program that ignored TERM was killed after the grace period")
    cleanup(dir)
  end)

  t.test("stopping the supervisor lets the program quit (the stop file exists), and it does not restart", function()
    local dir = setup([[
trap 'if [ -f "$AI_WRIGHT_KIOSK_STOP" ]; then echo stop-file > "$D/term"; fi; exit 0' TERM
while :; do sleep 0.1; done]])
    local code, out = shell(q(SCRIPT) .. " --state " .. q(dir .. "/state") .. " --runtime " .. q(dir .. "/run")
      .. " --poll 0.1 --cmd " .. q(dir .. "/program.sh") .. " & sup=$!; sleep 0.6; kill -TERM $sup; wait $sup")
    t.eq(code, 0, out)
    t.eq(runs(dir), 1)
    t.eq(read(dir .. "/term"), "stop-file\n", "the program saw the stop file when TERM came")
    t.eq(reason(dir).reason, "stopped")
    cleanup(dir)
  end)

  t.test("under systemd (NOTIFY_SOCKET), it sends READY=1 and WATCHDOG=1 pings", function()
    local dir = setup("sleep 0.5; exit 0")
    os.execute("mkdir -p " .. q(dir .. "/bin"))
    write(dir .. "/bin/systemd-notify", "#!/bin/sh\necho \"$*\" >> " .. q(dir .. "/notify") .. "\n", true)
    local code = shell("PATH=" .. q(dir .. "/bin") .. ":\"$PATH\" NOTIFY_SOCKET=/run/x " .. q(SCRIPT) .. " --state "
      .. q(dir .. "/state") .. " --runtime " .. q(dir .. "/run") .. " --poll 0.1 --cmd " .. q(dir .. "/program.sh"))
    t.eq(code, 0)
    local notes = read(dir .. "/notify") or ""
    t.contains(notes, "--ready")
    t.contains(notes, "WATCHDOG=1")
    cleanup(dir)
  end)

  t.test("the same under bash", function()
    local dir = setup("[ $N -lt 2 ] && exit 70\nexit 0")
    local code, out = run(dir, "", "bash")
    t.eq(code, 0, out)
    t.eq(runs(dir), 2)
    cleanup(dir)
  end)

  t.test("a runtime directory someone else could have made or linked is refused; a fresh one is 0700", function()
    local dir = setup("exit 0")
    os.execute("mkdir -m 777 " .. q(dir .. "/run"))
    local code, out = run(dir)
    t.eq(code, 2, out); t.contains(out, "writable by other users")
    t.eq(runs(dir), 0, "the program did not start")
    os.execute("rmdir " .. q(dir .. "/run") .. "; mkdir " .. q(dir .. "/elsewhere") .. "; ln -s elsewhere " .. q(dir .. "/run"))
    code, out = run(dir)
    t.eq(code, 2, out); t.contains(out, "not this user's own directory")
    os.execute("rm " .. q(dir .. "/run"))
    code, out = run(dir)
    t.eq(code, 0, out); t.eq(runs(dir), 1)
    local _, mode = shell("ls -ld " .. q(dir .. "/run") .. " | cut -c1-10")
    t.eq((mode:gsub("%s+$", "")), "drwx------")
    cleanup(dir)
  end)

  t.test("bad arguments exit 2", function()
    t.eq((shell(q(SCRIPT))), 2)
    t.eq((shell(q(SCRIPT) .. " --bogus x")), 2)
    t.eq((shell(q(SCRIPT) .. " --max-restarts many x")), 2)
  end)
end
