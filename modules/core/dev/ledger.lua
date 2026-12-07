-- A structured ledger for AI context.
--
-- One JSON object per line, with a stable envelope. The file is for the bridge and the
-- agent; the ring is for fast context building inside a frame. Critical records are
-- written immediately; high-volume diagnostics are sampled by the caller.
--
--   local ledger = Ledger.new({ dir = ".ai-wright/run", run = run_id, session = session_id })
--   ledger:context({ frame = 120, tick = 80, scene = "tactical" })
--   ledger:emit("command", "move_squad", { squad = "raven-2", x = 1200, y = 900 })
--   local packet = ledger:recent(80)
--
-- Every record passes through a redactor before it is written or kept: by default a value
-- whose key names a secret (password, secret, token, api_key, authorization, cookie,
-- credential, ...) becomes "<redacted>", and a "Bearer ..." credential inside a string is
-- masked. Pass `redact = function(key, value) -> value` to replace the rule (return nil to
-- keep the value), or `redact = false` to turn it off.
--
-- The file is capped: past `max_bytes` (default 8 MB) ledger.jsonl is renamed to
-- ledger.1.jsonl (and .1 to .2, up to `keep`, default 2) and a fresh file is started.
local Ledger = {}
Ledger.__index = Ledger

local function clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function ensure_dir(path)
  local ok, fileio = pcall(require, "modules.core.fileio")
  if ok then return fileio.ensure_dir(path) end
  return true
end

local function append(path, text)
  local handle = io.open(path, "ab")
  if not handle then return false end
  local ok = handle:write(text, "\n")
  handle:close()
  return ok and true or false
end

local REDACTED = "<redacted>"

local function secret_word(word)
  return word:match("password$") or word:match("passwd$") or word:match("secret$")
    or word:match("token$") or word:match("apikey$") or word:match("credentials?$")
    or word == "authorization" or word == "cookie" or word == "passphrase"
end

--- Is `key` the name of a secret? Words are split on non-alphanumerics, so
--- `access_token` and `apiKey` are secrets and `budget_tokens` is not.
function Ledger.secret_key(key)
  if type(key) ~= "string" then return false end
  local lower = key:lower()
  local joined = lower:gsub("[^%w]", "")
  if joined:find("apikey", 1, true) or joined:find("privatekey", 1, true)
    or joined:find("accesskey", 1, true) then return true end
  for word in lower:gmatch("%w+") do
    if secret_word(word) then return true end
  end
  return false
end

--- The default redactor: masks values under secret keys and bearer credentials in strings.
--- Returns the replacement, or nil to keep the value.
function Ledger.redact_secrets(key, value)
  if value ~= nil and Ledger.secret_key(key) then return REDACTED end
  if type(value) == "string" and value:find("[Bb]earer%s") then
    return (value:gsub("([Bb]earer%s+)[%w%-%._~%+/=]+", "%1" .. REDACTED))
  end
  return nil
end

local function copy(value, depth, seen, redact, key)
  if redact then
    local ok, replaced = pcall(redact, key, value)
    if ok and replaced ~= nil then value = replaced end
  end
  local kind = type(value)
  if kind == "string" then return value:sub(1, 2000) end
  if kind == "number" or kind == "boolean" or kind == "nil" then return value end
  if kind ~= "table" then return tostring(value) end
  if depth > 3 then return "<deep>" end
  seen = seen or {}
  if seen[value] then return "<cycle>" end
  seen[value] = true
  local out = {}
  local count = 0
  for key, item in pairs(value) do
    count = count + 1
    if count > 100 then out.__truncated = true break end
    local k = type(key) == "string" and key or tostring(key)
    out[k] = copy(item, depth + 1, seen, redact, k)
  end
  seen[value] = nil
  return out
end

local function file_size(path)
  local handle = io.open(path, "rb")
  if not handle then return 0 end
  local size = handle:seek("end") or 0
  handle:close()
  return size
end

--- opts.dir, opts.run, opts.session, opts.name, opts.clock, opts.ring
--- opts.redact     function(key, value) -> replacement or nil; false for none (default Ledger.redact_secrets)
--- opts.stamp      () -> a clock table (`modules.core.dev.clocks`), put on every record as `clock`
--- opts.max_bytes  rotate the file past this size (default 8 MB)
--- opts.keep       rotated files to keep: ledger.1.jsonl .. ledger.<keep>.jsonl (default 2)
function Ledger.new(opts)
  opts = opts or {}
  local dir = assert(opts.dir, "Ledger.new needs a directory")
  ensure_dir(dir)
  local redact = opts.redact
  if redact == nil then redact = Ledger.redact_secrets end
  local path = dir .. "/ledger.jsonl"
  return setmetatable({
    dir = dir,
    path = path,
    redact = redact or nil,
    max_bytes = opts.max_bytes or 8 * 1024 * 1024,
    keep = math.max(1, opts.keep or 2),
    size = file_size(path),
    run = opts.run,
    session = opts.session,
    name = opts.name or "program",
    clock = opts.clock or clock,
    started = (opts.clock or clock)(),
    stamp = opts.stamp,
    ring = {},
    ring_size = opts.ring or 4000,
    context_fields = {},
    seq = 0,
  }, Ledger)
