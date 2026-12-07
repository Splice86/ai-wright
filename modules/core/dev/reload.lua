-- Hot reload of Lua modules, with a transaction and rollback.
--
-- This is for reloadable presentation and program layers, not for the bootstrap.
-- The stable main.lua should keep `love.*` callbacks and dispatch into a reloadable
-- Program/scene; then this module can replace the modules underneath without touching the
-- host callbacks.
--
--   local reload = Reload.new({
--     snapshot = function() return state:snapshot() end,
--     restore = function(s) state:restore(s) end,
--     rebuild = function() Program = require("modules.program.program"); Program.load() end,
--     smoke = function() Program.update(0); Program.draw() end,
--     watch = { "modules/program/" },                       -- the whole reloadable layer
--     ignore = { "modules/program/init.lua" },              -- except the host adapter
--     all = true,                                          -- reload the layer together
--   })
--   -- in update:
--   reload:update()
--   -- on a bridge request:
--   local report = reload:apply({ "modules/program/ui/hud.lua" })
--
-- A reload is: snapshot -> invalidate old modules -> require new code ->
-- rebuild -> smoke -> commit. Any failure restores package.loaded and rebuilds the
-- old generation.
local Reload = {}
Reload.__index = Reload

local function clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function module_name(path)
  path = tostring(path)
  path = path:gsub("\\", "/")
  path = path:gsub("%.lua$", "")
  path = path:gsub("^%./", "")
  path = path:gsub("/", ".")
  path = path:gsub("%.init$", "")          -- a package's init.lua is required by the package's name
  return path
end

