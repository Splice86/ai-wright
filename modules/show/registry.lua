-- show.registry: the scenes a program can show, found as files in one folder. Guide: docs/SHOW.md.
--
--   local Registry = require("modules.show.registry")
--   local entries, problems = Registry.list(require("modules.core.fs").love(), "modules/program/scenes")
--   local scene = Registry.new(entries[1], { rng = rng, settings = reader })
--
-- Adding a scene is adding a file. Each file returns
--   { id = "stars", label = "Starfield", order = 20,
--     new = function(ctx) -> scene,
--     settings = { spec, ... },          -- optional; ids start with "stars." (see show.profiles)
--     traits = { calm, groove, wobble, fast, intense } }   -- optional, 0..1 each (see show.director)
-- and the object `new` returns is the program's own contract, by convention
--   scene:update(dt, heard), scene:draw(width, height), scene:release()
--
-- A file that will not load, or lacks `id` or `new`, is left out and reported in `problems`:
-- { { module = name, why = text }, ... }. Show or log them; a scene that silently vanishes is hard to find.
--
-- Boundaries: it reads a folder through `fs` and requires modules. No love.* of its own.
local Registry = {}

--- The scenes in `dir` (a path from the program's root), in `order` then id. `load` stands in for require.
function Registry.list(fs, dir, load)
  load = load or require
  dir = dir:gsub("/+$", "")
  local found, problems, seen = {}, {}, {}
  for _, name in ipairs(fs.items(dir)) do
    local file = name:match("^(.+)%.lua$")
    if file then
      local module = dir:gsub("/", ".") .. "." .. file
      local ok, def = pcall(load, module)
      if not ok then
        problems[#problems + 1] = { module = module, why = tostring(def) }
      elseif type(def) ~= "table" or type(def.id) ~= "string" or type(def.new) ~= "function" then
        problems[#problems + 1] = { module = module, why = "needs a string id and a new function" }
      elseif seen[def.id] then
        problems[#problems + 1] = { module = module, why = "id " .. def.id .. " is already used by " .. seen[def.id] }
      else
        seen[def.id] = module
        found[#found + 1] = { id = def.id, label = def.label or def.id, order = def.order or 100,
          settings = def.settings or {}, traits = def.traits or {}, new = def.new, module = module }
      end
    end
  end
  table.sort(found, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.id < b.id end)
  return found, problems
end

function Registry.new(entry, ctx)
  return entry.new(ctx)
end

return Registry
