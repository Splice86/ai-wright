-- Format: what a rule is, as data. Normalizing a rule to its canonical form, validating it
-- (every problem, with the rule, the path and what is wrong), and writing it as text.
--
-- A rule (JSON-safe; `if` and `then` are written ["if"] and ["then"] in Lua):
--
--   { id = "door_night", name = "Door at night", enabled = true, cooldown = 60,
--     when = { { on = "fact", type = "mqtt", topic = "home/door/front", match = { payload = "open" } } },
--     ["if"] = { after = "22:00", before = "06:00" },
--     ["then"] = { { action = "ui.show_camera", params = { camera = 3 } },
--                  { action = "mqtt.publish", params = { topic = "home/hall/light/set", payload = "ON" } } } }
--
-- Triggers (`when`, a list; any one fires the rule):
--   { on = "fact", type?, topic?, match? }        a fact fed in: type equal, topic an MQTT pattern
--                                                 (+, #), match = { field.path = value | {op, value} }
--   { on = "schedule", at = "22:00", days? }      every day (or listed days) at a time
--   { on = "schedule", every = "5 min" | 300 }    on every multiple of the interval (local time)
--   { on = "threshold", <source>, above | below = n, hysteresis? }   a value crossing a limit
--   { on = "change", <source>, from?, to? }       a value changing (optionally from / to a value)
--   <source> is `value = "state.path"` (the state table), or a fact selector (type?, topic?,
--   match?) with `field = "payload"` (the default) naming the value in the fact.
-- Conditions (`if`, one condition; a list means all of them):
--   { all = {...} }, { any = {...} }, { ["not"] = cond }
--   { fact = "payload.level", op = ">", value = 3 }   { state = "mode", op = "==", value = "away" }
--   ops: == ~= < <= > >= in contains between exists ("between" takes { min, max })
--   { after = "22:00", before = "06:00", days? }      a time-of-day window; after > before crosses midnight
-- Actions (`then`, a list, run in order): { action = "name", params? }. The name must be on the
-- engine's allow-list; params are data, and strings in them may hold {{fact.topic}} etc.
--
-- Optional: name, description, enabled (default true), cooldown (seconds after a fire during
-- which the rule does not fire again), debounce (seconds a trigger must be quiet before the
-- rule fires: each new trigger restarts the wait).
--
-- Boundaries: pure Lua, no love.*. Functions here return new tables; nothing is kept.
local Eval = require("modules.rules.eval")

local Format = {}

Format.TRIGGERS = { "fact", "schedule", "threshold", "change" }
local TRIGGER_KEYS = {
  fact = { on = true, type = true, topic = true, match = true },
  schedule = { on = true, at = true, every = true, days = true },
  threshold = { on = true, value = true, type = true, topic = true, match = true, field = true,
    above = true, below = true, hysteresis = true },
  change = { on = true, value = true, type = true, topic = true, match = true, field = true,
    from = true, to = true },
}
local RULE_KEYS = { id = true, name = true, description = true, enabled = true, when = true,
  ["if"] = true, ["then"] = true, cooldown = true, debounce = true,
  steps = true, on_error = true, concurrency = true, timeout = true }
-- Fields only a flow (a rule with `steps`) has.
local FLOW_KEYS = { "on_error", "concurrency", "timeout" }
local ALIASES = { conditions = "if", actions = "then" }

local copy = Eval.plain
local show = Eval.show

-- -- normalize -------------------------------------------------------------------

local function is_list(value)
  return type(value) == "table" and (#value > 0 or next(value) == nil)
end

local function normalize_condition(cond)
  if type(cond) ~= "table" then return cond end
  if is_list(cond) and #cond > 0 then
    local all = {}
    for index, child in ipairs(cond) do all[index] = normalize_condition(child) end
    return { all = all }
  end
  local out = copy(cond)
  if type(out.all) == "table" then
    for index, child in ipairs(out.all) do out.all[index] = normalize_condition(child) end
  end
  if type(out.any) == "table" then
    for index, child in ipairs(out.any) do out.any[index] = normalize_condition(child) end
  end
  if out["not"] ~= nil then out["not"] = normalize_condition(out["not"]) end
  if (out.fact ~= nil or out.state ~= nil) and out.op == nil then out.op = "==" end
  return out
end

local function normalize_trigger(trigger)
  if type(trigger) ~= "table" then return trigger end
  local out = copy(trigger)
  if out.hysteresis == 0 then out.hysteresis = nil end
  if type(out.match) == "table" and next(out.match) == nil then out.match = nil end
  if out.field == "payload" then out.field = nil end
  return out
end

--- The canonical form of a rule: `when` and `then` are lists, `if` is one condition (a list
--- becomes `all`), `enabled` is a boolean, zero cooldown/debounce/hysteresis and empty
--- tables are left out, a comparison without `op` gets "==", and the aliases `conditions`
--- and `actions` become `if` and `then`. A value that is not a table is returned as is.
function Format.normalize(rule)
  if type(rule) ~= "table" then return rule end
  local out = {}
  for key, value in pairs(rule) do out[ALIASES[key] or key] = copy(value) end
  out.enabled = out.enabled ~= false
  if type(out.when) == "table" and not is_list(out.when) then out.when = { out.when } end
  if type(out.when) == "table" then
    for index, trigger in ipairs(out.when) do out.when[index] = normalize_trigger(trigger) end
  end
  if out["if"] ~= nil then
    out["if"] = normalize_condition(out["if"])
    if type(out["if"]) == "table" and next(out["if"]) == nil then out["if"] = nil end
  end
  local actions = out["then"]
  if type(actions) == "table" and not is_list(actions) then actions = { actions }; out["then"] = actions end
  if type(actions) == "table" then
    for _, action in ipairs(actions) do
      if type(action) == "table" and type(action.params) == "table" and next(action.params) == nil then
        action.params = nil
      end
    end
  end
  if out.steps ~= nil or out.on_error ~= nil then
    local Flow = require("modules.rules.flow")
    if out.steps ~= nil then out.steps = Flow.normalize_steps(out.steps) end
    if out.on_error ~= nil then out.on_error = Flow.normalize_steps(out.on_error) end
    if type(out.on_error) == "table" and next(out.on_error) == nil then out.on_error = nil end
    if out.concurrency == "drop" then out.concurrency = nil end
  end
  if out.cooldown == 0 then out.cooldown = nil end
  if out.debounce == 0 then out.debounce = nil end
  if out.name == "" then out.name = nil end
  if out.description == "" then out.description = nil end
  return out
end

-- -- validate --------------------------------------------------------------------

local function not_data(value, depth)
  local kind = type(value)
  if kind == "function" or kind == "userdata" or kind == "thread" then return kind end
  if kind == "number" and (value ~= value or value == math.huge or value == -math.huge) then
    return "a number that JSON cannot hold"
  end
  if kind == "table" then
    if depth > 16 then return "a table nested too deep" end
    for key, item in pairs(value) do
      if type(key) ~= "string" and type(key) ~= "number" then return "a " .. type(key) .. " key" end
      local bad = not_data(item, depth + 1)
      if bad then return bad end
    end
  end
  return nil
end

local function allowed_set(actions)
  if actions == nil then return nil end
  local set = {}
  if is_list(actions) then
    for _, name in ipairs(actions) do set[name] = true end
  else
    for name, on in pairs(actions) do if on then set[name] = true end end
  end
  return set
end
Format.allowed_set = allowed_set

local function check_days(days, add, path)
  if days == nil then return end
  if not is_list(days) or #days == 0 then
    add("bad_time", path, "days is a list of day names (\"mon\" ... \"sun\")")
    return
  end
  for index, name in ipairs(days) do
    if Eval.DAY_INDEX[name] == nil then
      add("bad_time", path .. "[" .. index .. "]", show(name) .. " is not a day (sun mon tue wed thu fri sat)")
    end
  end
end

local function check_selector(trigger, add, path, required)
  if trigger.type ~= nil and (type(trigger.type) ~= "string" or trigger.type == "") then
    add("bad_trigger", path .. ".type", "type is the fact's type, a string")
  end
  if trigger.topic ~= nil and not Eval.topic_ok(trigger.topic) then
    add("bad_trigger", path .. ".topic", show(trigger.topic) .. " is not a topic pattern (levels a/b, + and a final #)")
  end
  if trigger.match ~= nil then
    if type(trigger.match) ~= "table" or is_list(trigger.match) then
      add("bad_trigger", path .. ".match", "match is { field = value | { op = ..., value = ... } }")
    else
      for _, field in ipairs(Eval.sorted_keys(trigger.match)) do
        local want = trigger.match[field]
        if type(want) == "table" and not is_list(want) then
          if want.op == nil or Eval.OPS[want.op] == nil then
            add("bad_trigger", path .. ".match." .. field, "unknown op " .. show(want.op))
          elseif Eval.OPS[want.op] and want.value == nil then
            add("bad_trigger", path .. ".match." .. field, "op " .. want.op .. " needs a value")
          end
        end
      end
    end
  end
  if required and trigger.type == nil and trigger.topic == nil and trigger.match == nil then
    add("bad_trigger", path, "a fact trigger needs at least one of type, topic, match")
  end
end

local function check_trigger(trigger, add, path)
  if type(trigger) ~= "table" then add("bad_trigger", path, "a trigger is a table { on = ... }"); return end
  local on = trigger.on
  local keys = TRIGGER_KEYS[on]
  if not keys then
    add("bad_trigger", path .. ".on", "unknown trigger " .. show(on) .. " (fact, schedule, threshold, change)")
    return
  end
  for _, key in ipairs(Eval.sorted_keys(trigger)) do
    if not keys[key] then add("unknown_field", path .. "." .. tostring(key), "a " .. on .. " trigger has no field " .. tostring(key)) end
  end
  if on == "fact" then
    check_selector(trigger, add, path, true)
  elseif on == "schedule" then
    if (trigger.at == nil) == (trigger.every == nil) then
      add("bad_schedule", path, "a schedule has one of at = \"HH:MM\" or every = interval")
    elseif trigger.at ~= nil then
      local ok, why = Eval.parse_clock(trigger.at)
      if not ok then add("bad_time", path .. ".at", why) end
      check_days(trigger.days, add, path .. ".days")
    else
      local ok, why = Eval.parse_every(trigger.every)
      if not ok then add("bad_schedule", path .. ".every", why) end
      if trigger.days ~= nil then add("bad_schedule", path .. ".days", "days go with at, not every") end
    end
  else
    if trigger.value ~= nil then
      if type(trigger.value) ~= "string" or trigger.value == "" then
        add("bad_trigger", path .. ".value", "value is a state path, a string")
      end
      if trigger.type or trigger.topic or trigger.match or trigger.field then
        add("bad_trigger", path, "a " .. on .. " trigger watches a state value or facts, not both")
      end
    else
      check_selector(trigger, add, path, false)
      if trigger.type == nil and trigger.topic == nil and trigger.match == nil then
        add("bad_trigger", path, "a " .. on .. " trigger needs value = \"state.path\" or a fact selector (type, topic, match)")
      end
      if trigger.field ~= nil and (type(trigger.field) ~= "string" or trigger.field == "") then
        add("bad_trigger", path .. ".field", "field is a path in the fact, a string")
      end
    end
    if on == "threshold" then
      if (trigger.above == nil) == (trigger.below == nil) then
        add("bad_trigger", path, "a threshold has one of above = n or below = n")
      elseif type(trigger.above or trigger.below) ~= "number" then
        add("bad_trigger", path .. (trigger.above ~= nil and ".above" or ".below"), "the limit is a number")
      end
      if trigger.hysteresis ~= nil and (type(trigger.hysteresis) ~= "number" or trigger.hysteresis < 0) then
        add("bad_trigger", path .. ".hysteresis", "hysteresis is a number, 0 or more")
      end
    end
  end
end

local function check_condition(cond, add, path, depth)
  if type(cond) ~= "table" then add("bad_condition", path, "a condition is a table"); return end
  if depth > 32 then add("bad_condition", path, "conditions nested too deep"); return end
  local function only(allowed)
    for _, key in ipairs(Eval.sorted_keys(cond)) do
      if not allowed[key] then add("unknown_field", path .. "." .. tostring(key), "unexpected field " .. tostring(key)) end
    end
  end
  if cond.all ~= nil or cond.any ~= nil then
    local key = cond.all ~= nil and "all" or "any"
    only({ [key] = true })
    local list = cond[key]
    if not is_list(list) then add("bad_condition", path .. "." .. key, key .. " is a list of conditions"); return end
    for index, child in ipairs(list) do check_condition(child, add, path .. "." .. key .. "[" .. index .. "]", depth + 1) end
    return
  end
  if cond["not"] ~= nil then
    only({ ["not"] = true })
    check_condition(cond["not"], add, path .. ".not", depth + 1)
    return
  end
  if cond.after ~= nil or cond.before ~= nil or cond.days ~= nil then
    only({ after = true, before = true, days = true })
    for _, key in ipairs({ "after", "before" }) do
      if cond[key] ~= nil then
        local ok, why = Eval.parse_clock(cond[key])
        if not ok then add("bad_time", path .. "." .. key, why) end
      end
    end
    check_days(cond.days, add, path .. ".days")
    return
  end
  if cond.fact ~= nil or cond.state ~= nil or cond.step ~= nil then
    local key = cond.step ~= nil and "step" or (cond.fact ~= nil and "fact" or "state")
    only({ [key] = true, op = true, value = true })
    if type(cond[key]) ~= "string" or cond[key] == "" then
      add("bad_condition", path .. "." .. key, key .. " is a path, a string")
    end
    local op = cond.op or "=="
    if Eval.OPS[op] == nil then
      add("bad_condition", path .. ".op", "unknown op " .. show(op) .. " (" .. table.concat(Eval.OP_LIST, " ") .. ")")
    elseif Eval.OPS[op] and cond.value == nil then
      add("bad_condition", path .. ".value", "op " .. op .. " needs a value")
    elseif op == "between" and not (is_list(cond.value) and type(cond.value[1]) == "number" and type(cond.value[2]) == "number") then
      add("bad_condition", path .. ".value", "between takes { min, max }")
    elseif op == "in" and not is_list(cond.value) then
      add("bad_condition", path .. ".value", "in takes a list")
    end
    return
  end
  add("bad_condition", path, "a condition is all/any/not, fact/state with op and value, or after/before/days")
end
Format.check_condition = check_condition

-- `extra` (optional) is a set of more roots allowed (a flow step's steps, run, error);
-- `seen(expr, path)` (optional) is told of every placeholder.
local function check_templates(value, add, path, extra, seen)
  if type(value) == "table" then
    for _, key in ipairs(Eval.sorted_keys(value)) do check_templates(value[key], add, path .. "." .. tostring(key), extra, seen) end
  elseif type(value) == "string" then
    for _, expr in ipairs(Eval.placeholders(value)) do
      local root = expr:match("^([%w_]+)")
      if not root or not (Eval.TEMPLATE_ROOTS[root] or (extra and extra[root])) then
        add("bad_template", path, "{{" .. expr .. "}} names nothing (fact, state, value, previous, rule, trigger, time, day, now"
          .. (extra and ", steps, run, error" or "") .. ")")
      elseif seen then
        seen(expr, path)
      end
    end
  end
end
Format.check_templates = check_templates

--- Every problem with one rule, as { rule, code, path, message }. opts.actions is the
--- allow-list (a list of names, or a set); without it action names are not checked.
--- Codes: shape, missing_field, unknown_field, bad_trigger, bad_schedule, bad_time,
--- bad_condition, bad_action, unknown_action, bad_template, not_data.
function Format.validate(rule, opts)
  opts = opts or {}
  local problems = {}
  local id = type(rule) == "table" and rule.id or nil
  local label = type(id) == "string" and id or "?"
  local function add(code, path, message)
    problems[#problems + 1] = { rule = id, code = code, path = path,
      message = label .. (path ~= "" and (" " .. path) or "") .. ": " .. message }
  end
  if type(rule) ~= "table" then add("shape", "", "a rule is a table"); return problems end
  local bad = not_data(rule, 0)
  if bad then add("not_data", "", "a rule is plain data; found " .. bad); return problems end
  rule = Format.normalize(rule)
  if type(id) ~= "string" or not id:match("^[%w_%.%-]+$") then
    add("missing_field", "id", "a rule needs an id (letters, digits, _ . -)")
  end
  for _, key in ipairs(Eval.sorted_keys(rule)) do
    if not RULE_KEYS[key] then add("unknown_field", tostring(key), "a rule has no field " .. tostring(key)) end
  end
  for _, key in ipairs({ "name", "description" }) do
    if rule[key] ~= nil and type(rule[key]) ~= "string" then add("shape", key, key .. " is text") end
  end
  for _, key in ipairs({ "cooldown", "debounce" }) do
    if rule[key] ~= nil and (type(rule[key]) ~= "number" or rule[key] < 0) then
      add("shape", key, key .. " is seconds, 0 or more")
    end
  end
  if type(rule.when) ~= "table" or #rule.when == 0 then
    add("missing_field", "when", "a rule needs at least one trigger in when")
  else
    for index, trigger in ipairs(rule.when) do check_trigger(trigger, add, "when[" .. index .. "]") end
  end
  if rule["if"] ~= nil then check_condition(rule["if"], add, "if", 0) end
  local allowed = allowed_set(opts.actions)
  if rule.steps ~= nil then
    if rule["then"] ~= nil then add("shape", "then", "a flow has steps instead of then, not both") end
    require("modules.rules.flow").validate(rule, add, opts)
    return problems
  end
  for _, key in ipairs(FLOW_KEYS) do
    if rule[key] ~= nil then add("unknown_field", key, key .. " belongs to a flow (a rule with steps)") end
  end
  if type(rule["then"]) ~= "table" or #rule["then"] == 0 then
    add("missing_field", "then", "a rule needs at least one action in then (or steps, for a flow)")
  else
    for index, action in ipairs(rule["then"]) do
      local path = "then[" .. index .. "]"
      if type(action) ~= "table" or type(action.action) ~= "string" or action.action == "" then
        add("bad_action", path, "an action is { action = \"name\", params = {...} }")
      else
        for _, key in ipairs(Eval.sorted_keys(action)) do
          if key ~= "action" and key ~= "params" then add("unknown_field", path .. "." .. tostring(key), "an action has no field " .. tostring(key)) end
        end
        if allowed and not allowed[action.action] then
          add("unknown_action", path, "action " .. action.action .. " is not on the allow-list")
        end
        if action.params ~= nil and (type(action.params) ~= "table" or (is_list(action.params) and #action.params > 0)) then
          add("bad_action", path .. ".params", "params is a table of names to values")
        elseif action.params ~= nil then
          check_templates(action.params, add, path .. ".params")
        end
      end
    end
  end
  return problems
end

--- Validate a list of rules: each rule's problems, and ids used twice.
function Format.validate_all(rules, opts)
  local problems, seen = {}, {}
  if type(rules) ~= "table" then
    return { { code = "shape", path = "", message = "rules are a list" } }
  end
  for _, rule in ipairs(rules) do
    for _, p in ipairs(Format.validate(rule, opts)) do problems[#problems + 1] = p end
    local id = type(rule) == "table" and rule.id
    if type(id) == "string" then
      if seen[id] then
        problems[#problems + 1] = { rule = id, code = "duplicate_id", path = "id", message = id .. ": two rules have this id" }
      end
      seen[id] = true
    end
  end
  return problems
end

--- One line per problem.
function Format.format_problems(problems)
  local lines = {}
  for index, p in ipairs(problems or {}) do lines[index] = p.code .. ": " .. p.message end
  return table.concat(lines, "\n")
end

-- -- text ------------------------------------------------------------------------

local function selector_text(trigger)
  local parts = {}
  if trigger.type then parts[#parts + 1] = trigger.type end
  if trigger.topic then parts[#parts + 1] = trigger.topic end
  for _, field in ipairs(Eval.sorted_keys(trigger.match or {})) do
    local want = trigger.match[field]
    if type(want) == "table" and not is_list(want) then
      parts[#parts + 1] = field .. " " .. tostring(want.op) .. (want.value ~= nil and (" " .. show(want.value)) or "")
    else
      parts[#parts + 1] = field .. " == " .. show(want)
    end
  end
  return table.concat(parts, " ")
end

local function source_text(trigger)
  if trigger.value then return "state." .. trigger.value end
  return "fact " .. selector_text(trigger) .. " ." .. (trigger.field or "payload")
end

--- A trigger as text: "fact mqtt home/door/front payload == \"open\"", "every day at 22:00".
function Format.trigger_text(trigger)
  if type(trigger) ~= "table" then return tostring(trigger) end
  local on = trigger.on
  if on == "fact" then return "fact " .. selector_text(trigger) end
  if on == "schedule" then
    if trigger.every ~= nil then
      return "every " .. (type(trigger.every) == "number" and (show(trigger.every) .. " s") or tostring(trigger.every))
    end
    if trigger.days then return "at " .. tostring(trigger.at) .. " on " .. table.concat(trigger.days, ",") end
    return "every day at " .. tostring(trigger.at)
  end
  if on == "threshold" then
    local h = trigger.hysteresis or 0
    if trigger.above ~= nil then
      return string.format("%s rises above %s%s", source_text(trigger), show(trigger.above),
        h > 0 and (" (re-arms at " .. show(trigger.above - h) .. ")") or "")
    end
    return string.format("%s falls below %s%s", source_text(trigger), show(trigger.below),
      h > 0 and (" (re-arms at " .. show((trigger.below or 0) + h) .. ")") or "")
  end
  if on == "change" then
    local text = source_text(trigger) .. " changes"
    if trigger.from ~= nil then text = text .. " from " .. show(trigger.from) end
    if trigger.to ~= nil then text = text .. " to " .. show(trigger.to) end
    return text
  end
  return "trigger " .. show(on)
end

--- A condition as text: "all(time 22:00-06:00, state.mode == \"away\")".
function Format.condition_text(cond)
  if type(cond) ~= "table" then return tostring(cond) end
  local function list(items)
    local parts = {}
    for index, child in ipairs(items or {}) do parts[index] = Format.condition_text(child) end
    return table.concat(parts, ", ")
  end
  if cond.all then return "all(" .. list(cond.all) .. ")" end
  if cond.any then return "any(" .. list(cond.any) .. ")" end
  if cond["not"] then return "not(" .. Format.condition_text(cond["not"]) .. ")" end
  if cond.after or cond.before or cond.days then
    local text = "time " .. (cond.after or "00:00") .. "-" .. (cond.before or "24:00")
    if cond.days then text = text .. " on " .. table.concat(cond.days, ",") end
    return text
  end
  local root = cond.step ~= nil and ("steps." .. tostring(cond.step))
    or cond.fact ~= nil and ("fact." .. tostring(cond.fact)) or ("state." .. tostring(cond.state))
  local op = cond.op or "=="
  if op == "exists" then return root .. " exists" end
  return root .. " " .. op .. " " .. show(cond.value)
end

--- An action as text: "ui.show_camera {camera=3}".
function Format.action_text(action)
  if type(action) ~= "table" then return tostring(action) end
  if action.params and next(action.params) ~= nil then
    return tostring(action.action) .. " " .. show(action.params)
  end
  return tostring(action.action)
end

--- One rule on one line, for an agent's context or a log.
function Format.rule_text(rule)
  rule = Format.normalize(rule)
  local flags = { rule.enabled and "on" or "off" }
  if rule.cooldown then flags[#flags + 1] = "cooldown " .. show(rule.cooldown) .. " s" end
  if rule.debounce then flags[#flags + 1] = "debounce " .. show(rule.debounce) .. " s" end
  local whens, thens = {}, {}
  for index, trigger in ipairs(rule.when or {}) do whens[index] = Format.trigger_text(trigger) end
  for index, action in ipairs(rule["then"] or {}) do thens[index] = Format.action_text(action) end
  if rule.steps then thens = { require("modules.rules.flow").steps_text(rule.steps) } end
  local text = string.format("%s%s [%s]: when %s", tostring(rule.id),
    rule.name and (" " .. show(rule.name)) or "", table.concat(flags, ", "), table.concat(whens, " or "))
  if rule["if"] then text = text .. " if " .. Format.condition_text(rule["if"]) end
  if rule.steps then
    text = text .. " steps " .. thens[1]
    if rule.on_error then text = text .. " on error " .. require("modules.rules.flow").steps_text(rule.on_error) end
    return text
  end
  return text .. " then " .. table.concat(thens, "; ")
end

--- A rule set as text: a count, then one line per rule, then any problems.
function Format.describe(rules, opts)
  rules = rules or {}
  local lines = { string.format("%d rule%s", #rules, #rules == 1 and "" or "s") }
  for index, rule in ipairs(rules) do lines[#lines + 1] = index .. ". " .. Format.rule_text(rule) end
  local problems = Format.validate_all(rules, opts)
  if #problems > 0 then
    lines[#lines + 1] = "problems:"
    for _, p in ipairs(problems) do lines[#lines + 1] = "  " .. p.code .. ": " .. p.message end
  end
  return table.concat(lines, "\n")
end

return Format
