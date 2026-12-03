-- Ref: how a config names a secret instead of holding it.
--
-- A config field that needs a password, a token or a key holds a *reference*, never the
-- value, so the config can be saved, copied, logged and attached to a bug report:
--
--   password = "secret:mqtt/home"              -- a string with the "secret:" prefix
--   password = { secret = "mqtt/home" }        -- or a table with one `secret` field
--
-- A name is one or more segments of letters, digits, "_", "-" and ".", joined by "/":
-- "camera/front-door", "llm/openai", "home_assistant". No empty segment, no "..", at most
-- 128 characters. Anything else in a config field is a literal value, not a reference.
--
-- Boundaries: pure Lua, no I/O.
local Ref = {}

Ref.PREFIX = "secret:"
Ref.MAX = 128

--- True when `name` is a valid secret name ("camera/front-door").
function Ref.valid_name(name)
  if type(name) ~= "string" or name == "" or #name > Ref.MAX then return false end
  for segment in (name .. "/"):gmatch("([^/]*)/") do
    if segment == "" or segment == "." or segment == ".." or not segment:match("^[%w_%-%.]+$") then return false end
  end
  return true
end

--- The secret name a config value refers to, or nil when it is not a reference:
--- "secret:camera/front-door" and { secret = "camera/front-door" } both give "camera/front-door".
function Ref.name(value)
  local name
  if type(value) == "string" and value:sub(1, #Ref.PREFIX) == Ref.PREFIX then
    name = value:sub(#Ref.PREFIX + 1)
  elseif type(value) == "table" and getmetatable(value) == nil and type(value.secret) == "string" then
    name = value.secret
  end
  if name and Ref.valid_name(name) then return name end
  return nil
end

--- True when a config value is a reference to a secret.
function Ref.is(value) return Ref.name(value) ~= nil end

--- The reference string for a name: Ref.make("camera/front-door") -> "secret:camera/front-door".
function Ref.make(name)
  assert(Ref.valid_name(name), "Ref.make: not a valid secret name: " .. tostring(name))
  return Ref.PREFIX .. name
end

return Ref
