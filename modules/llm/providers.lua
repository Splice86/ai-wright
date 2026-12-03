-- Providers: where the models are. A registry of endpoints as plain data.
--
-- A provider is an address, a wire dialect and a default model. It is configuration, so it
-- is data: it can be listed in a GUI, saved, and changed by the player without a rebuild.
--
--   local Providers = require("modules.llm.providers")
--   local providers = Providers.new({ store = store })      -- store = { read(), write(data) }
--   providers:load()
--   local config = providers:from_preset("llamacpp", { base_url = "http://192.168.1.20:8080/v1", model = "qwen2.5" })
--   providers:set_default(config.id)
--   providers:save()
--
-- A config is { id, label, dialect, base_url, model, key_ref, headers, timeout,
-- capabilities = { vision, tools, stream } }.
--
-- **A config never holds a key.** It holds `key_ref`, the name the key is filed under in
-- `modules.llm.credentials` ("env:OPENAI_API_KEY", or "key:<id>"). `add` refuses a config
-- with anything that looks like a secret in it, so the saved file can be read, copied and
-- attached to a bug report.
--
-- Boundaries: pure Lua, no love.*, no network. Saving goes through an injected `store`;
-- `modules.llm` supplies one built on `modules.core.persist`.
local Providers = {}
Providers.__index = Providers

--- Known kinds of server. `needs_key` is whether the service normally wants one; a LAN
--- server can be given a key too.
Providers.PRESETS = {
  { id = "llamacpp", label = "llama.cpp server", dialect = "openai", base_url = "http://127.0.0.1:8080/v1",
    needs_key = false, capabilities = { vision = true, tools = true, stream = true } },
  { id = "vllm", label = "vLLM", dialect = "openai", base_url = "http://127.0.0.1:8000/v1",
    needs_key = false, capabilities = { vision = true, tools = true, stream = true } },
  { id = "ollama", label = "Ollama", dialect = "openai", base_url = "http://127.0.0.1:11434/v1",
    needs_key = false, capabilities = { vision = true, tools = true, stream = true } },
  { id = "lmstudio", label = "LM Studio", dialect = "openai", base_url = "http://127.0.0.1:1234/v1",
    needs_key = false, capabilities = { vision = true, tools = true, stream = true } },
  { id = "openai", label = "OpenAI", dialect = "openai", base_url = "https://api.openai.com/v1",
    needs_key = true, capabilities = { vision = true, tools = true, stream = true } },
  { id = "anthropic", label = "Anthropic", dialect = "anthropic", base_url = "https://api.anthropic.com/v1",
    needs_key = true, capabilities = { vision = true, tools = true, stream = true } },
  { id = "openrouter", label = "OpenRouter", dialect = "openai", base_url = "https://openrouter.ai/api/v1",
    needs_key = true, capabilities = { vision = true, tools = true, stream = true } },
  { id = "custom", label = "Custom (OpenAI-compatible)", dialect = "openai", base_url = "http://127.0.0.1:8080/v1",
    needs_key = false, capabilities = { vision = false, tools = true, stream = true } },
}

Providers.DIALECTS = { openai = true, anthropic = true }

local SECRET_FIELDS = { key = true, api_key = true, apikey = true, token = true, secret = true, password = true, authorization = true }

--- A built-in provider definition by id (see `Providers.PRESETS`), or nil.
function Providers.preset(id)
  for _, preset in ipairs(Providers.PRESETS) do
    if preset.id == id then return preset end
  end
  return nil
end

--- opts.store = { read() -> table | nil, write(table) -> true | false, why }
function Providers.new(opts)
  opts = opts or {}
  return setmetatable({ store = opts.store, configs = {}, default_id = nil }, Providers)
end

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = copy(item) end
  return out
end

