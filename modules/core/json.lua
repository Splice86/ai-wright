-- JSON, in both directions, with no dependency.
--
-- The automation layer speaks JSON because the caller is often not Lua: an agent writes a
-- plan, the window writes a report. Encoding sorts object keys, so two runs of the same UI
-- produce the same report bytes -- a diff is a regression, not noise.
--
-- Objects and arrays share one Lua table type. Encoding treats a table whose keys are exactly
-- 1..n as an array; decoding returns arrays for `[...]` and objects for `{...}`.
--
-- An empty table is therefore ambiguous, and is written `[]`. Where the other side insists
-- on `{}` (a JSON schema's `properties`, a tool call with no arguments), say so:
-- `json.object({})` is always written as an object and `json.array(t)` always as an array.
-- A decoded empty `{}` carries the same mark, so it is written back as `{}`.
--
-- `null` inside an array decodes to `json.null`, a sentinel, so `[1,null,3]` keeps three
-- elements and `3` stays at index 3 (Lua cannot hold nil in a list). `json.null` encodes
-- back to `null`. A `null` object member is simply absent, as Lua would have it.
--
-- An object's keys are text: a table holding both `1` and `"1"` would write the key "1"
-- twice, so encoding it raises instead.

local utf8x = require("modules.core.utf8x")

local json = {}

local OBJECT = { __json = "object" }
local ARRAY = { __json = "array" }

--- What `null` in an array decodes to; encodes as `null`. Compare with `==`.
json.null = setmetatable({}, { __json = "null", __tostring = function() return "json.null" end,
  __newindex = function() error("json.null is a constant", 2) end })

--- Mark a table (or a new one) to be written as a JSON object, even when it is empty.
function json.object(value) return setmetatable(value or {}, OBJECT) end

--- Mark a table (or a new one) to be written as a JSON array, even when it is empty.
function json.array(value) return setmetatable(value or {}, ARRAY) end

local ESCAPES = {
  ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
  ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function escape_char(char)
  local known = ESCAPES[char]
  if known then return known end
  return string.format("\\u%04x", char:byte())
end

local function is_array(value)
  local count, highest = 0, 0
  for key in pairs(value) do
    if type(key) ~= "number" then return false end
    count = count + 1
    if key > highest then highest = key end
  end
  if count ~= highest then return false end
  for index = 1, highest do
    if value[index] == nil then return false end
  end
  return true
end

local function encode_string(value)
  return '"' .. value:gsub('[%z\1-\31"\\]', escape_char) .. '"'
end

local function encode_number(value)
  if value ~= value or value == math.huge or value == -math.huge then
    return "null"
  end
  if value == math.floor(value) and math.abs(value) < 1e15 then
    return string.format("%d", value)
  end
  -- The shortest text that reads back as exactly this number. A save that came back a
  -- few bits different would make a replay or a restored simulation drift.
  local text = string.format("%.15g", value)
  if tonumber(text) ~= value then
    text = string.format("%.16g", value)
    if tonumber(text) ~= value then text = string.format("%.17g", value) end
  end
  return text
end

local encode_value

local function encode_array(value)
  local out = {}
  for index = 1, #value do out[index] = encode_value(value[index]) end
  return "[" .. table.concat(out, ",") .. "]"
end

local function encode_object(value)
  -- Sort by the key's text, but read the value with the key itself: a numeric key written
  -- as "3" must still find `value[3]`.
  local keys, original = {}, {}
  for key in pairs(value) do
    local name = tostring(key)
    if original[name] ~= nil then
      error("json: the keys " .. string.format("%q", tostring(original[name])) .. " (" .. type(original[name])
        .. ") and " .. string.format("%q", name) .. " (" .. type(key) .. ") would both be written as \"" .. name .. "\"", 0)
    end
    keys[#keys + 1] = name
    original[name] = key
  end
  table.sort(keys)
  local out = {}
  for _, key in ipairs(keys) do
    out[#out + 1] = encode_string(key) .. ":" .. encode_value(value[original[key]])
  end
  return "{" .. table.concat(out, ",") .. "}"
end

encode_value = function(value)
  local kind = type(value)
  if kind == "nil" then return "null" end
  if kind == "boolean" then return value and "true" or "false" end
  if kind == "number" then return encode_number(value) end
  if kind == "string" then return encode_string(value) end
  if kind == "table" then
    if value == json.null then return "null" end
    local mark = getmetatable(value)
    mark = type(mark) == "table" and mark.__json or nil
    if mark == "object" then return encode_object(value) end
    if mark == "array" or is_array(value) then return encode_array(value) end
    return encode_object(value)
  end
  return encode_string(tostring(value))
end

--- A value as JSON text. Tables with keys 1..n are arrays and others objects; mark an empty
--- one with `json.array` or `json.object`. Numbers come back from `decode` exactly as they went in.
--- `json.null` is written `null`. Raises on a table with two keys that read the same (`1` and `"1"`).
function json.encode(value)
  return encode_value(value)
end

-- -- decode --------------------------------------------------------------

local function decoder(text)
  local at = 1
  local length = #text

  local function fail(message)
    error("json: " .. message .. " at byte " .. at, 0)
  end

  local function skip()
    while at <= length do
      local byte = text:byte(at)
      if byte == 32 or byte == 9 or byte == 10 or byte == 13 then at = at + 1 else break end
    end
  end

  local parse_value

  local function parse_string()
    at = at + 1
    local out = {}
    while at <= length do
      local char = text:sub(at, at)
      if char == '"' then
        at = at + 1
        return table.concat(out)
      elseif char == "\\" then
        at = at + 1
        local escape = text:sub(at, at)
        if escape == "u" then
          local hex = text:sub(at + 1, at + 4)
          if not hex:match("^%x%x%x%x$") then fail("bad unicode escape \\u" .. hex .. " (want four hex digits)") end
          local code = tonumber(hex, 16)
          at = at + 5
          local next_hex = text:sub(at + 2, at + 5)
          if code >= 0xD800 and code <= 0xDBFF and text:sub(at, at + 1) == "\\u" and next_hex:match("^%x%x%x%x$") then
            local low = tonumber(next_hex, 16)
            if low and low >= 0xDC00 and low <= 0xDFFF then
              code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
              at = at + 6
            end
          end
          out[#out + 1] = utf8x.char(code)
        else
          local map = {
            ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f",
            n = "\n", r = "\r", t = "\t",
          }
          if not map[escape] then fail("unknown escape \\" .. escape) end
          out[#out + 1] = map[escape]
          at = at + 1
        end
      else
        out[#out + 1] = char
        at = at + 1
      end
    end
    fail("unterminated string")
  end

  -- RFC 8259: -?(0|[1-9][0-9]*)(.[0-9]+)?([eE][+-]?[0-9]+)?
  local function parse_number()
    local start = at
    local function digits()
      local from = at
      while at <= length and text:sub(at, at):match("%d") do at = at + 1 end
      return at - from
    end
    if text:sub(at, at) == "-" then at = at + 1 end
    local first = text:sub(at, at)
    if first == "0" then
      at = at + 1
      if text:sub(at, at):match("%d") then fail("bad number: leading zero") end
    elseif first:match("%d") then
      digits()
    else
      fail("bad number: expected a digit")
    end
    if text:sub(at, at) == "." then
      at = at + 1
      if digits() == 0 then fail("bad number: expected a digit after .") end
    end
    local exponent = text:sub(at, at)
    if exponent == "e" or exponent == "E" then
      at = at + 1
      if text:sub(at, at) == "+" or text:sub(at, at) == "-" then at = at + 1 end
      if digits() == 0 then fail("bad number: expected a digit in the exponent") end
    end
    local number = tonumber(text:sub(start, at - 1))
    if number == nil then fail("bad number") end
    return number
  end

  local function parse_array()
    at = at + 1
    local out, count = {}, 0
    skip()
    if text:sub(at, at) == "]" then at = at + 1 return out end
    while true do
      -- An explicit index: `#out + 1` after a nil moved every later element down one.
      local item = parse_value()
      if item == nil then item = json.null end
      count = count + 1
      out[count] = item
      skip()
      local char = text:sub(at, at)
      if char == "," then at = at + 1 skip()
      elseif char == "]" then at = at + 1 return out
      else fail("expected , or ]") end
    end
  end

  local function parse_object()
    at = at + 1
    local out = {}
    skip()
    if text:sub(at, at) == "}" then at = at + 1 return setmetatable(out, OBJECT) end
    while true do
      skip()
      if text:sub(at, at) ~= '"' then fail("expected a key") end
      local key = parse_string()
      skip()
      if text:sub(at, at) ~= ":" then fail("expected :") end
      at = at + 1
      out[key] = parse_value()
      skip()
      local char = text:sub(at, at)
      if char == "," then at = at + 1
      elseif char == "}" then at = at + 1 return out
      else fail("expected , or }") end
    end
  end

  parse_value = function()
    skip()
    if at > length then fail("unexpected end") end
    local char = text:sub(at, at)
    if char == '"' then return parse_string() end
    if char == "{" then return parse_object() end
    if char == "[" then return parse_array() end
    if text:sub(at, at + 3) == "true" then at = at + 4 return true end
    if text:sub(at, at + 4) == "false" then at = at + 5 return false end
    if text:sub(at, at + 3) == "null" then at = at + 4 return nil end
    return parse_number()
  end

  local value = parse_value()
  skip()
  if at <= length then fail("trailing data") end
  return value
end

--- JSON text as a value. Strict RFC 8259 numbers and escapes (`.5`, `5.`, `01` and `\\q`
--- are errors). Raises an error that says what and where the text went wrong. A top-level
--- or member `null` is nil; an array element `null` is `json.null`.
function json.decode(text)
  assert(type(text) == "string", "json.decode wants a string")
  return decoder(text)
end

return json
