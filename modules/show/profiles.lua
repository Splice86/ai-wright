-- show.profiles: settings remembered per scene, over a `modules.core.settings`. Guide: docs/SHOW.md.
--
--   local Profiles = require("modules.show.profiles")
--   local Settings = require("modules.core.settings")
--   local schema = Profiles.schema(base_specs, entries)          -- base settings plus each scene's own
--   local settings = Settings.new({ schema = schema })           -- no store: profiles saves it
--   local profiles = Profiles.new({ settings = settings, schema = schema, store = store })
--   profiles:load()
--   profiles:show("stars")               -- stars' own values come out; the last scene's are put away
--   profiles:get(id)                     -- the override if there is one, else the saved value
--   profiles:override({ [id] = value })  -- a temporary layer (show.drift); nil or {} clears it
--   profiles:view()                      -- for settings_view: lists only what matters to the current scene
--   profiles:save()                      -- store.write({ version, values, profiles })
--
-- A spec with `scope = "scene"` has one value per scene. A spec with `only = { id, ... }` is listed only for those
-- scenes. Others are global. `store` is { read() -> table | nil, write(table) -> true | false, why }.
--
-- Boundaries: pure Lua; the store does the I/O.
local Profiles = {}
Profiles.__index = Profiles

--- `base` specs, then every entry's `settings`, each given scope = "scene" and only = { entry.id } unless it says
--- otherwise. Neither argument is changed.
function Profiles.schema(base, entries)
  local list = {}
  for _, spec in ipairs(base or {}) do list[#list + 1] = spec end
  for _, entry in ipairs(entries or {}) do
    for _, spec in ipairs(entry.settings or {}) do
      local copy = { scope = "scene", only = { entry.id } }
      for key, value in pairs(spec) do copy[key] = value end
      list[#list + 1] = copy
    end
  end
  return list
end

function Profiles.new(opts)
  local self = setmetatable({ settings = assert(opts.settings), store = opts.store, scoped = {}, saved = {},
    overrides = {}, current = nil }, Profiles)
  for _, spec in ipairs(assert(opts.schema)) do
    if spec.scope == "scene" then self.scoped[#self.scoped + 1] = spec.id end
  end
  return self
end

local function snapshot(self)
  local copy = {}
  for _, id in ipairs(self.scoped) do copy[id] = self.settings:get(id) end
  return copy
end

--- Read the store. Values that no longer fit are skipped and reported: true|false, problems.
function Profiles:load()
  local data = self.store and self.store.read()
  if type(data) ~= "table" then return true, {} end
  self.saved = type(data.profiles) == "table" and data.profiles or {}
  return self.settings:from_table(data)
end

function Profiles:save()
  if not self.store then return false, "no store was given" end
  if self.current then self.saved[self.current] = snapshot(self) end
  local data = self.settings:to_table()
  data.profiles = self.saved
  return self.store.write(data)
end

--- Make `id` the scene on screen: the settings object now holds its values (defaults the first time).
function Profiles:show(id)
  if self.current == id then return end
  if self.current then self.saved[self.current] = snapshot(self) end
  local mine = self.saved[id]
  for _, setting in ipairs(self.scoped) do
    local value = mine and mine[setting]
    -- the first scene of a run with no profile keeps what was loaded; a later one starts from the defaults
    if value == nil and (self.current or mine) then value = self.settings:spec(setting).default end
    if value ~= nil and not self.settings:set(setting, value) then
      self.settings:reset(setting)      -- a saved value that no longer fits
    end
  end
  self.current = id
  self.overrides = {}
end

function Profiles:get(id)
  local value = self.overrides[id]
  if value ~= nil then return value end
  return self.settings:get(id)
end

function Profiles:override(values) self.overrides = values or {} end

--- What a scene gets as `ctx.settings`: only get(id), which sees the overrides.
function Profiles:reader()
  return { get = function(_, id) return self:get(id) end }
end

local function shown(spec, id)
  if not spec.only then return true end
  for _, only in ipairs(spec.only) do if only == id then return true end end
  return false
end

--- The settings seen through the current scene, for `modules.core.settings_view`: the saved values (not the overrides),
--- with `sections` and `in_section` listing only what matters to the scene on screen.
function Profiles:view()
  local profiles, settings = self, self.settings
  local proxy = {}
  function proxy:in_section(section)
    local list = {}
    for _, spec in ipairs(settings:in_section(section)) do
      if shown(spec, profiles.current) then list[#list + 1] = spec end
    end
    return list
  end
  function proxy:sections()
    local list = {}
    for _, section in ipairs(settings:sections()) do
      if #proxy:in_section(section) > 0 then list[#list + 1] = section end
    end
    return list
  end
  return setmetatable(proxy, { __index = function(_, key)
    local value = settings[key]
    if type(value) == "function" then return function(_, ...) return value(settings, ...) end end
    return value
  end })
end

return Profiles