--- Is this a usable config? Returns true, or false and a list of problems.
function Providers.check(config)
  local errors = {}
  if type(config) ~= "table" then return false, { "a provider config must be a table" } end
  if type(config.id) ~= "string" or not config.id:match("^[%w_%-]+$") then
    errors[#errors + 1] = "id: use letters, digits, _ and - only"
  end
  if type(config.base_url) ~= "string" or not config.base_url:match("^https?://[^%s/]+") then
    errors[#errors + 1] = "base_url: must start with http:// or https://"
  end
  if not Providers.DIALECTS[config.dialect] then
    errors[#errors + 1] = "dialect: must be openai or anthropic"
  end
  if config.key_ref ~= nil and not (type(config.key_ref) == "string" and config.key_ref:match("^%a+:[%w_%-%.]+$")) then
    errors[#errors + 1] = "key_ref: must be a reference such as env:NAME or key:id, not the key itself"
  end
  for field in pairs(config) do
    if SECRET_FIELDS[tostring(field):lower()] then
      errors[#errors + 1] = tostring(field) .. ": a provider config never holds a key; store it with credentials and set key_ref"
    end
  end
  for name in pairs(config.headers or {}) do
    local lower = tostring(name):lower()
    if lower == "authorization" or lower == "x-api-key" or lower == "api-key" then
      errors[#errors + 1] = "headers." .. tostring(name) .. ": a key does not go in headers; set key_ref"
    end
  end
  return #errors == 0, errors
end

--- Add a config. Returns the stored copy, or nil and a list of problems.
function Providers:add(config)
  local ok, errors = Providers.check(config)
  if ok and self.configs[config.id] then ok, errors = false, { "id: " .. config.id .. " is already used" } end
  if not ok then return nil, errors end
  local stored = copy(config)
  stored.label = stored.label or stored.id
  stored.base_url = stored.base_url:gsub("/+$", "")
  stored.capabilities = stored.capabilities or { vision = false, tools = true, stream = true }
  self.configs[stored.id] = stored
  if not self.default_id then self.default_id = stored.id end
  return stored
end

--- A new config from a preset, with a free id. `fields` overrides the preset's values.
function Providers:from_preset(preset_id, fields)
  local preset = Providers.preset(preset_id)
  if not preset then return nil, { "unknown preset: " .. tostring(preset_id) } end
  local config = { preset = preset.id, label = preset.label, dialect = preset.dialect, base_url = preset.base_url,
    capabilities = copy(preset.capabilities) }
  for key, value in pairs(fields or {}) do config[key] = value end
  if not config.id then
    local id, n = preset.id, 1
    while self.configs[id] do n = n + 1; id = preset.id .. "-" .. n end
    config.id = id
  end
  return self:add(config)
end

--- Change fields of a config. The id cannot change. Returns the config, or nil and problems.
function Providers:update(id, fields)
  local current = self.configs[id]
  if not current then return nil, { "unknown provider: " .. tostring(id) } end
  local candidate = copy(current)
  for key, value in pairs(fields or {}) do
    if key ~= "id" then candidate[key] = value end
  end
  local ok, errors = Providers.check(candidate)
  if not ok then return nil, errors end
  candidate.base_url = candidate.base_url:gsub("/+$", "")
  self.configs[id] = candidate
  return candidate
end

--- Forget a configured provider. Returns false when there is none by that id.
function Providers:remove(id)
  if not self.configs[id] then return false end
  self.configs[id] = nil
  if self.default_id == id then self.default_id = self:list()[1] and self:list()[1].id or nil end
  return true
end

--- A configured provider by id.
function Providers:get(id) return self.configs[id] end

--- Every config, sorted by id.
function Providers:list()
  local ids = {}
  for id in pairs(self.configs) do ids[#ids + 1] = id end
  table.sort(ids)
  local out = {}
  for index, id in ipairs(ids) do out[index] = self.configs[id] end
  return out
end

function Providers:set_default(id)
  if not self.configs[id] then return false, "unknown provider: " .. tostring(id) end
  self.default_id = id
  return true
end

--- The provider used when none is named, or nil when none is set.
function Providers:default() return self.default_id and self.configs[self.default_id] or nil end

--- JSON-safe, and free of secrets by construction.
function Providers:to_table()
  local list = {}
  for index, config in ipairs(self:list()) do list[index] = copy(config) end
  return { version = 1, default = self.default_id, providers = list }
end

--- Replace the registry with saved data. Bad entries are skipped and reported.
function Providers:from_table(data)
  if type(data) ~= "table" then return false, { "not a providers table" } end
  self.configs, self.default_id = {}, nil
  local problems = {}
  for _, config in ipairs(data.providers or {}) do
    local stored, errors = self:add(config)
    if not stored then
      for _, message in ipairs(errors) do problems[#problems + 1] = tostring(config.id) .. ": " .. message end
    end
  end
  if data.default and self.configs[data.default] then self.default_id = data.default end
  return #problems == 0, problems
end

--- Read the registry from the store. A missing file is an empty registry, not an error.
function Providers:load()
  if not self.store then return false, { "no store was given" } end
  local data = self.store.read()
  if data == nil then return true, {} end
  return self:from_table(data)
end

function Providers:save()
  if not self.store then return false, "no store was given" end
  return self.store.write(self:to_table())
end

return Providers
