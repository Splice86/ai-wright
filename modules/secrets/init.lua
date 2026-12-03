-- modules.secrets: one store for a program's passwords, tokens and keys, and the references a
-- config holds instead of them. Optional, and a sibling of `modules/core`, not part of it.
-- `modules/llm` keeps its API keys here; MQTT logins (`modules/iot`), camera logins
-- (`modules/video`) and web API tokens (`modules/web`) take theirs from it.
--
--   local Secrets = require("modules.secrets")
--   local store = assert(Secrets.Store.new({ dir = Persist.save_path("secrets") }))
--   store:set("mqtt/home", typed_password)
--   local password = Secrets.resolve(store, config.password)        -- "secret:mqtt/home" -> the value
--   local url = Secrets.url("rtsp://10.0.0.5/s1", "viewer", "secret:camera/front", store)
--
-- The pieces (see docs/SECRETS.md):
--   Ref, Value, Url        pure Lua: references, a value that prints "<secret>", URL credentials
--   Store, Backends        the host edge: the system keychain or a private file
--   Private                private directories and files (0700 / 0600)
--
-- Boundaries: this file gives lazy access to the pieces and two functions over them. It
-- holds no state.
local Secrets = {}

local MODULES = {
  Store = "modules.secrets.store", Backends = "modules.secrets.backends", Private = "modules.secrets.private",
  Ref = "modules.secrets.ref", Value = "modules.secrets.value", Url = "modules.secrets.url",
}

--- A config field's value: a reference ("secret:name" or { secret = "name" }) is looked up in
--- `store`; a `Value` is revealed; anything else (a literal, nil) is returned as it is.
--- Returns the value, or nil and why (no such secret; a reference and no store).
function Secrets.resolve(store, value)
  local Ref, Value = Secrets.Ref, Secrets.Value
  if Value.is(value) then return Value.reveal(value) end
  local name = Ref.name(value)
  if not name then return value end
  if not store then return nil, "a secret reference needs a store: " .. name end
  return store:get(name)
end

--- `url` with the user name and password percent-encoded into it ("rtsp://user:p%40ss@host/...").
--- `user` and `password` are each a literal, a `Value` or a reference resolved through
--- `store`. Returns the URL, or nil and why. The result is a secret: never log it.
function Secrets.url(url, user, password, store)
  local user_value, why = Secrets.resolve(store, user)
  if user ~= nil and user_value == nil then return nil, why end
  local password_value
  password_value, why = Secrets.resolve(store, password)
  if password ~= nil and password_value == nil then return nil, why end
  return Secrets.Url.with_credentials(url, user_value, password_value)
end

-- Load a piece the first time it is asked for, so requiring the module costs nothing.
setmetatable(Secrets, { __index = function(self, name)
  local path = MODULES[name]
  if not path then return nil end
  local module = require(path)
  rawset(self, name, module)
  return module
end })

return Secrets