local function under(path, prefix)
  path = path:gsub("\\", "/")
  prefix = prefix:gsub("\\", "/"):gsub("/+$", "")
  return path == prefix or path:sub(1, #prefix + 1) == prefix .. "/"
end

--- opts.snapshot/restore: optional state transaction
--- opts.rebuild: called after invalidation and before smoke; must recreate systems/scenes
--- opts.smoke: optional function to run one safe frame; errors trigger rollback
--- opts.watch: files, and directories (ending in "/": every .lua file under them), to watch
--- opts.ignore: files, and directories (ending in "/"), never watched or reloaded by the
---   watcher. Use it to watch a whole layer (`modules/program/`) while leaving its host
---   adapter out: the adapter owns the LÖVE callbacks and the watch list, so it needs a
---   restart like main.lua.
--- opts.all: when any watched file changes, reload every watched file. Use it for a set of
---   modules that require each other: a module keeps the copy of another it required at the
---   top, so reloading one alone leaves the rest talking to the old one.
--- opts.interval: seconds between looks at the disk, and between automatic applies (default 0.25)
--- opts.stamp(path) -> number | nil and opts.list(dir) -> files: how the disk is read
---   (defaults: LÖVE's filesystem; a test passes its own), opts.clock: seconds
--- opts.log: function(level, event, data)
function Reload.new(opts)
  opts = opts or {}
  return setmetatable({
    snapshot = opts.snapshot,
    restore = opts.restore,
    rebuild = assert(opts.rebuild, "Reload.new needs a rebuild function"),
    smoke = opts.smoke,
    watch = opts.watch or {},
    ignore = opts.ignore or {},
    interval = opts.interval or 0.25,
    now = opts.clock or clock,           -- a test passes its own clock instead of waiting
    all = opts.all == true,
    stamp = opts.stamp,                  -- defaults filled in below, once they are defined
    list = opts.list,
    log = opts.log,
    pending = nil,
    next_apply = 0,
    generation = 0,
    stamps = {},
    last_report = nil,
    paused = false,
  }, Reload)
end

local function log(self, level, event, data)
  if self.log then pcall(self.log, level, event, data) end
end

local function file_stamp(path)
  if love and love.filesystem and love.filesystem.getInfo then
    local info = love.filesystem.getInfo(path, "file")
    if info and info.modtime then return info.modtime end
    return info and 1 or nil
  end
  local handle = io.open(path, "rb")
  if not handle then return nil end
  handle:close()
  return 1
end

--- Mark changed paths for the next safe point. `paths` may be files or directory prefixes.
function Reload:request(paths)
  self.pending = self.pending or {}
  for _, path in ipairs(paths or {}) do self.pending[#self.pending + 1] = path end
  return self.pending
end

--- Every `.lua` file under a directory, sorted. A directory's own timestamp changes when
--- a file is added or removed, not when one is edited, so a watched directory is watched
--- file by file.
local function lua_files(dir)
  local out = {}
  if not (love and love.filesystem and love.filesystem.getDirectoryItems) then return out end
  local function walk(path)
    local ok, items = pcall(love.filesystem.getDirectoryItems, path)
    if not ok then return end
    table.sort(items)
    for _, name in ipairs(items) do
      local child = path .. "/" .. name
      local info = love.filesystem.getInfo(child)
      if info and info.type == "directory" then walk(child)
      elseif name:match("%.lua$") then out[#out + 1] = child end
    end
  end
  walk((dir:gsub("/+$", "")))
  return out
end

--- Is `path` under one of the `ignore` entries? A directory entry ends in "/".
local function ignored(list, path)
  if not list or #list == 0 then return false end
  path = path:gsub("\\", "/")
  for _, pattern in ipairs(list) do
    if under(path, pattern) then return true end
  end
  return false
end

--- Check watched paths. A changed file is queued; the apply happens at the next safe
--- update. This is what reloads the program when the agent, or anyone, saves a file: no
--- harness has to tell the program what changed. The disk is read at most once per `interval`.
function Reload:tick_watch()
  self.stamp, self.list = self.stamp or file_stamp, self.list or lua_files
  local now = self.now()
  if now < (self.next_scan or 0) then return end
  self.next_scan = now + self.interval
  local first = not self.scanned
  self.scanned = true
  for _, path in ipairs(self.watch) do
    local files = path:sub(-1) == "/" and self.list(path) or { path }
    for _, file in ipairs(files) do
      if not ignored(self.ignore, file) then
        local stamp = self.stamp(file)
        local known = self.stamps[file]
        -- A file that appears after the first scan is new code, and counts as a change.
        if stamp and ((known and stamp ~= known) or (not known and not first)) then self:request({ file }) end
        self.stamps[file] = stamp or known
      end
    end
  end
end

--- Every file being watched, with directories expanded: what "reload everything" means.
function Reload:watched()
  self.stamp, self.list = self.stamp or file_stamp, self.list or lua_files
  local out = {}
  for _, path in ipairs(self.watch) do
    local files = path:sub(-1) == "/" and self.list(path) or { path }
    for _, file in ipairs(files) do
      if not ignored(self.ignore, file) then out[#out + 1] = file end
    end
  end
  return out
end

--- Forget the loaded modules under these paths, so the next `require` reads the files again.
--- Returns what was loaded before, for putting back if the new code fails.
function Reload:invalidate(paths)
  local saved = {}
  local keys = {}
  for _, path in ipairs(paths or {}) do
    local base = module_name(path)
    for key, value in pairs(package.loaded) do
      if key == base or key:sub(1, #base + 1) == base .. "." then
        if not saved[key] then
          saved[key] = value
          keys[#keys + 1] = key
        end
      end
    end
    -- A file path may be under a package whose module name differs from the path
    -- (for example, modules/core/widgets.lua -> modules.core.widgets). The
    -- exact match above is the common case; callers with a different mount should
    -- pass module names rather than paths.
  end
  for _, key in ipairs(keys) do package.loaded[key] = nil end
  return saved, keys
end

local function restore_loaded(saved)
  for key, value in pairs(saved) do package.loaded[key] = value end
end

--- Apply a reload now: the given paths, or what is pending, or (asked for with neither)
--- every watched file. Returns a report: { ok, paths, generation, ms, error, modules }
function Reload:apply(paths)
  paths = paths or self.pending or self:watched()
  if self.all then paths = self:watched() end
  self.pending = nil
  local started = clock()
  local report = { ok = false, paths = paths, generation = self.generation + 1, modules = {} }
  local state
  if self.snapshot then
    local ok, value = pcall(self.snapshot)
    if not ok then
      report.error = "snapshot failed: " .. tostring(value)
      self.last_report = report
      log(self, "error", "reload", report)
      return report
    end
    state = value
  end
  local saved, keys = self:invalidate(paths)
  report.modules = keys
  log(self, "info", "reload_start", { paths = paths, modules = keys })
  local ok, err = xpcall(function()
    self.rebuild()
    if self.smoke then self.smoke() end
  end, function(e)
    return tostring(e) .. "\n" .. debug.traceback("", 2)
  end)
  if ok then
    self.generation = self.generation + 1
    report.ok = true
    report.generation = self.generation
    -- Kept so the generation can still be undone after it committed (`revert`): a runtime error in
    -- the frames after a reload is as much a failed reload as an error in `rebuild`.
    self.last_commit = { generation = self.generation, saved = saved, keys = keys, state = state,
      paths = paths, at = self.now() }
  else
    restore_loaded(saved)
    local restored, restore_err = pcall(function()
      self.rebuild()
      if self.smoke then self.smoke() end
    end)
    if not restored then err = tostring(err) .. "\nrollback failed: " .. tostring(restore_err) end
    if state ~= nil and self.restore then pcall(self.restore, state) end
    report.error = err
    log(self, "error", "reload_failed", { error = err, paths = paths })
  end
  report.ms = (clock() - started) * 1000
  self.last_report = report
  log(self, report.ok and "info" or "error", report.ok and "reload_ok" or "reload_failed", report)
  return report
end

--- Call once per frame. Applies a queued reload at a safe point.
function Reload:update(dt)
  self:tick_watch()
  if not self.pending then return nil end
  local now = self.now()
  if now < self.next_apply then return nil end
  self.next_apply = now + self.interval
  return self:apply()
end

--- Undo the generation that committed last, after the fact: put back the modules it replaced,
--- rebuild from them, smoke test, and restore the state snapshot taken just before it. Use it when
--- the new code fails at run time, a few frames after its reload succeeded. `generation` must be
--- that generation (the current one), so a stale request cannot undo a later reload.
--- Returns a report `{ ok, rolled_back, generation, ms, error, modules }`, or nil when there is
--- nothing to undo. The files on disk are unchanged: the next save of a watched file reloads again.
function Reload:revert(generation, reason)
  local commit = self.last_commit
  if not commit or commit.generation ~= self.generation or (generation and generation ~= commit.generation) then
    return nil
  end
  self.last_commit = nil
  local started = clock()
  local report = { ok = false, rolled_back = commit.generation, paths = commit.paths, modules = commit.keys,
    reason = reason and tostring(reason) or nil }
  for _, key in ipairs(commit.keys) do package.loaded[key] = commit.saved[key] end
  local ok, err = xpcall(function()
    self.rebuild()
    if self.smoke then self.smoke() end
  end, function(e)
    return tostring(e) .. "\n" .. debug.traceback("", 2)
  end)
  if commit.state ~= nil and self.restore then
    local restored, why = pcall(self.restore, commit.state)
    if ok and not restored then ok, err = false, "restore failed: " .. tostring(why) end
  end
  self.generation = self.generation + 1
  report.generation = self.generation
  report.ok = ok
  report.error = not ok and tostring(err) or nil
  report.ms = (clock() - started) * 1000
  self.last_report = report
  log(self, ok and "warn" or "error", ok and "reverted" or "revert_failed", report)
  return report
end

--- Undo the last successful generation by reloading its modules from disk.
--- Useful for a manual "revert" button when the source tree has been restored.
function Reload:rollback()
  if self.last_report and self.last_report.paths then
    return self:apply(self.last_report.paths)
  end
  return nil
end

return Reload
