-- Gameplay keyboard input: actions, contexts, held keys and edges.
--
-- This is the game-side keyboard layer, separate from ai-wright's UI keyboard policy.
-- The UI owns Tab/Enter/Space, text fields and shortcuts while a control has focus.
-- Gameplay input owns movement, actions, vehicles, hotkeys and similar polling/edge
-- queries. The application decides which layer gets a key first.
--
--   local GameInput = require("modules.core.gameinput")
--   local keys = GameInput.new({ platform = "linux" })
--   keys:bind("left", { "a", "left" })
--   keys:bind("right", { "d", "right" })
--   keys:bind("jump", "space", { context = "gameplay" })
--
--   keys:push_context("gameplay")
--   keys:keypressed("a", mods, false)
--   keys:down("left")       -- held
--   keys:pressed("jump")    -- this frame only
--   keys:axis("left", "right")
--   keys:update(dt)         -- clear this frame's edges after handling
--
-- It is pure Lua: no love.*, no polling of the keyboard device. The host feeds events,
-- which makes input recordable and replayable. A focus loss clears held state so a key
-- cannot stay stuck after Alt-Tab.
--
-- Mouse buttons and gamepads are the same thing to a binding: the host feeds them and they
-- become keys named "mouse:1", "pad:a", "pad:dpleft", "pad:leftx:neg" ...
--
--   keys:bind("fire", { "space", "mouse:1", "pad:a" })
--   keys:bind("left", { "a", "pad:dpleft", "pad:leftx:neg" })
--   function love.mousepressed(x, y, button) keys:mousepressed(button) end
--   function love.gamepadpressed(_, button) keys:gamepadpressed(button) end
--   function love.gamepadaxis(_, axis, value) keys:gamepadaxis(axis, value) end
--   local x, y = keys:stick("left")          -- analog, with a dead zone
--
-- The names are LÖVE's own gamepad names (`love.joystick` maps every controller to them),
-- so nothing here needs a table per device.
--
-- Boundaries: the game asks about *actions* ("jump"), never about keys, so a rebind, a
-- gamepad, a replay and an agent all drive the same code. Which keys mean what is data
-- (`to_table`/`load_table`), and the rules never see this module: the host turns actions
-- into commands.
local input = require("modules.core.input")

local GameInput = {}
GameInput.__index = GameInput

local function parse_key(text)
  text = tostring(text)
  if text:find("+", 1, true) or text == "mod" then return input.binding(text) end
  return { key = input.key_name(text), mods = {} }
end

