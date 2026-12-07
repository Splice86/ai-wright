-- Process: start ffmpeg with its stdout on a pipe, know its process id, and stop it. This is
-- the only file in modules/video that starts or signals a process.
--
--   local proc = Process.spawn(argv)        -- or nil, why
--   proc.pid                                -- ffmpeg's own pid
--   local bytes = proc:read(921600)         -- blocks until a whole frame (or less at the end);
--                                           -- it holds no stdio lock while it waits
--   proc:log()                              -- what ffmpeg has written to stderr so far (bounded)
--   local text = proc:close()               -- stop it, reap it, return the stderr tail
--   Process.kill(pid)                       -- from any thread: unblocks a read in progress
--
-- POSIX only (Linux, macOS, BSD): it needs `sh`, `kill` and `mktemp`. stderr goes to a new
-- file in a fresh directory only this user can enter (`mktemp -d`: an unguessable name, made
-- exclusively, mode 0700), because ffmpeg's messages can contain the URL it was given, with
-- its password: no other user can read it, pre-create it or link it elsewhere. It is kept to
-- `LOG_LIMIT` bytes and deleted, with its directory, when the process ends.
--
-- Reads go to the pipe's file descriptor (read(2) through LuaJIT's FFI), not through stdio.
-- LuaJIT's `io.popen` calls `fflush(NULL)`, which waits for the lock of every open FILE, and a
-- FILE read blocked on a camera that has not sent a picture yet holds its lock until it does.
-- So through stdio one connecting camera would hold up every other stream's start (an unreachable
-- one would stay "connecting" until the camera's first frame); and while that `fflush(NULL)` waits it
-- holds glibc's list of open files, so any `io.open` in the process (the main thread's too)
-- would wait with it.
-- Without the FFI it falls back to the FILE read.
--
-- Boundaries: an adapter. It runs whatever argv it is given; `ffmpeg.lua` decides what that is.
local Ffmpeg = require("modules.video.ffmpeg")

local Process = {}

Process.LOG_LIMIT = 64 * 1024        -- stderr file size at which it is trimmed
Process.LOG_KEEP = 4 * 1024          -- bytes of stderr kept for the error reason

