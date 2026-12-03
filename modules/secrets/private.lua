-- Private: directories only this user can enter and files only this user can read.
--
--   Private.ensure_dir(dir)          -- created 0700; an existing one is set to 0700
--   Private.write(path, text)        -- the file is 0600, replaced atomically, read back
--
-- `write` sends the text to `cat` on standard input under `umask 077`, into a new file
-- beside the target, then `chmod 600` and `mv` it over the target. So the text is never on
-- a command line, a file that already existed with wider permissions is replaced rather
-- than kept, and a crash mid-write leaves the old file whole. The result is read back and
-- compared, because a shell pipe does not report whether the command succeeded.
--
-- On Windows there is no mode to set: the file is written with `io.open` in a directory the
-- account owns (the save directory), and that is all.
--
-- Boundaries: an adapter. It starts `mkdir`, `chmod`, `cat` and `mv`; nothing here logs.
local Private = {}

local function windows() return package.config:sub(1, 1) == "\\" end

--- `text` quoted for a POSIX shell.
function Private.shell_quote(text)
  return "'" .. tostring(text):gsub("'", "'\\''") .. "'"
end

local function run(command)
  local result = os.execute(command)
  return result == 0 or result == true
end

local function read(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

--- The directory part of a path ("a/b/c.json" -> "a/b"), or nil.
function Private.dirname(path)
  return tostring(path):match("^(.*)[/\\][^/\\]*$")
end

--- Create `dir` (and its parents) and make it 0700. Returns true, or false and why.
function Private.ensure_dir(dir)
  if type(dir) ~= "string" or dir == "" then return false, "no directory given" end
  if windows() then
    os.execute('mkdir "' .. dir:gsub("/", "\\") .. '" >nul 2>nul')
    return true
  end
  local q = Private.shell_quote(dir)
  if not run("mkdir -p -m 700 " .. q .. " 2>/dev/null && chmod 700 " .. q .. " 2>/dev/null") then
    return false, "cannot create the private directory " .. dir
  end
  return true
end

local counter = 0

--- Write `text` to `path`, readable only by this user. A missing parent directory is created
--- 0700 (an existing one is left as it is). Returns true, or false and why.
function Private.write(path, text)
  assert(type(path) == "string" and path ~= "", "Private.write needs a path")
  assert(type(text) == "string", "Private.write writes a string")
  if windows() or not io.popen then
    local file = io.open(path, "wb")
    if not file then return false, "cannot write " .. path end
    file:write(text)
    file:close()
    return true
  end
  local parent = Private.dirname(path)
  if parent and parent ~= "" then
    -- -m applies only to a directory mkdir creates; an existing one keeps its mode.
    run("mkdir -p -m 700 " .. Private.shell_quote(parent) .. " 2>/dev/null")
  end
  counter = counter + 1
  local temp = string.format("%s.tmp-%d-%d", path, os.time(), counter)
  local qt, qp = Private.shell_quote(temp), Private.shell_quote(path)
  local pipe = io.popen("umask 077 && cat > " .. qt .. " && chmod 600 " .. qt .. " && mv -f " .. qt .. " " .. qp .. " 2>/dev/null", "w")
  if not pipe then return false, "cannot start a shell to write " .. path end
  pipe:write(text)
  pipe:close()
  if read(path) ~= text then
    os.remove(temp)
    return false, "could not write " .. path
  end
  return true
end

return Private
