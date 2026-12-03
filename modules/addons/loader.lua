-- modules/addons/loader.lua -- find add-ons in folders, read their manifests, and load their code fresh.
--
--   local loader = Loader.new({
--     roots = { "programs", "examples" },              -- searched in order; the first folder with the name wins
--     read = love.filesystem.read,                 -- path -> text | nil
--     list = love.filesystem.getDirectoryItems,    -- path -> { names }
--     host = { version = Addons.VERSION, kinds = { "launcher" }, has = Loader.has_module },
--   })
--   loader:list({ labels = { "room1" } })        -> { { name, version, kind, labels, description, root, ok, problems } }
--   loader:load("filecache")                       -> source | nil, reason
--
-- An add-on is a folder `<root>/<name>/` with `manifest.json` (`format.lua`) and its entry file (`program.lua`
-- unless the manifest names another). A folder without a manifest still loads when `manifest = "optional"`
-- (the default): it is then `{ name, version = "0.0.0", kind = "module", entry = "program.lua" }`; with
-- `manifest = "required"` it is refused.
--
-- `load` reads the entry file and compiles it every time, without `require` and its cache, so a new version
-- on disk is what the next load runs. It does not run it: the returned `source.chunk` is run by the slot
-- (`slot.lua`), under its hang check. Under LuaJIT the chunk and every function it defines are kept out of the
-- JIT (`jit.off(chunk, true)`): a count hook does not run in compiled code, so this is what lets the slot
-- interrupt an add-on stuck in a loop. `jit = true` keeps the JIT (faster, and a hang is then the
-- supervisor's to catch: `tools/kiosk-run.sh`). Code the add-on `require`s is not covered.
--
-- Adapter: files come through the injected `read`/`list`; it holds no state beyond its options.
local Format = require("modules.addons.format")
local json = require("modules.core.json")

local Loader = {}
Loader.__index = Loader

local NAME = "^[A-Za-z][A-Za-z0-9_-]*$"
local compile = loadstring or load

--- A `has` for `host`: whether `require(name)` succeeds.
function Loader.has_module(name)
  return (pcall(require, name))
end

--- opts.roots     folders to search, in order (default { "addons" })
--- opts.read      function(path) -> text | nil (required)
--- opts.list      function(path) -> { names } (for `list`; optional)
--- opts.manifest  "optional" (default) | "required"
--- opts.host      passed to Format.compatible: { version, kinds, has, grants }
--- opts.jit       true keeps the JIT on for add-on code (default: off, see above)
function Loader.new(opts)
  opts = opts or {}
  assert(type(opts.read) == "function", "Loader.new: opts.read(path) is required")
  return setmetatable({
    roots = opts.roots or { "addons" },
    read = opts.read,
    lister = opts.list,
    manifest_mode = opts.manifest or "optional",
    host = opts.host,
    jit = opts.jit == true,
  }, Loader)
end

local function read(self, path)
  local ok, text = pcall(self.read, path)
  if ok and type(text) == "string" then return text end
  return nil
end

-- The add-on's manifest as found on disk: validated, or nil and problems; `false` when there is none.
local function manifest_at(self, root, name)
  local text = read(self, root .. "/" .. name .. "/" .. Format.FILE)
  if not text then return false end
  local ok, decoded = pcall(json.decode, text)
  if not ok then return nil, { Format.FILE .. " is not JSON: " .. tostring(decoded) } end
  local manifest, problems = Format.validate(decoded)
  if not manifest then return nil, problems end
  if manifest.name ~= name then
    return nil, { "the manifest's name " .. string.format("%q", manifest.name) .. " is not the folder's" }
  end
  return manifest
end

-- The entry file to read: the manifest's. A folder whose manifest names none and that has only the deprecated
-- default entry file (OLD_ENTRY) still loads that file.
local OLD_ENTRY = "app.lua"  -- the deprecated default entry file
local function entry_of(self, dir, entry)
  if entry == "program.lua" and not read(self, dir .. "/" .. entry) and read(self, dir .. "/" .. OLD_ENTRY) then
    return OLD_ENTRY
  end
  return entry
end

local function has_entry(self, dir)
  return read(self, dir .. "/program.lua") or read(self, dir .. "/" .. OLD_ENTRY)
end

--- Where an add-on is and what it says: `{ name, root, dir, manifest, entry_path }`, or nil and a reason.
function Loader:find(name)
  if type(name) ~= "string" or not name:match(NAME) then return nil, "not an add-on name: " .. tostring(name) end
  for _, root in ipairs(self.roots) do
    local manifest, problems = manifest_at(self, root, name)
    local dir = root .. "/" .. name
    if manifest == nil then
      return nil, dir .. "/" .. Format.FILE .. ": " .. table.concat(problems, "; ")
    end
    if manifest == false then
      if has_entry(self, dir) then
        if self.manifest_mode == "required" then return nil, dir .. " has no " .. Format.FILE end
        manifest = Format.validate({ name = name, version = "0.0.0", description = name })
      end
    end
    if manifest then
      return { name = name, root = root, dir = dir, manifest = manifest, entry_path = dir .. "/" .. entry_of(self, dir, manifest.entry) }
    end
  end
  return nil, "there is no add-on called " .. name .. " (" .. table.concat(self.roots, ", ") .. ")"
end

--- Find, check against the host, read and compile. Returns
--- `{ name, version, manifest, path, chunk, module_name }` or nil and a reason (one sentence).
function Loader:load(name)
  local found, err = self:find(name)
  if not found then return nil, err end
  local manifest = found.manifest
  if self.host then
    local ok, reasons = Format.compatible(manifest, self.host)
    if not ok then return nil, name .. " " .. manifest.version .. ": " .. table.concat(reasons, "; ") end
  end
  local text = read(self, found.entry_path)
  if not text then return nil, found.entry_path .. " is missing" end
  local chunk, problem = compile(text, "@" .. found.entry_path)
  if not chunk then return nil, tostring(problem) end
  if jit and not self.jit then jit.off(chunk, true) end
  local module_name = (found.entry_path:gsub("%.lua$", ""):gsub("/", "."))
  return { name = name, version = manifest.version, manifest = manifest, path = found.entry_path,
           chunk = chunk, module_name = module_name, root = found.root }
end

--- Every add-on in the roots that passes `filter` (`Format.matches`: labels, kind), sorted by name. An add-on
--- whose manifest is wrong is listed with `ok = false` and its problems (and only when no filter is given).
function Loader:list(filter)
  assert(self.lister, "Loader:list needs opts.list")
  local out, seen = {}, {}
  for _, root in ipairs(self.roots) do
    local ok, names = pcall(self.lister, root)
    for _, name in ipairs(ok and type(names) == "table" and names or {}) do
      if not seen[name] and type(name) == "string" and name:match(NAME) then
        local manifest, problems = manifest_at(self, root, name)
        if manifest == false and has_entry(self, root .. "/" .. name) then
          manifest = self.manifest_mode ~= "required"
            and Format.validate({ name = name, version = "0.0.0", description = name }) or nil
          problems = manifest and nil or { "no " .. Format.FILE }
        end
        if manifest then
          seen[name] = true
          if Format.matches(manifest, filter) then
            local row = { name = name, version = manifest.version, kind = manifest.kind, labels = manifest.labels,
                          description = manifest.description, root = root, ok = true }
            if self.host then
              local fits, reasons = Format.compatible(manifest, self.host)
              if not fits then row.ok, row.problems = false, reasons end
            end
            out[#out + 1] = row
          end
        elseif problems then
          seen[name] = true
          if not filter then out[#out + 1] = { name = name, root = root, ok = false, problems = problems } end
        end
      end
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

return Loader
