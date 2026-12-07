-- Backends: where a secret is actually kept. A `Store` uses one; `modules.llm.credentials`
-- composes several.
--
--   Backends.keychain{ kind=, service=, popen=, os=, dir= }   the OS secret store, or nil
--   Backends.file{ path=, read=, write= }                     a private JSON file
--   Backends.memory(initial)                                  this process only (tests)
--   Backends.keychain_kind{ os=, popen= }                     "secret-tool" | "security" | "dpapi" | nil
--
-- A backend is a table { name, get(name) -> value | nil, why, set(name, value) -> true |
-- false, why, delete(name) -> true | false, why } with optional `warning` (a sentence a
-- settings screen shows) and `names()` (every stored name, for backends that can list).
-- A fake for a test is any table of that shape.
--
-- keychain: `secret-tool` (libsecret) on Linux, the login keychain through `security` on
-- macOS, DPAPI through PowerShell on Windows. Entries are filed under `service` (default
-- "ai-wright") with the name as the account. The secret is written to the tool's standard
-- input, never put in a command line: `commands(name)` returns the exact lines, so a test
-- can check them without running anything.
--
-- file: a JSON object { name: value } written with `modules.secrets.private` (0600, atomic,
-- read back). It is *not* encrypted, so it carries `FILE_WARNING`. A file that exists but
-- does not parse is never overwritten: reads and writes fail with a reason instead.
--
-- Boundaries: an adapter. The OS tools start through an injected `popen` (default
-- `io.popen`); file reads and writes are injectable too. Nothing here logs.
--
-- The tools' output is read through stdio (`pipe:read`). That is safe only because a keychain
-- command answers at once: a FILE read that blocks holds that FILE's lock, and LuaJIT's
-- `io.popen` waits for every FILE's lock (`fflush(NULL)`), so a long one would stall every
-- other thread's `io.popen` and `io.open`. A long-blocking pipe read goes through read(2) on
-- the descriptor instead, as `modules.web.transport`'s `Transport.lines` does.
local Backends = {}

Backends.FILE_WARNING = "stored in a plain file that only this user account can read; there is no system keychain here"

local function shell_quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

