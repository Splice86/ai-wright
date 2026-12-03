-- Notify: a desktop notification ("the export finished") through the platform's own tool,
-- run on a worker so the frame never waits for it.
--
--   local Notify = require("modules.core.notify")
--   local notify = Notify.new()                    -- opts: platform, jobs, timeout, runner
--   local sent = notify:send({ title = "Export finished", body = "map.png, 2.1 MB" })
--   -- each frame:
--   notify:update()
--   if sent.done and not sent.ok then desktop:notify(sent.error, "warn") end
--   notify:available()                             -- true | false | nil (not known yet)
--
-- `send` returns at once with a handle: `done`, then `ok`, or `error` (a sentence). The
-- tool runs on a worker of `modules.core.jobs` (its own pool of one, or `opts.jobs`), with a
-- timeout (`opts.timeout`, default 15 s); `update` collects. A send also learns whether the
-- tool exists. `available()` is cached: the first call starts a probe on the worker and
-- answers nil; after an `update` it answers true or false, and once false, `send` fails at
-- once without a job. The program decides the fallback (a toast in the program, `desktop:notify`);
-- this module draws nothing.
--
-- The tools, by `opts.platform` (default from `jit.os`):
--   linux    `notify-send -u URGENCY [-i ICON] -- TITLE BODY` (any freedesktop desktop, BSD too)
--   macos    `osascript` with the title and body as arguments of a `run` handler, so they are
--            never AppleScript source. No urgency or icon: macOS does not take them.
--   windows  PowerShell's NotifyIcon balloon (System.Windows.Forms, present without modules),
--            the script passed as `-EncodedCommand` (base64 UTF-16LE): no cmd.exe or
--            PowerShell parsing of the text. `critical` shows the warning icon. Untested on a
--            Windows machine. Its worker is busy about 6 s per notification, while
--            the balloon shows.
-- Every word reaches the shell single-quoted (inside single quotes nothing is special: `$`,
-- backticks, `;`, newlines are text). NUL bytes are dropped; a title is cut to `MAX_TITLE`
-- bytes and a body to `MAX_BODY`, at a character boundary. `Notify.command(platform, message)`
-- and `Notify.probe(platform)` return the exact command lines so a test reads them without
-- running anything.
--
-- `opts.runner = { module, fn }` names the function the worker calls with
-- `{ probe, command, platform }` (default `Notify.exec`): a spec points it at a fixture so
-- nothing is shown. A job cannot kill a process: at the timeout the job fails and `jobs`
-- adds a worker, and the stuck one is free when the tool ends.
--
-- Boundaries: an adapter. Starts processes with `os.execute` on a worker (not `io.popen`,
-- whose `fflush(NULL)` can wait on other threads' FILE locks); stderr goes to a temporary
-- file read after the tool has exited. It never calls `love.*` itself.
local Jobs = require("modules.core.jobs")
local utf8x = require("modules.core.utf8x")

local Notify = {}
Notify.__index = Notify

Notify.MAX_TITLE = 200
Notify.MAX_BODY = 1000
Notify.URGENCY = { low = true, normal = true, critical = true }
Notify.TOOL = { linux = "notify-send", macos = "osascript", windows = "powershell" }

--- The platform name for `jit.os`: "linux" | "macos" | "windows".
function Notify.platform(os_name)
  os_name = tostring(os_name or (jit and jit.os) or ""):lower()
  if os_name == "windows" then return "windows" end
  if os_name == "osx" or os_name == "macos" then return "macos" end
  return "linux"
end

--- `value` single-quoted for a POSIX shell: nothing inside is special.
function Notify.shell_quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

-- `text` without NUL bytes and at most `limit` bytes, cut before a character, not inside one.
local function clean(text, limit)
  text = tostring(text or ""):gsub("%z", "")
  if #text <= limit then return text end
  local cut = limit
  while cut > 0 do
    local b = text:byte(cut + 1)
    if not b or b < 0x80 or b >= 0xC0 then break end   -- the next byte starts a character
    cut = cut - 1
  end
  return text:sub(1, cut)
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64(bytes)
  local out = {}
  for i = 1, #bytes, 3 do
    local a, b, c = bytes:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local d1, d2 = math.floor(n / 262144) % 64, math.floor(n / 4096) % 64
    local d3, d4 = math.floor(n / 64) % 64, n % 64
    out[#out + 1] = B64:sub(d1 + 1, d1 + 1) .. B64:sub(d2 + 1, d2 + 1)
      .. (b and B64:sub(d3 + 1, d3 + 1) or "=") .. (c and B64:sub(d4 + 1, d4 + 1) or "=")
  end
  return table.concat(out)
end

--- `text` (UTF-8) as UTF-16LE bytes, then base64: what PowerShell's `-EncodedCommand` takes.
function Notify.encode_powershell(text)
  local out = {}
  local function unit(u) out[#out + 1] = string.char(u % 256, math.floor(u / 256)) end
  for cp in utf8x.codes(text) do
    if cp >= 0x10000 then
      cp = cp - 0x10000
      unit(0xD800 + math.floor(cp / 1024))
      unit(0xDC00 + cp % 1024)
    else
      unit(cp)
    end
  end
  return base64(table.concat(out))
end

-- A PowerShell single-quoted string. PowerShell takes the typographic single quotes as
-- quotes too, so each of them is doubled as well.
local function ps_string(text)
  text = text:gsub("'", "''")
  for _, q in ipairs({ "\226\128\152", "\226\128\153", "\226\128\154", "\226\128\155" }) do
    text = text:gsub(q, q .. q)
  end
  return "'" .. text .. "'"
end

--- The command that answers (by exit status 0) whether the platform's tool is installed.
function Notify.probe(platform)
  if platform == "windows" then return "where powershell >NUL 2>&1" end
  return "command -v " .. Notify.TOOL[platform] .. " >/dev/null 2>&1"
end

--- The exact command line that shows `message` ({ title, body, urgency, icon }) on
--- `platform`, without its output redirection. Raises on a missing title or an unknown
--- urgency (a programmer's mistake).
function Notify.command(platform, message)
  assert(type(message) == "table" and type(message.title) == "string" and message.title ~= "",
    "Notify: a notification needs a title (a non-empty string)")
  local urgency = message.urgency or "normal"
  assert(Notify.URGENCY[urgency], "Notify: urgency must be low, normal or critical, not " .. tostring(urgency))
  local title, body = clean(message.title, Notify.MAX_TITLE), clean(message.body, Notify.MAX_BODY)
  local q = Notify.shell_quote
  if platform == "macos" then
    -- The first argument is a plain word, so an option parser stops before the title even
    -- when the title starts with "-".
    return "osascript -e " .. q("on run argv") .. " -e "
      .. q("display notification (item 3 of argv) with title (item 2 of argv)")
      .. " -e " .. q("end run") .. " notify " .. q(title) .. " " .. q(body)
  elseif platform == "windows" then
    local script = table.concat({
      "Add-Type -AssemblyName System.Windows.Forms, System.Drawing",
      "$n = New-Object System.Windows.Forms.NotifyIcon",
      "$n.Icon = [System.Drawing.SystemIcons]::" .. (urgency == "critical" and "Warning" or "Information"),
      "$n.BalloonTipTitle = " .. ps_string(title),
      "$n.BalloonTipText = " .. ps_string(body ~= "" and body or " "),
      "$n.Visible = $true",
      "$n.ShowBalloonTip(5000)",
      "Start-Sleep -Seconds 6",
      "$n.Dispose()",
    }, "; ")
    return "powershell -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand "
      .. Notify.encode_powershell(script)
  end
  local parts = { "notify-send", "-u", urgency }
  if message.icon then parts[#parts + 1] = "-i" parts[#parts + 1] = q(clean(message.icon, 1000)) end
  parts[#parts + 1] = "--"
  parts[#parts + 1] = q(title)
  if body ~= "" then parts[#parts + 1] = q(body) end
  return table.concat(parts, " ")
end

-- Whether `os.execute` reported success, and the exit code when it did not. LuaJIT returns
-- the raw status (exit code times 256 on POSIX); with 5.2 compatibility, true | nil, "exit", code.
local function exit_code(a, _, c)
  if a == true or a == 0 then return 0 end
  if type(a) == "number" then return (a >= 256 and a % 256 == 0) and a / 256 or a end
  return c or -1
end

--- The worker's side: run `args.probe`, then (unless `args.probe_only`) `args.command`.
--- Returns { ok, available, error }. Runs processes; call it through a job, never on the
--- frame.
function Notify.exec(args)
  local tool = Notify.TOOL[args.platform] or "the notification tool"
  if args.probe and exit_code(os.execute(args.probe)) ~= 0 then
    return { ok = false, available = false, error = "no notification tool: " .. tool .. " was not found" }
  end
  if args.probe_only then return { ok = true, available = true } end
  local log = args.platform ~= "windows" and os.tmpname and os.tmpname() or nil
  local redirect = args.platform == "windows" and " >NUL 2>&1"
    or (" >/dev/null 2>" .. (log and Notify.shell_quote(log) or "/dev/null"))
  local command = args.platform == "windows" and args.command or ("{ " .. args.command .. "\n}")
  local code = exit_code(os.execute(command .. redirect))
  local said = ""
  if log then
    local file = io.open(log, "rb")
    if file then said = (file:read(500) or ""):gsub("%s+$", "") file:close() end
    os.remove(log)
  end
  if code ~= 0 then
    return { ok = false, available = true,
      error = tool .. " failed (exit " .. tostring(code) .. ")" .. (said ~= "" and (": " .. said) or "") }
  end
  return { ok = true, available = true }
end

--- opts.platform ("linux" | "macos" | "windows"; default from `jit.os`), opts.jobs (a
--- `Jobs` to share, which the program updates before `notify:update()`; default a pool of one
--- worker that `update` updates), opts.timeout (seconds per notification,
--- default 15), opts.runner ({ module, fn } the worker calls; default `Notify.exec`).
function Notify.new(opts)
  opts = opts or {}
  local platform = opts.platform or Notify.platform()
  assert(Notify.TOOL[platform], "Notify.new: unknown platform " .. tostring(platform))
  return setmetatable({
    platform = platform,
    timeout = opts.timeout or 15,
    jobs = opts.jobs or Jobs.new({ threads = 1 }),
    owns_jobs = opts.jobs == nil,
    runner = opts.runner or { module = "modules.core.notify", fn = "exec" },
    known = nil,            -- true | false once a probe or a send has answered
    probing = nil,          -- the probe's job while it runs
    pending = {},           -- { handle, job } in the order they were sent
  }, Notify)
end

local function start(self, args)
  args.platform = self.platform
  args.probe = Notify.probe(self.platform)
  return self.jobs:run(self.runner.module, self.runner.fn, args, { timeout = self.timeout })
end

-- Copy a finished job into its handle; learn availability from what the tool answered.
local function settle(self, handle, job)
  local result = type(job.result) == "table" and job.result or nil
  if job.ok and result then
    if result.available ~= nil then self.known = result.available == true end
    handle.ok, handle.error = result.ok == true, result.ok ~= true and (result.error or "the notification failed") or nil
  else
    handle.ok, handle.error = false, job.error or "the notification failed"
  end
  handle.done = true
end

--- Show `message` ({ title, body?, urgency? = "low"|"normal"|"critical", icon? }).
--- Returns at once with a handle { done, ok, error }; `update` fills it in. When the tool
--- is known to be missing the handle is already done, with ok false.
function Notify:send(message)
  local command = Notify.command(self.platform, message)
  local handle = { done = false }
  if self.known == false then
    handle.done, handle.ok = true, false
    handle.error = "no notification tool: " .. Notify.TOOL[self.platform] .. " was not found"
    return handle
  end
  local job = start(self, { command = command })
  self.pending[#self.pending + 1] = { handle = handle, job = job }
  if job.done then self:update() end         -- inline (no threads), or refused at once
  return handle
end

--- Whether this machine has the tool: true | false, or nil while that is not known yet.
--- The first call starts a probe on the worker; `update` collects it.
function Notify:available()
  if self.known == nil and not self.probing then
    self.probing = start(self, { probe_only = true })
    if self.probing.done then self:update() end
  end
  return self.known
end

--- Collect finished notifications and probes. Call once per frame (it also updates the
--- pool when it owns one). Returns how many sends finished.
function Notify:update()
  if self.owns_jobs then self.jobs:update() end
  if self.probing and self.probing.done then
    local probe = self.probing
    self.probing = nil
    if probe.ok and type(probe.result) == "table" and probe.result.available ~= nil then
      self.known = probe.result.available == true
    end
  end
  local finished, keep = 0, {}
  for _, entry in ipairs(self.pending) do
    if entry.job.done then
      settle(self, entry.handle, entry.job)
      finished = finished + 1
    else
      keep[#keep + 1] = entry
    end
  end
  self.pending = keep
  return finished
end

--- Stop the pool if this notifier owns it (before quitting or restarting LÖVE). A send
--- still running ends with ok false.
function Notify:shutdown()
  if self.owns_jobs then self.jobs:shutdown() end
  self:update()
  for _, entry in ipairs(self.pending) do
    entry.handle.done, entry.handle.ok, entry.handle.error = true, false, "cancelled"
  end
  self.pending = {}
  return self
end

return Notify
