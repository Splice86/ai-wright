-- modules.llm: talk to a language model from a program, and let it act through the program's
-- own commands.
--
-- Optional, and a sibling of `modules/core`, not part of it. A program that wants a program
-- master, a character to talk to or an agent of any kind requires it; a program that does not
-- carries nothing.
--
--   local LLM = require("modules.llm")
--   local kit = LLM.setup({ dir = Persist.save_path("llm"), jobs = jobs })
--   -- kit.providers   the registry (saved in `dir`, with no keys in it)
--   -- kit.credentials where keys live (the system keychain, else a private file in `dir`)
--   LLM.setup({ dir = ..., jobs = jobs, secrets = store })   -- keys in the program's shared
--                                                            -- modules.secrets store instead
--   local client = kit:client()                       -- for the default provider
--   local agent = LLM.Agent.new({ client = client, system = "...", tools = tools })
--
-- The pieces, each usable alone (see docs/LLM.md):
--   Message, Tools, Agent, Conversation, Transcript, Providers   pure Lua
--   Client, Credentials, Transport, Media                        the host edge
--                       (Credentials needs modules/secrets, Transport modules/web)
--   ui.providers                                                 the settings screen
--
-- Boundaries: this file only wires the pieces together for the common case. It holds no
-- state of its own; `setup` returns a kit that the caller owns.
local LLM = {}

local MODULES = {
  Message = "modules.llm.message", Tools = "modules.llm.tools", Agent = "modules.llm.agent",
  Conversation = "modules.llm.conversation", Transcript = "modules.llm.transcript",
  Providers = "modules.llm.providers", Client = "modules.llm.client",
  Credentials = "modules.llm.credentials", Transport = "modules.llm.transport",
  Media = "modules.llm.media", SSE = "modules.llm.sse",
}

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
setmetatable(LLM, { __index = function(self, name)
  local path = MODULES[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })

--- A `store` for `Providers` backed by a versioned save file (`modules.core.persist`).
function LLM.store(path)
  local Persist = require("modules.core.persist")
  return {
    path = path,
    read = function()
      local data = Persist.read(path, { version = 1 })
      return data
    end,
    write = function(data) return Persist.write(path, data, { version = 1 }) end,
  }
end

--- Wire the common case. opts.dir: a directory outside the project (in the save
--- directory) for the provider list and, when there is no system keychain, the key file.
--- opts.jobs: a `modules.core.jobs` instance. opts.secrets: a program's `modules.secrets`
--- store, to keep "key:<id>" there (as "llm/<id>") beside the environment. opts.credentials
--- / opts.providers replace the defaults (a test passes in-memory ones).
--- Returns a kit: { providers, credentials, jobs, client(id) -> Client | nil, why }.
function LLM.setup(opts)
  opts = opts or {}
  local fileio = require("modules.core.fileio")
  local dir = opts.dir
  if dir then fileio.ensure_dir(dir) end
  local credentials = opts.credentials
  if not credentials and opts.secrets then
    credentials = LLM.Credentials.new({ backends = { LLM.Credentials.env(), LLM.Credentials.store(opts.secrets) } })
  elseif not credentials then
    credentials = LLM.Credentials.new({
      backends = LLM.Credentials.default_backends({ file = dir and (dir .. "/credentials.json") or nil }),
    })
  end
  local providers = opts.providers or LLM.Providers.new({ store = dir and LLM.store(dir .. "/providers.json") or nil })
  if providers.store then providers:load() end
  local kit = { providers = providers, credentials = credentials, jobs = opts.jobs, transport = opts.transport }

  --- A client for a provider id (default: the default provider).
  function kit:client(id, client_opts)
    local config
    if id then config = self.providers:get(id) else config = self.providers:default() end
    if not config then return nil, id and ("unknown provider: " .. tostring(id)) or "no provider is configured" end
    local options = { provider = config, credentials = self.credentials, jobs = self.jobs, transport = self.transport }
    for key, value in pairs(client_opts or {}) do options[key] = value end
    return LLM.Client.new(options)
  end

  return kit
end

return LLM
