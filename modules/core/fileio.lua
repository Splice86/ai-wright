-- The two file operations every process-to-process channel in this toolkit needs, written once.
--
-- `procwindow` (state, actions, lease) and `a11y` (snapshot, inbound actions) both talk to another
-- process through files, and both need "write a file so a reader never sees half of it" and
-- "read what is queued, then remove it". Both are easy to get subtly wrong, so they live here.
--
-- Platform note: on POSIX `rename(2)` replaces its target atomically. Windows' `rename` refuses to replace an
-- existing file, so there `write_atomic` calls `MoveFileExW(MOVEFILE_REPLACE_EXISTING)` through LuaJIT's FFI,
-- which replaces in one step on the same volume. Only when no FFI is available (not LuaJIT) does it fall back
-- to remove-then-rename, which is NOT atomic; `fileio.atomic` says which you got.

local fileio = {}

--- Replace `to` with `from` in one step, on Windows. nil where the FFI route does not exist.
local replace_file = nil
do
  local has_ffi, ffi = pcall(require, "ffi")
  if has_ffi and ffi.os == "Windows" then
    -- A redefinition error (another module declared these first) still leaves them declared.
    pcall(ffi.cdef, [[
      int MultiByteToWideChar(unsigned int codepage, unsigned long flags, const char *source, int source_length,
                              uint16_t *target, int target_length);
      int MoveFileExW(const uint16_t *existing, const uint16_t *new_name, unsigned long flags);
      unsigned long GetLastError(void);
      void Sleep(unsigned long milliseconds);
    ]])
    -- CP_ACP, not UTF-8: `io.open`, `os.rename` and `os.remove` reach the ANSI file APIs, which read a
    -- path's bytes in the process code page. Converting any other way names a different file.
    local ANSI, REPLACE_EXISTING, WRITE_THROUGH = 0, 0x1, 0x8
    local function wide(path)
      local count = ffi.C.MultiByteToWideChar(ANSI, 0, path, #path, nil, 0)
      if count <= 0 then return nil end
      local buffer = ffi.new("uint16_t[?]", count + 1)
      ffi.C.MultiByteToWideChar(ANSI, 0, path, #path, buffer, count)
      buffer[count] = 0
      return buffer
    end
    local usable = pcall(function() return ffi.C.MoveFileExW end)
    if usable then
      replace_file = function(from, to)
        local wide_from, wide_to = wide(from), wide(to)
        if not wide_from or not wide_to then return false end
        -- Another process (a virus scanner, the search indexer) can hold the target open for a few
        -- milliseconds right after it was written, and the replace then fails with access denied (5) or a
        -- sharing violation (32, 33). Those are transient, so wait briefly and try again; any other
        -- error is real and is reported at once.
        local delay = 1
        for _ = 1, 12 do
          if ffi.C.MoveFileExW(wide_from, wide_to, REPLACE_EXISTING + WRITE_THROUGH) ~= 0 then return true end
          local code = tonumber(ffi.C.GetLastError())
          if code ~= 5 and code ~= 32 and code ~= 33 then return false end
          ffi.C.Sleep(delay)
          delay = math.min(delay * 2, 32)
        end
        return false
      end
    end
  end
end

local windows = package.config:sub(1, 1) == "\\"

--- True when `write_atomic` really is atomic on this platform.
fileio.atomic = not windows or replace_file ~= nil

local function read_all(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local payload = handle:read("*a")
  handle:close()
  return payload
end

fileio.read_all = read_all

--- Can a file be created in this directory? (A real write, not a guess from the path.)
function fileio.writable_dir(path)
  local probe = path .. "/.ai-wright-write-test"
  local handle = io.open(probe, "wb")
  if not handle then return false end
  handle:close()
  os.remove(probe)
  return true
end

--- Make sure a directory exists and can be written, creating it (and parents) if needed. Returns true, or
--- false and why. Lua has no `mkdir`, so this asks the shell, and only for a path made of ordinary characters:
--- a path with a quote, `$`, backtick or newline in it is refused rather than escaped, because the one thing
--- worse than failing to make a directory is making a command out of it.
function fileio.ensure_dir(path)
  if type(path) ~= "string" or path == "" then return false, "no directory given" end
  if fileio.writable_dir(path) then return true end
  if not path:match("^[%w%._/:\\ %-]+$") then
    return false, "will not create a directory with unusual characters in its name: " .. path
  end
  local windows = package.config:sub(1, 1) == "\\"
  if windows then
    os.execute('mkdir "' .. path:gsub("/", "\\") .. '" >nul 2>nul')
  else
    os.execute("mkdir -p '" .. path .. "' >/dev/null 2>&1")
  end
  if fileio.writable_dir(path) then return true end
  return false, "cannot create or write the directory " .. path
end

-- A temporary name no other writer of the same file uses at the same time. Two writers (two worker
-- threads saving one index, two processes) that shared `path .. ".tmp"` wrote into one file, and the
-- loser's rename found it gone or renamed the winner's half-written bytes. Each Lua state has its own
-- counter and its own table addresses; the time separates runs.
local temporary_count = 0
local function temporary_name(path)
  temporary_count = temporary_count + 1
  local address = tostring({}):match("(%x+)$") or "0"
  return string.format("%s.%s-%x-%d.tmp", path, address, os.time(), temporary_count)
end

--- Replace `path` with `payload` so a concurrent reader sees the old file or the new one, never half.
--- Returns true, or false when the file could not be written. The bytes go to a temporary named
--- `<path>.<unique>.tmp` beside it first, so concurrent writers never share one.
function fileio.write_atomic(path, payload)
  local temporary = temporary_name(path)
  local handle = io.open(temporary, "wb")
  if not handle then return false end
  local wrote = handle:write(payload)
  handle:close()
  if not wrote then
    os.remove(temporary)
    return false
  end
  if replace_file then
    -- Windows: one call replaces the target (retried briefly, see `replace_file`). If it still fails,
    -- report that rather than delete the file a reader has open.
    if replace_file(temporary, path) then return true end
    os.remove(temporary)
    return false
  end
  if os.rename(temporary, path) then return true end
  -- POSIX `rename` replaces its target, so a failure there is real (a directory in the way, no
  -- permission): report it and leave the old file alone.
  if windows then
    -- The target exists and Windows will not replace it, and there is no FFI to ask the OS properly.
    -- Not atomic, and `fileio.atomic` is false to say so.
    os.remove(path)
    if os.rename(temporary, path) then return true end
  end
  os.remove(temporary)
  return false
end

--- Take every line queued in `path`, exactly once, and leave nothing behind.
---
--- Reading and then removing would not do: a writer that appended between those two steps would lose its
--- line without anyone knowing. Here `rename` is the claim: after it the writer's next open creates a fresh
--- file at `path`, and what this call reads is already ours alone. A `.claim` file left by a reader that
--- died between claiming and deleting is read first, so a crash costs a delay, not a line.
---
--- A writer must open, append and close per line (`procwindow.append_action` does). One that holds the
--- file open across the claim can still write into the claimed file after it was read.
function fileio.take_lines(path)
  local claimed = path .. ".claim"
  local payload = read_all(claimed) or ""
  os.remove(claimed)
  if os.rename(path, claimed) then
    payload = payload .. (read_all(claimed) or "")
    os.remove(claimed)
  end
  local lines = {}
  for line in payload:gmatch("[^\n]+") do lines[#lines + 1] = line end
  return lines
end

--- Append one line to a queue file. Opens, writes and closes per line, which is what makes `take_lines`'s
--- claim safe: a writer never holds the file across a claim.
function fileio.append_line(path, line)
  local handle = io.open(path, "ab")
  if not handle then return false end
  local wrote = handle:write(line, "\n")
  handle:close()
  return wrote ~= nil
end

--- True when the file exists and is not empty. The idle loop asks this every wake to learn that a queued
--- action is waiting, so it is one failed `open` when nothing is.
function fileio.has_content(path)
  if not path then return false end
  local handle = io.open(path, "rb")
  if not handle then return false end
  local first = handle:read(1)
  handle:close()
  return first ~= nil
end

--- True for a path that means the same thing whatever the working directory is.
--- (`/x`, `C:\x`, `C:/x`, `\\host\x`.) A relative path is the quiet no-op `AUTOMATION.md` warns about.
function fileio.is_absolute(path)
  if type(path) ~= "string" or path == "" then return false end
  return path:sub(1, 1) == "/" or path:sub(1, 2) == "\\\\" or path:match("^%a:[/\\]") ~= nil
end

return fileio
