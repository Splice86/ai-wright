-- Store: the one place a program's passwords, tokens and keys are kept and looked up by name.
--
--   local Store = require("modules.secrets.store")
--   local store = assert(Store.new({ dir = Persist.save_path("secrets") }))
--   store:set("camera/front-door", typed_password)   -- true, "keychain" (or "file")
--   store:get("camera/front-door")                    -- the value, or nil and why
--   store:has("camera/front-door"); store:delete("camera/front-door")
--   store:list()                                      -- { "camera/front-door", ... }: names, never values
--   store:redact(text)                                -- every value this store has seen, removed
--
-- opts.backend picks where values live:
--   nil         the system keychain when this machine has one, else the file
--   "keychain"  the keychain; Store.new returns nil and why when there is none
--   "file"      `dir`/secrets.json, 0600 in a 0700 directory. Not encrypted: `store.warning`
--   "memory"    this process only
--   a table     any backend of the shape in `modules.secrets.backends` (a fake for a test)
-- opts.dir is the store's own directory, in the save directory and never in the project; it
-- is created 0700. It is required for the file, and with a keychain it holds the list of
-- names (`secrets-index.json`, names only), because a keychain cannot be listed without
-- printing its values. opts.service (default "ai-wright") names the keychain entries;
-- opts.popen and opts.os are passed to the keychain.
--
-- `get`, `has` and `delete` also take a reference ("secret:camera/front-door" or
-- { secret = "camera/front-door" }); see `modules.secrets.ref`.
--
-- Every call is synchronous and the keychain ones start a process: call them when the program
-- connects or a setting is saved, not every frame. A Store can be built on a worker thread
-- from the same options.
--
-- Boundaries: an adapter (through its backend). Nothing here logs, and no error it returns
-- contains a value.
local Backends = require("modules.secrets.backends")
local Private = require("modules.secrets.private")
local Ref = require("modules.secrets.ref")
local Value = require("modules.secrets.value")

local Store = {}
Store.__index = Store

--- A store. Returns it, or nil and why (no keychain when "keychain" was asked for; a
--- directory that cannot be made private).
function Store.new(opts)
  opts = opts or {}
  local dir = opts.dir
  local backend = opts.backend
  if dir then
    local ok, why = Private.ensure_dir(dir)
    if not ok then return nil, why end
  end
  if backend == nil or backend == "keychain" then
    local keychain = Backends.keychain({ service = opts.service, popen = opts.popen, os = opts.os, dir = dir })
    if keychain then
      backend = keychain
    elseif backend == "keychain" then
      return nil, "this machine has no system keychain (secret-tool on Linux, security on macOS)"
    else
      backend = "file"
    end
  end
  if backend == "file" then
    assert(dir, "Store.new: the file backend needs dir= (a directory in the save directory)")
    backend = Backends.file({ path = dir .. "/secrets.json" })
  elseif backend == "memory" then
    backend = Backends.memory()
  end
  assert(type(backend) == "table" and type(backend.get) == "function" and type(backend.set) == "function"
    and type(backend.delete) == "function", "Store.new: backend is nil, \"keychain\", \"file\", \"memory\" or a backend table")
  local self = setmetatable({
    backend = backend, where = backend.name, warning = backend.warning, dir = dir,
    service = opts.service or "ai-wright", seen = {}, index = nil,
  }, Store)
  return self
end

local function name_of(ref)
  local name = Ref.name(ref) or ref
  if not Ref.valid_name(name) then return nil, "not a secret name or reference" end
  return name
end

local function remember(self, secret)
  if type(secret) == "string" and #secret >= 4 then self.seen[secret] = true end
end

-- The list of names for a backend that cannot list itself.
local function index_path(self) return self.dir and (self.dir .. "/secrets-index.json") or nil end

local function load_index(self)
  if self.index then return self.index end
  self.index = {}
  local path = index_path(self)
  local file = path and io.open(path, "rb")
  if file then
    local text = file:read("*a")
    file:close()
    local ok, data = pcall(require("modules.core.json").decode, text)
    if ok and type(data) == "table" then
      for _, name in ipairs(data) do
        if Ref.valid_name(name) then self.index[name] = true end
      end
    end
  end
  return self.index
end

local function save_index(self)
  local path = index_path(self)
  if not path then return end
  local json = require("modules.core.json")
  local names = {}
  for name in pairs(self.index) do names[#names + 1] = name end
  table.sort(names)
  Private.write(path, json.encode(json.array(names)))
end

local function index(self, name, present)
  if self.backend.names then return end
  local names = load_index(self)
  if (names[name] or false) == present then return end
  names[name] = present or nil
  save_index(self)
end

--- The value stored under a name or reference, or nil and why.
function Store:get(ref)
  local name, bad = name_of(ref)
  if not name then return nil, bad end
  local ok, secret, why = pcall(self.backend.get, name)
  if not ok then return nil, "the " .. tostring(self.where) .. " backend failed" end
  if type(secret) ~= "string" or secret == "" then
    return nil, why and self:redact(tostring(why)) or ("no secret is stored as " .. name)
  end
  remember(self, secret)
  return secret
end

--- The value as a `modules.secrets.value` (prints as "<secret>"), or nil and why.
function Store:secret(ref)
  local secret, why = self:get(ref)
  if not secret then return nil, why end
  return Value.new(secret)
end

--- True when a value is stored under the name or reference.
function Store:has(ref) return self:get(ref) ~= nil end

--- Store a value (a string or a Value) under a name. It is read back to check that the
--- backend kept it. Returns true and where ("keychain", "file", ...), or false and why.
function Store:set(name, secret)
  if not Ref.valid_name(name) then return false, "not a secret name" end
  secret = Value.reveal(secret)
  if type(secret) ~= "string" or secret == "" then return false, "the secret is empty" end
  if secret:find("[\r\n]") then return false, "a secret is one line" end
  remember(self, secret)
  local ok, stored, why = pcall(self.backend.set, name, secret)
  if not ok then return false, "the " .. tostring(self.where) .. " backend failed" end
  if not stored then return false, self:redact(tostring(why or "the secret was not stored")) end
  local read_ok, back = pcall(self.backend.get, name)
  if not read_ok or back ~= secret then return false, "the " .. tostring(self.where) .. " backend did not keep the secret" end
  index(self, name, true)
  return true, self.where
end

--- Remove a stored value. Returns true (also when there was none), or false and why.
function Store:delete(ref)
  local name, bad = name_of(ref)
  if not name then return false, bad end
  local ok, done, why = pcall(self.backend.delete, name)
  if not ok then return false, "the " .. tostring(self.where) .. " backend failed" end
  if done == false then return false, self:redact(tostring(why or "the secret was not removed")) end
  index(self, name, false)
  return true
end

--- Every stored name, sorted. Never a value.
function Store:list()
  if self.backend.names then
    local ok, names = pcall(self.backend.names)
    return ok and type(names) == "table" and names or {}
  end
  local out = {}
  for name in pairs(load_index(self)) do out[#out + 1] = name end
  table.sort(out)
  return out
end

--- `text` with every value this store has handed out or been given replaced by [redacted].
function Store:redact(text)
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

return Store
