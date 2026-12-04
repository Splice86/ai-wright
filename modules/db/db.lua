-- db.db: a SQLite database used from the main thread without blocking it. Every operation
-- runs on the database's own thread; the frame only sends requests and collects answers.
--
--   local Db = require("modules.db")
--   local db = Db.open({ path = "inventory.db" })          -- under the save directory
--   db:migrate({ "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, qty INTEGER)" })
--   local add = db:exec("INSERT INTO items (name, qty) VALUES (:name, :qty)", { name = "rope", qty = 2 })
--   local list = db:query("SELECT * FROM items WHERE qty >= ?", { 1 })
--   -- every frame:
--   db:update()
--   if list.done then
--     if list.ok then show(list.rows) else report(list.error, list.code) end
--   end
--   -- on quit:
--   db:wait(db:close(), 2)
--
-- A call returns a handle at once: `done`, then `ok`, and for a query `rows` (a list of
-- tables keyed by column name) and `columns`; for exec `changes` and `last_id`; for a
-- transaction `results`; for migrate `version` and `applied`. A failure is a result, not an
-- error: `ok = false`, `error` (SQLite's message), `code` ("SQLITE_CONSTRAINT", ...), `rc`
-- (the extended code). Handles finish in the order the calls were made. A programmer mistake
-- (SQL that is not a string, a value that cannot be bound, a call after close) raises.
--
-- Values are always bound, never pasted into SQL: `?`, `?3`, `:name`, `@name`, `$name`.
-- See modules/db/sqlite.lua for how Lua values map to SQLite's, and docs/DB.md.
--
-- Why not modules.core.jobs: a jobs pool hands each job to whichever worker is free, and a
-- job keeps nothing between calls. A connection is a native handle that must stay on one
-- thread, a ":memory:" database lives inside its connection, and statement order matters.
-- So each database gets one dedicated thread (modules/db/worker.lua) and its own channels.
--
-- Boundaries: an adapter over love.thread. The SQL and the data are the caller's.
local Db = {}
Db.__index = Db

local WORKER = "modules/db/worker.lua"

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function worker_source()
  if love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(WORKER) then return WORKER end
  local file = io.open(WORKER, "rb")
  if not file then return nil end
  local code = file:read("*a")
  file:close()
  return code
end

--- A BLOB value for a parameter: `Db.blob(bytes)`. A plain Lua string binds as TEXT.
function Db.blob(bytes)
  assert(type(bytes) == "string", "Db.blob needs a string of bytes")
  return { blob = bytes }
end

--- An exact 64-bit INTEGER for a parameter, from its decimal string: `Db.int64("9223372036854775807")`.
--- Integers outside +-2^53 come back from a query as such strings.
function Db.int64(text)
  assert(type(text) == "string" and text:match("^%-?%d+$"), "Db.int64 needs a decimal string")
  return { int64 = text }
end

--- Where `path` is opened: ":memory:" and absolute paths as they are; anything else under
--- `save_dir`. Returns the path and, for a save-directory path, the relative part.
function Db.resolve(path, save_dir)
  assert(type(path) == "string" and path ~= "", "Db.open needs opts.path (a file name, an absolute path or \":memory:\")")
  if path == ":memory:" or path:match("^/") or path:match("^%a:[/\\]") or path:match("^\\\\") then
    return path, nil
  end
  assert(type(save_dir) == "string" and save_dir ~= "",
    "Db.open: a relative path needs the save directory (love.filesystem) or opts.save_dir")
  return save_dir:gsub("[/\\]+$", "") .. "/" .. path, path
end

local function check_value(value, where)
  local kind = type(value)
  if value == nil or kind == "number" or kind == "string" or kind == "boolean" then return end
  if kind == "table" and type(value.blob) == "string" and next(value, next(value)) == nil then return end
  if kind == "table" and type(value.int64) == "string" and next(value, next(value)) == nil then return end
  error(where .. " is a " .. kind .. " that cannot be bound (use a number, string, boolean, nil, Db.blob or Db.int64)", 4)
end

local function check_statement(sql, params, where)
  if type(sql) ~= "string" or not sql:match("%S") then error(where .. ": the SQL must be a non-empty string", 3) end
  if params == nil then return end
  if type(params) ~= "table" then error(where .. ": params must be a table", 3) end
  for key, value in pairs(params) do
    if type(key) ~= "string" and type(key) ~= "number" then error(where .. ": a params key must be a name or a position", 3) end
    check_value(value, where .. " params." .. tostring(key))
  end
end

--- Open a database. opts.path: a file under the save directory ("program.db"), an absolute path,
--- or ":memory:". opts.lib: the SQLite library to load (default: searched, see docs/DB.md).
--- opts.readonly (an existing file, never changed), opts.wal (default true), opts.busy_timeout (ms, default 5000), opts.timeout (seconds a
--- call may wait for its answer, default 30), opts.save_dir (instead of the save directory),
--- opts.thread (false: run every call inline on this thread), opts.clock.
--- Returns the db; `db.opened` is a handle that finishes when the connection is open (or not).
function Db.open(opts)
  assert(type(opts) == "table", "Db.open needs an options table")
  local save_dir = opts.save_dir
  if save_dir == nil and opts.path ~= ":memory:" then
    local ok, dir = pcall(function() return love.filesystem.getSaveDirectory() end)
    save_dir = ok and dir or nil
  end
  local path, relative = Db.resolve(opts.path, save_dir)
  local conn_opts = { path = path, relative = (not opts.save_dir) and relative or nil, lib = opts.lib,
    names = opts.names, wal = opts.wal, busy_timeout = opts.busy_timeout, readonly = opts.readonly }
  local self = setmetatable({
    path = path, timeout = opts.timeout or 30, clock = opts.clock or now,
    pending = {}, next_id = 1, closed = false, ready = false, answered = 0,
  }, Db)
  self.opened = { id = 0, op = "open", done = false }

  local can_thread = opts.thread ~= false and love and love.thread and love.thread.newThread
  local source = can_thread and worker_source()
  if source then
    self.requests, self.replies = love.thread.newChannel(), love.thread.newChannel()
    self.thread = love.thread.newThread(source)
    self.thread:start(self.requests, self.replies, package.path, conn_opts)
    self.opened.queued_at = self.clock()
    self.pending[0] = self.opened
  else
    local Conn = require("modules.db.conn")
    local conn, why, code = Conn.open(conn_opts)
    self.conn, self.open_error = conn, why
    self:_finish(self.opened, { ok = conn ~= nil, error = why, code = code, version = conn and conn.version or nil })
  end
  return self
end

function Db:_finish(handle, reply)
  if handle.done then return end
  for key, value in pairs(reply) do
    if key ~= "id" then handle[key] = value end
  end
  handle.done = true
  handle.ok = reply.ok == true
  handle.seconds = self.clock() - (handle.queued_at or self.clock())
  if handle.id == 0 then
    self.ready = handle.ok
    if not handle.ok then self.open_error = handle.error end
  end
  self.answered = self.answered + 1
end

function Db:_send(request)
  if self.closed then error("db: the database is closed (db:close was called); open it again to use it", 3) end
  local handle = { id = self.next_id, op = request.op, done = false, queued_at = self.clock() }
  request.id = handle.id
  self.next_id = self.next_id + 1
  if self.thread then
    self.pending[handle.id] = handle
    self.requests:push(request)
  elseif self.conn then
    self:_finish(handle, self.conn:handle(request))
  else
    self:_finish(handle, { ok = request.op == "close", error = request.op ~= "close"
      and ("the database did not open: " .. tostring(self.open_error)) or nil, code = "SQLITE_CANTOPEN", rc = 14 })
  end
  return handle
end

--- One statement that returns rows. The handle gets `rows` and `columns`.
function Db:query(sql, params)
  check_statement(sql, params, "db:query")
  return self:_send({ op = "query", sql = sql, params = params })
end

--- One statement that changes data (INSERT, UPDATE, DELETE, CREATE...). The handle gets
--- `changes` and `last_id`.
function Db:exec(sql, params)
  check_statement(sql, params, "db:exec")
  return self:_send({ op = "exec", sql = sql, params = params })
end

--- Several statements, all or none: { { sql, params }, ... }. The handle gets `results`, one
--- per statement; on a failure, nothing is kept and `index` names the statement that failed.
function Db:transaction(list)
  if type(list) ~= "table" or #list == 0 then error("db:transaction needs a list of { sql, params }", 2) end
  for index, item in ipairs(list) do
    if type(item) ~= "table" then error("db:transaction: item " .. index .. " must be { sql, params }", 2) end
    check_statement(item[1], item[2], "db:transaction item " .. index)
  end
  return self:_send({ op = "transaction", list = list })
end

--- Bring the schema up to date. `steps[i]` is the SQL that takes the database from version
--- i - 1 to i (kept in PRAGMA user_version); only the steps not yet applied run, in one
--- transaction. Never edit or reorder a step that has shipped: add a new one. The handle gets
--- `version` and `applied`.
function Db:migrate(steps)
  if type(steps) ~= "table" then error("db:migrate needs a list of SQL strings", 2) end
  for index, sql in ipairs(steps) do
    if type(sql) ~= "string" or not sql:match("%S") then error("db:migrate: step " .. index .. " must be SQL", 2) end
  end
  return self:_send({ op = "migrate", steps = steps })
end

--- Close the database after the calls already made. Further calls raise. Returns a handle;
--- on quit, `db:wait(db:close(), 2)`. Calling it again returns the same handle.
function Db:close()
  if self.closing then return self.closing end
  local handle = self:_send({ op = "close" })
  self.closed, self.closing = true, handle
  if self.conn then self.conn = nil end
  return handle
end

--- Collect answers. Call once per frame. Returns how many handles finished.
function Db:update()
  if not self.thread then return 0 end
  local before = self.answered
  -- Read whether the thread runs before draining: once it has ended, all it said is queued.
  local running = self.thread:isRunning()
  while true do
    local reply = self.replies:pop()
    if not reply then break end
    local handle = self.pending[reply.id]
    if handle then
      self.pending[reply.id] = nil
      self:_finish(handle, reply)
    end
  end
  local clock = self.clock()
  local died = not running and self.thread:getError()
  for id, handle in pairs(self.pending) do
    if died or not running then
      self.pending[id] = nil
      self:_finish(handle, { ok = false, code = "lua", rc = 1,
        error = "the database thread stopped: " .. tostring(died or "it ended") })
    elseif clock - handle.queued_at > self.timeout then
      self.pending[id] = nil
      self:_finish(handle, { ok = false, code = "timeout", rc = 0,
        error = "no answer from the database in " .. self.timeout .. "s" })
    end
  end
  return self.answered - before
end

--- Block until `handle` is done (or every call so far, with no handle), or `timeout`
--- seconds pass. For loading screens, quitting and tests; never in the middle of play.
--- Returns true when done.
function Db:wait(handle, timeout)
  local deadline = self.clock() + (timeout or self.timeout)
  while true do
    self:update()
    if (handle and handle.done) or (not handle and next(self.pending) == nil) then return true end
    if self.clock() > deadline then return false end
    if love and love.timer and love.timer.sleep then love.timer.sleep(0.0005) end
  end
end

return Db
