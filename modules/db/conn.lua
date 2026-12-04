-- db.conn: one SQLite connection, used on the thread that opened it. Every call returns a
-- plain-data result: { ok = true, ... } or { ok = false, error, code, rc }.
--
--   local Conn = require("modules.db.conn")
--   local conn, why = Conn.open({ path = ":memory:" })
--   conn:exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)")
--   conn:exec("INSERT INTO t (name) VALUES (:name)", { name = "ada" })  -> { ok, changes, last_id }
--   conn:query("SELECT * FROM t WHERE id = ?", { 1 })                    -> { ok, rows, columns }
--   conn:transaction({ { "INSERT ...", { 1 } }, { "UPDATE ...", {} } })   -> { ok, results } | { ok = false, index, ... }
--   conn:migrate({ "CREATE TABLE ...", "ALTER TABLE ..." })               -> { ok, version, applied }
--   conn:handle(request)       -- the same, from a request table (what the db thread receives)
--   conn:close()
--
-- `query` and `exec` take exactly one statement; parameters are always bound, never pasted
-- into the SQL. A parameter the statement has but `params` lacks is NULL; a key in `params`
-- that the statement does not have is an error (a misspelt name). `migrate` steps are SQL
-- scripts (several statements each are fine) with no parameters.
--
-- Boundaries: owns a sqlite3* (cdata) and so never crosses threads. modules.db runs it on a
-- dedicated thread; `Db.open{ thread = false }` runs it inline.
local Sqlite = require("modules.db.sqlite")

local Conn = {}
Conn.__index = Conn

local function failure(message, code, rc, extra)
  local out = { ok = false, error = message, code = code or "SQLITE_ERROR", rc = rc or 1 }
  for key, value in pairs(extra or {}) do out[key] = value end
  return out
end

local function create_parent(relative)
  -- The save directory and the folders under it are made through love.filesystem, which
  -- knows the identity; an absolute path's folder is the caller's to make.
  if not relative then return end
  local folder = relative:match("^(.*)/[^/]*$")
  pcall(function()
    love.filesystem.createDirectory(folder or "")
  end)
end

--- Open a connection. opts.path (absolute, or ":memory:"), opts.readonly (a file that must exist
--- and is never changed: no journal mode switch, writes are refused), opts.lib, opts.names (see
--- `Sqlite.load`), opts.wal (default true: WAL journal for files), opts.busy_timeout (ms a
--- locked database is retried, default 5000), opts.relative (the path under the save
--- directory, whose folders are created first). Returns the connection, or nil, message, code.
function Conn.open(opts)
  assert(type(opts) == "table" and type(opts.path) == "string", "Conn.open needs opts.path")
  local readonly = opts.readonly == true
  if readonly and opts.path == ":memory:" then
    return nil, "a :memory: database cannot be opened read only: it would always be empty", "SQLITE_MISUSE"
  end
  local lib, why = Sqlite.load({ lib = opts.lib, names = opts.names })
  if not lib then return nil, why, "SQLITE_CANTOPEN" end
  if not readonly then create_parent(opts.relative) end
  local db, message, code = Sqlite.open(lib, opts.path, readonly and Sqlite.OPEN_READONLY or nil)
  if not db then return nil, message, code end
  lib.sqlite3_busy_timeout(db, opts.busy_timeout or 5000)
  local self = setmetatable({ lib = lib, db = db, path = opts.path, version = Sqlite.version(lib),
    cache = {}, cached = 0, readonly = readonly }, Conn)
  if readonly then
    -- SQLite opens lazily: read once, so a file that is not a database (or a WAL database whose
    -- side files cannot be made) fails here and not at the first query.
    local ok, read_why, read_code = Sqlite.exec(lib, db, "SELECT count(*) FROM sqlite_master")
    if not ok then
      self:close()
      return nil, "cannot read " .. opts.path .. ": " .. tostring(read_why), read_code
    end
  elseif opts.path ~= ":memory:" and opts.wal ~= false then
    local ok, wal_why, wal_code = Sqlite.exec(lib, db, "PRAGMA journal_mode=WAL")
    if not ok then
      self:close()
      return nil, "cannot switch " .. opts.path .. " to WAL: " .. tostring(wal_why), wal_code
    end
  end
  return self