local function flatten(keys)
  if type(keys) == "string" then keys = { keys } end
  local out, texts = {}, {}
  for _, key in ipairs(keys or {}) do
    out[#out + 1] = parse_key(key)
    texts[#texts + 1] = tostring(key)
  end
  return out, texts
end

--- opts.platform ("macos" resolves `mod` to cmd; default: what LuaJIT reports),
--- opts.mod_key, opts.enabled, opts.axis_threshold (default 0.5)
function GameInput.new(opts)
  opts = opts or {}
  local platform = (opts.platform or (jit and jit.os) or "linux"):lower()
  if platform == "os x" or platform == "osx" then platform = "macos" end
  return setmetatable({
    bindings = {},
    contexts = { default = true },
    stack = {},
    held = {},          -- key -> mods at press
    actions_down = {},  -- action -> true
    pressed_actions = {},
    released_actions = {},
    pressed_keys = {},
    released_keys = {},
    enabled = opts.enabled ~= false,
    mod_key = opts.mod_key or (platform == "macos" and "cmd" or "ctrl"),
    platform = platform,
    axis_threshold = opts.axis_threshold or 0.5,
    analog_values = {},
  }, GameInput)
end

--- Register or replace an action. `keys` is a string or a list of key names/bindings.
--- opts.context: only active in that context; nil means in every context.
--- opts.help: a short description for a controls screen or an agent.
function GameInput:bind(action, keys, opts)
  opts = opts or {}
  local parsed, texts = flatten(keys)
  self.bindings[action] = {
    action = action,
    keys = parsed,
    key_texts = texts,
    context = opts.context,
    help = opts.help,
  }
  return self
end

--- Remove an action's binding and its held state. Returns self.
function GameInput:unbind(action)
  self.bindings[action] = nil
  self.actions_down[action] = nil
  return self
end

--- The binding record for an action: { action, keys (parsed), key_texts, context, help },
--- or nil.
function GameInput:binding(action)
  return self.bindings[action]
end

--- Turn input on or off. Disabling clears all held and edge state; while disabled, key,
--- mouse, gamepad and axis events are ignored (they return false). Returns self.
function GameInput:set_enabled(enabled)
  self.enabled = enabled and true or false
  if not self.enabled then self:clear() end
  return self
end

--- Whether fed events are being accepted.
function GameInput:is_enabled() return self.enabled end

--- Contexts are additive on top of `default`. push/pop are useful for a vehicle,
--- a menu, or a temporary modal gameplay mode.
function GameInput:push_context(name)
  if not name then return self end
  self.stack[#self.stack + 1] = name
  self.contexts[name] = true
  return self
end

--- Remove a context from the stack. Without `name`, the top one; with `name`, its topmost
--- entry, wherever it is in the stack (the contexts above it stay). A name that is not on
--- the stack changes nothing. The removed context is deactivated unless it is still on the
--- stack from another push. Returns self.
function GameInput:pop_context(name)
  local index = #self.stack
  if name ~= nil then
    while index >= 1 and self.stack[index] ~= name do index = index - 1 end
  end
  if index < 1 then return self end
  local removed = table.remove(self.stack, index)
  for _, other in ipairs(self.stack) do
    if other == removed then return self end
  end
  self.contexts[removed] = nil
  return self
end

--- Deactivate every context but `default`, empty the stack, then push `name` (unless it is
--- nil or "default"). Returns self.
function GameInput:set_context(name)
  for key in pairs(self.contexts) do
    if key ~= "default" then self.contexts[key] = nil end
  end
  self.stack = {}
  if name and name ~= "default" then self:push_context(name) end
  return self
end

--- The context on top of the stack, or "default".
function GameInput:current_context()
  return self.stack[#self.stack] or "default"
end

--- True for nil, "default", or a context that is currently active.
function GameInput:context_active(name)
  return name == nil or name == "default" or self.contexts[name] == true
end

--- A key went down. Holds the key and marks every action bound to it (in an active context,
--- matching `mods`) as down; a repeat does not count as a fresh press. Returns true if any
--- action matched.
function GameInput:keypressed(key, mods, is_repeat)
  if not self.enabled then return false end
  key = input.key_name(key)
  if not key then return false end
  mods = mods or {}
  self.held[key] = mods
  self.pressed_keys[key] = true
  local acted = false
  for action, binding in pairs(self.bindings) do
    if self:context_active(binding.context) then
      for _, bound in ipairs(binding.keys) do
        if input.matches(bound, key, mods, self.mod_key) then
          self.actions_down[action] = true
          if not is_repeat then self.pressed_actions[action] = true end
          acted = true
          break
        end
      end
    end
  end
  return acted
end

--- A key went up. Releases each action bound to it, whatever the context, unless another of
--- the action's keys is still held. Returns true if any action was released.
function GameInput:keyreleased(key)
  if not self.enabled then return false end
  key = input.key_name(key)
  if not key then return false end
  self.held[key] = nil
  self.released_keys[key] = true
  local acted = false
  -- Release regardless of the current context: if a context was popped while a key was
  -- held, the action must not remain stuck down.
  for action, binding in pairs(self.bindings) do
    local matched, still = false, false
    for _, bound in ipairs(binding.keys) do
      if bound.key == key then matched = true end
      if self.held[bound.key] then still = true end
    end
    if matched and not still and self.actions_down[action] then
      self.actions_down[action] = nil
      self.released_actions[action] = true
      acted = true
    end
  end
  return acted
end

--- Mouse buttons as keys: button 1 is "mouse:1".
function GameInput:mousepressed(button) return self:keypressed("mouse:" .. tostring(button)) end
function GameInput:mousereleased(button) return self:keyreleased("mouse:" .. tostring(button)) end

--- Gamepad buttons as keys, by LÖVE's names: "pad:a", "pad:start", "pad:dpup" ...
function GameInput:gamepadpressed(button) return self:keypressed("pad:" .. tostring(button)) end
function GameInput:gamepadreleased(button) return self:keyreleased("pad:" .. tostring(button)) end

--- Feed a gamepad axis ("leftx", "lefty", "rightx", "righty", "triggerleft",
--- "triggerright") with its value in -1..1. The value is kept for `analog`/`stick`, and
--- crossing half-way presses or releases the keys "pad:<axis>:pos" and "pad:<axis>:neg", so
--- a stick can be bound to an action like any button.
function GameInput:gamepadaxis(axis, value)
  if not self.enabled then return false end
  self.analog_values = self.analog_values or {}
  axis = tostring(axis)
  value = tonumber(value) or 0
  self.analog_values[axis] = value
  local threshold = self.axis_threshold or 0.5
  local acted = false
  for _, side in ipairs({ { ":pos", value >= threshold }, { ":neg", value <= -threshold } }) do
    local key = "pad:" .. axis .. side[1]
    local held = self.held[key] ~= nil
    if side[2] and not held then acted = self:keypressed(key) or acted end
    if not side[2] and held then acted = self:keyreleased(key) or acted end
  end
  return acted
end

--- The last value fed for an axis, or 0 inside the dead zone (default 0.2).
function GameInput:analog(axis, deadzone)
  local value = self.analog_values and self.analog_values[axis] or 0
  if math.abs(value) < (deadzone or 0.2) then return 0 end
  return value
end

--- A stick as a vector: `keys:stick("left")` -> x, y. The dead zone is round, so a
--- diagonal is not faster and a resting stick does not drift.
function GameInput:stick(name, deadzone)
  local values = self.analog_values or {}
  local x, y = values[name .. "x"] or 0, values[name .. "y"] or 0
  local length = math.sqrt(x * x + y * y)
  deadzone = deadzone or 0.2
  if length < deadzone then return 0, 0 end
  local scale = math.min(1, (length - deadzone) / (1 - deadzone)) / length
  return x * scale, y * scale
end

--- Feed a normalized ai-wright input event: { type="key", key=, mods=, is_repeat= },
--- { type="key_up", key= } or { type="focus_lost" }. This is the easiest way to reuse a host
--- adapter. Returns whether an action changed (true for focus_lost; false for other types).
function GameInput:feed(event)
  if not event then return false end
  if event.type == "key" then return self:keypressed(event.key, event.mods, event.is_repeat) end
  if event.type == "key_up" then return self:keyreleased(event.key) end
  if event.type == "focus_lost" then self:focus_lost() return true end
  return false
end

--- Polling: `down` (held), `pressed` and `released` (this frame's edges) ask about actions;
--- `key_down` and `key_pressed` ask about a raw key name, bound or not.
function GameInput:down(action) return self.actions_down[action] == true end
function GameInput:pressed(action) return self.pressed_actions[action] == true end
function GameInput:released(action) return self.released_actions[action] == true end
function GameInput:key_down(key) return self.held[input.key_name(key)] ~= nil end
function GameInput:key_pressed(key) return self.pressed_keys[input.key_name(key)] == true end

--- Consume an edge so another consumer cannot see it this frame.
function GameInput:take_pressed(action)
  if not self.pressed_actions[action] then return false end
  self.pressed_actions[action] = nil
  return true
end

--- Consume a release edge, as `take_pressed` does for a press. Returns whether there was one.
function GameInput:take_released(action)
  if not self.released_actions[action] then return false end
  self.released_actions[action] = nil
  return true
end

--- -1, 0 or 1 from two actions.
function GameInput:axis(negative, positive)
  local value = 0
  if self:down(negative) then value = value - 1 end
  if self:down(positive) then value = value + 1 end
  return value
end

--- A 2D vector from four actions.
function GameInput:vector(up, down, left, right)
  return self:axis(left, right), self:axis(up, down)
end

--- The name of an action pressed this frame (any one, if several), or false.
function GameInput:any_pressed()
  for action in pairs(self.pressed_actions) do return action end
  return false
end

--- Clear all held and edge state (focus loss, pause, mode switch).
function GameInput:clear()
  self.analog_values = {}
  self.held = {}
  self.actions_down = {}
  self.pressed_actions = {}
  self.released_actions = {}
  self.pressed_keys = {}
  self.released_keys = {}
  return self
end

--- The window lost focus: the same as `clear`, so no key stays stuck down.
function GameInput:focus_lost() return self:clear() end

--- Call once per frame after handling input. Clears key/action edges; held state remains.
function GameInput:update(dt)
  self.pressed_actions = {}
  self.released_actions = {}
  self.pressed_keys = {}
  self.released_keys = {}
  return self
end

--- A JSON-ready binding table for settings/save files.
function GameInput:to_table()
  local bindings = {}
  for action, binding in pairs(self.bindings) do
    bindings[action] = {
      keys = binding.key_texts,
      context = binding.context,
      help = binding.help,
    }
  end
  return { platform = self.platform, mod_key = self.mod_key, bindings = bindings }
end

--- Apply a table from `to_table` / a settings file: every action in it is bound (replacing a
--- binding of the same name, adding one that did not exist). Actions it does not name keep
--- their bindings; a non-table `data` changes nothing.
function GameInput:load_table(data)
  if type(data) ~= "table" then return self end
  for action, binding in pairs(data.bindings or {}) do
    if type(binding) == "table" then
      self:bind(action, binding.keys or {}, { context = binding.context, help = binding.help })
    end
  end
  return self
end

-- Saving is not this module's job: bindings are data. Write them with the save system,
-- which owns paths, versions and atomic writes:
--   Persist.write(Persist.save_path("controls.json"), keys:to_table(), { version = 1 })
--   keys:load_table(Persist.read(Persist.save_path("controls.json"), { version = 1 }))

return GameInput
