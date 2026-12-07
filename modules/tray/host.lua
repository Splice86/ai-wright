-- tray.host: start a tray helper process, write commands to its stdin, read its stdout,
-- stop it. Runs on the tray's own thread (modules/tray/worker.lua), never on the frame.
--
--   local proc = Host.spawn({ argv = { "/usr/bin/love", "/abs/helpers/linux", "--id", "program" } })  -- or nil, why
--   proc:write('{"cmd":"show"}')        -- false once the helper has exited
--   for _, line in ipairs(proc:poll()) do ... end   -- complete lines so far; never waits
--   proc.code                           -- the exit code, once the launcher has written it
--   proc:stop(1)                        -- quit, wait up to 1 s, kill if it must; returns stderr tail
--   Host.probe({ "/usr/bin/love", "/abs/helpers/linux", "--probe" })   -- { ok, backend, reason }
--
-- How (POSIX `sh`): the helper runs under a small shell launcher started with
-- `io.popen(launcher, "w")`, so the program holds the write end of the helper's stdin. Its stdout
-- and stderr go to two files in a fresh private directory (`mktemp -d`, mode 0700); `poll`
-- reads what was appended since the last call, so a read never blocks on the helper. The
-- launcher writes `{"event":"spawned","pid":$$}` first and `{"event":"exited","code":$?}`
-- when the helper ends, however it ends, and then runs `cat >/dev/null` until the program closes
-- the pipe: a write to a helper that has just died is drained instead of raising SIGPIPE,
-- which would kill the whole program. When the program exits or dies the pipe closes, the helper
-- reads end-of-file and exits, and so does the launcher: nothing is left behind.
--
-- Windows has no helper yet (docs/TRAY.md); this file is POSIX only.
--
-- Boundaries: an adapter. Starts and signals processes; uses love.timer only to sleep
-- while stopping, on its own thread.
local Protocol = require("modules.tray.protocol")

local Host = {}

Host.STDERR_KEEP = 2000              -- bytes of the helper's stderr kept for the reason

--- `value` single-quoted for a POSIX shell: nothing inside is special.
function Host.quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

