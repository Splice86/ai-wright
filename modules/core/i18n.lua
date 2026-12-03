-- i18n: the words the player reads, as content, in more than one language.
--
-- Text is data. A screen asks for a string by key; which language answers is a setting.
--
--   -- modules/program/content/text/en.lua
--   return {
--     menu = { start = "Start", quit = "Quit" },
--     greeting = "Welcome back, {name}.",
--     coins = { one = "{count} coin", other = "{count} coins" },
--   }
--
--   local I18n = require("modules.core.i18n")
--   local text = I18n.new({ fallback = "en" })
--   text:load_dir("modules/program/content/text", fs)        -- en.lua, de.lua, ... (fs: modules.core.fs)
--   text:set_locale("de")
--
--   text:t("menu.start")                          --> "Starten"
--   text:t("greeting", { name = "Ada" })          --> "Willkommen zurück, Ada."
--   text:t("coins", { count = 3 })                --> "3 Münzen"   (picks one / other by `count`)
--
-- A key missing in the current language falls back to the fallback language; missing there
-- too, the key itself is shown (so the gap is visible on screen) and recorded in
-- `text:missing()`. `text:check()` lists every key one language has and another lacks,
-- which is the suite that keeps translations complete.
--
-- Boundaries: pure Lua, no love.*. Text files are data, run with no globals like every
-- content file. This module chooses strings; wrapping, right-to-left layout and shaping
-- are the UI toolkit's (`docs/UI_REFERENCE.md`).
local I18n = {}
I18n.__index = I18n

--- opts.fallback (the language used when a key is missing, default "en"),
--- opts.locale (the language to start in, default: the fallback),
--- opts.plural = { [locale] = function(count) -> "one" | "few" | "other" | ... }
function I18n.new(opts)
  opts = opts or {}
  local fallback = opts.fallback or "en"
  return setmetatable({
    fallback = fallback, locale = opts.locale or fallback, tables = {},
    plural = opts.plural or {}, missed = {}, missed_order = {},
  }, I18n)
end

local function flatten(into, prefix, value)
  for key, item in pairs(value) do
    local path = prefix == "" and tostring(key) or (prefix .. "." .. tostring(key))
    if type(item) == "table" and item.other == nil then
      flatten(into, path, item)
    else
      into[path] = item                      -- a string, or a plural table { one =, other = }
    end
  end
end

--- Add (or extend) a language from a nested table of strings.
function I18n:load(locale, strings)
  assert(type(locale) == "string" and type(strings) == "table", "I18n:load needs a locale and a table")
  self.tables[locale] = self.tables[locale] or {}
  flatten(self.tables[locale], "", strings)
  return self
end

--- Load every `<locale>.lua` in a folder. Each file is run with no globals and must return
--- a table. Returns how many languages loaded, and a list of { path, error }.
function I18n:load_dir(dir, fs)
  assert(type(fs) == "table" and fs.items and fs.load, "I18n:load_dir needs a filesystem (modules.core.fs)")
  local names, errors, loaded = {}, {}, 0
  for index, name in ipairs(fs.items(dir)) do names[index] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local locale = name:match("^(.+)%.lua$")
    if locale then
      local path = dir:gsub("/$", "") .. "/" .. name
      local chunk, why = fs.load(path)
      if not chunk then
        errors[#errors + 1] = { path = path, error = tostring(why) }
      else
        if setfenv then setfenv(chunk, {}) end
        local ok, strings = pcall(chunk)
        if ok and type(strings) == "table" then
          self:load(locale, strings)
          loaded = loaded + 1
        else
          errors[#errors + 1] = { path = path, error = ok and "a text file must return a table" or tostring(strings) }
        end
      end
    end
  end
  return loaded, errors
end

--- The locales that have strings loaded, sorted.
function I18n:locales()
  local out = {}
  for locale in pairs(self.tables) do out[#out + 1] = locale end
  table.sort(out)
  return out
end

--- Switch language. Returns false (and changes nothing) for a language that is not loaded.
function I18n:set_locale(locale)
  if not self.tables[locale] then return false, "no text is loaded for " .. tostring(locale) end
  self.locale = locale
  return true
end

local function category(self, locale, count)
  local rule = self.plural[locale]
  if rule then return rule(count) end
  return count == 1 and "one" or "other"
end

local function lookup(self, locale, key, values)
  local entry = self.tables[locale] and self.tables[locale][key]
  if entry == nil then return nil end
  if type(entry) == "table" then
    local count = values and tonumber(values.count)
    local form = count ~= nil and category(self, locale, count) or "other"
    if count == 0 and entry.zero then form = "zero" end
    entry = entry[form] or entry.other
  end
  return entry
end

--- The string for a key, with `{name}` placeholders filled from `values`.
function I18n:t(key, values)
  local text = lookup(self, self.locale, key, values)
  if text == nil and self.locale ~= self.fallback then text = lookup(self, self.fallback, key, values) end
  if text == nil then
    if not self.missed[key] then
      self.missed[key] = true
      self.missed_order[#self.missed_order + 1] = key
    end
    return key
  end
  if values then
    text = text:gsub("{([%w_]+)}", function(name)
      local value = values[name]
      if value == nil then return "{" .. name .. "}" end
      return tostring(value)
    end)
  end
  return text
end

--- Is there a string for this key, in the current locale or the fallback?
function I18n:has(key)
  return lookup(self, self.locale, key) ~= nil or lookup(self, self.fallback, key) ~= nil
end

--- Keys that were asked for and found in no language, in the order first asked.
function I18n:missing() return self.missed_order end

--- Keys the fallback language has that another language lacks, and the reverse.
--- Returns true, or false and a sorted list of { locale, key, problem }.
function I18n:check()
  local problems = {}
  local base = self.tables[self.fallback] or {}
  for _, locale in ipairs(self:locales()) do
    if locale ~= self.fallback then
      local other = self.tables[locale]
      for key in pairs(base) do
        if other[key] == nil then problems[#problems + 1] = { locale = locale, key = key, problem = "missing" } end
      end
      for key in pairs(other) do
        if base[key] == nil then problems[#problems + 1] = { locale = locale, key = key, problem = "not in " .. self.fallback } end
      end
    end
  end
  table.sort(problems, function(a, b)
    if a.locale ~= b.locale then return a.locale < b.locale end
    return a.key < b.key
  end)
  return #problems == 0, problems
end

return I18n
