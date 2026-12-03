-- Assets: images, sounds, fonts and shaders by id, loaded once, released as a set.
--
-- Media live in `assets/`, grouped by kind, and are never loaded by the code that uses
-- them. Program code and content name an asset by id; this module is the only place a path
-- becomes a LÖVE object:
--
--   assets/
--     images/  hero.png  tiles.png
--     sounds/  shot.wav
--     music/   theme.ogg
--     fonts/   ui.ttf
--     shaders/ glow.glsl
--     models/  crate.obj  robot.glb
--
--   local Assets = require("modules.core.assets")
--   local assets = Assets.new()                       -- LÖVE loaders, when LÖVE has them
--   assets:scan("assets")                             -- ids from file names: image "hero", sound "shot"
--   assets:declare({ font = { ui = { path = "assets/fonts/ui.ttf", size = 16 } } })
--   local image = assets:get("image", "hero")         -- loaded on first use, then cached
--
--   -- models have no loader here: a 3D game adds one (`modules.3d.models`), then
--   local model = assets:get("model", "crate")        -- assets/models/crate.obj, as geometry
--
--   -- an asset made in code instead of read from a file: a generated texture, a placeholder
--   -- shape, a synthesised sound. It is made on first use and again after a release.
--   assets:declare({ image = { checker = { make = function() return make_checker_image() end } },
--                    model = { post = { make = function() return MeshGen.new():cylinder(0, 0, 0, 0.2, 2) end } } })
--
--   local done, total = assets:load_some(4)           -- a few per frame, behind a progress bar
--   assets:release()                                  -- before a reload, or on quit
--
-- A missing or broken file is an error in `assets:errors()` and a placeholder in the program,
-- not a crash: `get` then returns nil and the reason, and the caller draws a box. With no
-- window (a test, a worker thread, `--test`) there are no loaders, every asset is a small
-- descriptor table, and code that only passes handles around runs unchanged.
--
-- Use what LÖVE already has rather than rebuilding it: one sprite sheet and Quads instead
-- of many small images, `SpriteBatch` for many sprites of one texture, `ParticleSystem`
-- for particles, `love.graphics.newText` for text that does not change.
--
-- Boundaries: this is an adapter. The simulation never holds an image or a source, only
-- ids, so saves, snapshots and tests stay data. Loaders are injected (`opts.loaders`),
-- which is what makes it testable and what a different host would replace.
local Assets = {}
Assets.__index = Assets

--- File extensions that say what kind of asset a file is, for `scan`.
Assets.EXTENSIONS = {
  png = "image", jpg = "image", jpeg = "image", bmp = "image", tga = "image",
  wav = "sound", ogg = "sound", mp3 = "sound", flac = "sound",
  ttf = "font", otf = "font",
  glsl = "shader", frag = "shader",
  obj = "model", gltf = "model", glb = "model",
}

--- Folders that override the extension: an .ogg under `music/` is streamed, not decoded whole.
Assets.FOLDERS = { music = "music", sounds = "sound", images = "image", fonts = "font", shaders = "shader", data = "data", models = "model" }

--- Loaders backed by LÖVE. A kind whose LÖVE module is absent (no window, a worker thread)
--- has no loader, and its assets resolve to descriptors.
function Assets.love_loaders()
  local loaders = {}
  if not love then return loaders end
  if love.graphics and love.graphics.newImage then
    loaders.image = function(entry) return love.graphics.newImage(entry.path, entry.settings) end
    loaders.font = function(entry) return love.graphics.newFont(entry.path, entry.size or 14) end
    loaders.shader = function(entry) return love.graphics.newShader(entry.path) end
  end
  if love.audio and love.audio.newSource then
    loaders.sound = function(entry) return love.audio.newSource(entry.path, "static") end
    loaders.music = function(entry) return love.audio.newSource(entry.path, "stream") end
  end
  if love.filesystem and love.filesystem.read then
    loaders.data = function(entry)
      local text, why = love.filesystem.read(entry.path)
      if not text then error(why, 0) end
      return text
    end
  end
  return loaders
end