end

function Ledger:context(fields)
  for key, value in pairs(fields or {}) do self.context_fields[key] = value end
  return self
end

--- Drop every field `context` set.
function Ledger:clear_context()
  self.context_fields = {}
end

--- The path of rotated file `n` (1 is the newest).
function Ledger:rotated_path(n)
  return self.dir .. "/ledger." .. n .. ".jsonl"
end

--- Move ledger.jsonl to ledger.1.jsonl (shifting older ones, dropping past `keep`).
function Ledger:rotate()
  os.remove(self:rotated_path(self.keep))
  for n = self.keep - 1, 1, -1 do os.rename(self:rotated_path(n), self:rotated_path(n + 1)) end
  os.rename(self.path, self:rotated_path(1))
  self.size = 0
end

--- Write one record. Never throws. Returns the record, or nil.
--- Every field passes through the redactor (see the module comment) before it is kept.
function Ledger:emit(kind, name, data, opts)
  opts = opts or {}
  self.seq = self.seq + 1
  local record = {
    v = 1,
    seq = self.seq,
    ts = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    mono_ms = math.floor(self.clock() * 1000),
    run = self.run,
    session = self.session,
    name = self.name,
    level = opts.level or "info",
    kind = kind,
    event = name,
    corr = opts.corr,
    ok = opts.ok,
    ms = opts.ms,
    data = copy(data or {}, 0, nil, self.redact),
  }
  if self.stamp then
    local stamped, value = pcall(self.stamp)
    if stamped then record.clock = value end
  end
  for key, value in pairs(self.context_fields) do record[key] = copy(value, 1, nil, self.redact, key) end
  for key, value in pairs(opts.fields or {}) do record[key] = copy(value, 1, nil, self.redact, key) end
  local ok, text = pcall(require("modules.core.json").encode, record)
  if not ok then
    record.data = { log_error = tostring(text) }
    local ok2, fallback = pcall(require("modules.core.json").encode, record)
    if ok2 then text = fallback else return nil end
  end
  if self.size > 0 and self.size + #text + 1 > self.max_bytes then self:rotate() end
  if append(self.path, text) then self.size = self.size + #text + 1 end
  self.ring[#self.ring + 1] = record
  if #self.ring > self.ring_size then table.remove(self.ring, 1) end
  return record
end

--- Shorthands for `emit` at a level: `debug(name, data)`, `info(kind, name, data)`, `warn(kind, name, data)`.
function Ledger:debug(name, data) return self:emit("debug", name, data, { level = "debug" }) end
function Ledger:info(kind, name, data) return self:emit(kind, name, data, { level = "info" }) end
function Ledger:warn(kind, name, data) return self:emit(kind, name, data, { level = "warn" }) end

--- Record an error with its message and traceback. Secrets in `data`, the message and the
--- traceback are redacted as in `emit`.
function Ledger:error(name, message, traceback, data)
  local payload = copy(data or {}, 0)
  payload.error = tostring(message)
  if traceback then payload.traceback = tostring(traceback) end
  return self:emit("error", name, payload, { level = "error" })
end

--- A timing span. `span:finish(ok, data)` writes one record with duration.
function Ledger:span(kind, name, data, fields)
  local start = self.clock()
  local record = { kind = kind, name = name, data = data, fields = fields }
  return {
    record = record,
    finish = function(ok, extra)
      local payload = copy(data or {}, 0)
      for key, value in pairs(extra or {}) do payload[key] = value end
      return self:emit(kind, name, payload, { ok = ok, ms = (self.clock() - start) * 1000, fields = fields })
    end,
  }
end

--- Recent records, newest last. `filter` may have kind, level, name, corr, after_seq.
function Ledger:recent(limit, filter)
  filter = filter or {}
  local out = {}
  for index = #self.ring, 1, -1 do
    local record = self.ring[index]
    if (not filter.kind or record.kind == filter.kind)
      and (not filter.level or record.level == filter.level)
      and (not filter.name or record.event == filter.name)
      and (not filter.corr or record.corr == filter.corr)
      and (not filter.after_seq or (record.seq or 0) > filter.after_seq) then
      table.insert(out, 1, record)
      if #out >= (limit or 100) then break end
    end
  end
  return out
end

--- The last `count` lines of the file (for a fresh process or a report). Reads backwards
--- from the end in blocks, so the cost follows `count`, not the size of the file.
function Ledger.tail(path, count)
  count = count or 40
  local handle = io.open(path or "", "rb")
  if not handle then return {} end
  local size = handle:seek("end") or 0
  local block, at, text = 16384, size, ""
  while at > 0 do
    local step = math.min(block, at)
    at = at - step
    handle:seek("set", at)
    text = (handle:read(step) or "") .. text
    local newlines = select(2, text:gsub("\n", "\n"))
    if newlines > count then break end
  end
  handle:close()
  local lines = {}
  for line in text:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
  -- A read that stopped mid-file starts mid-line: that first fragment is not a record.
  if at > 0 then table.remove(lines, 1) end
  local out = {}
  for index = math.max(1, #lines - count + 1), #lines do out[#out + 1] = lines[index] end
  return out
end

return Ledger
