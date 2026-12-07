-- Credentials: where an API key lives, and every place it must never appear.
--
-- A key is a secret that costs money when it leaks. So it is never kept in the project,
-- in a provider config, in a save, in a log or on a command line. What everything else
-- holds is a *reference*; this module is the only one that turns a reference into the key.
--
--   local Credentials = require("modules.llm.credentials")
--   local credentials = Credentials.new({ backends = Credentials.default_backends({ file = path }) })
--
--   credentials:get("env:OPENAI_API_KEY")          -- read from the environment; never stored
--   local ok, where = credentials:set("key:openai", typed_key)    -- "keychain", or "file"
--   credentials:describe("key:openai")             -- { ref, present, where, warning } and no key
--   credentials:redact(text)                       -- any key this process has seen, removed
--
-- A reference is "env:NAME" (an environment variable, the best choice on a developer's
-- machine and the only one for CI) or "key:<id>" (stored by a backend). Backends, in the
-- order tried:
--   env       reads the environment. Stores nothing.
--   keychain  the operating system's secret store (`modules.secrets.backends.keychain`):
--             `secret-tool` on Linux, `security` on macOS, DPAPI on Windows. The key is
--             handed to the tool on standard input, not as an argument.
--   file      a file in the save directory that only this user can read
--             (`modules.secrets.backends.file`, written 0600 and atomically). It is the
--             fallback when there is no keychain, it is *not* encrypted, and `describe`
--             carries a warning for the GUI to show.
--   store     a program's shared `modules.secrets` store: "key:<id>" is its "llm/<id>".
--   memory    for tests, and for a key typed in for this session only.
--
-- The keychain and the file are `modules/secrets`'s; this module adds the "env:"/"key:"
-- references, the order and `describe`. `modules/llm` needs `modules/secrets`: a program that
-- copies `modules/llm` copies `modules/secrets` beside it.
--
-- Boundaries: an adapter. Starting the OS tools goes through an injected `popen`, so the
-- command lines are testable without running them. Nothing here logs.
local found, Backends = pcall(require, "modules.secrets.backends")
if not found then
  if tostring(Backends):find("module 'modules.secrets.backends' not found", 1, true) then
    error("modules.llm needs modules.secrets: copy modules/secrets from the ai-wright toolkit beside modules/llm", 0)
  end
  error(Backends, 0)
end

local Credentials = {}
Credentials.__index = Credentials

Credentials.FILE_WARNING = Backends.FILE_WARNING

local function valid_ref(ref)
  return type(ref) == "string" and ref:match("^%a+:[%w_%-%.]+$") ~= nil
end

local function split(ref)
  return ref:match("^(%a+):(.+)$")
end

-- -- backends ---------------------------------------------------------------

local function handles_key(ref) return (split(ref)) == "key" end

-- A `modules.secrets` backend that answers for "key:" references.
local function for_keys(backend)
  if not backend then return nil end
  backend.handles = handles_key
  return backend
end

--- Keys held in this process only.
function Credentials.memory(initial) return for_keys(Backends.memory(initial)) end

--- Environment variables: "env:NAME". Read-only.
function Credentials.env(getenv)
  getenv = getenv or os.getenv
  return {
    name = "env",
    handles = function(ref) return (split(ref)) == "env" end,
    get = function(ref)
      local _, name = split(ref)
      local value = getenv(name)
      if value == "" then value = nil end
      return value
    end,
    set = function() return false, "an environment variable is set outside the program, not from it" end,
    delete = function() return false, "an environment variable is unset outside the program" end,
  }
end

--- Which system keychain this platform has: "secret-tool" | "security" | "dpapi" | nil.
Credentials.keychain_kind = Backends.keychain_kind

--- The operating system's secret store (`modules.secrets.backends.keychain`). opts.kind
--- (default: detected), opts.service (default "ai-wright"), opts.popen, opts.os, opts.dir
--- (Windows only). Returns the backend, or nil when this machine has no keychain tool.
function Credentials.keychain(opts) return for_keys(Backends.keychain(opts)) end

--- A file only this user can read (`modules.secrets.backends.file`). opts.path (required),
--- opts.read(path), opts.write(path, text): injected for tests.
function Credentials.file(opts)
  assert(opts and opts.path, "Credentials.file needs a path outside the project")
  return for_keys(Backends.file(opts))
end

