-- Finite state machine with a pushdown stack.
--
-- Use for AI modes, player states, program flow and menus. States are data: enter/exit/update
-- callbacks plus named transitions. The stack is for pause/dialog/settings return paths.
--
--   local FSM = require("modules.core.fsm")
--   local fsm = FSM.new({
--     initial = "idle",
--     states = {
--       idle = { enter = fn, update = fn, exit = fn },
--       run = { ... },
--     },
--     transitions = {
--       { from = "idle", on = "start", to = "run" },
--       { from = "run", on = "stop", to = "idle", guard = fn },
--     },
--   })
--   fsm:fire("start", payload)
--   fsm:update(dt)
--   fsm:push("pause", payload); fsm:pop()
--
-- `fire` returns true, or false and a reason. Illegal transitions are not silent.
-- A transition's `from` is a state name, a list of names, or "*" (or nil) for any state.
--
-- Boundaries: pure Lua, no love.*. The machine holds a state *name*, so it serializes
-- (`to_table`/`from_table`); the callbacks are behaviour and are rebuilt by the owner.
-- Program states belong in the program module. For screens, use `modules.core.scenes`.
local FSM = {}
FSM.__index = FSM

--- opts.initial, opts.states, opts.transitions, opts.on_error
function FSM.new(opts)
  opts = opts or {}
  local self = setmetatable({
    states = opts.states or {},
    transitions = {},
    current = nil,
    stack = {},
    payload = nil,
    on_error = opts.on_error,
    error_entries = {},
    history = {},
  }, FSM)
  for _, transition in ipairs(opts.transitions or {}) do self:add_transition(transition) end
  if opts.initial then self:set(opts.initial, opts.initial_payload) end
  return self
end

--- Add a transition: spec.on (event), spec.to (state), spec.from (name, list, "*" or nil),
--- spec.guard(fsm, current, event, payload) -> false to block, spec.action(fsm, from, to,
--- payload). Transitions are tried in the order added; the first match wins. Returns self.
--- Asserts that `to` names a known state (a typo is caught where it is written).
function FSM:add_transition(spec)
  assert(type(spec) == "table" and spec.on and spec.to, "transition needs on and to")
  assert(self.states[spec.to], "transition on '" .. tostring(spec.on) .. "' goes to an unknown state: " .. tostring(spec.to))
  self.transitions[#self.transitions + 1] = spec
  return self
end

--- `state`: the current state name. `depth`: how many states are on the stack beneath it.
--- `current_payload`: the payload the current state was entered (or resumed) with.
function FSM:state() return self.current end
function FSM:depth() return #self.stack end
function FSM:current_payload() return self.payload end

local function call(self, state_name, method, payload)
  local state = self.states[state_name]
  if state and state[method] then
    local ok, err = pcall(state[method], self, payload, state_name)
    if not ok then
      local errors = self.error_entries
      if #errors < 64 then errors[#errors + 1] = { state = state_name, method = method, error = tostring(err) } end
      if self.on_error then pcall(self.on_error, state_name, method, err) end
    end
    return ok, err
  end
  return true
end

local function enter(self, state_name, payload)
  self.current = state_name
  self.payload = payload
  self.history[#self.history + 1] = state_name
  if #self.history > 200 then table.remove(self.history, 1) end
  call(self, state_name, "enter", payload)
  return true
end

--- Go to a state directly, with no transition or guard: the current state's `exit` runs,
--- then the new state's `enter`, each as fn(fsm, payload, state_name). The stack is left
--- as it is. Asserts the state exists. Returns true.
function FSM:set(state_name, payload)
  assert(self.states[state_name], "unknown state: " .. tostring(state_name))
  if self.current then call(self, self.current, "exit", payload) end
  return enter(self, state_name, payload)
end

local function from_matches(from, current)
  if from == nil or from == "*" or from == current then return true end
  if type(from) == "table" then
    for _, name in ipairs(from) do if name == current then return true end end
  end
  return false
end

--- True when `fire(event, payload)` would find a transition whose guard allows it. The
--- guard is called with `payload`, as `fire` calls it.
function FSM:can(event, payload)
  for _, transition in ipairs(self.transitions) do
    if transition.on == event and from_matches(transition.from, self.current) then
      if not transition.guard then return true end
      local ok, accepted = pcall(transition.guard, self, self.current, event, payload)
      if ok and accepted ~= false then return true end
    end
  end
  return false
end

--- Fire an event. Returns true, or false and a reason (also when the target state has
--- since been removed from `fsm.states`: nothing runs, and nothing raises).
function FSM:fire(event, payload)
  for _, transition in ipairs(self.transitions) do
    if transition.on == event and from_matches(transition.from, self.current) then
      if not self.states[transition.to] then return false, "unknown state: " .. tostring(transition.to) end
      if transition.guard then
        local ok, accepted = pcall(transition.guard, self, self.current, event, payload)
        if not ok then return false, "guard failed: " .. tostring(accepted) end
        if accepted == false then return false, "blocked by guard" end
      end
      if transition.action then
        local ok, err = pcall(transition.action, self, self.current, transition.to, payload)
        if not ok then return false, "transition action failed: " .. tostring(err) end
      end
      return self:set(transition.to, payload)
    end
  end
  return false, "no transition for '" .. tostring(event) .. "' from '" .. tostring(self.current) .. "'"
end

--- Push a state, keeping the current one on the stack: the current state gets `pause`
--- (not `exit`), then the pushed state gets `enter`. A later `pop` exits the pushed state
--- and sends `resume` to the one beneath. Asserts the state exists. Returns true.
function FSM:push(state_name, payload)
  assert(self.states[state_name], "unknown state: " .. tostring(state_name))
  if self.current then
    self.stack[#self.stack + 1] = { state = self.current, payload = self.payload }
    call(self, self.current, "pause", payload)
  end
  return enter(self, state_name, payload)
end

--- Pop back to the previous state.
function FSM:pop(payload)
  local previous = table.remove(self.stack)
  if not previous then return false, "state stack is empty" end
  if self.current then call(self, self.current, "exit", payload) end
  self.current = previous.state
  self.payload = previous.payload
  call(self, self.current, "resume", payload)
  return true
end

--- Call the current state's `update(fsm, dt, state_name)`. Returns self.
function FSM:update(dt)
  if self.current then call(self, self.current, "update", dt) end
  return self
end

--- Errors raised by state callbacks: { { state, method, error } }, the first 64.
function FSM:errors() return self.error_entries end
function FSM:clear_errors() self.error_entries = {} return self end

--- The machine as data: the current state, its payload and the stack. Payloads must be
--- plain data for this to be saved.
function FSM:to_table()
  local stack = {}
  for index, entry in ipairs(self.stack) do stack[index] = { state = entry.state, payload = entry.payload } end
  return { current = self.current, payload = self.payload, stack = stack }
end

--- Put the machine back in a saved state without running enter/exit: nothing is being
--- entered, a moment is being restored. Returns true, or false and why.
function FSM:from_table(data)
  if type(data) ~= "table" then return false, "not a state table" end
  if data.current ~= nil and not self.states[data.current] then
    return false, "unknown state: " .. tostring(data.current)
  end
  local stack = {}
  for index, entry in ipairs(data.stack or {}) do
    if not self.states[entry.state] then return false, "unknown state: " .. tostring(entry.state) end
    stack[index] = { state = entry.state, payload = entry.payload }
  end
  self.current, self.payload, self.stack = data.current, data.payload, stack
  return true
end

return FSM
