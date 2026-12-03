-- Topic: check MQTT topic names and filters, and match one against the other. Pure Lua.
--
--   local Topic = require("modules.iot.mqtt.topic")
--   Topic.match("home/+/temperature", "home/room1/temperature")   -- true
--   Topic.match("home/#", "home")                                    -- true
--   Topic.name("home/+")       -- nil, "a topic name has no wildcards"
--   Topic.filter("home/#/x")   -- nil, "# must be the last level"
--
-- Rules (MQTT 3.1.1, 4.7): levels are split on "/"; "+" is one whole level, "#" is the last
-- level and matches the parent and everything under it; a topic starting with "$" is not
-- matched by a filter that starts with a wildcard.
local Topic = {}

local function levels(s)
  local out = {}
  for level in (s .. "/"):gmatch("([^/]*)/") do out[#out + 1] = level end
  return out
end

local function common(s, what)
  if type(s) ~= "string" or s == "" then return nil, what .. " must be a non-empty string" end
  if #s > 65535 then return nil, what .. " is longer than 65535 bytes" end
  if s:find("%z") then return nil, what .. " contains a NUL" end
  return true
end

--- A topic to publish to. Returns true, or nil and why.
function Topic.name(s)
  local ok, why = common(s, "a topic name")
  if not ok then return nil, why end
  if s:find("[+#]") then return nil, "a topic name has no wildcards" end
  return true
end

--- A topic filter to subscribe with. Returns true, or nil and why.
function Topic.filter(s)
  local ok, why = common(s, "a topic filter")
  if not ok then return nil, why end
  local parts = levels(s)
  for index, level in ipairs(parts) do
    if level:find("#") and (level ~= "#" or index ~= #parts) then return nil, "# must be the last level, alone" end
    if level:find("+", 1, true) and level ~= "+" then return nil, "+ must be a whole level" end
  end
  return true
end

--- True when `name` is matched by `filter`. Both are assumed valid.
function Topic.match(filter, name)
  if name:sub(1, 1) == "$" and filter:find("^[+#]") then return false end
  local f, n = levels(filter), levels(name)
  for index, level in ipairs(f) do
    if level == "#" then return true end
    if n[index] == nil then return false end
    if level ~= "+" and level ~= n[index] then return false end
  end
  return #f == #n
end

return Topic