-- read(2) on the pipe's descriptor, or nil where there is no FFI.
local raw = nil
do
  local ok, ffi = pcall(require, "ffi")
  if ok and jit and ffi.os ~= "Windows" then
    pcall(ffi.cdef, [[
      int fileno(void *stream);
      long read(int fd, void *buf, unsigned long count);
    ]])
    local EINTR = 4
    local probe = pcall(function() return ffi.C.read, ffi.C.fileno end)
    if probe then
      raw = {}
      --- The descriptor under a Lua file object (the FFI converts one to its FILE *).
      function raw.fd(file)
        local fp = ffi.cast("void*", file)
        if fp == nil then return nil end
        local fd = ffi.C.fileno(fp)
        return fd >= 0 and fd or nil
      end
      function raw.buffer(n) return ffi.new("uint8_t[?]", n) end
      --- Up to n bytes: fewer only at the end of the stream; nil at the end with nothing read.
      function raw.read(fd, buf, n)
        local got = 0
        while got < n do
          local r = tonumber(ffi.C.read(fd, buf + got, n - got))
          if r > 0 then
            got = got + r
          elseif r == 0 or ffi.errno() ~= EINTR then
            break
          end
        end
        if got == 0 then return nil end
        return ffi.string(buf, got)
      end
      --- One line, without the newline, a byte at a time (nothing is read past it).
      function raw.line(fd, buf)
        local out = {}
        while true do
          local r = tonumber(ffi.C.read(fd, buf, 1))
          if r == 1 then
            if buf[0] == 10 then break end
            out[#out + 1] = string.char(buf[0])
          elseif r == 0 or ffi.errno() ~= EINTR then
            if #out == 0 then return nil end
            break
          end
        end
        return table.concat(out)
      end
    end
  end
end

-- A fresh private directory for one process's stderr, or nil.
local function private_dir()
  local pipe = io.popen('mktemp -d "${TMPDIR:-/tmp}/ai-wright-video.XXXXXXXXXX" 2>/dev/null', "r")
  local dir = pipe and pipe:read("*l")
  if pipe then pipe:close() end
  if not dir or dir == "" then return nil end
  return dir
end

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then return "" end
  local text = file:read("*a") or ""
  file:close()
  return text
end

--- Is `pid` an ffmpeg that is still running? On a system without /proc it cannot tell and
--- answers true for any pid.
function Process.alive(pid, name)
  pid = tonumber(pid)
  if not pid or pid <= 1 then return false end
  local comm = io.open("/proc/" .. pid .. "/comm", "rb")
  if not comm then
    local proc_dir = io.open("/proc/self/comm", "rb")
    if proc_dir then proc_dir:close(); return false end    -- /proc exists, so the pid does not
    return true
  end
  local text = (comm:read("*a") or ""):gsub("%s+$", "")
  comm:close()
  if name and text ~= name then return false end
  local stat = io.open("/proc/" .. pid .. "/stat", "rb")
  if stat then
    local line = stat:read("*a") or ""
    stat:close()
    if line:match("^%d+ %b() Z") then return false end      -- a zombie: dead, not yet reaped
  end
  return true
end

--- Stop the process (SIGKILL). Only signals it while it is still the ffmpeg we started, so
--- a reused pid is left alone. Safe to call twice. Costs one short fork.
--- KILL, not TERM: ffmpeg blocked writing to a full pipe that nobody reads would finish the
--- write after a TERM and never exit, and its output is being thrown away anyway.
function Process.kill(pid, name)
  pid = tonumber(pid)
  if not pid or not Process.alive(pid, name or "ffmpeg") then return false end
  os.execute("kill -KILL " .. math.floor(pid) .. " 2>/dev/null")
  return true
end

--- Start `argv` (a list, program first). Returns the process, or nil and why.
--- opts.name: the program's short name, as /proc reports it (default: basename of argv[1]).
function Process.spawn(argv, opts)
  opts = opts or {}
  if not io.popen then return nil, "this Lua cannot start processes (no io.popen)" end
  local log_dir = private_dir()
  if not log_dir then return nil, "could not create a private temporary directory (mktemp -d)" end
  local log_path = log_dir .. "/stderr.log"
  local pipe = io.popen(Ffmpeg.command(argv, log_path), "r")
  if not pipe then os.remove(log_dir); return nil, "could not start a shell" end
  -- Every read of this pipe goes through one path: a FILE read would buffer bytes past the line.
  local fd = raw and raw.fd(pipe)
  local buf = fd and raw.buffer(64)
  local pid = tonumber(fd and raw.line(fd, buf) or (not fd and pipe:read("*l")) or nil)
  if not pid then
    pipe:close()
    local text = read_file(log_path)
    os.remove(log_path)
    os.remove(log_dir)
    return nil, Ffmpeg.redact(text ~= "" and text or "the shell did not start")
  end
  local name = opts.name or tostring(argv[1]):match("([^/]+)$")
  local self = { pid = pid, name = name, log_path = log_path, log_dir = log_dir, kept = "", closed = false }

  function self:read(n)
    if self.closed then return nil end
    if not fd then return pipe:read(n) end
    if self.size ~= n then buf, self.size = raw.buffer(n), n end
    return raw.read(fd, buf, n)
  end

  --- stderr so far: the tail kept in memory plus what is in the file. If the file has grown
  --- past LOG_LIMIT it is trimmed (ffmpeg appends, so it simply carries on writing at the new end).
  function self:log()
    local text = read_file(self.log_path)
    if #text >= Process.LOG_LIMIT then
      local head = text:match("^(.-Output #0[^\n]*\n)") or ""   -- keep the stream description
      if #head > Process.LOG_KEEP then head = "" end
      self.kept = head .. text:sub(-Process.LOG_KEEP)
      local file = io.open(self.log_path, "wb")
      if file then file:close() end
      return self.kept
    end
    return self.kept .. text
  end

  function self:close()
    if self.closed then return self.final end
    self.closed = true
    Process.kill(self.pid, self.name)
    pipe:close()                                    -- reaps it; it is already ending
    local text = self:log()
    os.remove(self.log_path)
    os.remove(self.log_dir)
    if #text > Process.LOG_KEEP * 2 then text = text:sub(-Process.LOG_KEEP * 2) end
    self.final = text
    return text
  end

  return self
end

return Process
