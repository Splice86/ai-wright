-- modules/addons/format.lua -- the add-on manifest: what an add-on says about itself, defined once, and the
-- checks a host runs on it before loading anything.
--
--   local Format = require("modules.addons.format")
--   local manifest, problems = Format.validate(json.decode(text))      -- defaults filled in, or nil + list
--   local ok, why = Format.compatible(manifest, { version = Addons.VERSION, has = has_module, grants = {...} })
--   if Format.matches(manifest, { labels = { "room1" }, kind = "launcher" }) then ... end
--
-- A manifest is a JSON object (`manifest.json` beside the add-on's entry file):
--
--   name         required  "filecache": letters, digits, _ and -, a letter first; the folder's name
--   version      required  "1.2.0": major.minor.patch, optionally -pre or +build
--   description  required  one line, at most 300 characters
--   kind         optional  what sort of add-on, for the host ("module" when absent; a host names the kinds it runs)
--   labels       optional  ["room1", "camera"]: lower case tags to list and filter by
--   entry        optional  the Lua file that returns the add-on ("program.lua" when absent), inside the folder
--   files        optional  what is copied when it is installed (the entry when absent), inside the folder
--   requires     optional  { "ai_wright": ">=1.0", "modules": ["modules.core.widgets"] }: the add-on API version
--                          it was written for (Addons.VERSION; ">=x.y", "^x.y" or "x.y" = same major, at least
--                          x.y; "=x.y.z" exactly) and modules that must load
--   permissions  optional  ["network", "emit"]: what it will do; a host that passes `grants` refuses the rest
--   needs        optional  an object, free form: what it needs around it (a service, a screen feature), for people
--
-- Any other key is kept as it is (a host's own notes: "opened_by", "tests").
--
-- The fields below are DATA, mirrored in `format.json` for hosts that are not Lua (a catalog's shell script
-- checks manifests with it); `tests/format_suite.lua` fails when the two differ. A pattern uses only what Lua
-- patterns and regular expressions read the same way: ^ and $, bracket classes with ranges, + * ?.
-- Pure: no love.*, no files.
local Format = {}

Format.FILE = "manifest.json"

Format.fields = {
  { key = "name", type = "string", required = true, pattern = "^[A-Za-z][A-Za-z0-9_-]*$", max = 64 },
  { key = "version", type = "string", required = true,
    pattern = "^[0-9]+[.][0-9]+[.][0-9]+[-+]?[0-9A-Za-z.+-]*$", max = 64 },
  { key = "description", type = "string", required = true, max = 300 },
  { key = "kind", type = "string", pattern = "^[a-z][a-z0-9_-]*$", max = 32, default = "module" },
  { key = "labels", type = "array", max = 16, default = {},
    items = { type = "string", pattern = "^[a-z0-9][a-z0-9_.:-]*$", max = 32 } },
  { key = "entry", type = "string", path = true, pattern = "^[A-Za-z0-9_][A-Za-z0-9_./-]*[.]lua$", max = 128,
    default = "program.lua" },
  { key = "files", type = "array", max = 256, default_from = "entry",
    items = { type = "string", path = true, pattern = "^[A-Za-z0-9_][A-Za-z0-9_./-]*$", max = 128 } },
  { key = "requires", type = "object", default = {}, fields = {
    { key = "ai_wright", type = "string", pattern = "^[>=^]*[0-9]+[0-9.]*$", max = 32 },
    { key = "modules", type = "array", max = 64,
      items = { type = "string", pattern = "^[A-Za-z_][A-Za-z0-9_.]*$", max = 128 } },
  } },
  { key = "permissions", type = "array", max = 32, default = {},
    items = { type = "string", pattern = "^[a-z][a-z0-9_.:-]*$", max = 32 } },
  { key = "needs", type = "object" },
}

local function is_array(value)
  if type(value) ~= "table" then return false end
  local count = 0
  for _ in pairs(value) do count = count + 1 end
  for index = 1, count do if value[index] == nil then return false end end
  return true
end

-- A path inside the add-on: relative, no empty, "." or ".." segment.
local function inside(path)
  if path:sub(1, 1) == "/" then return false end
  for segment in (path .. "/"):gmatch("([^/]*)/") do
    if segment == "" or segment == "." or segment == ".." then return false end
  end
  return true
end

local function check(rule, value, where, problems)
  local kind = rule.type
  if kind == "string" then
    if type(value) ~= "string" then problems[#problems + 1] = where .. " must be text"; return end
    if value == "" and rule.required then problems[#problems + 1] = where .. " is empty"; return end
    if rule.max and #value > rule.max then
      problems[#problems + 1] = where .. " is longer than " .. rule.max .. " characters"; return
    end
    if rule.pattern and not value:match(rule.pattern) then
      problems[#problems + 1] = where .. " is not valid: " .. string.format("%q", value); return
    end
    if rule.path and not inside(value) then
      problems[#problems + 1] = where .. " must be a path inside the add-on: " .. string.format("%q", value)
    end
  elseif kind == "array" then
    if not is_array(value) then problems[#problems + 1] = where .. " must be a list"; return end
    if rule.max and #value > rule.max then
      problems[#problems + 1] = where .. " has more than " .. rule.max .. " entries"; return
    end
    for index, item in ipairs(value) do check(rule.items, item, where .. "[" .. index .. "]", problems) end
  elseif kind == "object" then
    if type(value) ~= "table" or (next(value) ~= nil and is_array(value)) then
      problems[#problems + 1] = where .. " must be an object"; return
    end
    for _, field in ipairs(rule.fields or {}) do
      if value[field.key] ~= nil then check(field, value[field.key], where .. "." .. field.key, problems) end
    end
  end
end

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = copy(v) end
  return out
end

--- Check a decoded manifest. Returns a copy with the defaults filled in (a field's `default`; `default_from`: a
--- list holding that field's value, so `files` = { entry }), or nil and the list of problems, one sentence each.
function Format.validate(manifest)
  if type(manifest) ~= "table" or is_array(manifest) and next(manifest) ~= nil then
    return nil, { "the manifest must be a JSON object" }
  end
  local problems = {}
  for _, field in ipairs(Format.fields) do
    local value = manifest[field.key]
    if value == nil then
      if field.required then problems[#problems + 1] = field.key .. " is missing" end
    else
      check(field, value, field.key, problems)
    end
  end
  if #problems > 0 then return nil, problems end
  local out = copy(manifest)
  for _, field in ipairs(Format.fields) do
    if out[field.key] == nil and field.default ~= nil then out[field.key] = copy(field.default) end
  end
  for _, field in ipairs(Format.fields) do
    if out[field.key] == nil and field.default_from then out[field.key] = { out[field.default_from] } end
  end
  return out
end

--- "1.2.3-rc1" -> { 1, 2, 3 } (missing parts are 0), or nil.
function Format.parse_version(text)
  if type(text) ~= "string" then return nil end
  local digits = text:match("^([0-9][0-9.]*)")
  if not digits then return nil end
  local parts = {}
  for number in digits:gmatch("[0-9]+") do parts[#parts + 1] = tonumber(number) end
  for index = #parts + 1, 3 do parts[index] = 0 end
  return parts
end

local function compare(a, b)
  for index = 1, 3 do
    if a[index] ~= b[index] then return a[index] < b[index] and -1 or 1 end
  end
  return 0
end

--- Whether `version` ("1.4.0") meets `constraint` (">=1.2", "^1.2", "1.2", "=1.2.3"). Returns true, or
--- false and a sentence.
function Format.satisfies(version, constraint)
  local have = Format.parse_version(version)
  if not have then return false, "not a version: " .. tostring(version) end
  local op, rest = tostring(constraint):match("^([>=^]*)(.*)$")
  local want = Format.parse_version(rest)
  if not want then return false, "not a version constraint: " .. tostring(constraint) end
  local order = compare(have, want)
  local ok
  if op == ">=" then ok = order >= 0
  elseif op == "=" then ok = order == 0
  elseif op == "^" or op == "" then ok = have[1] == want[1] and order >= 0
  else return false, "not a version constraint: " .. tostring(constraint) end
  if ok then return true end
  return false, "needs ai-wright add-on API " .. tostring(constraint) .. ", this is " .. tostring(version)
end

--- Whether this host can run the (validated) manifest. `host`:
---   version   the add-on API version the host runs (Addons.VERSION)
---   kinds     optional list of the kinds it runs
---   has       optional function(module_name) -> bool, for requires.modules
---   grants    optional list of the permissions it gives; without it permissions are not checked
--- Returns true, or false and the list of reasons.
function Format.compatible(manifest, host)
  host = host or {}
  local reasons = {}
  if host.kinds then
    local found = false
    for _, kind in ipairs(host.kinds) do if kind == manifest.kind then found = true end end
    if not found then
      reasons[#reasons + 1] = "this host does not run kind " .. string.format("%q", tostring(manifest.kind))
    end
  end
  local requires = manifest.requires or {}
  if requires.ai_wright and host.version then
    local ok, why = Format.satisfies(host.version, requires.ai_wright)
    if not ok then reasons[#reasons + 1] = why end
  end
  if requires.modules and host.has then
    for _, name in ipairs(requires.modules) do
      if not host.has(name) then reasons[#reasons + 1] = "needs " .. name .. ", which is not here" end
    end
  end
  if host.grants then
    local granted = {}
    for _, name in ipairs(host.grants) do granted[name] = true end
    for _, name in ipairs(manifest.permissions or {}) do
      if not granted[name] then reasons[#reasons + 1] = "asks for permission " .. name .. ", not granted here" end
    end
  end
  if #reasons > 0 then return false, reasons end
  return true
end

--- Whether a manifest passes a filter: `labels` (every one present), `kind`. A nil filter matches all.
function Format.matches(manifest, filter)
  if not filter then return true end
  if filter.kind and manifest.kind ~= filter.kind then return false end
  local have = {}
  for _, label in ipairs(manifest.labels or {}) do have[label] = true end
  for _, label in ipairs(filter.labels or {}) do
    if not have[label] then return false end
  end
  return true
end

return Format
