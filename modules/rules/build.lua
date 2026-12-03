-- Build: a rule from a few short lines, the way an agent (or a person in a console) would
-- say it. Every part may also be the full table form, which is passed through as is.
--
--   local rule, problems = Build.build({
--     id = "door_night", name = "Door at night", cooldown = 60,
--     when = "fact mqtt home/door/front payload=open",
--     ["if"] = "after 22:00 before 06:00",
--     ["then"] = { "ui.show_camera camera=3", "mqtt.publish topic=home/hall/light/set payload=ON" },
--   }, { actions = { "ui.show_camera", "mqtt.publish" } })
--
-- when (a string or a list; each may be a table):
--   "fact <type> [<topic>] [field=value | field>value ...]"   a fact trigger (field paths: payload.state)
--   "every 5 min" | "every 300"                                 an interval
--   "every day 22:00" | "at 22:00" | "every mon,fri 07:30"      a time (also "every weekday", "every weekend")
--   "threshold <state.path> above|below <n> [hysteresis <h>]"   a state value crossing a limit
--   "change <state.path> [from <v>] [to <v>]"                   a state value changing
-- if (a string or a list, all of which must hold):
--   "after 22:00 before 06:00 [on sat,sun]" | "between 22:00 and 06:00"
--   "state.mode == away" | "fact.payload.battery < 20" | "state.temp between [18,24]"
-- then (a string or a list):
--   "notify text=\"Door opened at {{time}}\"" : the action name, then name=value params
-- steps / on_error, for a flow (a string or a list; each may be a table):
--   "snap camera.snapshot camera=site width=640" : the step's id, its action, then name=value inputs
--   "ask: llm.ask prompt=\"Is there a car?\" image={{steps.snap.image}}"   (a colon after the id is allowed)
-- A value is read as JSON when it can be (3, true, [1,2], "quoted text"), else as the text.
--
-- Returns the rule (canonical) and nil, or the rule and its problems (parse problems with
-- code "bad_text", then validation problems). opts.actions checks names against an allow-list.
--
-- Boundaries: pure Lua, no love.*. It writes data; nothing is evaluated.
local json = require("modules.core.json")
local Eval = require("modules.rules.eval")
local Format = require("modules.rules.format")

local Build = {}

local WEEKDAYS = { "mon", "tue", "wed", "thu", "fri" }
local WEEKEND = { "sat", "sun" }

