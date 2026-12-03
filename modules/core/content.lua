-- Content: the program's definitions as validated data, kept apart from the code that uses them.
--
-- What a grunt is, what level 3 contains and what a sword costs are data. They live in
-- files grouped by kind, one definition per file, and no rule or screen is written for one
-- of them in particular:
--
--   modules/program/content/
--     entities/  grunt.lua  archer.lua     each file:  return { name = "Grunt", hp = 20, ... }
--     items/     sword.lua
--     maps/      level01.lua
--
--   local Content = require("modules.core.content")
--   local content = Content.new()
--   content:kind("item",   { fields = { name = "string", price = { type = "number", min = 0 } } })
--   content:kind("entity", { fields = {
--     name    = "string",
--     hp      = { type = "number", min = 1, default = 10 },
--     faction = { type = "string", one_of = { "player", "enemy" } },
--     drops   = { type = "list", of = "string", ref = "item", default = {} },
--   } })
--   local fs = require("modules.core.fs").love()
--   content:load_dir("item", "modules/program/content/items", fs)
--   content:load_dir("entity", "modules/program/content/entities", fs)
--   local ok, errors = content:validate()         -- every reference points at something
--
--   local grunt = content:get("entity", "grunt")  -- shared and read-only by convention
--   local mine = content:copy("entity", "grunt")  -- a private copy to change
--
-- Adding a unit is adding a file. A typo in a field name, a missing value, a number out of
-- range or a drop that names no item is reported when content loads, with the file and
-- the field, instead of crashing a mission an hour in. One bad file does not stop the rest.
--
-- A content file is data, not a program: it is run with no globals at all, so it cannot
-- `require`, call LÖVE or reach the program, and a function or userdata anywhere in a
-- definition is refused. Behaviour belongs in systems; a definition names it with an id
-- (`ai = "patrol"`) that a system interprets.
--
-- Boundaries: pure Lua, no love.*. Reading a folder needs a filesystem, and it is passed
-- in (`load_dir(kind, dir, fs)`): the program's loader passes `modules.core.fs`'s LÖVE one, a
-- test passes an in-memory one. Content says nothing about how a thing looks beyond naming
-- asset ids: images and sounds are `modules.core.assets`.
local Content = {}
Content.__index = Content

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = copy(item) end
  return out
end

local function is_list(value)
  if type(value) ~= "table" then return false end
  local count = 0
  for _ in pairs(value) do count = count + 1 end
  return count == #value
end

--- The first thing in `value` that is not plain data, as a path, or nil.
local function not_data(value, path, depth)
  local kind = type(value)
  if kind == "function" or kind == "userdata" or kind == "thread" then return path .. " is a " .. kind end
  if kind == "table" then
    if depth > 32 then return path .. " is nested too deeply (or refers to itself)" end
    for key, item in pairs(value) do
      local found = not_data(item, path .. "." .. tostring(key), depth + 1)
      if found then return found end
    end
  end
  return nil
end

function Content.new()
  return setmetatable({ kinds = {}, defs = {}, error_entries = {} }, Content)
end

local function normalize(spec)
  if type(spec) == "string" then return { type = spec } end
  return spec
end

--- Declare a kind of definition.
--- spec.fields = { name = "string" | { type, optional, default, min, max, one_of, of, ref } }
---   type: "string" | "number" | "integer" | "boolean" | "table" | "list"
---   of:   the type of a list's items;  ref: the kind an id (or a list of ids) must exist in
--- spec.open = true accepts fields the schema does not name.
--- spec.check(def) -> true | false, reason: a rule across fields.
function Content:kind(name, spec)
  assert(type(name) == "string" and name ~= "", "Content:kind needs a name")
  spec = spec or {}
  local fields = {}
  for field, field_spec in pairs(spec.fields or {}) do fields[field] = normalize(field_spec) end
  self.kinds[name] = { name = name, fields = fields, open = spec.open == true, check = spec.check }
  self.defs[name] = self.defs[name] or {}
  return self
end