--- The launcher's shell command for `argv`, writing stdout to `out` and stderr to `err`.
function Host.launcher(argv, out, err)
  assert(type(argv) == "table" and #argv > 0, "tray: the helper's argv must be a non-empty list")
  local words = {}
  for i, word in ipairs(argv) do words[i] = Host.quote(word) end
  local o, e = Host.quote(out), Host.quote(err)
  return table.concat({
    "printf '{\"event\":\"spawned\",\"pid\":%d}\\n' \"$$\" >>" .. o,
    table.concat(words, " ") .. " >>" .. o .. " 2>>" .. e,
    "printf '{\"event\":\"exited\",\"code\":%d}\\n' \"$?\" >>" .. o,
    "exec cat >/dev/null",
  }, "; ")
end

local function sleep(seconds)
  if love and love.timer and love.timer.sleep then love.timer.sleep(seconds) return end
  local ok, timer = pcall(require, "love.timer")
  if ok and timer and timer.sleep then timer.sleep(seconds) else os.execute("sleep " .. seconds) end
end

local function read_file(path, limit)
  local file = io.open(path, "rb")
  if not file then return "" end
  local text = file:read("*a") or ""
  file:close()
  if limit and #text > limit then text = text:sub(-limit) end
  return text
end

local function exit_code(a, _, c)
  if a == true or a == 0 then return 0 end
  if type(a) == "number" then return (a >= 256 and a % 256 == 0) and a / 256 or a end
  return c or -1
end

--- A fresh private directory (`mktemp -d`), or nil and why.
function Host.private_dir()
  local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/ai-wright-tray.XXXXXXXXXX" 2>/dev/null', "r")
  local dir = pipe and pipe:read("*l")
  if pipe then pipe:close() end
  if not dir or dir == "" then return nil, "could not create a private temporary directory (mktemp -d)" end
  return dir
end

--- Remove a directory made by `private_dir` and the files in it.
function Host.remove_dir(dir)
  if type(dir) == "string" and dir:match("/ai%-wright%-tray%.[%w]+$") then
    os.execute("rm -rf " .. Host.quote(dir))
  end
end

--- Run `argv` (the helper's argv plus `--probe`) and read its answer:
--- { ok, backend, reason }. Blocks until it exits: call it on a worker.
function Host.probe(argv, dir)
  local own = dir == nil
  if own then
    local why
    dir, why = Host.private_dir()
    if not dir then return { ok = false, reason = why } end
  end
  local out = dir .. "/probe.out"
  local words = {}
  for i, word in ipairs(argv) do words[i] = Host.quote(word) end
  local code = exit_code(os.execute(table.concat(words, " ") .. " >" .. Host.quote(out) .. " 2>/dev/null </dev/null"))
  local text = read_file(out, Protocol.MAX_LINE)
  os.remove(out)
  if own then Host.remove_dir(dir) end
  for line in text:gmatch("[^\n]+") do
    local event = Protocol.decode(line)
    if event and event.event == "probe" then
      local reason = nil
      if event.ok ~= true then
        reason = type(event.reason) == "string" and event.reason or "the helper says no tray is available"
      end
      return { ok = event.ok == true, backend = event.backend, reason = reason }
    end
  end
  if code == 127 then return { ok = false, reason = "the tray helper could not be run: " .. tostring(argv[1]) .. " was not found" } end
  return { ok = false, reason = "the tray helper did not answer the probe (exit " .. tostring(code) .. ")" }
end

--- The helper each platform runs. `script` is relative to the program's source: a directory LÖVE runs
--- (with `files`, everything the helper needs, to copy out of a .love archive), or one script for
--- an `interpreter` of your own. Only Linux (and the BSDs, which have the same desktops) has one;
--- see docs/TRAY.md.
Host.HELPERS = {
  linux = {
    script = "modules/tray/helpers/linux",
    files = {
      "modules/tray/helpers/linux/conf.lua", "modules/tray/helpers/linux/main.lua",
      "modules/tray/helpers/run.lua", "modules/tray/helpers/menu.lua", "modules/tray/helpers/sni.lua",
      "modules/core/gio.lua", "modules/core/json.lua", "modules/core/utf8x.lua",
    },
  },
}

--- The LÖVE program that runs a helper: the one running this program. A fused program can only run
--- itself, so it takes `$LOVE_BIN`, else `love` from the PATH. Returns the path, or nil and why.
function Host.runtime()
  local fs = love and love.filesystem
  if not fs then return nil, "love.filesystem is needed to find the tray helper" end
  if fs.isFused and fs.isFused() then
    local override = os.getenv("LOVE_BIN")
    return (override and override ~= "") and override or "love"
  end
  local path = fs.getExecutablePath and fs.getExecutablePath()
  if not path or path == "" then return "love" end
  return path
end

-- `path` on the real disk below the program's source, or nil (inside a .love archive, or missing).
local function on_disk(fs, path)
  local real = fs.getRealDirectory and fs.getRealDirectory(path)
  if not real then return nil end
  local full = real .. "/" .. path
  local file = io.open(full, "rb")
  if not file then return nil end
  file:close()
  return full, real
end

local function copy(fs, path, target)
  local code = fs.read(path)
  if not code then return false, "the tray helper file " .. path .. " is missing" end
  local file = io.open(target, "wb")
  if not file then return false, "could not copy the tray helper to " .. target end
  local ok = file:write(code)
  file:close()
  if not ok then return false, "could not copy the tray helper to " .. target end
  return true
end

-- The directory LÖVE is to run for a directory helper: in place when every file is on disk under
-- one root, else a copy in `dir` laid out as a LÖVE directory of its own.
local function helper_directory(fs, helper, dir)
  local root = nil
  for index, path in ipairs(helper.files) do
    local _, real = on_disk(fs, path)
    if not real or (index > 1 and real ~= root) then root = nil break end
    root = real
  end
  if root then return root .. "/" .. helper.script end
  if not dir then return nil, "no directory to copy the tray helper to" end
  local target = dir .. "/helper"
  local prefix = helper.script .. "/"
  local made = {}
  for _, path in ipairs(helper.files) do
    local name = path:sub(1, #prefix) == prefix and path:sub(#prefix + 1) or path
    local full = target .. "/" .. name
    local parent = full:match("^(.*)/")
    if not made[parent] then
      os.execute("mkdir -p " .. Host.quote(parent))
      made[parent] = true
    end
    local ok, why = copy(fs, path, full)
    if not ok then return nil, why end
  end
  return target
end

--- The base argv of the platform's own helper: { program, /abs/helper }, or nil and why. A helper
--- inside a .love archive is copied to `dir` first (another process cannot read the archive).
--- Uses love.filesystem; call it on a worker.
function Host.default_argv(platform, dir)
  local helper = Host.HELPERS[platform]
  if not helper then
    return nil, "no tray helper for " .. tostring(platform) .. " yet (docs/TRAY.md says how to add one)"
  end
  local fs = love and love.filesystem
  if not fs then return nil, "love.filesystem is needed to find the tray helper" end
  local program, why = helper.interpreter, nil
  if not program then
    program, why = Host.runtime()
    if not program then return nil, why end
  end
  if helper.files then
    local path
    path, why = helper_directory(fs, helper, dir)
    if not path then return nil, why end
    return { program, path }
  end
  local full = on_disk(fs, helper.script)
  if full then return { program, full } end
  if not dir then return nil, "no directory to copy the tray helper to" end
  local path = dir .. "/" .. helper.script:match("[^/]+$")
  local ok
  ok, why = copy(fs, helper.script, path)
  if not ok then return nil, why end
  return { program, path }
end

local Proc = {}
Proc.__index = Proc

--- Start `opts.argv` under the launcher. opts.dir: a private directory to use (default: a
--- new one, removed by `stop`). Returns the process, or nil and why.
function Host.spawn(opts)
  if not io.popen then return nil, "this Lua cannot start processes (no io.popen)" end
  local dir, why = opts.dir, nil
  local own = dir == nil
  if own then
    dir, why = Host.private_dir()
    if not dir then return nil, why end
  end
  local out, err = dir .. "/helper.out", dir .. "/helper.err"
  for _, path in ipairs({ out, err }) do
    local file = io.open(path, "wb")
    if not file then
      if own then Host.remove_dir(dir) end
      return nil, "could not create " .. path
    end
    file:close()
  end
  local reader = io.open(out, "rb")
  local pipe = io.popen(Host.launcher(opts.argv, out, err), "w")
  if not pipe then
    if reader then reader:close() end
    if own then Host.remove_dir(dir) end
    return nil, "could not start a shell for the tray helper"
  end
  return setmetatable({
    pipe = pipe, reader = reader, offset = 0, buffer = "", dir = dir, own_dir = own,
    out = out, err = err, code = nil, shell_pid = nil, helper_pid = nil, closed = false,
  }, Proc)
end

--- Write one command line to the helper. Returns true, or false and why when the helper has
--- exited or the process is stopped.
function Proc:write(line)
  if self.closed then return false, "stopped" end
  if self.code then return false, "the helper has exited" end
  local ok, why = self.pipe:write(line, "\n")
  if ok then ok, why = self.pipe:flush() end
  if not ok then return false, tostring(why) end
  return true
end

--- The complete lines the helper (and its launcher) have written since the last call. Never
--- waits. Notes `spawned` and `exited` from the launcher as `shell_pid` and `code`, and a
--- `ready` pid as `helper_pid`; the lines are still returned. A partial line waits for its end;
--- one longer than `Protocol.MAX_LINE` is returned cut, and decodes as malformed.
function Proc:poll()
  local lines = {}
  if self.closed or not self.reader then return lines end
  self.reader:seek("set", self.offset)          -- also clears end-of-file, so new bytes are seen
  local chunk = self.reader:read(256 * 1024)
  if chunk and #chunk > 0 then
    self.offset = self.offset + #chunk
    self.buffer = self.buffer .. chunk
  end
  while true do
    local nl = self.buffer:find("\n", 1, true)
    if not nl then break end
    lines[#lines + 1] = self.buffer:sub(1, nl - 1)
    self.buffer = self.buffer:sub(nl + 1)
  end
  if #self.buffer > Protocol.MAX_LINE then
    lines[#lines + 1] = self.buffer:sub(1, Protocol.MAX_LINE + 1)
    self.buffer = ""
  end
  for _, line in ipairs(lines) do
    if line:find('"event":"spawned"', 1, true) or line:find('"event":"exited"', 1, true)
      or line:find('"event":"ready"', 1, true) then
      local event = Protocol.decode(line)
      if event and event.event == "spawned" then self.shell_pid = event.pid end
      if event and event.event == "exited" then self.code = event.code end
      if event and event.event == "ready" and type(event.pid) == "number" then self.helper_pid = event.pid end
    end
  end
  return lines
end

--- The last `Host.STDERR_KEEP` bytes the helper wrote to stderr.
function Proc:stderr()
  if self.closed then return self.final_stderr or "" end
  return read_file(self.err, Host.STDERR_KEEP)
end

local function signal(name, pid, children)
  pid = tonumber(pid)
  if not pid or pid <= 1 then return end
  if children then
    os.execute("pkill -" .. name .. " -P " .. math.floor(pid) .. " 2>/dev/null")
  else
    os.execute("kill -" .. name .. " " .. math.floor(pid) .. " 2>/dev/null")
  end
end

-- Poll until the launcher reports the exit, or about `seconds` of sleeping pass (os.clock is
-- CPU time, so the sleeps are counted). Appends the lines read to `lines`.
local function wait_exit(self, seconds, lines)
  local slept = 0
  while true do
    for _, line in ipairs(self:poll()) do lines[#lines + 1] = line end
    if self.code or slept >= seconds then return end
    sleep(0.02)
    slept = slept + 0.02
  end
end

--- Stop the helper: send quit (unless `opts.quit == false`), wait up to `grace` seconds for it
--- to exit, then TERM and at last KILL it; close its stdin and remove the files. Returns the
--- lines read meanwhile, and the stderr tail. Safe to call twice.
function Proc:stop(grace, opts)
  local lines = {}
  if self.closed then return lines, self.final_stderr or "" end
  grace = grace or 1
  if opts and opts.quit == false then
    -- Only close stdin, as the program's own exit would: the helper exits on end-of-file, then the
    -- launcher's `cat` does too. Waits for that (pclose), so only for a helper known to obey it.
    self.pipe:close()
    self.pipe = nil
    wait_exit(self, grace, lines)
  else
    if not self.code then self:write(Protocol.command("quit")) end
    wait_exit(self, grace, lines)
    if not self.code then
      if self.helper_pid then signal("TERM", self.helper_pid) end
      signal("TERM", self.shell_pid, true)
      wait_exit(self, 0.5, lines)
    end
    if not self.code then
      if self.helper_pid then signal("KILL", self.helper_pid) end
      signal("KILL", self.shell_pid, true)
      wait_exit(self, 0.5, lines)
    end
  end
  if self.pipe then self.pipe:close() self.pipe = nil end     -- the launcher's cat ends; reaped
  self.final_stderr = read_file(self.err, Host.STDERR_KEEP)
  self.closed = true
  if self.reader then self.reader:close() self.reader = nil end
  os.remove(self.out)
  os.remove(self.err)
  if self.own_dir then Host.remove_dir(self.dir) end
  return lines, self.final_stderr
end

return Host
