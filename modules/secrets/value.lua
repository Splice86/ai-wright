-- Value: a secret held in a table that prints as "<secret>".
--
--   local Value = require("modules.secrets.value")
--   local password = Value.new(typed)        -- keep this in program state, not the string
--   tostring(password)                       -- "<secret>"
--   "pw=" .. password                        -- "pw=<secret>"
--   password:reveal()                        -- the string, at the one place that needs it
--
-- The string is not a field of the table: it sits in a weak table private to this module,
-- so `pairs`, `json.encode`, a state snapshot or an inspector walking the value see nothing.
-- `Value.reveal(x)` also accepts a plain string and returns it, so a consumer can take
-- either. Wrapping does not make a secret safe to log after `reveal`.
--
-- Boundaries: pure Lua, no I/O.
local Value = {}

local hidden = setmetatable({}, { __mode = "k" })

local methods = {}
local meta = {
  __index = methods,
  __tostring = function() return "<secret>" end,
  __concat = function(a, b) return tostring(a) .. tostring(b) end,
  __newindex = function() error("a secret value is read-only", 2) end,
  __metatable = "secret",
}

--- The secret string.
function methods:reveal() return hidden[self] end

--- Wrap a string. A Value passed in is returned as it is.
function Value.new(secret)
  if Value.is(secret) then return secret end
  assert(type(secret) == "string", "Value.new: a secret is a string")
  local value = setmetatable({}, meta)
  hidden[value] = secret
  return value
end

--- True when `x` is a wrapped secret.
function Value.is(x) return type(x) == "table" and hidden[x] ~= nil end

--- The string inside a Value; any other value is returned unchanged.
function Value.reveal(x)
  if Value.is(x) then return hidden[x] end
  return x
end

return Value
