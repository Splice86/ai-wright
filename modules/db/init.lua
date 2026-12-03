-- modules.db: a local SQLite database, every operation on a worker thread. Optional, and a
-- sibling of `modules/core`, not part of it: a program that keeps records (an inventory, a log,
-- contacts) copies `modules/db` beside `core`. It needs LuaJIT's FFI and libsqlite3 on the
-- system or beside the program.
--
--   local Db = require("modules.db")
--   local db = Db.open({ path = "program.db" })
--   db:migrate({ "CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT)" })
--   local h = db:query("SELECT * FROM notes WHERE id = :id", { id = 1 })
--   db:update()                                    -- every frame; then h.done, h.ok, h.rows
--
-- The pieces (see docs/DB.md):
--   Db.open (db.db)        the main-thread API: query, exec, transaction, migrate, close, update, wait
--   Db.Conn  (db.conn)     one connection on the thread that owns it; the worker runs it
--   Db.Sqlite (db.sqlite)  the FFI binding and the library search
--
-- Boundaries: this file only gives access to the pieces. It holds no state.
local Db = require("modules.db.db")

local PIECES = { Conn = "modules.db.conn", Sqlite = "modules.db.sqlite" }

return setmetatable({ open = Db.open, blob = Db.blob, int64 = Db.int64, resolve = Db.resolve, Db = Db },
  { __index = function(self, name)
    if not PIECES[name] then return nil end
    local value = require(PIECES[name])
    rawset(self, name, value)
    return value
  end })
