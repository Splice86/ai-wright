-- Flow: the step format. A flow is a rule whose `then` is a pipeline of steps instead of a
-- list of fire-and-forget actions: each step names an action from a registry
-- (`modules.rules.actions`), runs (possibly for seconds, on a worker), and its output feeds
-- the steps after it through templates. The runner (`modules.rules.runner`) runs them.
--
--   { id = "site", name = "Is the site clear?",
--     when = { { on = "fact", type = "ui", match = { action = "press", id = "site" } } },
--     steps = {
--       { id = "snap", ["do"] = "camera.snapshot", with = { camera = "site", width = 640 } },
--       { id = "ask", ["do"] = "llm.ask", with = { prompt = "Is there a car? yes or no.", image = "{{steps.snap.image}}" } },
--       { id = "show", ["do"] = "ui.notify", with = { text = "{{steps.ask.text}}" } },
--     },
--     on_error = { { id = "oops", ["do"] = "ui.notify", with = { text = "Failed: {{error.message}}" } } },
--     concurrency = "drop", timeout = 60 }
--
-- A step: { id, do, with?, if?, timeout?, continue?, name? }. `action` is accepted for `do`
-- and `params` for `with` (Lua makes `do` a keyword: write ["do"]). A parallel group is
-- { id, parallel = { step, step, ... }, if?, timeout? }: its steps start together and the
-- group ends when all have; its timeout caps each of its steps' (so the group ends within it),
-- and when one fails the steps after it are not started and those running are cancelled. `if` is a rule condition, which in a step may also read
-- { step = "ask.data.car", op = "==", value = true }. `continue = true`: a failure of this
-- step is recorded and the run goes on.
--
-- Flow fields (beside a rule's id, name, when, if, cooldown, debounce, enabled):
--   steps (required), on_error (steps run when a step fails; {{error.step}},
--   {{error.message}}, {{error.code}}), concurrency ("drop" (default): a trigger while it
--   runs is ignored; "queue": it runs after; "restart": the running one is cancelled;
--   "parallel": both run, up to the runner's max_parallel (8)), timeout (seconds per step,
--   default 60).
--
-- Boundaries: pure Lua, no love.*. Called by `modules.rules.format`; returns new tables.
local Eval = require("modules.rules.eval")

local Flow = {}

Flow.CONCURRENCY = { drop = true, queue = true, restart = true, parallel = true }
Flow.DEFAULT_TIMEOUT = 60
local STEP_KEYS = { id = true, ["do"] = true, with = true, ["if"] = true, timeout = true, continue = true, name = true }
local GROUP_KEYS = { id = true, parallel = true, ["if"] = true, timeout = true, name = true }
local ALIASES = { action = "do", params = "with" }

local function is_list(value)
  return type(value) == "table" and (#value > 0 or next(value) == nil)
end

local function normalize_step(step)
  if type(step) ~= "table" then return step end
  local out = {}
  for key, value in pairs(step) do out[ALIASES[key] or key] = Eval.plain(value) end
  if type(out.with) == "table" and next(out.with) == nil then out.with = nil end
  if out.continue == false then out.continue = nil end
  if out.name == "" then out.name = nil end
  if out["if"] ~= nil then
    local Format = require("modules.rules.format")
    -- Format.normalize's condition rules, through a throwaway rule.
    out["if"] = Format.normalize({ ["if"] = out["if"] })["if"]
  end
  if type(out.parallel) == "table" then
    for index, child in ipairs(out.parallel) do out.parallel[index] = normalize_step(child) end
  end
  return out
end

--- Steps in canonical form: aliases resolved, empty `with` left out. One step table alone
--- becomes a list of one.
function Flow.normalize_steps(steps)
  if type(steps) ~= "table" then return steps end
  if not is_list(steps) then steps = { steps } end
  local out = {}
  for index, step in ipairs(steps) do out[index] = normalize_step(step) end
  return out
end

-- What the validator knows of an action name: its spec, nil (not checked), or false and why.
local function lookup(registry, name)
  if registry == nil then return nil end
  if type(registry.spec) == "function" then
    local spec = registry:spec(name)
    if spec then return spec end
    return false, registry.missing and registry:missing(name) or nil
  end
  local set = require("modules.rules.format").allowed_set(registry)
  if set[name] then return {} end
  return false
end

local function first_segment(expr)
  return expr:match("^steps%.([%w_%-]+)")
end

--- Add every problem with a flow's steps through `add(code, path, message)`. opts.steps is
--- the action registry (or a list of names); without it action names are not checked.
function Flow.validate(rule, add, opts)
  local Format = require("modules.rules.format")
  if rule.concurrency ~= nil and not Flow.CONCURRENCY[rule.concurrency] then
    add("shape", "concurrency", "concurrency is drop, queue, restart or parallel, not " .. Eval.show(rule.concurrency))
  end
  if rule.timeout ~= nil and (type(rule.timeout) ~= "number" or rule.timeout <= 0) then
    add("shape", "timeout", "timeout is seconds per step, more than 0")
  end
  local ids = {}
  local function check_list(list, path, known)
    if not is_list(list) or #list == 0 then
      add("missing_field", path, path == "steps" and "a flow needs at least one step" or (path .. " is a list of steps"))
      return
    end
    local function check_step(step, where, group_known, in_group)
      if type(step) ~= "table" then add("bad_step", where, "a step is a table { id, do, with }"); return end
      if type(step.id) ~= "string" or not step.id:match("^[%w_%-]+$") then
        add("bad_step", where .. ".id", "a step needs an id (letters, digits, _ -)")
      elseif ids[step.id] then
        add("duplicate_step", where .. ".id", "two steps have the id " .. step.id)
      else
        ids[step.id] = true
      end
      local label = where .. (type(step.id) == "string" and (" (" .. step.id .. ")") or "")
      local function refs(expr, at)
        local name = first_segment(expr)
        if expr:match("^steps") and not name then
          add("bad_template", at, "{{" .. expr .. "}} names no step: write {{steps.<id>.<field>}}")
        elseif name and not group_known[name] then
          add("bad_template", at, "{{" .. expr .. "}} reads step " .. name .. ", which does not run before " .. tostring(step.id))
        end
      end
      if step["if"] ~= nil then
        Format.check_condition(step["if"], add, label .. ".if", 0)
        local function walk(cond)
          if type(cond) ~= "table" then return end
          if type(cond.step) == "string" then
            local name = cond.step:match("^([%w_%-]+)")
            if not (name and group_known[name]) then
              add("bad_condition", label .. ".if", "step." .. cond.step .. " reads a step that does not run before " .. tostring(step.id))
            end
          end
          for _, child in ipairs(cond.all or cond.any or {}) do walk(child) end
          if cond["not"] then walk(cond["not"]) end
        end
        walk(step["if"])
      end
      if step.timeout ~= nil and (type(step.timeout) ~= "number" or step.timeout <= 0) then
        add("shape", label .. ".timeout", "timeout is seconds, more than 0")
      end
      if step.parallel ~= nil then
        for _, key in ipairs(Eval.sorted_keys(step)) do
          if not GROUP_KEYS[key] then add("unknown_field", label .. "." .. tostring(key), "a parallel group has no field " .. tostring(key)) end
        end
        if in_group then add("bad_step", label, "a parallel group cannot hold another"); return end
        if not is_list(step.parallel) or #step.parallel == 0 then
          add("bad_step", label .. ".parallel", "parallel is a list of steps")
          return
        end
        for index, child in ipairs(step.parallel) do
          check_step(child, label .. ".parallel[" .. index .. "]", group_known, true)
        end
        return
      end
      for _, key in ipairs(Eval.sorted_keys(step)) do
        if not STEP_KEYS[key] then add("unknown_field", label .. "." .. tostring(key), "a step has no field " .. tostring(key)) end
      end
      if type(step["do"]) ~= "string" or step["do"] == "" then
        add("bad_step", label .. ".do", "a step names its action in do = \"name\"")
        return
      end
      if step.with ~= nil and (type(step.with) ~= "table" or (is_list(step.with) and #step.with > 0)) then
        add("bad_step", label .. ".with", "with is a table of names to values")
        return
      end
      Format.check_templates(step.with or {}, add, label .. ".with", Eval.STEP_TEMPLATE_ROOTS, refs)
      local spec, why = lookup(opts.steps, step["do"])
      if spec == false then
        add("unknown_action", label .. ".do", "action " .. step["do"] .. " is not registered"
          .. (why and (": " .. why) or ""))
      elseif spec and type(spec.inputs) == "table" then
        local with = step.with or {}
        for _, name in ipairs(Eval.sorted_keys(spec.inputs)) do
          local input = spec.inputs[name]
          if type(input) == "table" and input.required and with[name] == nil then
            add("missing_input", label .. ".with." .. name, step["do"] .. " needs " .. name)
          end
        end
        if not spec.open_inputs then
          for _, name in ipairs(Eval.sorted_keys(with)) do
            if spec.inputs[name] == nil then
              add("unknown_input", label .. ".with." .. tostring(name), step["do"] .. " takes no input " .. tostring(name)
                .. " (it takes " .. table.concat(Eval.sorted_keys(spec.inputs), ", ") .. ")")
            end
          end
        end
      end
    end
    for index, step in ipairs(list) do
      local where = path .. "[" .. index .. "]"
      check_step(step, where, known, false)
      if type(step) == "table" then
        local after = {}
        for name in pairs(known) do after[name] = true end
        if type(step.id) == "string" then after[step.id] = true end
        for _, child in ipairs(type(step.parallel) == "table" and step.parallel or {}) do
          if type(child) == "table" and type(child.id) == "string" then after[child.id] = true end
        end
        known = after
      end
    end
    return known
  end
  local known = check_list(rule.steps, "steps", {}) or {}
  if rule.on_error ~= nil then check_list(rule.on_error, "on_error", known) end
end

--- One step as short text: "snap camera.snapshot {camera=\"site\"}".
function Flow.step_text(step)
  if type(step) ~= "table" then return tostring(step) end
  local text
  if step.parallel then
    local parts = {}
    for index, child in ipairs(step.parallel) do parts[index] = Flow.step_text(child) end
    text = tostring(step.id) .. " [" .. table.concat(parts, " | ") .. "]"
  else
    text = tostring(step.id) .. " " .. tostring(step["do"])
    if step.with and next(step.with) ~= nil then text = text .. " " .. Eval.show(step.with) end
  end
  if step["if"] then text = text .. " if " .. require("modules.rules.format").condition_text(step["if"]) end
  return text
end

--- Steps as one line: "snap camera.snapshot -> ask llm.ask -> show ui.notify" (no params).
function Flow.steps_text(steps)
  local parts = {}
  for index, step in ipairs(steps or {}) do
    if type(step) == "table" and step.parallel then
      local inner = {}
      for i, child in ipairs(step.parallel) do inner[i] = tostring(child.id) .. " " .. tostring(child["do"]) end
      parts[index] = "[" .. table.concat(inner, " | ") .. "]"
    elseif type(step) == "table" then
      parts[index] = tostring(step.id) .. " " .. tostring(step["do"]) .. (step["if"] and " (if)" or "")
    end
  end
  return table.concat(parts, " -> ")
end

return Flow
