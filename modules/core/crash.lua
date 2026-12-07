-- modules/core/crash.lua -- end the process on an error instead of waiting for a click.
--
-- LÖVE's default error handler draws the traceback in a window and then waits for the user to close it.
-- For an agent that is a hang: nothing is wrong *looking*, nothing ever returns, and the error is on a
-- screen nobody is reading. This handler prints the error and exits, so the launching process gets the
-- text on stderr and a non-zero exit code (70, EX_SOFTWARE), and nothing is left open.
--
-- This file requires NOTHING. It is loaded from `conf.lua`, before `main.lua` and before `package.path`
-- is arranged, because the most common failure of all is `require` not finding a module -- and a handler
-- that lives behind a `require` cannot report that. (`view.install` calls `install` again later, so an
-- program that skipped `conf.lua` is still covered from `main.lua` on.)
--
-- The error can also be *returned as data*: `--error-file PATH` (or the `AI_WRIGHT_ERROR_FILE` environment
-- variable) writes
--
--   { "ok": false, "exit": 70, "error": "main.lua:12: attempt to ...", "traceback": "..." }
--
-- so a harness reads one file instead of scraping a console. The file is written before the exit, and a
-- run that ends normally leaves none: its absence after the process is gone means it did not crash.
--
-- **Crash reports are kept** for the next start, because on someone else's machine there is no stderr anyone
-- reads. The handler also files one JSON file per crash in the save directory (`love.filesystem`, the program's
-- identity), under `crash-reports/`:
--
--   { "version": 1, "id": "20261202-153000", "time": 1796225400, "error": "...", "traceback": "...",
--     "program": { "identity": "myprogram", "version": "1.2" }, "platform": { "os": "Linux", "love": "11.5", "lua": "..." },
--     "args": [ "--level", "3", "--token=<redacted>" ] }
--
-- Only the newest 10 are kept (the oldest are deleted). Arguments that look secret (`token=`, `--password X`,
-- `api_key=`, ...) are redacted; the error text and traceback are kept as they are. Filing is pcall'd: a
-- failure is one line on stderr and never changes the printed error or the exit code. Nothing is sent
-- anywhere: on the next start the program may list them (`crash.reports()`), read one (`crash.read(id)`),
-- show or send it as it chooses, and delete them (`crash.clear(id)`, `crash.clear_all()`).
--
-- Turn it off with `install({ reports = false })` (pass the same to `view.install` / `host.start`, which
-- install again) or `AI_WRIGHT_CRASH_REPORTS=0`; configure it with `reports = { keep = N, dir = "...",
-- program_version = "1.2" }`. The filesystem and clock are injectable (`reports.fs`, `reports.clock`).

local crash = {}

--- The exit code of a crashed view. `0` finished, `1`/`2` are a plan's verdicts (`host.lua`), `70` crashed.
crash.EXIT = 70

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function json_string(text)
  return '"' .. tostring(text):gsub('[%c"\\]', function(char)
    return ESCAPES[char] or string.format("\\u%04x", char:byte())
  end) .. '"'
end

--- The error document, as JSON text. Pure, so a spec can prove it. `code` is the exit code it accompanies.
function crash.document(message, traceback, code)
  return string.format('{"ok":false,"exit":%d,"error":%s,"traceback":%s}', code or crash.EXIT,
    json_string(message), json_string(traceback or message))
end

--- Write the error document to `path`. Returns true on success; never raises.
function crash.write_file(path, message, traceback, code)
  local ok = pcall(function()
    local handle = assert(io.open(path, "wb"))
    handle:write(crash.document(message, traceback, code), "\n")
    handle:close()
  end)
  return ok
end