--- A program's shared `modules.secrets` store: "key:<id>" is kept there as "<prefix><id>"
--- (prefix default "llm/"), so one store holds the program's API keys beside its other secrets.
function Credentials.store(store, prefix)
  prefix = prefix or "llm/"
  local function name(ref) return prefix .. select(2, split(ref)) end
  return {
    name = store.where or "store", warning = store.warning,
    handles = handles_key,
    get = function(ref) return (store:get(name(ref))) end,
    set = function(ref, secret) return store:set(name(ref), secret) end,
    delete = function(ref) return store:delete(name(ref)) end,
  }
end

--- The backends a program should use: the environment, the system keychain when there is one,
--- and otherwise the file. opts.file is the fallback file's path (inside the save
--- directory); opts.getenv, opts.popen and opts.os are passed through.
function Credentials.default_backends(opts)
  opts = opts or {}
  local backends = { Credentials.env(opts.getenv) }
  local keychain = Credentials.keychain(opts)
  if keychain then
    backends[#backends + 1] = keychain
  elseif opts.file then
    backends[#backends + 1] = Credentials.file({ path = opts.file })
  else
    backends[#backends + 1] = Credentials.memory()
  end
  return backends
end

-- -- the store ----------------------------------------------------------------

--- opts.backends: a list, tried in order (default: environment, then memory).
function Credentials.new(opts)
  opts = opts or {}
  return setmetatable({
    backends = opts.backends or { Credentials.env(opts.getenv), Credentials.memory() },
    seen = {},
  }, Credentials)
end

local function remember(self, secret)
  if type(secret) == "string" and #secret >= 6 then self.seen[secret] = true end
end

--- The key for a reference, or nil and why. This is the only way a key leaves the store.
function Credentials:get(ref)
  if not valid_ref(ref) then return nil, "not a credential reference" end
  for _, backend in ipairs(self.backends) do
    if backend.handles(ref) then
      local ok, secret = pcall(backend.get, ref)
      if ok and secret ~= nil then
        remember(self, secret)
        return secret, backend.name
      end
    end
  end
  return nil, "no key is stored for " .. ref
end

--- Store a key. Returns true and the backend's name, or false and why.
function Credentials:set(ref, secret)
  if not valid_ref(ref) then return false, "not a credential reference" end
  if type(secret) ~= "string" or secret == "" then return false, "the key is empty" end
  if secret:find("[\r\n]") then return false, "a key is one line" end
  remember(self, secret)
  local reason = "no backend can store " .. ref
  for _, backend in ipairs(self.backends) do
    if backend.handles(ref) then
      local ok, stored, why = pcall(backend.set, ref, secret)
      -- A pipe to a keychain tool does not report its exit status: read the key back.
      local kept = ok and stored and select(2, pcall(backend.get, ref)) == secret
      if kept then return true, backend.name end
      reason = ok and stored and ("the " .. tostring(backend.name) .. " backend did not keep the key")
        or self:redact(tostring(ok and why or stored))
    end
  end
  return false, reason
end

--- Remove a stored secret from every backend that holds it. Returns false and a reason for a bad reference.
function Credentials:delete(ref)
  if not valid_ref(ref) then return false, "not a credential reference" end
  for _, backend in ipairs(self.backends) do
    if backend.handles(ref) then pcall(backend.delete, ref) end
  end
  return true
end

--- What a GUI may show: { ref, present, where, warning }. Never the key.
function Credentials:describe(ref)
  local out = { ref = ref, present = false }
  if not valid_ref(ref) then return out end
  for _, backend in ipairs(self.backends) do
    if backend.handles(ref) then
      local ok, secret = pcall(backend.get, ref)
      if ok and secret ~= nil then
        remember(self, secret)
        out.present, out.where, out.warning = true, backend.name, backend.warning
        return out
      end
    end
  end
  return out
end

--- Where a new "key:" reference would be stored, and the warning that goes with it.
function Credentials:storage()
  for _, backend in ipairs(self.backends) do
    if backend.handles("key:probe") then return backend.name, backend.warning end
  end
  return nil
end

--- `text` with every key this store has handed out or been given replaced by [redacted].
--- Run every error message, log line and report that could carry a request through it.
function Credentials:redact(text)
  if type(text) ~= "string" then return text end
  for secret in pairs(self.seen) do
    local from = 1
    while true do
      local start, stop = text:find(secret, from, true)
      if not start then break end
      text = text:sub(1, start - 1) .. "[redacted]" .. text:sub(stop + 1)
      from = start + #"[redacted]"
    end
  end
  return text
end

--- A reference for a provider's own key: "key:<provider id>".
function Credentials.ref_for(provider_id) return "key:" .. tostring(provider_id) end

return Credentials
