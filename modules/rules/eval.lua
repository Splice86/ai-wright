-- Eval: the pure pieces a rule is evaluated with. Reading a dotted path out of a fact or the
-- state, matching an MQTT topic pattern, comparing values, clock arithmetic (time of day,
-- weekday, windows across midnight), conditions with the reason they failed, and filling
-- `{{...}}` templates in action params.
--
--   local Eval = require("modules.rules.eval")
--   Eval.get({ payload = '{"state":"open"}' }, "payload.state")     -> "open"  (JSON payloads are read through)
--   Eval.topic_match("home/+/door", "home/hall/door")               -> true
--   Eval.compare("31.5", ">", 30)                                    -> true    (numeric text compares as a number)
--   Eval.condition({ after = "22:00", before = "06:00" }, ctx)       -> false, "time 21:30 is not in 22:00-06:00"
--   Eval.template("Door {{fact.topic}} at {{time}}", ctx)            -> "Door home/door/front at 22:15"
--
-- `ctx` is { fact?, state, now, offset (seconds added to `now` for local time), rule?, value?,
-- previous?, trigger? }. Nothing here keeps state; every function is deterministic.
--
-- Boundaries: pure Lua, no love.*. No condition or template runs code: they are data read
-- by these functions.
local json = require("modules.core.json")

local Eval = {}

Eval.DAY = 86400
--: Day names, index weekday + 1 (Sunday is weekday 0).
Eval.DAYS = { "sun", "mon", "tue", "wed", "thu", "fri", "sat" }
Eval.DAY_INDEX = { sun = 0, mon = 1, tue = 2, wed = 3, thu = 4, fri = 5, sat = 6 }

local function sorted_keys(map)
  local keys = {}
  for key in pairs(map) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end
Eval.sorted_keys = sorted_keys

