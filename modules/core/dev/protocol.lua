-- File IPC for the AI development bridge.
--
-- Two append-only JSONL streams live in a run directory:
--
--   to_program.jsonl    bridge -> program   requests, assistant deltas, status, done
--   to_bridge.jsonl  program -> bridge   responses, prompts, events, status
--
-- Append-only files need no lock, survive a process crash, and are easy for a human
-- to inspect with tail/grep. Readers keep a byte offset and decode only complete lines.
--
-- A file does not grow without end: past `max_bytes` (default 4 MB) the writer moves it to
-- `<file>.1` and the next record starts a new one, and a program that takes over the run directory
-- starts both files afresh the same way (`rotate`). A reader notices (the file is shorter than
-- its offset, or no longer starts with the bytes it started with), reads what was left in `.1`
-- after its offset, and carries on from the top of the new file, so nothing is lost or read twice.
--
-- `status.json` is the program's heartbeat and names its owner (`pid`): one program serves a run
-- directory at a time (`Protocol:owner`, used by `modules.core.dev.bridge`).
-- The transport is intentionally swappable later: a socket can implement the same
-- send/poll pair without changing the dev modules.
--
-- Both ends use this module. The program (`side = "program"`, the default) reads to_program and
-- writes to_bridge; the MCP bridge (`tools/bridge`, `side = "bridge"`) reads to_bridge and
-- writes to_program. One implementation of the wire, so the two cannot drift apart.
local fileio = require("modules.core.fileio")
local json = require("modules.core.json")

local Protocol = {}
Protocol.__index = Protocol

local function clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function exists(path)
  local handle = io.open(path, "rb")
  if handle then handle:close() return true end
  return false
end

--- What a file is known by: its first line (at most HEAD bytes of it). Every record carries its
--- writer's sequence number and clock, so a new file does not start the way the old one did.
local HEAD = 4096

Protocol.MAX_BYTES = 4 * 1024 * 1024

-- The size of an open file, and its first line (with its newline) or as much of it as there is.
local function probe(handle)
  local size = handle:seek("end") or 0
  if size == 0 then return 0, "" end
  handle:seek("set", 0)
  local head = handle:read(math.min(HEAD, size)) or ""
  local newline = head:find("\n", 1, true)
  if newline then head = head:sub(1, newline) end
  return size, head
end

