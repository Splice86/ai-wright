-- modules/core/shots.lua -- take a screenshot at chosen activations, automatically. Optional, and off by default.
--
-- Reading a report tells an agent *what* happened; a picture tells it what the user would have *seen*, and the
-- two disagree more often than anyone expects (a click that "succeeded" on a button that was clipped). But a
-- screenshot per step is noise and time, so which steps are photographed is the plan's choice, in four sizes:
--
--   none         the default. No `screenshots` in the plan, nothing is written.
--   one          mark that step: { "action": "click", "target": "#save", "shot": true }
--   a set        { "screenshots": { "dir": "/abs", "on": ["menu", "click", 7] } }
--                names are actions, numbers are step numbers, "failed" is the step that failed
--   all          { "screenshots": { "dir": "/abs", "on": "all" } }
--
-- and a command line that applies the same to a plan that does not mention it, so an existing plan can be
-- photographed without editing it:
--
--   --shots DIR  [--shots-on all|failed|none|click,menu,7]  [--shots-when after|before|both]
--
-- "ALL" MEANS THE STEPS THAT TRIGGER SOMETHING: the input actions in `shots.TRIGGERS` (click, type, key, menu,
-- press, launch, ...). It leaves out `check`, `note`, `wait` and `shot`, which change nothing on screen, and
-- an agent that wants a picture of a check names it: `"on": ["all", "check"]`.
--
-- `when` is `after` (the default: what the step did), `before` (what it acted on) or `both`.
--
-- A per-step `"shot"` beats the plan: `true` (or a label, which names the file) photographs it whatever `on`
-- says, `false` skips it. The picture is of the window the step ran in: the parent, or its `window`.
--
-- Files are `DIR/007-click-save.png`, `DIR/007-before-click-save.png`: the step number first, so they sort in
-- the order things happened. This module only *decides* and *names*; `drive.lua` takes the pictures.
--
-- A picture that could not be taken does not fail the plan: it is diagnostics, and a diagnostic that can
-- fail a passing run is one nobody turns on. The step's entry carries `shot_error` instead, and the log a
-- `shot` warning.

local fileio = require("modules.core.fileio")

local shots = {}

--- The actions "all" covers: the ones that make something happen in a window.
shots.TRIGGERS = {
  click = true, click_at = true, move = true, type = true, key = true, scroll = true, drag = true,
  focus = true, tap = true, press = true, set_value = true, increment = true, decrement = true,
  menu = true, menus = true, launch = true,
  touch_drag = true, swipe = true, long_press = true, pinch = true, rotate = true,
}

shots.WHEN = { after = true, before = true, both = true }

local function empty_policy(dir, when)
  return { dir = dir, when = when or "after", actions = {}, indexes = {}, all = false, failed = false }
end

--- Is anything selected by the policy itself (an explicit per-step `shot` aside)?
function shots.enabled(policy)
  return policy.all or policy.failed or next(policy.actions) ~= nil or next(policy.indexes) ~= nil
end

--- Read a `screenshots` object into a policy. Returns the policy, or nil and why.
---   { dir = "/abs", on = "all" | "failed" | "none" | { "click", "menu", 7, "failed" }, when = "after" }
function shots.policy(spec)
  if spec == nil or spec == false then return empty_policy() end
  if type(spec) ~= "table" then
    return nil, "`screenshots` must be an object: { \"dir\": ..., \"on\": ..., \"when\": ... }"
  end
  local policy = empty_policy(spec.dir, spec.when)
  if not shots.WHEN[policy.when] then
    return nil, "screenshots.when must be after, before or both, not " .. tostring(policy.when)
  end
  local on = spec.on
  if on == nil or on == false or on == "none" then
    -- nothing selected
  elseif on == "all" then
    policy.all = true
  elseif on == "failed" then
    policy.failed = true
  elseif type(on) == "table" then
    for _, item in ipairs(on) do
      if type(item) == "number" then policy.indexes[item] = true
      elseif item == "all" then policy.all = true
      elseif item == "failed" then policy.failed = true
      elseif type(item) == "string" then policy.actions[item] = true
      else return nil, "screenshots.on holds action names and step numbers, not " .. type(item) end
    end
  else
    return nil, "screenshots.on must be \"all\", \"failed\", \"none\", or a list of action names and step numbers"
  end
  if policy.dir ~= nil and not fileio.is_absolute(policy.dir) then
    return nil, "screenshots.dir must be an absolute path, got " .. tostring(policy.dir)
  end
  if shots.enabled(policy) and policy.dir == nil then
    return nil, "screenshots.on is set but screenshots.dir is not: where should the pictures go?"
  end
  return policy
end

--- The command-line form: `--shots DIR --shots-on all|failed|none|click,menu,7 --shots-when after`.
--- Returns a `screenshots` object, or nil when `--shots` was not given. `argv` is the argument list.
function shots.from_args(argv)
  local function option(name)
    local found = nil
    for index, value in ipairs(argv or {}) do
      if value == name and argv[index + 1] ~= nil then found = argv[index + 1] end
    end
    return found
  end
  local dir = option("--shots")
  if dir == nil then return nil end
  local on = option("--shots-on") or "all"
  if on ~= "all" and on ~= "failed" and on ~= "none" then
    local list = {}
    for item in on:gmatch("[^,]+") do list[#list + 1] = tonumber(item) or item end
    on = list
  end
  return { dir = dir, on = on, when = option("--shots-when") }
end

--- Plan and command line together: the command line wins, field by field, so `--shots-on none` silences a plan.
function shots.merge(plan_spec, cli_spec)
  if cli_spec == nil then return plan_spec end
  local merged = {}
  for key, value in pairs(plan_spec or {}) do merged[key] = value end
  for key, value in pairs(cli_spec) do merged[key] = value end
  return merged
end

local function selected(policy, index, action)
  return policy.indexes[index] == true or policy.actions[action] == true
    or (policy.all and shots.TRIGGERS[action] == true) or false
end

--- Should a picture be taken BEFORE this step runs? `step.shot` is `true`, `false`, a label, or nil.
function shots.before(policy, index, step)
  if step.shot ~= nil then return false end
  return policy.when ~= "after" and selected(policy, index, step.action)
end

--- ... and AFTER it ran, with the result `ok`.
function shots.after(policy, index, step, ok)
  if step.shot == false then return false end
  if step.shot ~= nil then return true end
  if policy.when ~= "before" and selected(policy, index, step.action) then return true end
  return policy.failed and not ok
end

local function slug(text)
  local out = tostring(text):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  return (out:sub(1, 40):gsub("%-+$", ""))
end

--- The file for one picture: `DIR/007-before-click-save.png`. A string `step.shot` is the label and replaces
--- the description, so `"shot": "after-login"` gives `007-after-login.png`.
function shots.path(policy, index, phase, step)
  local parts = { string.format("%03d", index) }
  if phase == "before" then parts[#parts + 1] = "before" end
  if type(step.shot) == "string" and step.shot ~= "" then
    parts[#parts + 1] = slug(step.shot)
  else
    parts[#parts + 1] = slug(step.action or "step")
    if step.window then parts[#parts + 1] = slug(step.window) end
    local what = step.target or step.text or step.key or step.path
    if type(what) == "table" then what = table.concat(what, "-") end
    if what and slug(what) ~= "" then parts[#parts + 1] = slug(what) end
  end
  return (policy.dir:gsub("[/\\]+$", "")) .. "/" .. table.concat(parts, "-") .. ".png"
end

return shots