--- A backend holding secrets in this process only; `initial` is { name = value }.
function Backends.memory(initial)
  local store = {}
  for name, secret in pairs(initial or {}) do store[name] = secret end
  return {
    name = "memory",
    get = function(name) return store[name] end,
    set = function(name, secret) store[name] = secret return true end,
    delete = function(name) store[name] = nil return true end,
    names = function()
      local out = {}
      for name in pairs(store) do out[#out + 1] = name end
      table.sort(out)
      return out
    end,
  }
end

--- Which system keychain this platform has: "secret-tool" | "security" | "dpapi" | nil.
--- opts.os (default `jit.os`), opts.popen (default `io.popen`).
function Backends.keychain_kind(opts)
  opts = opts or {}
  local os_name = (opts.os or (jit and jit.os) or ""):lower()
  local popen = opts.popen or io.popen
  if not popen then return nil end
  local function works(command)
    local pipe = popen(command)
    if not pipe then return false end
    local text = pipe:read("*a") or ""
    pipe:close()
    return text:match("%S") ~= nil
  end
  if os_name == "osx" or os_name == "macos" then
    return works("command -v security 2>/dev/null") and "security" or nil
  elseif os_name == "windows" then
    return works("where powershell 2>NUL") and "dpapi" or nil
  end
  return works("command -v secret-tool 2>/dev/null") and "secret-tool" or nil
end

-- `security -i` reads its commands from standard input; a quoted word there takes \ escapes.
local function security_word(text)
  return '"' .. tostring(text):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

--- The operating system's secret store. opts.kind (default: detected), opts.service (default
--- "ai-wright"), opts.popen, opts.os, opts.dir (Windows only: where DPAPI blobs are written).
--- Returns the backend, or nil when this machine has no keychain tool.
function Backends.keychain(opts)
  opts = opts or {}
  local popen = opts.popen or io.popen
  local kind = opts.kind or Backends.keychain_kind(opts)
  if not kind or not popen then return nil end
  local service = opts.service or "ai-wright"

  -- Each entry: the command that reads the secret, the command that takes it on standard
  -- input, what to write there, and the command that deletes it. No command contains a secret.
  local function commands(name)
    if kind == "secret-tool" then
      local where = "service " .. shell_quote(service) .. " account " .. shell_quote(name)
      return {
        read = "secret-tool lookup " .. where .. " 2>/dev/null",
        write = "secret-tool store --label=" .. shell_quote(service .. " " .. name) .. " " .. where .. " 2>/dev/null",
        input = function(secret) return secret end,
        delete = "secret-tool clear " .. where .. " 2>/dev/null",
      }
    elseif kind == "security" then
      return {
        read = "security find-generic-password -s " .. shell_quote(service) .. " -a " .. shell_quote(name) .. " -w 2>/dev/null",
        write = "security -i >/dev/null 2>&1",
        input = function(secret)
          return "add-generic-password -U -s " .. security_word(service) .. " -a " .. security_word(name)
            .. " -w " .. security_word(secret) .. "\n"
        end,
        delete = "security delete-generic-password -s " .. shell_quote(service) .. " -a " .. shell_quote(name) .. " >/dev/null 2>&1",
      }
    elseif kind == "dpapi" then
      local path = (opts.dir or (os.getenv("APPDATA") or ".")) .. "\\"
        .. tostring(service):gsub("[^%w_%-%.]", "_") .. "-" .. name:gsub("[^%w_%-%.]", "_") .. ".dpapi"
      return {
        read = 'powershell -NoProfile -Command "$s = Get-Content -Path \'' .. path .. '\' -ErrorAction Stop | ConvertTo-SecureString; '
          .. '[Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" 2>NUL',
        write = 'powershell -NoProfile -Command "$s = [Console]::In.ReadLine(); ConvertTo-SecureString $s -AsPlainText -Force | '
          .. 'ConvertFrom-SecureString | Set-Content -Path \'' .. path .. '\'"',
        input = function(secret) return secret .. "\n" end,
        delete = 'del /Q "' .. path .. '" 2>NUL',
      }
    end
    error("Backends.keychain: unknown kind " .. tostring(kind))
  end

  return {
    name = "keychain", kind = kind, service = service,
    get = function(name)
      local pipe = popen(commands(name).read, "r")
      if not pipe then return nil, "could not start the keychain tool" end
      local secret = (pipe:read("*a") or ""):gsub("[\r\n]+$", "")
      pipe:close()
      if secret == "" then return nil end
      return secret
    end,
    -- A pipe does not report the tool's exit status, so `Store:set` reads the secret back.
    set = function(name, secret)
      local entry = commands(name)
      local pipe = popen(entry.write, "w")
      if not pipe then return false, "could not start the keychain tool" end
      pipe:write(entry.input(secret))
      local closed = pipe:close()
      if closed == false or closed == nil then return false, "the keychain tool refused the secret" end
      return true
    end,
    delete = function(name)
      local pipe = popen(commands(name).delete, "r")
      if pipe then pipe:read("*a") pipe:close() end
      return true
    end,
    commands = commands,                    -- exposed so a test can read the command lines
  }
end

--- A private JSON file. opts.path (required, outside the project), opts.read(path) -> text
--- | nil and opts.write(path, text) -> true | false, why are injectable; the default write is
--- `modules.secrets.private.write`.
function Backends.file(opts)
  opts = opts or {}
  local json = require("modules.core.json")
  local path = assert(opts.path, "Backends.file needs a path outside the project")
  local read = opts.read or function(file_path)
    local file = io.open(file_path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
  end
  local write = opts.write or function(file_path, text)
    return require("modules.secrets.private").write(file_path, text)
  end
  local function load()
    local text = read(path)
    if not text or text == "" then return {} end
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" then return nil, "the secrets file is damaged and is left as it is: " .. path end
    return data
  end
  local function save(data)
    local ok, why = write(path, json.encode(json.object(data)))
    if not ok then return false, why or ("could not write " .. path) end
    return true
  end
  return {
    name = "file", warning = Backends.FILE_WARNING, path = path,
    get = function(name)
      local data, why = load()
      if not data then return nil, why end
      local value = data[name]
      if type(value) ~= "string" then return nil end
      return value
    end,
    set = function(name, secret)
      local data, why = load()
      if not data then return false, why end
      data[name] = secret
      return save(data)
    end,
    delete = function(name)
      local data, why = load()
      if not data then return false, why end
      if data[name] == nil then return true end
      data[name] = nil
      return save(data)
    end,
    names = function()
      local out = {}
      for name, value in pairs(load() or {}) do
        if type(value) == "string" then out[#out + 1] = name end
      end
      table.sort(out)
      return out
    end,
  }
end

return Backends
