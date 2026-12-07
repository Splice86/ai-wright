-- Versioned, crash-tolerant persistence for a plain Lua table.
--
-- The file is a JSON envelope, not raw state:
--   { "format": "ai-wright.save", "version": 2, "saved_at": "...", "data": {...} }
--
--   local Persist = require("modules.core.persist")
--   Persist.write("save.json", store:to_table(), { version = 2 })
--   local data, info = Persist.read("save.json", {
--     version = 2,
--     validate = function(d) return type(d.root) == "table" end,
--     migrations = { [1] = function(old) old.root.newField = 0; return old end },
--   })
--
-- Writes are atomic through fileio. A healthy previous file is kept as `.bak`; an
-- unreadable primary is preserved as `.corrupt` before falling back. A file from a newer
-- version is never loaded: reading it fails with "newer save version N", leaving the
-- primary and the backup alone (it is not corrupt, and an older backup is not the player's
-- latest program). Unknown older versions are rejected unless a migration exists.
--
-- Paths are real file paths. `Persist.save_path("slot1.json")` gives one inside the
-- player's LÖVE save directory; a test passes a scratch path instead and never touches it.
-- Data must be JSON-safe: string keys or dense arrays, no functions or userdata. A table
-- keyed by sparse numbers comes back keyed by strings, so save lists of ids, not id maps.
local json = require("modules.core.json")
local fileio = require("modules.core.fileio")

local Persist = {}
Persist.FORMAT = "ai-wright.save"

local function exists(path)
  local handle = io.open(path, "rb")
  if handle then handle:close() return true end
  return false
end

local function read_text(path)
  return fileio.read_all(path)
end

local function parse(text)
  if type(text) ~= "string" or text == "" then return nil, "empty" end
  local ok, value = pcall(json.decode, text)
  if not ok or type(value) ~= "table" then return nil, "bad json" end
  if value.format ~= Persist.FORMAT then return nil, "not a save envelope" end
  return value
end

local function write_if_changed(path, text)
  return fileio.write_atomic(path, text)
end

--- Write a save. opts.version (default 1), opts.backup (default true), opts.format.
--- Returns true, or false and why.
function Persist.write(path, data, opts)
  opts = opts or {}
  local envelope = {
    format = opts.format or Persist.FORMAT,
    version = opts.version or 1,
    saved_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    data = data,
  }
  local ok, text = pcall(json.encode, envelope)
  if not ok then return false, text end
  -- Only rotate a healthy old save. A damaged primary must not destroy the last good backup.
  local old = read_text(path)
  if old then
    local parsed = parse(old)
    if parsed and opts.backup ~= false then write_if_changed(path .. ".bak", old) end
  end
  return write_if_changed(path, text .. "\n")
end

--- Read a save. Returns data, info; or nil, reason.
--- opts.version, opts.validate(data), opts.migrations { [old_version] = function(data) -> data },
--- opts.backup (default true), opts.on_old ("reject"|"accept").
function Persist.read(path, opts)
  opts = opts or {}
  local target = opts.version or 1
  local primary = read_text(path)
  local info = { source = "primary", version = nil }
  local primary_reason = nil

  local function accept(envelope, source)
    if type(envelope) ~= "table" or envelope.data == nil then return nil, "save has no data" end
    local version = tonumber(envelope.version) or 0
    if version > target then return nil, "newer save version " .. tostring(version), true end
    local data = envelope.data
    if version < target then
      if opts.on_old == "accept" then
        -- keep it
      elseif opts.migrations and opts.migrations[version] then
        local ok, migrated = pcall(opts.migrations[version], data, version, target)
        if not ok then return nil, "migration failed: " .. tostring(migrated) end
        data = migrated
      else
        return nil, "old save version " .. tostring(version)
      end
    end
    if opts.validate then
      local ok, valid, reason = pcall(opts.validate, data)
      if not ok then return nil, "validate failed: " .. tostring(valid) end
      if valid == false then return nil, reason or "save rejected" end
    end
    info.source, info.version = source, version
    return data, info
  end

  if primary then
    local envelope = parse(primary)
    if envelope then
      local data, reason, newer = accept(envelope, "primary")
      if data ~= nil then return data, info end
      -- Written by a newer build: say so, and touch nothing.
      if newer then return nil, reason end
      primary_reason = reason
    end
    -- Keep the bad file for inspection; fall back to the backup if there is one.
    if opts.backup ~= false then write_if_changed(path .. ".corrupt", primary) end
  end

  if opts.backup ~= false then
    local backup = read_text(path .. ".bak")
    if backup then
      local envelope = parse(backup)
      if envelope then
        local data, reason = accept(envelope, "backup")
        if data ~= nil then return data, info end
        -- Report why the primary failed first: it is the file the player last saved.
        return nil, primary_reason or reason
      end
    end
  end
  return nil, primary and "unreadable save" or "no save"
end

--- A path for `name` inside the player's save directory (LÖVE's, which `t.identity` in
--- conf.lua names), creating the directory if needed. Returns nil and why when there is no
--- LÖVE filesystem to ask, as in a plain Lua test: pass an explicit path there.
function Persist.save_path(name)
  if not (love and love.filesystem and love.filesystem.getSaveDirectory) then
    return nil, "no LÖVE filesystem: pass an explicit path"
  end
  local directory = love.filesystem.getSaveDirectory()
  local ok, why = fileio.ensure_dir(directory)
  if not ok then return nil, why end
  return directory .. "/" .. tostring(name)
end

--- Does a save file exist?
function Persist.exists(path) return exists(path) end

--- Delete a save and its `.bak` and `.corrupt` siblings. Missing files are not an error;
--- always returns true.
function Persist.remove(path)
  pcall(os.remove, path)
  pcall(os.remove, path .. ".bak")
  pcall(os.remove, path .. ".corrupt")
  return true
end

return Persist