end

-- Compiled statements are kept by their SQL, so a statement run again (10,000 inserts in a
-- transaction, the same query every second) is compiled once. At most CACHE are kept.
local CACHE = 64

local function compile(self, sql)
  local entry = self.cache[sql]
  if entry then
    self.cache[sql], self.cached = nil, self.cached - 1
    return entry
  end
  local lib, db = self.lib, self.db
  local stmt, rest, code, rc = Sqlite.prepare(lib, db, sql)
  if stmt == false then return nil, failure(rest, code, rc) end
  if stmt == nil then return nil, failure("the SQL holds no statement", "SQLITE_MISUSE", 21) end
  if rest:match("%S") then
    local more = Sqlite.prepare(lib, db, rest)
    if more ~= nil then
      if more then lib.sqlite3_finalize(more) end
      lib.sqlite3_finalize(stmt)
      return nil, failure("one statement per call: put several in db:transaction, or a migration step",
        "SQLITE_MISUSE", 21)
    end
  end
  return { stmt = stmt, keys = Sqlite.parameters(lib, stmt) }
end

local function keep(self, sql, entry)
  if self.cached < CACHE and self.db ~= nil then
    self.lib.sqlite3_reset(entry.stmt)
    self.cache[sql], self.cached = entry, self.cached + 1
  else
    self.lib.sqlite3_finalize(entry.stmt)
  end
end

