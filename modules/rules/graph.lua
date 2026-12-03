-- Graph: rules as node graphs, both ways, so a rule can be shown and edited in the
-- `modules.nodegraph` editor and an agent can write either form.
--
--   local RulesGraph = require("modules.rules.graph")
--   local types = RulesGraph.types()                    -- the node types, from node_types/*.lua
--   local graph = RulesGraph.to_graph(rule, types)      -- laid out, validated
--   local again, problems = RulesGraph.from_graph(graph, types)   -- the same rule (canonical)
--
-- The shape: trigger nodes (`trigger_fact`, `trigger_schedule`, `trigger_threshold`,
-- `trigger_change`) wire their `fire` into the `rule` node's `when` (in wire order: the
-- trigger order). Condition nodes (`compare`, `time`, and `and` / `or` / `not` over them)
-- wire one `ok` into `rule.if`. `rule.then` starts a chain of `action` nodes, each `next`
-- feeding the following `run`: the chain is the order the actions run in.
--
-- A node param holds text where a value may be of any type: `value`, `from`, `to` and
-- `every` read "away" as the text away, "3" as 3, "true" as true and "[1,2]" as a list
-- (quote text that would read otherwise: "\"3\""). `match` and an action's `params` are JSON
-- objects; `days` is "mon,fri". An empty param means the field is left out.
--
-- A flow (a rule with steps) has a `flow` node instead of `rule`: the same `when` and `if`,
-- and `steps` / `on_error` start chains of `step` nodes (`run` in, `next` out). A `parallel`
-- node's `branches` feed the steps that start together; its `next` goes on after them. Each
-- step's `with` and `if` are JSON params; a data wire `snap.out -> ask.in` is drawn for every
-- earlier step a step's templates read ({{steps.snap.image}}). Data wires are made from the
-- templates and are not read back: the templates are the truth.
--
-- Boundaries: pure Lua, no love.*. Uses modules.nodegraph's public pieces only (Types, Graph,
-- Build). The node type files are data, read with `require`.
local json = require("modules.core.json")
local NodeGraph = require("modules.nodegraph")
local Eval = require("modules.rules.eval")
local Format = require("modules.rules.format")

local RulesGraph = {}

--: The node types the mapping reads and writes, one data file each in node_types/.
RulesGraph.NODE_TYPES = { "rule", "trigger_fact", "trigger_schedule", "trigger_threshold",
  "trigger_change", "compare", "time", "and", "or", "not", "action", "flow", "step", "parallel" }
RulesGraph.PORT_KINDS = { "trigger", "bool", "action", "data" }

--- A modules.nodegraph Types registry with the rule node types (acyclic).
function RulesGraph.types()
  local types = NodeGraph.Types.new({ acyclic = true })
  for _, name in ipairs(RulesGraph.PORT_KINDS) do
    assert(types:kind(name, require("modules.rules.port_kinds." .. name)))
  end
  for _, id in ipairs(RulesGraph.NODE_TYPES) do
    local def, errors = types:add(id, Eval.plain(require("modules.rules.node_types." .. id)))
    assert(def, errors and errors[1] and (id .. ": " .. tostring(errors[1].field) .. " " .. tostring(errors[1].error)))
  end
  return types
end

-- -- param text --------------------------------------------------------------------

local function read_value(text)
  if text == nil or text == "" then return nil end
  local ok, value = pcall(json.decode, text)
  if ok and value ~= nil then return Eval.plain(value) end
  return text
end

local function write_value(value)
  if value == nil then return "" end
  if type(value) == "string" then
    if value ~= "" and read_value(value) == value then return value end
    return json.encode(value)
  end
  return json.encode(value)
end
RulesGraph.read_value, RulesGraph.write_value = read_value, write_value

local function write_object(value)
  if value == nil or (type(value) == "table" and next(value) == nil) then return "" end
  return json.encode(value)
end

local function read_object(text, problem, where)
  if text == nil or text == "" then return nil end
  local ok, value = pcall(json.decode, text)
  if not ok or type(value) ~= "table" then
    problem("bad_param", where .. ": " .. string.format("%q", text) .. " is not a JSON object")
    return nil
  end
  value = Eval.plain(value)
  if next(value) == nil then return nil end
  return value
end

local function write_days(days) return days and table.concat(days, ",") or "" end
local function read_days(text)
  if text == nil or text == "" then return nil end
  local out = {}
  for name in text:gmatch("[^,%s]+") do out[#out + 1] = name end
  return #out > 0 and out or nil
end

local function str(value) if value == nil or value == "" then return nil end return value end
local function num(value) if value == nil or value == 0 then return nil end return value end

-- -- rule -> graph -------------------------------------------------------------------

local function trigger_node(trigger)
  local on = trigger.on
  if on == "fact" then
    return "trigger_fact", { type = trigger.type or "", topic = trigger.topic or "", match = write_object(trigger.match) }
  end
  if on == "schedule" then
    return "trigger_schedule", { at = trigger.at or "", every = write_value(trigger.every), days = write_days(trigger.days) }
  end
  local params = { value = trigger.value or "", type = trigger.type or "", topic = trigger.topic or "",
    match = write_object(trigger.match), field = trigger.field or "" }
  if on == "threshold" then
    params.direction = trigger.above ~= nil and "above" or "below"
    params.limit = trigger.above or trigger.below
    params.hysteresis = trigger.hysteresis or 0
    return "trigger_threshold", params
  end
  params.from, params.to = write_value(trigger.from), write_value(trigger.to)
  return "trigger_change", params
end

--- A rule as a node graph (laid out). Returns graph, problems|nil (the rule's own problems,
--- then any in the graph). `types` defaults to RulesGraph.types().
function RulesGraph.to_graph(rule, types)
  types = types or RulesGraph.types()
  local problems = Format.validate(rule)
  rule = Format.normalize(rule)
  local nodes, wires = {}, {}
  local is_flow = rule.steps ~= nil
  nodes[1] = { id = "rule", type = is_flow and "flow" or "rule", title = rule.name or rule.id,
    params = { id = rule.id or "", name = rule.name or "", description = rule.description or "",
      enabled = rule.enabled, cooldown = rule.cooldown or 0, debounce = rule.debounce or 0 } }
  if is_flow then
    nodes[1].params.concurrency = rule.concurrency or "drop"
    nodes[1].params.timeout = rule.timeout or 0
  end
  for index, trigger in ipairs(type(rule.when) == "table" and rule.when or {}) do
    if type(trigger) == "table" then
      local kind, params = trigger_node(trigger)
      local id = "when" .. index
      nodes[#nodes + 1] = { id = id, type = kind, params = params }
      wires[#wires + 1] = id .. ".fire -> rule.when"
    end
  end
  local count = 0
  local function condition(cond)
    count = count + 1
    local id = "if" .. count
    local node = { id = id }
    nodes[#nodes + 1] = node
    local children
    if cond.all then node.type, children = "and", cond.all
    elseif cond.any then node.type, children = "or", cond.any
    elseif cond["not"] then node.type, children = "not", { cond["not"] }
    elseif cond.after or cond.before or cond.days then
      node.type = "time"
      node.params = { after = cond.after or "", before = cond.before or "", days = write_days(cond.days) }
    else
      node.type = "compare"
      node.params = { source = cond.fact ~= nil and "fact" or "state", path = cond.fact or cond.state or "",
        op = cond.op or "==", value = write_value(cond.value) }
    end
    for _, child in ipairs(children or {}) do
      if type(child) == "table" then
        local child_id = condition(child)
        wires[#wires + 1] = child_id .. ".ok -> " .. id .. ".in"
      end
    end
    return id
  end
  if type(rule["if"]) == "table" then
    local root = condition(rule["if"])
    wires[#wires + 1] = root .. ".ok -> rule.if"
  end
  if is_flow then
    RulesGraph.step_nodes(rule, nodes, wires)
  end
  local previous = "rule.then"
  for index, action in ipairs((not is_flow and type(rule["then"]) == "table") and rule["then"] or {}) do
    if type(action) == "table" then
      local id = "then" .. index
      nodes[#nodes + 1] = { id = id, type = "action", title = action.action,
        params = { action = action.action or "", params = write_object(action.params) } }
      wires[#wires + 1] = previous .. " -> " .. id .. ".run"
      previous = id .. ".next"
    end
  end
  local graph, graph_problems = NodeGraph.build({ types = types, nodes = nodes, wires = wires })
  for _, p in ipairs(graph_problems or {}) do problems[#problems + 1] = p end
  return graph, (#problems > 0) and problems or nil
end

local function step_node_id(id) return "step_" .. tostring(id) end

-- Every earlier step a step reads: {{steps.<id>...}} in `with`, and step conditions in `if`.
local function step_refs(step)
  local found, list = {}, {}
  local function add(id) if id and not found[id] then found[id] = true; list[#list + 1] = id end end
  local function walk(value)
    if type(value) == "table" then
      for _, key in ipairs(Eval.sorted_keys(value)) do walk(value[key]) end
    elseif type(value) == "string" then
      for _, expr in ipairs(Eval.placeholders(value)) do add(expr:match("^steps%.([%w_%-]+)")) end
    end
  end
  walk(step.with)
  local function cond(c)
    if type(c) ~= "table" then return end
    if type(c.step) == "string" then add(c.step:match("^([%w_%-]+)")) end
    for _, child in ipairs(c.all or c.any or {}) do cond(child) end
    if c["not"] then cond(c["not"]) end
  end
  cond(step["if"])
  return list
end

--- Add a flow's step nodes and wires (the order chains from `rule.steps` and
--- `rule.on_error`, and the data wires) to `nodes` and `wires`.
function RulesGraph.step_nodes(rule, nodes, wires)
  local made, all = {}, {}
  local function step_params(step)
    return { id = step.id or "", ["do"] = step["do"] or "", with = write_object(step.with),
      ["if"] = write_object(step["if"]), timeout = step.timeout or 0, continue = step.continue == true }
  end
  local function add(step, kind)
    local id = step_node_id(step.id)
    made[step.id] = true
    local node = { id = id, type = kind, params = kind == "parallel"
      and { id = step.id or "", ["if"] = write_object(step["if"]), timeout = step.timeout or 0 } or step_params(step) }
    if kind == "step" then node.title = tostring(step.id) .. ": " .. tostring(step["do"]) end
    nodes[#nodes + 1] = node
    all[#all + 1] = step
    return id
  end
  local function chain(list, start)
    local previous = start
    for _, step in ipairs(type(list) == "table" and list or {}) do
      if type(step) == "table" and type(step.id) == "string" and not made[step.id] then
        if step.parallel then
          local id = add(step, "parallel")
          wires[#wires + 1] = previous .. " -> " .. id .. ".run"
          for _, child in ipairs(type(step.parallel) == "table" and step.parallel or {}) do
            if type(child) == "table" and type(child.id) == "string" and not made[child.id] then
              local child_id = add(child, "step")
              wires[#wires + 1] = id .. ".branches -> " .. child_id .. ".run"
            end
          end
          previous = id .. ".next"
        else
          local id = add(step, "step")
          wires[#wires + 1] = previous .. " -> " .. id .. ".run"
          previous = id .. ".next"
        end
      end
    end
  end
  chain(rule.steps, "rule.steps")
  chain(rule.on_error, "rule.on_error")
  for _, step in ipairs(all) do
    if not step.parallel then
      for _, ref in ipairs(step_refs(step)) do
        if made[ref] and ref ~= step.id then
          wires[#wires + 1] = step_node_id(ref) .. ".out -> " .. step_node_id(step.id) .. ".in"
        end
      end
    end
  end
end

-- -- graph -> rule -------------------------------------------------------------------

--- The rule a node graph shows (canonical form). Returns rule, problems|nil. The rule is
--- built from whatever is connected to the one `rule` node; a node not connected to it is a
--- problem (`unused_node`), as are graph problems and the rule's own. opts.actions checks
--- action names against an allow-list.
function RulesGraph.from_graph(graph, types, opts)
  types = types or RulesGraph.types()
  opts = opts or {}
  local Graph = NodeGraph.Graph
  local problems = {}
  local function problem(code, message, node)
    problems[#problems + 1] = { code = code, message = message, node = node }
  end
  for _, p in ipairs(Graph.validate(graph, types)) do problems[#problems + 1] = p end
  if type(graph) ~= "table" or type(graph.nodes) ~= "table" then return nil, problems end
  local hubs = {}
  for _, node in ipairs(graph.nodes) do
    if node.type == "rule" or node.type == "flow" then hubs[#hubs + 1] = node end
  end
  if #hubs ~= 1 then
    problem("rule_node", string.format("a rule graph has one rule node, this one has %d", #hubs))
    if #hubs == 0 then return nil, problems end
  end
  local hub = hubs[1]
  local used = { [hub.id] = true }
  local function params_of(node) return types:defaults(node.type, node.params) end
  local function sources(node, port)
    local out = {}
    for _, wire in ipairs(Graph.inputs(graph, node.id, port)) do
      local from = Graph.node(graph, wire.from.node)
      if from then out[#out + 1] = from end
    end
    return out
  end

  local p = params_of(hub)
  local rule = { id = p.id, name = str(p.name), description = str(p.description), enabled = p.enabled ~= false,
    cooldown = num(p.cooldown), debounce = num(p.debounce), when = {}, ["then"] = {} }
  local is_flow = hub.type == "flow"
  if is_flow then
    rule["then"] = nil
    rule.concurrency = p.concurrency ~= "drop" and str(p.concurrency) or nil
    rule.timeout = num(p.timeout)
  end

  for _, node in ipairs(sources(hub, "when")) do
    used[node.id] = true
    local q = params_of(node)
    local where = node.id
    local trigger
    if node.type == "trigger_fact" then
      trigger = { on = "fact", type = str(q.type), topic = str(q.topic), match = read_object(q.match, problem, where .. ".match") }
    elseif node.type == "trigger_schedule" then
      trigger = { on = "schedule", at = str(q.at), every = read_value(q.every), days = read_days(q.days) }
    elseif node.type == "trigger_threshold" or node.type == "trigger_change" then
      trigger = { on = node.type == "trigger_threshold" and "threshold" or "change", value = str(q.value),
        type = str(q.type), topic = str(q.topic), match = read_object(q.match, problem, where .. ".match"),
        field = str(q.field) }
      if trigger.on == "threshold" then
        trigger[q.direction == "below" and "below" or "above"] = q.limit
        trigger.hysteresis = num(q.hysteresis)
      else
        trigger.from, trigger.to = read_value(q.from), read_value(q.to)
      end
    else
      problem("bad_node", node.id .. " (" .. tostring(node.type) .. ") is not a trigger", node.id)
    end
    rule.when[#rule.when + 1] = trigger
  end

  local function condition(node, depth)
    used[node.id] = true
    if depth > 32 then problem("bad_node", node.id .. ": conditions nested too deep", node.id); return nil end
    if node.type == "and" or node.type == "or" then
      local list = {}
      for _, child in ipairs(sources(node, "in")) do list[#list + 1] = condition(child, depth + 1) end
      return { [node.type == "and" and "all" or "any"] = list }
    end
    if node.type == "not" then
      local inner = sources(node, "in")[1]
      if not inner then problem("bad_node", node.id .. ": not needs a condition wired in", node.id); return nil end
      return { ["not"] = condition(inner, depth + 1) }
    end
    local q = params_of(node)
    if node.type == "time" then
      return { after = str(q.after), before = str(q.before), days = read_days(q.days) }
    end
    if node.type == "compare" then
      return { [q.source == "fact" and "fact" or "state"] = q.path, op = q.op, value = read_value(q.value) }
    end
    problem("bad_node", node.id .. " (" .. tostring(node.type) .. ") is not a condition", node.id)
    return nil
  end
  local root = sources(hub, "if")[1]
  if root then rule["if"] = condition(root, 0) end

  local function chain(node_id, port, depth)
    for _, wire in ipairs(Graph.outputs(graph, node_id, port)) do
      local node = Graph.node(graph, wire.to.node)
      if node and not used[node.id] and depth < 1000 then
        used[node.id] = true
        if node.type == "action" then
          local q = params_of(node)
          rule["then"][#rule["then"] + 1] = { action = q.action, params = read_object(q.params, problem, node.id .. ".params") }
          chain(node.id, "next", depth + 1)
        else
          problem("bad_node", node.id .. " (" .. tostring(node.type) .. ") is not an action", node.id)
        end
      end
    end
  end
  if is_flow then
    local function read_step(node)
      local q = params_of(node)
      return { id = q.id, ["do"] = q["do"], with = read_object(q.with, problem, node.id .. ".with"),
        ["if"] = read_object(q["if"], problem, node.id .. ".if"), timeout = num(q.timeout), continue = q.continue or nil }
    end
    local function steps_from(node_id, port, list, depth)
      for _, wire in ipairs(Graph.outputs(graph, node_id, port)) do
        local node = Graph.node(graph, wire.to.node)
        if node and not used[node.id] and depth < 1000 then
          used[node.id] = true
          if node.type == "step" then
            list[#list + 1] = read_step(node)
            steps_from(node.id, "next", list, depth + 1)
          elseif node.type == "parallel" then
            local q = params_of(node)
            local group = { id = q.id, parallel = {}, ["if"] = read_object(q["if"], problem, node.id .. ".if"), timeout = num(q.timeout) }
            for _, branch in ipairs(Graph.outputs(graph, node.id, "branches")) do
              local child = Graph.node(graph, branch.to.node)
              if child and not used[child.id] then
                used[child.id] = true
                if child.type ~= "step" then
                  problem("bad_node", child.id .. " (" .. tostring(child.type) .. ") is not a step", child.id)
                else
                  group.parallel[#group.parallel + 1] = read_step(child)
                  if #Graph.outputs(graph, child.id, "next") > 0 then
                    problem("bad_node", child.id .. ": a step in a parallel group has no next (wire the group's next)", child.id)
                  end
                end
              end
            end
            list[#list + 1] = group
            steps_from(node.id, "next", list, depth + 1)
          else
            problem("bad_node", node.id .. " (" .. tostring(node.type) .. ") is not a step", node.id)
          end
        end
      end
    end
    rule.steps = {}
    steps_from(hub.id, "steps", rule.steps, 0)
    local on_error = {}
    steps_from(hub.id, "on_error", on_error, 0)
    if #on_error > 0 then rule.on_error = on_error end
  else
    chain(hub.id, "then", 0)
  end

  for _, node in ipairs(graph.nodes) do
    if not used[node.id] then problem("unused_node", node.id .. " is not connected to the rule", node.id) end
  end
  rule = Format.normalize(rule)
  for _, q in ipairs(Format.validate(rule, { actions = opts.actions, steps = opts.steps })) do problems[#problems + 1] = q end
  return rule, (#problems > 0) and problems or nil
end

return RulesGraph