--- Split text into words; "double quoted" words keep their spaces (and their quotes).
function Build.words(text)
  local out, i, n = {}, 1, #text
  while i <= n do
    local c = text:sub(i, i)
    if c:match("%s") then
      i = i + 1
    else
      local start, quoted = i, false
      while i <= n do
        c = text:sub(i, i)
        if c == "\\" and quoted then
          i = i + 2
        else
          if c == '"' then quoted = not quoted end
          if c:match("%s") and not quoted then break end
          i = i + 1
        end
      end
      out[#out + 1] = text:sub(start, i - 1)
    end
  end
  return out
end

--- A word as a value: JSON when it parses (3, true, [1,2], "text"), else the text itself.
function Build.value(word)
  if word == nil then return nil end
  local ok, value = pcall(json.decode, word)
  if ok and value ~= nil then return Eval.plain(value) end
  return word
end

local OPS = { "==", "!=", "~=", ">=", "<=", ">", "<", "=" }

-- "field>value" -> field, op, value
local function split_match(word)
  local best, best_op
  for _, op in ipairs(OPS) do
    local at = word:find(op, 1, true)
    if at and at > 1 and (not best or at < best) then best, best_op = at, op end
  end
  if not best then return nil end
  local field, rest = word:sub(1, best - 1), word:sub(best + #best_op)
  local op = best_op
  if op == "=" then op = "==" elseif op == "!=" then op = "~=" end
  return field, op, Build.value(rest)
end

local function parse_days(word)
  if word == "day" or word == "daily" then return nil end
  if word == "weekday" or word == "weekdays" then return Eval.plain(WEEKDAYS) end
  if word == "weekend" or word == "weekends" then return Eval.plain(WEEKEND) end
  local out = {}
  for name in word:gmatch("[^,]+") do out[#out + 1] = name end
  return out
end

local function path_of(word)
  local root, rest = word:match("^(%a+)%.(.+)$")
  if root == "state" or root == "fact" then return root, rest end
  return nil
end

--- One trigger from text. Returns the trigger, or nil and why.
function Build.trigger(text)
  if type(text) == "table" then return Eval.plain(text) end
  local w = Build.words(tostring(text))
  local head = w[1]
  if head == "fact" then
    local trigger = { on = "fact", type = w[2] }
    if not w[2] then return nil, "fact needs a type: \"fact mqtt home/door payload=open\"" end
    local start = 3
    if w[3] and not split_match(w[3]) then trigger.topic = w[3]; start = 4 end
    for index = start, #w do
      local field, op, value = split_match(w[index])
      if not field then return nil, "expected field=value, got " .. w[index] end
      trigger.match = trigger.match or {}
      if op == "==" then trigger.match[field] = value else trigger.match[field] = { op = op, value = value } end
    end
    return trigger
  end
  if head == "at" and w[2] then
    local trigger = { on = "schedule", at = w[2] }
    if w[3] == "on" and w[4] then trigger.days = parse_days(w[4]) end
    return trigger
  end
  if head == "every" and w[2] then
    if w[2]:match("^%d") then
      return { on = "schedule", every = Build.value(table.concat(w, " ", 2)) }
    end
    local days = parse_days(w[2])
    local at = w[3] == "at" and w[4] or w[3]
    if not at then return nil, "every <days> needs a time: \"every day 22:00\"" end
    return { on = "schedule", at = at, days = days }
  end
  if head == "threshold" then
    local root, path = path_of(w[2] or "")
    if root ~= "state" then return nil, "threshold watches a state value: \"threshold state.temp above 30\"" end
    local dir, limit = w[3], tonumber(w[4])
    if (dir ~= "above" and dir ~= "below") or not limit then
      return nil, "threshold needs above|below and a number"
    end
    local trigger = { on = "threshold", value = path, [dir] = limit }
    if w[5] == "hysteresis" then trigger.hysteresis = tonumber(w[6]) end
    return trigger
  end
  if head == "change" then
    local root, path = path_of(w[2] or "")
    if root ~= "state" then return nil, "change watches a state value: \"change state.door to open\"" end
    local trigger = { on = "change", value = path }
    local index = 3
    while w[index] do
      if (w[index] == "from" or w[index] == "to") and w[index + 1] then
        trigger[w[index]] = Build.value(w[index + 1])
        index = index + 2
      else
        return nil, "change takes from <value> and to <value>, got " .. w[index]
      end
    end
    return trigger
  end
  return nil, "a trigger starts with fact, at, every, threshold or change: " .. string.format("%q", tostring(text))
end

--- One condition from text. Returns the condition, or nil and why.
function Build.condition(text)
  if type(text) == "table" then return Eval.plain(text) end
  local w = Build.words(tostring(text))
  if w[1] == "after" or w[1] == "before" or w[1] == "between" or w[1] == "on" then
    local cond, index = {}, 1
    while w[index] do
      local word = w[index]
      if (word == "after" or word == "before") and w[index + 1] then
        cond[word] = w[index + 1]; index = index + 2
      elseif word == "between" and w[index + 1] and w[index + 2] == "and" and w[index + 3] then
        cond.after, cond.before = w[index + 1], w[index + 3]; index = index + 4
      elseif word == "on" and w[index + 1] then
        cond.days = parse_days(w[index + 1]); index = index + 2
      else
        return nil, "a time window is \"after HH:MM before HH:MM [on mon,fri]\", got " .. word
      end
    end
    return cond
  end
  local root, path = path_of(w[1] or "")
  if root then
    local op = w[2] or "exists"
    if op == "=" then op = "==" elseif op == "!=" then op = "~=" end
    if Eval.OPS[op] == nil then return nil, "unknown op " .. tostring(op) end
    local cond = { [root] = path, op = op }
    if w[3] then cond.value = Build.value(table.concat(w, " ", 3)) end
    return cond
  end
  return nil, "a condition is \"state.x == v\", \"fact.payload.y > 3\" or \"after 22:00 before 06:00\": "
    .. string.format("%q", tostring(text))
end

--- One action from text. Returns the action, or nil and why.
function Build.action(text)
  if type(text) == "table" then return Eval.plain(text) end
  local w = Build.words(tostring(text))
  if not w[1] then return nil, "an action needs a name" end
  local action = { action = w[1] }
  for index = 2, #w do
    local name, value = w[index]:match("^([%w_%.]+)=(.*)$")
    if not name then return nil, "expected name=value, got " .. w[index] end
    action.params = action.params or {}
    action.params[name] = Build.value(value)
  end
  return action
end

--- One flow step from text: "<id> <action> name=value ...". Returns the step, or nil and why.
function Build.step(text)
  if type(text) == "table" then return Eval.plain(text) end
  local w = Build.words(tostring(text))
  if not w[1] or not w[2] then return nil, "a step is \"<id> <action> name=value ...\": " .. string.format("%q", tostring(text)) end
  local step = { id = (w[1]:gsub(":$", "")), ["do"] = w[2] }
  for index = 3, #w do
    local name, value = w[index]:match("^([%w_%.]+)=(.*)$")
    if not name then return nil, "expected name=value, got " .. w[index] end
    step.with = step.with or {}
    step.with[name] = Build.value(value)
  end
  return step
end

local function list_of(value)
  if value == nil then return {} end
  if type(value) == "string" then return { value } end
  if type(value) == "table" and (#value > 0 or next(value) == nil) then return value end
  return { value }
end

--- Build a rule (see the header). Returns rule, problems|nil.
function Build.build(spec, opts)
  local problems = {}
  local function bad(path, why)
    problems[#problems + 1] = { rule = spec.id, code = "bad_text", path = path,
      message = tostring(spec.id or "?") .. " " .. path .. ": " .. tostring(why) }
  end
  local rule = {}
  for key, value in pairs(spec) do
    if key ~= "when" and key ~= "if" and key ~= "then" and key ~= "conditions" and key ~= "actions"
      and key ~= "steps" and key ~= "on_error" then
      rule[key] = Eval.plain(value)
    end
  end
  rule.when = {}
  for index, item in ipairs(list_of(spec.when)) do
    local trigger, why = Build.trigger(item)
    if trigger then rule.when[#rule.when + 1] = trigger else bad("when[" .. index .. "]", why) end
  end
  local conds = {}
  for index, item in ipairs(list_of(spec["if"] or spec.conditions)) do
    local cond, why = Build.condition(item)
    if cond then conds[#conds + 1] = cond else bad("if[" .. index .. "]", why) end
  end
  if #conds == 1 then rule["if"] = conds[1] elseif #conds > 1 then rule["if"] = { all = conds } end
  if spec.steps ~= nil then
    for _, key in ipairs({ "steps", "on_error" }) do
      if spec[key] ~= nil then
        rule[key] = {}
        for index, item in ipairs(list_of(spec[key])) do
          local step, why = Build.step(item)
          if step then rule[key][#rule[key] + 1] = step else bad(key .. "[" .. index .. "]", why) end
        end
      end
    end
  else
    rule["then"] = {}
    for index, item in ipairs(list_of(spec["then"] or spec.actions)) do
      local action, why = Build.action(item)
      if action then rule["then"][#rule["then"] + 1] = action else bad("then[" .. index .. "]", why) end
    end
  end
  rule = Format.normalize(rule)
  for _, p in ipairs(Format.validate(rule, opts)) do problems[#problems + 1] = p end
  return rule, (#problems > 0) and problems or nil
end

return Build
