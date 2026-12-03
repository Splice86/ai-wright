-- Reactions: what the player sees and hears when something happens, as a data table.
--
-- The rules emit facts. Something has to turn "enemy_killed" into a pop, a puff and a
-- shake, and if that something is hand-written subscriptions scattered through the screens,
-- sound and feel are coupled to code again. Here the mapping is content:
--
--   -- modules/program/content/reactions.lua
--   return {
--     enemy_killed = {
--       { effect = "sound", id = "pop" },
--       { effect = "particles", id = "puff", x = "$x", y = "$y" },      -- "$x" reads the fact's payload
--       { effect = "shake", amount = 6, seconds = 0.2, when = { field = "boss", equals = true } },
--     },
--     coin_taken = { { effect = "sound", id = "coin", cooldown = 0.05 } },
--   }
--
--   local Reactions = require("modules.core.reactions")
--   local reactions = Reactions.new()
--   reactions:effect("sound", function(p) audio:play(p.id) end)                -- the presentation layer
--   reactions:effect("shake", function(p) camera:shake(p.amount, p.seconds) end)   -- says what each effect does
--   reactions:effect("particles", function(p) fx:emit(p.id, p.x, p.y) end)
--   reactions:load(table_from_content)
--   reactions:bind(bus)
--   reactions:update(dt)          -- each frame: cooldowns
--
-- Changing the feel of the program is now editing a data file. `reactions:check()` reports a
-- reaction that names an effect nobody registered, at load, not at the moment it should
-- have fired.
--
-- Boundaries: pure Lua, no love.*. It knows facts and effect *names*; what an effect does
-- is a function the presentation layer passes in. It only ever reacts: nothing here feeds
-- back into the simulation, so a headless run (no effects registered) behaves the same.
local Reactions = {}
Reactions.__index = Reactions

--- opts.history: how many fired reactions to remember for `recent` (default 64).
function Reactions.new(opts)
  opts = opts or {}
  return setmetatable({ effects = {}, table = {}, cooldowns = {}, bound = {}, log = {},
    history = opts.history or 64, error_entries = {} }, Reactions)
end

--- Say what an effect name does: handler(params, payload, fact_name).
function Reactions:effect(name, handler)
  assert(type(name) == "string" and type(handler) == "function", "Reactions:effect needs a name and a function")
  self.effects[name] = handler
  return self
end

local function subscribe(self, bus)
  for fact in pairs(self.table) do
    bus:on(fact, function(payload) self:fire(fact, payload) end, { scope = self })
  end
end

--- Replace the table: { fact = { { effect = "name", ...params, when = {...}, cooldown = n } } }.
--- Buses it is already bound to now hear the new table's facts (and stop hearing dropped ones).
function Reactions:load(reactions)
  self.table = reactions or {}
  self.cooldowns = {}
  for _, bus in ipairs(self.bound) do
    bus:clear(nil, self)
    subscribe(self, bus)
  end
  return self
end

--- Every problem in the table: unknown effects and malformed entries. Returns true, or
--- false and a list of { fact, index, error }.
function Reactions:check()
  local errors = {}
  local facts = {}
  for fact in pairs(self.table) do facts[#facts + 1] = fact end
  table.sort(facts)
  for _, fact in ipairs(facts) do
    local list = self.table[fact]
    if type(list) ~= "table" then
      errors[#errors + 1] = { fact = fact, index = 0, error = "must be a list of reactions" }
    else
      for index, reaction in ipairs(list) do
        if type(reaction) ~= "table" or type(reaction.effect) ~= "string" then
          errors[#errors + 1] = { fact = fact, index = index, error = "a reaction needs an effect name" }
        elseif not self.effects[reaction.effect] then
          errors[#errors + 1] = { fact = fact, index = index, error = "no effect named " .. reaction.effect }
        end
      end
    end
  end
  return #errors == 0, errors
end

local function passes(when, payload)
  if not when then return true end
  local value = payload[when.field]
  if when.equals ~= nil and value ~= when.equals then return false end
  if when.at_least ~= nil and not (type(value) == "number" and value >= when.at_least) then return false end
  if when.at_most ~= nil and not (type(value) == "number" and value <= when.at_most) then return false end
  if when.exists ~= nil and (value ~= nil) ~= when.exists then return false end
  return true
end

--- Run the reactions to a fact. Returns how many effects ran.
function Reactions:fire(fact, payload)
  payload = payload or {}
  local ran = 0
  for index, reaction in ipairs(self.table[fact] or {}) do
    local key = fact .. "#" .. index
    local handler = self.effects[reaction.effect]
    if handler and passes(reaction.when, payload) and not self.cooldowns[key] then
      local params = {}
      for name, value in pairs(reaction) do
        if name ~= "effect" and name ~= "when" and name ~= "cooldown" then
          if type(value) == "string" and value:sub(1, 1) == "$" then value = payload[value:sub(2)] end
          params[name] = value
        end
      end
      local ok, err = pcall(handler, params, payload, fact)
      if ok then
        ran = ran + 1
        if reaction.cooldown and reaction.cooldown > 0 then self.cooldowns[key] = reaction.cooldown end
        self.log[#self.log + 1] = { fact = fact, effect = reaction.effect, params = params }
        if #self.log > self.history * 2 then
          local kept = {}
          for at = #self.log - self.history + 1, #self.log do kept[#kept + 1] = self.log[at] end
          self.log = kept
        end
      elseif #self.error_entries < 64 then
        self.error_entries[#self.error_entries + 1] = { fact = fact, effect = reaction.effect, error = tostring(err) }
      end
    end
  end
  return ran
end

--- Subscribe to every fact in the table on a `modules.core.events` bus; a later `load`
--- re-subscribes to the facts of the new table.
function Reactions:bind(bus)
  subscribe(self, bus)
  self.bound[#self.bound + 1] = bus
  return self
end

--- Stop listening to every bus it was bound to.
function Reactions:unbind()
  for _, bus in ipairs(self.bound) do bus:clear(nil, self) end
  self.bound = {}
  return self
end

--- Advance cooldowns.
function Reactions:update(dt)
  for key, left in pairs(self.cooldowns) do
    self.cooldowns[key] = left > dt and left - dt or nil
  end
  return self
end

--- The last effects that ran, oldest first: { { fact, effect, params } }. What a headless
--- suite asserts on, with recording effects registered.
function Reactions:recent(count)
  local out = {}
  for index = math.max(1, #self.log - (count or self.history) + 1), #self.log do out[#out + 1] = self.log[index] end
  return out
end

--- Effects that raised: { { fact, effect, error } }.
function Reactions:errors() return self.error_entries end

return Reactions