-- Run one statement with `params` bound. Returns { ok, rows, columns, changes, last_id }.
local function run(self, sql, params)
  local lib, db = self.lib, self.db
  local entry, refused = compile(self, sql)
  if not entry then return refused end
  local stmt = entry.stmt
  local used = {}
  for index, key in ipairs(entry.keys) do
    used[key] = true
    local value = params and params[key]
    local result, why = Sqlite.bind(lib, stmt, index, value)
    if result ~= Sqlite.OK then
      keep(self, sql, entry)
      local where = type(key) == "number" and ("parameter " .. key) or (":" .. key)
      if result == nil then return failure(where .. ": " .. why, "SQLITE_MISMATCH", 20) end
      return failure(where .. ": " .. Sqlite.error_of(lib, db), Sqlite.CODES[result % 256], result)
    end
  end
  for key in pairs(params or {}) do
    if not used[key] then
      keep(self, sql, entry)
      local where = type(key) == "number" and ("params[" .. key .. "]") or ("params." .. tostring(key))
      return failure(where .. " is not a parameter of this statement", "SQLITE_RANGE", 25)
    end
  end
  local rows = {}
  local step = lib.sqlite3_step(stmt)
  -- Names after the first step: a statement recompiled for a changed schema may have new ones.
  local columns = Sqlite.columns(lib, stmt)
  while step == Sqlite.ROW do
    local row = {}
    for col = 1, #columns do row[columns[col]] = Sqlite.column(lib, stmt, col - 1) end
    rows[#rows + 1] = row
    step = lib.sqlite3_step(stmt)
  end
  if step ~= Sqlite.DONE then
    local message, name, number = Sqlite.error_of(lib, db)
    keep(self, sql, entry)
    return failure(message, name, number)
  end
  keep(self, sql, entry)
  return { ok = true, rows = rows, columns = columns, changes = tonumber(lib.sqlite3_changes(db)),
    last_id = Sqlite.integer(lib.sqlite3_last_insert_rowid(db)) }
end

--- One statement that returns rows: { ok, rows (a list of tables keyed by column name; a
--- NULL column is absent), columns (names, in order) }.
function Conn:query(sql, params)
  local result = run(self, sql, params)
  if result.ok then result.changes, result.last_id = nil, nil end
  return result
end

--- One statement that changes data: { ok, changes, last_id }.
function Conn:exec(sql, params)
  local result = run(self, sql, params)
  if result.ok then result.rows, result.columns = nil, nil end
  return result
end

local function rollback(self)
  Sqlite.exec(self.lib, self.db, "ROLLBACK")
end

--- Several statements, all or none: `list` is { { sql, params }, ... }. Returns { ok, results }
--- (one { changes, last_id, rows, columns } per statement), or the first failure with
--- `index`, after rolling everything back.
function Conn:transaction(list)
  -- A read-only connection takes no write lock: its transaction is one consistent view to read.
  local ok, why, code, rc = Sqlite.exec(self.lib, self.db, self.readonly and "BEGIN" or "BEGIN IMMEDIATE")
  if not ok then return failure(why, code, rc) end
  local results = {}
  for index, item in ipairs(list) do
    local result = run(self, item[1], item[2])
    if not result.ok then
      rollback(self)
      result.index = index
      return result
    end
    result.ok = nil
    if #result.rows == 0 and #result.columns == 0 then result.rows, result.columns = nil, nil end
    results[index] = result
  end
  ok, why, code, rc = Sqlite.exec(self.lib, self.db, "COMMIT")
  if not ok then
    rollback(self)
    return failure(why, code, rc)
  end
  return { ok = true, results = results }
end

--- Bring the schema up to date: `steps[i]` is the SQL that takes the database from version
--- i - 1 to i (PRAGMA user_version). The steps not yet applied run in one transaction.
--- Returns { ok, version, applied }; or a failure with `step`, everything rolled back. A read-only
--- connection applies nothing: it succeeds when the file is already at `#steps`.
function Conn:migrate(steps)
  local lib, db = self.lib, self.db
  if self.readonly then
    local current = run(self, "PRAGMA user_version")
    if not current.ok then return current end
    local version = current.rows[1] and current.rows[1].user_version or 0
    if version == #steps then return { ok = true, version = version, applied = 0 } end
    if version > #steps then
      return failure("the database is at version " .. version .. ", newer than the " .. #steps
        .. " migrations given", "newer", 0, { version = version })
    end
    return failure("the database is at version " .. version .. " and needs migrating to " .. #steps
      .. ", but it is open read only", "SQLITE_READONLY", 8, { version = version })
  end
  local ok, why, code, rc = Sqlite.exec(lib, db, "BEGIN IMMEDIATE")
  if not ok then return failure(why, code, rc) end
  local current = run(self, "PRAGMA user_version")
  if not current.ok then rollback(self) return current end
  local version = current.rows[1] and current.rows[1].user_version or 0
  if version > #steps then
    rollback(self)
    return failure("the database is at version " .. version .. ", newer than the " .. #steps
      .. " migrations given", "newer", 0, { version = version })
  end
  for step = version + 1, #steps do
    ok, why, code, rc = Sqlite.exec(lib, db, steps[step])
    if not ok then
      rollback(self)
      return failure("migration " .. step .. ": " .. tostring(why), code, rc, { step = step, version = version })
    end
  end
  if #steps > version then
    ok, why, code, rc = Sqlite.exec(lib, db, "PRAGMA user_version = " .. math.floor(#steps))
    if ok then ok, why, code, rc = Sqlite.exec(lib, db, "COMMIT") end
    if not ok then
      rollback(self)
      return failure(why, code, rc, { version = version })
    end
  else
    rollback(self)
  end
  return { ok = true, version = #steps, applied = #steps - version }
end

--- Close the connection. Safe to call twice.
function Conn:close()
  if self.db ~= nil then
    for sql, entry in pairs(self.cache) do self.lib.sqlite3_finalize(entry.stmt); self.cache[sql] = nil end
    self.cached = 0
    self.lib.sqlite3_close_v2(self.db)
    self.db = nil
  end
  return { ok = true }
end

--- Run a request table: { op = "query"|"exec"|"transaction"|"migrate"|"close", sql, params,
--- list, steps }. Returns the call's result.
function Conn:handle(request)
  local op = request.op
  if self.db == nil then return failure("the connection is closed", "SQLITE_MISUSE", 21) end
  if op == "query" then return self:query(request.sql, request.params)
  elseif op == "exec" then return self:exec(request.sql, request.params)
  elseif op == "transaction" then return self:transaction(request.list)
  elseif op == "migrate" then return self:migrate(request.steps)
  elseif op == "close" then return self:close()
  end
  return failure("unknown request " .. tostring(op), "SQLITE_MISUSE", 21)
end

return Conn