--- The names of the kinds, sorted.
function Content:kinds_list()
  local names = {}
  for name in pairs(self.kinds) do names[#names + 1] = name end
  table.sort(names)
  return names
end

local function type_ok(value, wanted)
  if wanted == "integer" then return type(value) == "number" and value == math.floor(value) end
  if wanted == "list" then return is_list(value) end
  return type(value) == wanted
end

local function check_field(errors, kind, id, field, spec, value)
  local function fail(message)
    errors[#errors + 1] = { kind = kind, id = id, field = field, error = message }
  end
  if not type_ok(value, spec.type or "string") then
    return fail("expected " .. tostring(spec.type or "string") .. ", got " .. type(value))
  end
  if spec.min and type(value) == "number" and value < spec.min then fail("must be at least " .. spec.min) end
  if spec.max and type(value) == "number" and value > spec.max then fail("must be at most " .. spec.max) end
  if spec.one_of then
    local found = false
    for _, allowed in ipairs(spec.one_of) do if allowed == value then found = true end end
    if not found then fail("must be one of " .. table.concat(spec.one_of, ", ") .. "; got " .. tostring(value)) end
  end
  if spec.type == "list" and spec.of then
    for index, item in ipairs(value) do
      if not type_ok(item, spec.of) then fail("item " .. index .. ": expected " .. spec.of .. ", got " .. type(item)) end
    end
  end
end

--- Add one definition. Returns it, or nil and a list of errors ({ kind, id, field, error }).
--- Defaults are filled in and `def.id` is set. A refused definition is not stored.
function Content:add(kind, id, def, origin)
  local schema = self.kinds[kind]
  local errors = {}
  local function fail(message, field)
    errors[#errors + 1] = { kind = kind, id = id, field = field, error = message, path = origin }
  end
  if not schema then
    fail("unknown kind: " .. tostring(kind))
  elseif type(id) ~= "string" or id == "" then
    fail("a definition needs a string id")
  elseif type(def) ~= "table" then
    fail("a definition must be a table, got " .. type(def))
  elseif self.defs[kind][id] then
    fail("duplicate id")
  elseif not_data(def, id, 0) then
    -- Nothing more is checked once it is not data: copying a table that refers to itself
    -- would never end (a stack overflow out of load_dir, losing every later file).
    fail("content must be plain data: " .. not_data(def, id, 0))
  else
    local out = copy(def)
    for field, spec in pairs(schema.fields) do
      if out[field] == nil then
        if spec.default ~= nil then
          out[field] = copy(spec.default)
        elseif not spec.optional then
          fail("missing", field)
        end
      end
      if out[field] ~= nil then check_field(errors, kind, id, field, spec, out[field]) end
    end
    if not schema.open then
      for field in pairs(out) do
        if not schema.fields[field] and field ~= "id" then fail("unknown field (a typo?)", field) end
      end
    end
    if #errors == 0 and schema.check then
      local ok, accepted, reason = pcall(schema.check, out)
      if not ok then fail("check failed: " .. tostring(accepted))
      elseif accepted == false then fail(reason or "rejected by the kind's check") end
    end
    if #errors == 0 then
      out.id = id
      self.defs[kind][id] = out
      return out
    end
  end
  for _, entry in ipairs(errors) do
    entry.path = entry.path or origin
    self.error_entries[#self.error_entries + 1] = entry
  end
  return nil, errors
end

--- Add many: `defs` is a map id -> definition. Returns how many were stored, and the errors.
function Content:load_table(kind, defs, origin)
  local ids = {}
  for id in pairs(defs or {}) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)
  local stored, errors = 0, {}
  for _, id in ipairs(ids) do
    local def, why = self:add(kind, id, defs[id], origin)
    if def then stored = stored + 1 else for _, entry in ipairs(why) do errors[#errors + 1] = entry end end
  end
  return stored, errors
end

--- Load every `*.lua` file under `dir` (subfolders included) as one definition of `kind`.
--- The id is the file's name without `.lua`. Each file is run with no globals and must
--- return a table. Returns how many were stored, and the errors.
--- fs = { items(path) -> names, is_dir(path) -> boolean, load(path) -> chunk | nil, why }:
--- `require("modules.core.fs").love()` in the program, `Fs.memory{...}` in a test.
function Content:load_dir(kind, dir, fs)
  assert(type(fs) == "table" and fs.items and fs.load,
    "Content:load_dir needs a filesystem: pass require(\"modules.core.fs\").love(), or Fs.memory{...} in a test")
  local stored, errors = 0, {}
  local function fail(path, id, message)
    local entry = { kind = kind, id = id, path = path, error = message }
    errors[#errors + 1] = entry
    self.error_entries[#self.error_entries + 1] = entry
  end
  local function walk(path)
    local names = {}
    for index, name in ipairs(fs.items(path)) do names[index] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      local file = path .. "/" .. name
      if fs.is_dir(file) then
        walk(file)
      elseif name:match("%.lua$") then
        local id = name:gsub("%.lua$", "")
        local chunk, why = fs.load(file)
        if not chunk then
          fail(file, id, "cannot load: " .. tostring(why))
        else
          if setfenv then setfenv(chunk, {}) end        -- data only: no require, no love, no program
          local ok, def = pcall(chunk)
          if not ok then
            fail(file, id, "content files are data and run with no globals: " .. tostring(def))
          else
            local added, add_errors = self:add(kind, id, def, file)
            if added then stored = stored + 1 else for _, entry in ipairs(add_errors) do errors[#errors + 1] = entry end end
          end
        end
      end
    end
  end
  walk((dir:gsub("/$", "")))
  return stored, errors
end

--- The definition, or nil and why. Shared: treat it as read-only, `copy` it to change it.
function Content:get(kind, id)
  local defs = self.defs[kind]
  if not defs then return nil, "unknown kind: " .. tostring(kind) end
  local def = defs[id]
  if not def then return nil, "unknown " .. tostring(kind) .. ": " .. tostring(id) end
  return def
end

--- Is there a definition of this kind with this id?
function Content:has(kind, id)
  return self.defs[kind] ~= nil and self.defs[kind][id] ~= nil
end

--- A private deep copy of a definition, for per-instance data that changes.
function Content:copy(kind, id)
  local def, why = self:get(kind, id)
  if not def then return nil, why end
  return copy(def)
end

--- Every id of a kind, sorted.
function Content:ids(kind)
  local ids = {}
  for id in pairs(self.defs[kind] or {}) do ids[#ids + 1] = id end
  table.sort(ids)
  return ids
end

--- Every definition of a kind, in id order.
function Content:all(kind)
  local out = {}
  for index, id in ipairs(self:ids(kind)) do out[index] = self.defs[kind][id] end
  return out
end

--- Check every `ref` now that everything is loaded. Returns true, or false and the errors.
function Content:validate()
  local errors = {}
  for _, kind in ipairs(self:kinds_list()) do
    local schema = self.kinds[kind]
    for _, id in ipairs(self:ids(kind)) do
      local def = self.defs[kind][id]
      for field, spec in pairs(schema.fields) do
        local value = def[field]
        if spec.ref and value ~= nil then
          local wanted = type(value) == "table" and value or { value }
          for _, target in ipairs(wanted) do
            if not self:has(spec.ref, target) then
              errors[#errors + 1] = { kind = kind, id = id, field = field,
                error = "no " .. spec.ref .. " named " .. tostring(target) }
            end
          end
        end
      end
    end
  end
  table.sort(errors, function(a, b)
    if a.kind ~= b.kind then return a.kind < b.kind end
    if a.id ~= b.id then return a.id < b.id end
    return tostring(a.field) < tostring(b.field)
  end)
  for _, entry in ipairs(errors) do self.error_entries[#self.error_entries + 1] = entry end
  return #errors == 0, errors
end

--- Every error recorded so far: { { kind, id, field?, path?, error } }.
function Content:errors() return self.error_entries end
function Content:clear_errors() self.error_entries = {} return self end

--- One line per error, for a log or a test message.
function Content.format(errors)
  local lines = {}
  for index, entry in ipairs(errors or {}) do
    lines[index] = string.format("%s %s%s: %s%s", tostring(entry.kind), tostring(entry.id),
      entry.field and ("." .. tostring(entry.field)) or "", tostring(entry.error),
      entry.path and (" (" .. entry.path .. ")") or "")
  end
  return table.concat(lines, "\n")
end

--- Counts per kind: what an agent reads to see what the program contains.
function Content:describe()
  local out = {}
  for _, kind in ipairs(self:kinds_list()) do out[kind] = #self:ids(kind) end
  return out
end

return Content