--- opts.loaders: { kind = function(entry) -> handle } (default: LÖVE's, where available)
function Assets.new(opts)
  opts = opts or {}
  return setmetatable({
    loaders = opts.loaders or Assets.love_loaders(),
    entries = {},          -- kind -> id -> { kind, id, path, ... }
    handles = {},          -- kind -> id -> handle
    order = {},            -- declaration order, for load_some
    error_entries = {},
    generation = 1,
  }, Assets)
end

--- Declare assets: { image = { hero = "assets/images/hero.png" }, font = { ui = { path = ..., size = 16 } } }.
--- Declaring an id again replaces it (and drops its loaded handle).
function Assets:declare(manifest)
  local kinds = {}
  for kind in pairs(manifest or {}) do kinds[#kinds + 1] = kind end
  table.sort(kinds)
  for _, kind in ipairs(kinds) do
    local ids = {}
    for id in pairs(manifest[kind]) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local spec = manifest[kind][id]
      local entry = type(spec) == "table" and spec or { path = spec }
      local stored = { kind = kind, id = id }
      for key, value in pairs(entry) do stored[key] = value end
      self.entries[kind] = self.entries[kind] or {}
      if not self.entries[kind][id] then self.order[#self.order + 1] = stored
      else
        for index, old in ipairs(self.order) do if old.kind == kind and old.id == id then self.order[index] = stored end end
        if self.handles[kind] then self.handles[kind][id] = nil end
      end
      self.entries[kind][id] = stored
    end
  end
  return self
end

--- Declare every media file under `root` by convention: the id is the file name without
--- its extension, the kind comes from the first folder (`images/`, `sounds/`, `music/`,
--- `fonts/`, `shaders/`, `data/`) or else the extension. Returns how many were declared.
--- fs = { items(path), is_dir(path) }; the default is LÖVE's (`modules.core.fs`).
function Assets:scan(root, fs)
  fs = fs or require("modules.core.fs").love()
  root = (root or "assets"):gsub("/$", "")
  local found = {}
  local count = 0
  local function walk(path, folder_kind)
    local names = {}
    for index, name in ipairs(fs.items(path)) do names[index] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      local file = path .. "/" .. name
      if fs.is_dir(file) then
        walk(file, folder_kind or Assets.FOLDERS[name])
      else
        local id, extension = name:match("^(.+)%.([%w]+)$")
        local kind = folder_kind or (extension and Assets.EXTENSIONS[extension:lower()])
        if id and kind then
          found[kind] = found[kind] or {}
          if found[kind][id] then
            self.error_entries[#self.error_entries + 1] = { kind = kind, id = id, path = file,
              error = "two files share the id " .. id .. ": " .. found[kind][id] }
          else
            found[kind][id] = file
            count = count + 1
          end
        end
      end
    end
  end
  walk(root, nil)
  self:declare(found)
  return count
end

local function load(self, entry)
  local loader = self.loaders[entry.kind]
  if not loader then
    -- No host to load it with: a descriptor stands in, so ids still resolve.
    return { kind = entry.kind, id = entry.id, path = entry.path, placeholder = true }
  end
  -- `make` builds the asset in code; it still needs the kind's host to exist (a generated
  -- texture needs a GPU), so headless it is a descriptor like any other.
  local ok, handle = pcall(entry.make or loader, entry)
  if not ok or handle == nil then
    local why = ok and "the loader returned nothing" or tostring(handle)
    self.error_entries[#self.error_entries + 1] = { kind = entry.kind, id = entry.id, path = entry.path, error = why }
    return nil, why
  end
  return handle
end

--- The asset, loading it on first use. Returns nil and why for an undeclared id or a
--- file that would not load; the failure is recorded once and not retried every frame.
function Assets:get(kind, id)
  local cache = self.handles[kind]
  if not cache then cache = {}; self.handles[kind] = cache end
  local handle = cache[id]
  if handle ~= nil then
    if handle == false then return nil, "failed to load " .. kind .. " " .. tostring(id) end
    return handle
  end
  local entry = self.entries[kind] and self.entries[kind][id]
  if not entry then
    return nil, "undeclared " .. tostring(kind) .. ": " .. tostring(id)
  end
  local loaded, why = load(self, entry)
  cache[id] = loaded or false
  if not loaded then return nil, why end
  return loaded
end

--- Has an asset been declared under this kind and id? (Declared; it may not be loaded yet.)
function Assets:has(kind, id)
  return self.entries[kind] ~= nil and self.entries[kind][id] ~= nil
end

--- Load up to `count` assets that are not loaded yet (default: all). Returns the number
--- loaded so far and the total declared, which is exactly what a progress bar needs.
function Assets:load_some(count)
  local budget = count or math.huge
  local loaded = 0
  for _, entry in ipairs(self.order) do
    local cache = self.handles[entry.kind]
    if cache and cache[entry.id] ~= nil then
      loaded = loaded + 1
    elseif budget > 0 then
      self:get(entry.kind, entry.id)
      budget = budget - 1
      loaded = loaded + 1
    end
  end
  return loaded, #self.order
end

--- Drop every loaded handle, calling `:release()` on those that have it. Declarations
--- stay, so the next `get` loads again: this is the asset scope a live reload rebuilds.
function Assets:release()
  for _, cache in pairs(self.handles) do
    for _, handle in pairs(cache) do
      if handle and type(handle) ~= "string" and type(handle) ~= "number" then
        local ok, release = pcall(function() return handle.release end)
        if ok and type(release) == "function" then pcall(release, handle) end
      end
    end
  end
  self.handles = {}
  self.generation = self.generation + 1
  return self
end

--- Every declared asset as data, in declaration order: { kind, id, path, loaded }.
function Assets:describe()
  local out = {}
  for index, entry in ipairs(self.order) do
    local cache = self.handles[entry.kind]
    local handle = cache and cache[entry.id]
    out[index] = { kind = entry.kind, id = entry.id, path = entry.path, loaded = handle ~= nil and handle ~= false }
  end
  return out
end

--- { { kind, id, path, error } } for every asset that failed, and every id clash in a scan.
function Assets:errors() return self.error_entries end
function Assets:clear_errors() self.error_entries = {} return self end

return Assets
