-- Settings: the options a player may change, declared once as data.
--
-- Volume, fullscreen, difficulty, text size: each is a value with a type, a range and a
-- default. Declare them in a schema and this module validates, saves and restores them, and
-- tells whoever applies a setting when it changes. `modules.core.settings_view` draws the
-- screen from the same schema.
--
--   local Settings = require("modules.core.settings")
--   local settings = Settings.new({
--     store = store,                                   -- { read() -> table | nil, write(table) }
--     schema = {
--       { id = "audio.master", label = "Master volume", type = "number", min = 0, max = 1, step = 0.05, default = 1 },
--       { id = "audio.music",  label = "Music",         type = "number", min = 0, max = 1, step = 0.05, default = 0.7 },
--       { id = "video.fullscreen", label = "Fullscreen", type = "boolean", default = false },
--       { id = "program.difficulty",  label = "Difficulty", type = "choice", options = { "easy", "normal", "hard" }, default = "normal" },
--     },
--   })
--   settings:on_change(function(id, value)             -- the host applies them
--     if id == "audio.master" then audio:set_volume("master", value) end
--     if id == "video.fullscreen" then love.window.setFullscreen(value) end
--   end)
--   settings:load()
--   settings:apply()                                   -- at start: push every value to the listeners
--
--   settings:set("audio.master", 0.4)                  -- true, or false and why
--   settings:save()
--
-- The part of an id before the first dot is its section; the screen groups by it.
--
-- Boundaries: pure Lua, no love.*. It holds values and announces changes; what a setting
-- *does* is the listener's business, at the host edge. A setting is not program state: it
-- belongs to the player and the machine, so it is saved apart from saves and never replayed.
local Settings = {}
Settings.__index = Settings

local TYPES = { number = true, boolean = true, choice = true, string = true }

local function check_value(spec, value)
  if spec.type == "number" then
    if type(value) ~= "number" then return false, "expected a number" end
    if spec.min and value < spec.min then return false, "must be at least " .. spec.min end
    if spec.max and value > spec.max then return false, "must be at most " .. spec.max end
  elseif spec.type == "boolean" then
    if type(value) ~= "boolean" then return false, "expected true or false" end
  elseif spec.type == "choice" then
    for _, option in ipairs(spec.options or {}) do
      local allowed = type(option) == "table" and option.value or option
      if allowed == value then return true end
    end
    return false, "not one of the options"
  elseif spec.type == "string" then
    if type(value) ~= "string" then return false, "expected text" end
  end
  return true
end

--- opts.schema: a list of { id, label, type, default, min, max, step, options, help }.
--- opts.store: { read() -> table | nil, write(table) -> true | false, why } (optional).
function Settings.new(opts)
  assert(type(opts) == "table" and type(opts.schema) == "table", "Settings.new needs a schema")
  local self = setmetatable({ schema = {}, by_id = {}, values = {}, listeners = {}, store = opts.store }, Settings)
  for index, spec in ipairs(opts.schema) do
    assert(type(spec.id) == "string" and spec.id ~= "", "setting " .. index .. " needs an id")
    assert(TYPES[spec.type], "setting " .. spec.id .. ": unknown type " .. tostring(spec.type))
    assert(not self.by_id[spec.id], "duplicate setting id: " .. spec.id)
    assert(check_value(spec, spec.default), "setting " .. spec.id .. ": the default is not a valid value")
    self.schema[index] = spec
    self.by_id[spec.id] = spec
    self.values[spec.id] = spec.default
  end
  return self
end

--- The listeners as they are now: a copy, so one that stops listening (or adds another) while
--- it is called does not move the rest under the loop.
local function listening(self)
  local out = {}
  for index, entry in ipairs(self.listeners) do out[index] = entry end
  return out
end

--- A setting's current value; and its definition.
function Settings:get(id) return self.values[id] end
function Settings:spec(id) return self.by_id[id] end

--- Change a setting. Returns true, or false and why (an unknown id, a value out of range).
--- Listeners hear a change only when the value really changed.
function Settings:set(id, value)
  local spec = self.by_id[id]
  if not spec then return false, "unknown setting: " .. tostring(id) end
  local ok, why = check_value(spec, value)
  if not ok then return false, id .. ": " .. why end
  if self.values[id] == value then return true end
  self.values[id] = value
  for _, listener in ipairs(listening(self)) do
    if listener.live then listener.fn(id, value, self) end
  end
  return true
end

--- Put one setting, or all of them, back to the default.
function Settings:reset(id)
  if id then
    local spec = self.by_id[id]
    if not spec then return false, "unknown setting: " .. tostring(id) end
    return self:set(id, spec.default)
  end
  for _, spec in ipairs(self.schema) do self:set(spec.id, spec.default) end
  return true
end

--- Hear every change: fn(id, value, settings). Returns a function that stops listening. A
--- listener may stop listening (or add one) while it is being called: one stopped is not
--- called again, one added first hears the next change.
function Settings:on_change(fn)
  local entry = { fn = fn, live = true }
  self.listeners[#self.listeners + 1] = entry
  return function()
    entry.live = false
    for index = #self.listeners, 1, -1 do
      if self.listeners[index] == entry then table.remove(self.listeners, index) end
    end
  end
end

--- Tell every listener every current value: what the host calls once at start.
function Settings:apply()
  for _, spec in ipairs(self.schema) do
    for _, listener in ipairs(listening(self)) do
      if listener.live then listener.fn(spec.id, self.values[spec.id], self) end
    end
  end
  return self
end

--- The section names (the part of an id before the first dot), in schema order.
function Settings:sections()
  local out, seen = {}, {}
  for _, spec in ipairs(self.schema) do
    local section = spec.id:match("^([^%.]+)%.") or "general"
    if not seen[section] then seen[section] = true; out[#out + 1] = section end
  end
  return out
end

--- The settings of one section, in schema order.
function Settings:in_section(section)
  local out = {}
  for _, spec in ipairs(self.schema) do
    if (spec.id:match("^([^%.]+)%.") or "general") == section then out[#out + 1] = spec end
  end
  return out
end

--- The values as plain data, for saving.
function Settings:to_table()
  local values = {}
  for id, value in pairs(self.values) do values[id] = value end
  return { version = 1, values = values }
end

--- Take saved values. An unknown id or a value that no longer fits is skipped and
--- reported, so an old settings file never stops the program from starting.
function Settings:from_table(data)
  local problems = {}
  if type(data) ~= "table" or type(data.values) ~= "table" then return false, { "not a settings table" } end
  local ids = {}
  for id in pairs(data.values) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local ok, why = self:set(id, data.values[id])
    if not ok then problems[#problems + 1] = why end
  end
  return #problems == 0, problems
end

function Settings:load()
  if not self.store then return false, { "no store was given" } end
  local data = self.store.read()
  if data == nil then return true, {} end
  return self:from_table(data)
end

function Settings:save()
  if not self.store then return false, "no store was given" end
  return self.store.write(self:to_table())
end

return Settings