-- The complete lines of `payload` (read at byte `offset` of its file) as records and malformed lines.
local function decode_lines(payload, offset, records, malformed)
  local start = 1
  while true do
    local newline = payload:find("\n", start, true)
    if not newline then break end
    local line = payload:sub(start, newline - 1)
    local line_offset = offset + start - 1
    start = newline + 1
    if line ~= "" then
      local ok, record = pcall(json.decode, line)
      if ok and type(record) == "table" then
        records[#records + 1] = record
      else
        malformed[#malformed + 1] = { offset = line_offset, bytes = #line,
          error = ok and "not a JSON object" or tostring(record) }
      end
    end
  end
  return offset + (start - 1)
end

-- Read from `offset` to the last complete line of the open `handle`. Returns the new offset.
local function read_from(handle, offset, records, malformed)
  handle:seek("set", offset)
  local payload = handle:read("*a") or ""
  return decode_lines(payload, offset, records, malformed)
end

--- Move `path` to `path .. ".1"` (replacing an older one), so the next append starts a new file.
--- A reader of `path` finds the rest of what it had not read in `.1`. Returns true when moved.
function Protocol.rotate(path)
  local handle = io.open(path, "rb")
  if not handle then return false end
  handle:close()
  os.remove(path .. ".1")
  return os.rename(path, path .. ".1") and true or false
end

--- opts.dir: the run directory (relative to the project or absolute)
--- opts.name: a process name included in every record
--- opts.clock: a seconds clock; defaults to love.timer
--- opts.side: "program" (default: read to_program, write to_bridge) or "bridge" (the reverse)
function Protocol.new(opts)
  opts = opts or {}
  local dir = assert(opts.dir, "Protocol.new needs a run directory")
  local side = opts.side or "program"
  assert(side == "program" or side == "bridge", "Protocol.new: side is \"program\" or \"bridge\"")
  fileio.ensure_dir(dir)
  fileio.ensure_dir(dir .. "/artifacts")
  local self = setmetatable({
    dir = dir,
    name = opts.name or "program",
    clock = opts.clock or clock,
    to_program = dir .. "/to_program.jsonl",
    to_bridge = dir .. "/to_bridge.jsonl",
    status_path = dir .. "/status.json",
    side = side,
    offset = 0,
    head = "",
    seq = 0,
    max_bytes = opts.max_bytes or Protocol.MAX_BYTES,
  }, Protocol)
  self.inbox = side == "program" and self.to_program or self.to_bridge
  self.outbox = side == "program" and self.to_bridge or self.to_program
  -- Start at the end of what is already there. The file is append-only and outlives the
  -- process: read from the top, a new program would carry out every request ever made to an
  -- earlier one (a pause from yesterday, a reload of files long since changed). A bridge
  -- likewise ignores answers to requests an earlier bridge made.
  local existing = io.open(self.inbox, "rb")
  if existing then
    self.offset, self.head = probe(existing)
    existing:close()
  end
  return self
end

--- Has the other end written anything since the last poll? One stat, no read.
function Protocol:has_input()
  local handle = io.open(self.inbox, "rb")
  if not handle then return false end
  local size = handle:seek("end") or 0
  handle:close()
  return size ~= self.offset
end

--- Append one record to a JSONL file, stamped with a sequence number, the time and who wrote it. Returns false and why on failure.
function Protocol:append(path, record)
  record.v = record.v or 1
  record.seq = (record.seq or self.seq) + 1
  self.seq = record.seq
  record.ts = record.ts or os.date("!%Y-%m-%dT%H:%M:%SZ")
  record.mono_ms = record.mono_ms or math.floor(self.clock() * 1000)
  record.from = record.from or self.name
  local ok, text = pcall(json.encode, record)
  if not ok then return false, text end
  local handle = io.open(path, "ab")
  if not handle then return false, "cannot open " .. path end
  local wrote = handle:write(text, "\n")
  local size = handle:seek("end") or 0
  handle:close()
  -- The record is whole in the file before it moves: the reader finds it in `.1`.
  if size > self.max_bytes then Protocol.rotate(path) end
  return wrote and true or false
end

--- Send a record to the other end (the program sends to the bridge, the bridge to the program).
function Protocol:send(record)
  return self:append(self.outbox, record)
end

--- Read records the other end sent since the last poll. The second result lists the lines
--- that were not a JSON object, as `{ offset, bytes, error }`: they are skipped, not lost
--- silently, so the caller can log them.
function Protocol:poll()
  local records, malformed = {}, {}
  local handle = io.open(self.inbox, "rb")
  local size, head = 0, ""
  if handle then size, head = probe(handle) end
  -- Moved (to `.1`) or started afresh since the last poll: the rest of the old file first.
  local moved = (handle == nil and self.offset > 0) or size < self.offset
    or (self.head ~= "" and head:sub(1, #self.head) ~= self.head)
  if moved then
    local old = io.open(self.inbox .. ".1", "rb")
    if old then
      local old_size, old_head = probe(old)
      if self.head ~= "" and old_head:sub(1, #self.head) == self.head and old_size > self.offset then
        read_from(old, self.offset, records, malformed)
      end
      old:close()
    end
    self.offset, self.head = 0, ""
  end
  if handle then
    if size > self.offset then self.offset = read_from(handle, self.offset, records, malformed) end
    self.head = head
    handle:close()
  end
  return records, malformed
end

-- -- the owner ---------------------------------------------------------------

-- LuaJIT's FFI, for the two calls Lua has no other way to make: this process's id, and whether
-- another process is alive. nil where there is no FFI.
local process = nil
do
  local has_ffi, ffi = pcall(require, "ffi")
  if has_ffi then
    if ffi.os == "Windows" then
      pcall(ffi.cdef, "unsigned long GetCurrentProcessId(void);")
      local ok, id = pcall(function() return tonumber(ffi.C.GetCurrentProcessId()) end)
      if ok then process = { pid = id } end      -- liveness unknown: the heartbeat's age decides
    else
      pcall(ffi.cdef, "int getpid(void);")
      pcall(ffi.cdef, "int kill(int pid, int sig);")
      local ok, id = pcall(function() return tonumber(ffi.C.getpid()) end)
      if ok then
        process = { pid = id, alive = function(pid)
          if ffi.C.kill(pid, 0) == 0 then return true end
          return ffi.errno() == 1                -- EPERM: it exists, it is someone else's
        end }
      end
    end
  end
end

--- This process's id, or nil where it cannot be had.
function Protocol.pid()
  return process and process.pid or nil
end

--- Is process `pid` alive? true, false, or nil when this platform cannot tell.
function Protocol.alive(pid)
  pid = tonumber(pid)
  if not pid or pid <= 0 or not (process and process.alive) then return nil end
  local ok, alive = pcall(process.alive, pid)
  if ok then return alive end
  return nil
end

--- Seconds a heartbeat may be old and still count as a live owner where a process's life cannot be seen.
Protocol.OWNER_SECONDS = 10

--- The other program that serves this run directory: status.json's contents when it names a process
--- (`pid`) that is not this one and is alive (where that cannot be seen: whose heartbeat is younger
--- than `OWNER_SECONDS`). nil when this process may serve it.
function Protocol:other_owner()
  local status = Protocol.read_json(self.status_path)
  if type(status) ~= "table" or tonumber(status.pid) == nil then return nil end
  local mine = Protocol.pid()
  if mine == nil or tonumber(status.pid) == mine then return nil end
  local alive = Protocol.alive(status.pid)
  if alive == nil then
    local age = self:heartbeat_age()
    alive = age ~= nil and age < Protocol.OWNER_SECONDS
  end
  return alive and status or nil
end

--- Publish a heartbeat a bridge can use to tell a live program from a stale run. It names this
--- process (`pid`), the run directory's owner.
function Protocol:status(fields)
  fields = fields or {}
  fields.name = self.name
  fields.pid = Protocol.pid()
  fields.at = os.date("!%Y-%m-%dT%H:%M:%SZ")
  fields.mono_ms = math.floor(self.clock() * 1000)
  local ok, text = pcall(json.encode, fields)
  if not ok then return false end
  -- A status file is advisory; an atomic write keeps a reader from seeing half a document.
  if not exists(self.status_path) then
    local handle = io.open(self.status_path, "wb")
    if not handle then return false end
    handle:write(text)
    handle:close()
    return true
  end
  return fileio.write_atomic(self.status_path, text)
end

--- Seconds since the program last wrote its heartbeat (status.json's `at`), or nil when there is
--- none to read. Whole seconds: `at` is written to the second. `now` is a UTC epoch (os.time()).
function Protocol:heartbeat_age(now)
  local status = Protocol.read_json(self.status_path)
  local at = type(status) == "table" and status.at
  if type(at) ~= "string" then return nil end
  local y, mo, d, h, mi, s = at:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then return nil end
  -- Both sides read as local time by os.time, so the offset cancels out.
  local stamp = os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h),
    min = tonumber(mi), sec = tonumber(s), isdst = false })
  local utc_now = os.date("!*t", now or os.time())
  utc_now.isdst = false
  return math.max(0, os.time(utc_now) - stamp)
end

--- The path of a file in the run's artifacts folder.
function Protocol:artifact(name)
  return self.dir .. "/artifacts/" .. tostring(name)
end

--- Read a JSON file. Missing or malformed: nil.
function Protocol.read_json(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  local ok, value = pcall(json.decode, text or "")
  if ok then return value end
  return nil
end

return Protocol