-- A small JSON encoder for the report: strings, numbers, booleans, arrays and string-keyed tables (sorted keys).
local function json_value(value)
  local kind = type(value)
  if kind == "string" then return json_string(value) end
  if kind == "number" then return (value ~= value or value == math.huge or value == -math.huge) and "null" or string.format("%.17g", value) end
  if kind == "boolean" then return tostring(value) end
  if kind ~= "table" then return "null" end
  if #value > 0 or next(value) == nil then
    local out = {}
    for index = 1, #value do out[index] = json_value(value[index]) end
    return "[" .. table.concat(out, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = tostring(key) end
  table.sort(keys)
  local out = {}
  for _, key in ipairs(keys) do out[#out + 1] = json_string(key) .. ":" .. json_value(value[key]) end
  return "{" .. table.concat(out, ",") .. "}"
end

--- The folder in the save directory that holds the reports, and how many are kept by default.
crash.DIR = "crash-reports"
crash.KEEP = 10

local SECRET_WORDS = { "token", "password", "passwd", "secret", "key", "auth", "credential", "cookie", "session" }

local function secret_name(name)
  name = tostring(name):lower()
  for _, word in ipairs(SECRET_WORDS) do
    if name:find(word, 1, true) then return true end
  end
  return false
end

--- The run arguments with anything secret-looking replaced by `<redacted>`: the value of `name=value` (also
--- inside a URL query) whose name holds token/password/secret/key/auth/..., and the argument after such a flag.
function crash.redact_args(argv)
  local out, hide_next = {}, false
  for index, value in ipairs(argv or {}) do
    local text = tostring(value)
    if hide_next then
      text, hide_next = "<redacted>", false
    elseif text:find("=", 1, true) then
      text = text:gsub("([%w_%-%.]+)=([^&;%s]*)", function(name, secret)
        if secret ~= "" and secret_name(name) then return name .. "=<redacted>" end
      end)
    elseif text:match("^%-%-?[%w_%-]+$") and secret_name(text) then
      hide_next = true
    end
    out[index] = text
  end
  return out
end

-- The default store: the save directory, through `love.filesystem`. nil when there is no LÖVE.
local function love_fs()
  local lfs = love and love.filesystem
  if not lfs then return nil end
  return {
    mkdir = function(dir) return lfs.createDirectory(dir) end,
    write = function(path, text) return lfs.write(path, text) end,
    read = function(path) return lfs.read(path) end,
    remove = function(path) return lfs.remove(path) end,
    list = function(dir) return lfs.getDirectoryItems(dir) end,
  }
end

local function settings(opts)
  opts = opts or {}
  return opts.fs or love_fs(), opts.dir or crash.DIR
end

local function valid_id(id)
  return type(id) == "string" and id:match("^[%w%-]+$") ~= nil
end

-- The report ids in `dir`, oldest first (an id starts with its UTC time, so the names sort by age).
local function ids(fs, dir)
  local found = {}
  local ok, items = pcall(fs.list, dir)
  for _, name in ipairs(ok and items or {}) do
    local id = tostring(name):match("^(.-)%.json$")
    if valid_id(id) then found[#found + 1] = id end
  end
  table.sort(found)
  return found
end

local function platform()
  local out = { lua = (jit and jit.version) or _VERSION }
  pcall(function() out.os = love.system.getOS() end)
  pcall(function()
    local major, minor, revision = love.getVersion()
    out.love = string.format("%d.%d.%d", major, minor, revision)
  end)
  return out
end

--- File a report of this crash. Returns the id, or nil and the reason; never raises.
---   reports.fs     { mkdir, write, read, remove, list } over the save directory (default `love.filesystem`)
---   reports.clock  `function() -> unix seconds` (default `os.time`)
---   reports.dir, reports.keep, reports.program_version, reports.argv
function crash.file_report(message, traceback, reports)
  reports = reports or {}
  local result, reason
  local ok, err = pcall(function()
    local fs, dir = settings(reports)
    if not fs then error("no filesystem to file it in") end
    local time = (reports.clock or os.time)()
    pcall(fs.mkdir, dir)
    local existing = {}
    for _, id in ipairs(ids(fs, dir)) do existing[id] = true end
    local base = os.date("!%Y%m%d-%H%M%S", time)
    local id, n = base, 1
    while existing[id] do n = n + 1; id = string.format("%s-%02d", base, n) end
    local program = { version = reports.program_version }
    if program.version == nil then program.version = reports.app_version end  -- deprecated name of program_version
    pcall(function() program.identity = love.filesystem.getIdentity() end)
    local document = json_value({
      version = 1, id = id, time = time, error = tostring(message),
      traceback = tostring(traceback or message), program = program, platform = platform(),
      args = crash.redact_args(reports.argv or arg),
    })
    local wrote, why = fs.write(dir .. "/" .. id .. ".json", document .. "\n")
    if not wrote then error(why or "the write failed") end
    local all = ids(fs, dir)
    for index = 1, #all - (reports.keep or crash.KEEP) do
      pcall(fs.remove, dir .. "/" .. all[index] .. ".json")
    end
    result = id
  end)
  if not ok then reason = tostring(err) end
  return result, reason
end

--- The kept reports, newest first: a list of `{ id, time, error }`. A file that cannot be read is skipped.
--- `opts.fs` / `opts.dir` as for `file_report`. For the program's next start, not for the handler.
function crash.reports(opts)
  local fs, dir = settings(opts)
  if not fs then return {} end
  local all, out = ids(fs, dir), {}
  for index = #all, 1, -1 do
    local report = crash.read(all[index], opts)
    if report then out[#out + 1] = { id = all[index], time = report.time, error = report.error } end
  end
  return out
end

--- One report as a table (every field it was filed with), or nil and a reason.
function crash.read(id, opts)
  if not valid_id(id) then return nil, "not a report id: " .. tostring(id) end
  local fs, dir = settings(opts)
  if not fs then return nil, "no filesystem" end
  local ok, text = pcall(fs.read, dir .. "/" .. id .. ".json")
  if not ok or type(text) ~= "string" then return nil, "no report " .. id end
  -- Loaded here, not at the top: this file requires nothing when it loads (see the header).
  local decoded, report = pcall(function() return require("modules.core.json").decode(text) end)
  if not decoded or type(report) ~= "table" then return nil, "report " .. id .. " is not readable" end
  return report
end

--- Delete one report. Returns true if it was there.
function crash.clear(id, opts)
  if not valid_id(id) then return false end
  local fs, dir = settings(opts)
  if not fs then return false end
  local ok, removed = pcall(fs.remove, dir .. "/" .. id .. ".json")
  return ok and removed and true or false
end

--- Delete every kept report. Returns how many were deleted.
function crash.clear_all(opts)
  local fs, dir = settings(opts)
  if not fs then return 0 end
  local count = 0
  for _, id in ipairs(ids(fs, dir)) do
    if crash.clear(id, opts) then count = count + 1 end
  end
  return count
end

--- Whether the handler files reports: `reports = false` or `AI_WRIGHT_CRASH_REPORTS` = 0/off/false/no turn it off.
function crash.reports_enabled(reports, getenv)
  if reports == false then return false end
  local value = (getenv or os.getenv)("AI_WRIGHT_CRASH_REPORTS")
  value = value and tostring(value):lower()
  return not (value == "0" or value == "off" or value == "false" or value == "no")
end

--- The text printed to stderr. `trace` is the message with its stack, as `debug.traceback` makes it.
function crash.report(trace)
  return "ai-wright crashed: " .. tostring(trace or "unknown failure") .. "\n"
    .. "(the process ended itself with exit code " .. crash.EXIT .. " rather than wait for a click)"
end

--- Where to write the error document: `--error-file PATH` (the last one wins), else `AI_WRIGHT_ERROR_FILE`.
function crash.error_file(argv, getenv)
  local found = nil
  for index, value in ipairs(argv or {}) do
    if value == "--error-file" and argv[index + 1] ~= nil then found = argv[index + 1] end
  end
  found = found or (getenv or os.getenv)("AI_WRIGHT_ERROR_FILE")
  if found == "" then return nil end
  return found
end

--- Install as `love.errorhandler`. Returns the handler.
---   opts.argv / opts.getenv   where the error file is named (default: the global `arg`, `os.getenv`)
---   opts.report(trace)        the stderr text (default `crash.report`; `view.install` passes its own)
---   opts.stderr, opts.exit    replaceable, so a spec can run the handler without ending itself
---   opts.configure = false    do not (re)configure the log from `argv`: the caller already has
---   opts.reports              false: file no crash report; or `{ keep, dir, program_version, fs, clock }` (`file_report`)
function crash.install(opts)
  opts = opts or {}
  local argv = opts.argv or arg
  -- Point the log at its file now, so even a crash in conf.lua or main.lua's first line is recorded. A caller
  -- that has already configured the log (`host.start`) passes `configure = false` so it is not undone.
  if opts.configure ~= false then
    pcall(function()
      require("modules.core.log").configure({ argv = argv, getenv = opts.getenv })
    end)
  end
  local handler = function(message)
    local trace = debug.traceback(tostring(message), 2)
    local report = (opts.report or crash.report)(trace)
    local stderr = opts.stderr or io.stderr
    -- Never let a failure to report prevent the exit: a handler that errors would fall back to LÖVE's.
    pcall(function()
      stderr:write(report .. "\n")
      stderr:flush()
    end)
    local path = crash.error_file(argv, opts.getenv)
    -- The log (`log.lua`) gets the same facts as structured lines. It is loaded lazily: this file requires
    -- nothing at load time, and a log that cannot load must not stop the exit.
    pcall(function()
      local logger = require("modules.core.log")
      logger.event("error", "crash", { error = tostring(message), traceback = trace }, false)
      logger.event("info", "exit", { code = crash.EXIT, reason = "crash" })
    end)
    if path then
      crash.write_file(path, message, trace, crash.EXIT)
    end
    -- Kept for the next start. A failure to file is one more line on stderr, never a different exit.
    pcall(function()
      if not crash.reports_enabled(opts.reports, opts.getenv) then return end
      local reports = {}
      for key, value in pairs(type(opts.reports) == "table" and opts.reports or {}) do reports[key] = value end
      reports.argv = reports.argv or argv
      local id, reason = crash.file_report(message, trace, reports)
      if not id then
        stderr:write("(the crash report was not kept: " .. tostring(reason) .. ")\n")
        stderr:flush()
      end
    end)
    ;(opts.exit or os.exit)(crash.EXIT)
  end
  if love then love.errorhandler = handler end
  return handler
end

return crash