--- A deep copy with no metatables: plain data.
function Eval.plain(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = Eval.plain(item) end
  return out
end

-- -- paths -----------------------------------------------------------------------

local function decoded(text, cache)
  if cache and cache[text] ~= nil then return cache[text] or nil end
  local first = text:match("^%s*(.)")
  local value
  if first == "{" or first == "[" then
    local ok, result = pcall(json.decode, text)
    if ok and type(result) == "table" then value = result end
  end
  if cache then cache[text] = value or false end
  return value
end

--- Read a dotted path ("payload.level", "rooms.1.name") from a table. A string met on the way
--- that holds a JSON object or array is decoded and read through (MQTT payloads are text).
--- `cache` (optional table) keeps decoded payloads for one evaluation. Returns the value or nil.
function Eval.get(root, path, cache)
  if path == nil or path == "" then return root end
  local value = root
  for part in tostring(path):gmatch("[^%.]+") do
    if type(value) == "string" then value = decoded(value, cache) end
    if type(value) ~= "table" then return nil end
    local next_value = value[part]
    if next_value == nil and tonumber(part) then next_value = value[tonumber(part)] end
    value = next_value
  end
  return value
end

-- -- topics ----------------------------------------------------------------------

--- Does an MQTT topic match a pattern? `+` is one level, `#` (last) is any number of levels,
--- including none.
function Eval.topic_match(pattern, topic)
  if type(pattern) ~= "string" or type(topic) ~= "string" then return false end
  local levels = {}
  for level in (topic .. "/"):gmatch("([^/]*)/") do levels[#levels + 1] = level end
  local index = 0
  for want in (pattern .. "/"):gmatch("([^/]*)/") do
    index = index + 1
    if want == "#" then return true end
    local have = levels[index]
    if have == nil then return false end
    if want ~= "+" and want ~= have then return false end
  end
  return index == #levels
end

--- Is a topic pattern well formed? `#` only as the last level, wildcards only as whole levels.
function Eval.topic_ok(pattern)
  if type(pattern) ~= "string" or pattern == "" then return false end
  local levels = {}
  for level in (pattern .. "/"):gmatch("([^/]*)/") do levels[#levels + 1] = level end
  for index, level in ipairs(levels) do
    if level == "#" and index ~= #levels then return false end
    if level ~= "#" and level ~= "+" and (level:find("#", 1, true) or level:find("+", 1, true)) then
      return false
    end
  end
  return true
end

-- -- values ----------------------------------------------------------------------

--- Equality as a rule means it: numbers and numeric text are equal by value ("1" == 1),
--- tables by their JSON. Anything else by ==.
function Eval.equal(a, b)
  if a == b then return true end
  local ta, tb = type(a), type(b)
  if (ta == "number" and tb == "string") or (ta == "string" and tb == "number") then
    local na, nb = tonumber(a), tonumber(b)
    return na ~= nil and na == nb
  end
  if ta == "table" and tb == "table" then
    local ok_a, ja = pcall(json.encode, a)
    local ok_b, jb = pcall(json.encode, b)
    return ok_a and ok_b and ja == jb
  end
  return false
end

--- Comparison operators, and whether each needs a value.
Eval.OPS = {
  ["=="] = true, ["~="] = true, ["<"] = true, ["<="] = true, [">"] = true, [">="] = true,
  ["in"] = true, contains = true, between = true, exists = false,
}
Eval.OP_LIST = { "==", "~=", "<", "<=", ">", ">=", "in", "contains", "between", "exists" }

--- Compare `actual op expected`. Ordering operators read both sides as numbers (nil is never
--- ordered). `in`: expected is a list holding actual. `contains`: actual is text holding
--- expected, or a list holding it. `between`: expected is { min, max }, inclusive.
--- `exists`: actual is not nil.
function Eval.compare(actual, op, expected)
  if op == "==" then return Eval.equal(actual, expected) end
  if op == "~=" or op == "!=" then return not Eval.equal(actual, expected) end
  if op == "exists" then return actual ~= nil end
  if op == "in" then
    if type(expected) ~= "table" then return false end
    for _, item in ipairs(expected) do
      if Eval.equal(actual, item) then return true end
    end
    return false
  end
  if op == "contains" then
    if type(actual) == "string" and expected ~= nil then
      return actual:find(tostring(expected), 1, true) ~= nil
    end
    if type(actual) == "table" then
      for _, item in ipairs(actual) do
        if Eval.equal(item, expected) then return true end
      end
    end
    return false
  end
  local a = tonumber(actual)
  if op == "between" then
    if a == nil or type(expected) ~= "table" then return false end
    local low, high = tonumber(expected[1]), tonumber(expected[2])
    return low ~= nil and high ~= nil and a >= low and a <= high
  end
  local b = tonumber(expected)
  if a == nil or b == nil then return false end
  if op == "<" then return a < b end
  if op == "<=" then return a <= b end
  if op == ">" then return a > b end
  if op == ">=" then return a >= b end
  return false
end

--- A value as short text: strings quoted, lists [a, b], tables {k=v} with sorted keys.
function Eval.show(value)
  local kind = type(value)
  if kind == "string" then return string.format("%q", value) end
  if kind == "number" then return string.format("%.14g", value) end
  if kind ~= "table" then return tostring(value) end
  local parts = {}
  if #value > 0 or next(value) == nil then
    for index = 1, #value do parts[index] = Eval.show(value[index]) end
    return "[" .. table.concat(parts, ", ") .. "]"
  end
  for _, key in ipairs(sorted_keys(value)) do
    parts[#parts + 1] = tostring(key) .. "=" .. Eval.show(value[key])
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

-- -- clock -----------------------------------------------------------------------

--- "22:00", "7:30", "06:15:30" -> seconds after midnight, or nil and why.
function Eval.parse_clock(text)
  if type(text) ~= "string" then return nil, "a time is text \"HH:MM\"" end
  local h, m, s = text:match("^(%d%d?):(%d%d):?(%d?%d?)$")
  if not h then return nil, string.format("%q is not a time (HH:MM)", text) end
  h, m, s = tonumber(h), tonumber(m), tonumber(s) or 0
  if h > 23 or m > 59 or s > 59 then return nil, string.format("%q is not a time of day", text) end
  return h * 3600 + m * 60 + s
end

local UNITS = {
  s = 1, sec = 1, secs = 1, second = 1, seconds = 1,
  m = 60, min = 60, mins = 60, minute = 60, minutes = 60,
  h = 3600, hr = 3600, hrs = 3600, hour = 3600, hours = 3600,
  d = 86400, day = 86400, days = 86400,
}

--- An interval: a number of seconds, or text "5 min", "30s", "2 hours", "1.5 h". Returns
--- seconds (> 0), or nil and why.
function Eval.parse_every(value)
  if type(value) == "number" then
    if value > 0 then return value end
    return nil, "an interval must be more than 0 seconds"
  end
  if type(value) ~= "string" then return nil, "an interval is seconds or text like \"5 min\"" end
  local amount, unit = value:match("^%s*(%d+%.?%d*)%s*(%a*)%s*$")
  amount = tonumber(amount)
  local scale = UNITS[(unit or ""):lower()] or ((unit == "" or unit == nil) and 1)
  if not amount or not scale then
    return nil, string.format("%q is not an interval (\"5 min\", \"30 s\", \"2 h\")", value)
  end
  if amount <= 0 then return nil, "an interval must be more than 0 seconds" end
  return amount * scale
end

--- Seconds after local midnight.
function Eval.day_seconds(now, offset)
  return (now + (offset or 0)) % Eval.DAY
end

--- Local weekday, 0 = Sunday (the clock's 0 is a Thursday, as Unix time's is).
function Eval.weekday(now, offset)
  return (math.floor((now + (offset or 0)) / Eval.DAY) + 4) % 7
end

--- Seconds after midnight as "HH:MM" (or "HH:MM:SS" with seconds).
function Eval.clock_text(seconds, with_seconds)
  seconds = math.floor(seconds) % Eval.DAY
  local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
  if with_seconds then return string.format("%02d:%02d:%02d", h, m, s) end
  return string.format("%02d:%02d", h, m)
end

--- Is `seconds` (after midnight) in the window? With after > before the window crosses
--- midnight. `after` alone runs to midnight, `before` alone from midnight.
function Eval.in_window(seconds, after, before)
  if after and before then
    if after <= before then return seconds >= after and seconds < before end
    return seconds >= after or seconds < before
  end
  if after then return seconds >= after end
  if before then return seconds < before end
  return true
end

--- Does a list of day names include this weekday? No list means every day.
function Eval.day_in(days, weekday)
  if days == nil then return true end
  for _, name in ipairs(days) do
    if Eval.DAY_INDEX[name] == weekday then return true end
  end
  return false
end

-- -- conditions ------------------------------------------------------------------

local function show_condition(cond) return require("modules.rules.format").condition_text(cond) end

--- Evaluate a condition. Returns ok, and when not ok, the reason (the first leaf that failed).
function Eval.condition(cond, ctx)
  if cond == nil then return true end
  if cond.all then
    for _, child in ipairs(cond.all) do
      local ok, why = Eval.condition(child, ctx)
      if not ok then return false, why end
    end
    return true
  end
  if cond.any then
    local reasons = {}
    for _, child in ipairs(cond.any) do
      local ok, why = Eval.condition(child, ctx)
      if ok then return true end
      reasons[#reasons + 1] = why
    end
    return false, "none of: " .. table.concat(reasons, "; ")
  end
  if cond["not"] then
    local ok = Eval.condition(cond["not"], ctx)
    if ok then return false, show_condition(cond) .. " is false" end
    return true
  end
  if cond.after or cond.before or cond.days then
    local now = ctx.now or 0
    local seconds = Eval.day_seconds(now, ctx.offset)
    local after = cond.after and Eval.parse_clock(cond.after)
    local before = cond.before and Eval.parse_clock(cond.before)
    if not Eval.in_window(seconds, after, before) then
      return false, string.format("time %s is not in %s", Eval.clock_text(seconds),
        show_condition({ after = cond.after, before = cond.before }):gsub("^time ", ""))
    end
    local weekday = Eval.weekday(now, ctx.offset)
    if not Eval.day_in(cond.days, weekday) then
      return false, string.format("%s is not one of %s", Eval.DAYS[weekday + 1], table.concat(cond.days, ","))
    end
    return true
  end
  local root, path
  if cond.step ~= nil then
    if ctx.steps == nil then return false, "step." .. tostring(cond.step) .. ": not in a flow" end
    root, path = ctx.steps, cond.step
  elseif cond.fact ~= nil then
    if ctx.fact == nil then return false, "fact." .. tostring(cond.fact) .. ": no fact (fired by " .. tostring(ctx.trigger or "a tick") .. ")" end
    root, path = ctx.fact, cond.fact
  else
    root, path = ctx.state or {}, cond.state
  end
  local actual = Eval.get(root, path, ctx.cache)
  local op = cond.op or "=="
  if Eval.compare(actual, op, cond.value) then return true end
  return false, string.format("%s is %s", show_condition(cond), Eval.show(actual))
end

-- -- templates -------------------------------------------------------------------

--: The names a template may start with.
Eval.TEMPLATE_ROOTS = { fact = true, state = true, rule = true, value = true, previous = true,
  time = true, now = true, trigger = true, day = true }
--: The names a template in a flow's step may also start with: earlier steps' outputs, the
--: run, and (in on_error) the error.
Eval.STEP_TEMPLATE_ROOTS = { steps = true, run = true, error = true }

local function lookup(expr, ctx)
  local root, rest = expr:match("^([%w_]+)%.?(.*)$")
  if root == "time" then return Eval.clock_text(Eval.day_seconds(ctx.now or 0, ctx.offset)) end
  if root == "now" then return ctx.now end
  if root == "day" then return Eval.DAYS[Eval.weekday(ctx.now or 0, ctx.offset) + 1] end
  local base
  if root == "fact" then base = ctx.fact
  elseif root == "state" then base = ctx.state
  elseif root == "rule" then base = ctx.rule
  elseif root == "value" then base = ctx.value
  elseif root == "previous" then base = ctx.previous
  elseif root == "trigger" then base = ctx.trigger
  elseif root == "steps" then base = ctx.steps
  elseif root == "run" then base = ctx.run
  elseif root == "error" then base = ctx.error
  end
  if base == nil then return nil end
  return Eval.get(base, rest, ctx.cache)
end

--- Every `{{name.path}}` in a string (as a list of expressions).
function Eval.placeholders(text)
  local out = {}
  for expr in tostring(text):gmatch("{{%s*(.-)%s*}}") do out[#out + 1] = expr end
  return out
end

--- Fill templates in a value: strings have `{{fact.topic}}`, `{{state.mode}}`, `{{value}}`,
--- `{{time}}` (HH:MM), `{{day}}`, `{{now}}`, `{{rule.name}}` replaced; tables are filled
--- recursively. A string that is one placeholder and nothing else takes the value as it is
--- (a number stays a number). A missing value is an empty string.
function Eval.template(value, ctx)
  if type(value) == "table" then
    local out = {}
    for key, item in pairs(value) do out[key] = Eval.template(item, ctx) end
    return out
  end
  if type(value) ~= "string" or not value:find("{{", 1, true) then return value end
  local whole = value:match("^{{%s*(.-)%s*}}$")
  if whole and not whole:find("}}", 1, true) then
    local result = lookup(whole, ctx)
    if result == nil then return "" end
    return result
  end
  return (value:gsub("{{%s*(.-)%s*}}", function(expr)
    local result = lookup(expr, ctx)
    if result == nil then return "" end
    if type(result) == "table" then
      local ok, text = pcall(json.encode, result)
      return ok and text or ""
    end
    if type(result) == "number" then return string.format("%.14g", result) end
    return tostring(result)
  end))
end

return Eval
