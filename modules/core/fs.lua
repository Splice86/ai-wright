-- The filesystem as a small table, so a module that reads folders does not depend on LÖVE.
--
-- Modules that walk directories (content, assets, the test run) take an `fs` argument with
-- this shape and never call `love.filesystem` themselves:
--
--   fs.items(path)  -> list of names in a directory (empty when it does not exist)
--   fs.is_dir(path) -> boolean
--   fs.exists(path) -> boolean
--   fs.read(path)   -> contents, or nil and why
--   fs.load(path)   -> a compiled Lua chunk, or nil and why
--
--   local Fs = require("modules.core.fs")
--   content:load_dir("entity", "modules/program/content/entities", Fs.love())
--
--   -- in a test: a folder that exists only in memory
--   local fs = Fs.memory({ ["content/items/sword.lua"] = 'return { name = "Sword" }' })
--
-- Boundaries: `Fs.love()` is the one place these modules touch `love.filesystem`. It reads
-- the program's own files (and the save directory), which is where content and assets live.
-- `Fs.memory` is pure Lua and is what makes a folder-reading module testable on a worker.
local Fs = {}

--- LÖVE's filesystem. Paths are relative to the program's root, with forward slashes.
function Fs.love()
  assert(love and love.filesystem, "Fs.love needs love.filesystem")
  local lfs = love.filesystem
  return {
    items = function(path)
      local ok, items = pcall(lfs.getDirectoryItems, path)
      return ok and items or {}
    end,
    is_dir = function(path)
      local info = lfs.getInfo(path)
      return info ~= nil and info.type == "directory"
    end,
    exists = function(path) return lfs.getInfo(path) ~= nil end,
    read = function(path) return lfs.read(path) end,
    load = function(path) return lfs.load(path) end,
  }
end

--- A filesystem made of a table: { ["dir/file.lua"] = "contents", ... }. Directories are
--- implied by the paths.
function Fs.memory(files)
  files = files or {}
  local function children(path)
    local prefix = path == "" and "" or (path:gsub("/$", "") .. "/")
    local names, seen = {}, {}
    for file in pairs(files) do
      if file:sub(1, #prefix) == prefix then
        local name = file:sub(#prefix + 1):match("^[^/]+")
        if name and not seen[name] then
          seen[name] = true
          names[#names + 1] = name
        end
      end
    end
    table.sort(names)
    return names
  end
  local fs = {}
  function fs.items(path) return children(path) end
  function fs.is_dir(path) return files[path] == nil and #children(path) > 0 end
  function fs.exists(path) return files[path] ~= nil or fs.is_dir(path) end
  function fs.read(path)
    local text = files[path]
    if type(text) ~= "string" then return nil, "no such file: " .. tostring(path) end
    return text
  end
  function fs.load(path)
    local text, why = fs.read(path)
    if not text then return nil, why end
    local compile = loadstring or load
    return compile(text, "@" .. path)
  end
  return fs
end

return Fs
