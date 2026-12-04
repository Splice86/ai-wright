-- Machine-readable index of modules.db, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.db.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no I/O), "adapter" (native or thread I/O), "service" (main-thread state)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "db"

-- Native code this package loads, and where it has been run.
Manifest.native = {
  library = "libsqlite3 (3.7.14 or newer), through LuaJIT FFI",
  search = { Linux = "sqlite3, libsqlite3.so.0, libsqlite3.so", OSX = "libsqlite3.dylib (ships with macOS)",
    Windows = "sqlite3.dll beside the program (not shipped by Windows)" },
  tested = { "Linux x64" },
}

Manifest.modules = {
  {
    name = "db", path = "modules/db/init.lua", kind = "pure", deterministic = true,
    summary = "Entry point: Db.open, Db.blob, Db.int64, Db.resolve, and lazy access to Conn and Sqlite.",
    entry = "Db.open{path, lib, wal, busy_timeout, timeout, save_dir, thread}; Db.blob(bytes); Db.int64(text); Db.Conn / Db.Sqlite",
    dependencies = { "db.db" }, tests = "modules/db/tests/db_suite.lua",
  },
  {
    name = "db.db", path = "modules/db/db.lua", kind = "service", deterministic = true,
    summary = "Main-thread database: plain-data requests to the database's own thread, handles answered in call order, errors as results, timeouts, close.",
    entry = "Db.open{path, readonly, lib, wal, busy_timeout, timeout, save_dir, thread, clock} -> db; db.opened; db:query(sql, params) -> handle{rows, columns}; db:exec(sql, params) -> handle{changes, last_id}; db:transaction{{sql, params}, ...} -> handle{results | index}; db:migrate{sql, ...} -> handle{version, applied}; db:update(); db:wait(handle, timeout); db:close() -> handle",
    dependencies = { "love.thread", "db.conn (on its thread)" }, tests = "modules/db/tests/db_suite.lua",
  },
  {
    name = "db.conn", path = "modules/db/conn.lua", kind = "adapter", deterministic = true,
    summary = "One SQLite connection on the thread that owns it: one statement per call with bound parameters, a statement cache, transactions, migrations by PRAGMA user_version.",
    entry = "Conn.open{path, readonly, lib, names, wal, busy_timeout, relative} -> conn | nil, why, code; conn:query / exec / transaction / migrate / handle(request) / close",
    dependencies = { "db.sqlite" }, tests = "modules/db/tests/sqlite_suite.lua",
  },
  {
    name = "db.sqlite", path = "modules/db/sqlite.lua", kind = "adapter", deterministic = true,
    summary = "The LuaJIT FFI binding: the library search with a message naming what was tried, open, prepare, bind and column with the documented value mapping (int64 beyond 2^53 as strings).",
    entry = "Sqlite.load{lib, names} -> lib | nil, why; Sqlite.candidates(os, base); open; exec; prepare; parameters; bind; column; columns; integer; parse_int64; error_of; version",
    dependencies = { "ffi", "libsqlite3" }, tests = "modules/db/tests/sqlite_suite.lua",
  },
  {
    name = "db.worker", path = "modules/db/worker.lua", kind = "adapter", deterministic = true,
    summary = "The thread body: opens the connection, answers requests in order, closes on close.",
    entry = "started by Db.open with (requests, replies, package.path, opts)",
    dependencies = { "db.conn" }, tests = "modules/db/tests/db_suite.lua",
  },
}

return Manifest
