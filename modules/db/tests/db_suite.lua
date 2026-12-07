-- modules.db through its own thread: the main-thread API sends requests and collects answers.
-- Databases are ":memory:" or files in a run-local scratch folder under TMPDIR, never the save
-- directory.
local Db = require("modules.db")
local Sqlite = require("modules.db.sqlite")

local function scratch(tag)
  local base = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
  local dir = string.format("%s/ai-wright-db-%s-%d-%d", base, tag, os.time(), math.floor(love.timer.getTime() * 1e6) % 1e9)
  os.execute("mkdir -p '" .. dir .. "'")
  return dir
end

local function remove(dir)
  if dir:match("/ai%-wright%-db%-[%w%-]+$") then os.execute("rm -rf '" .. dir .. "'") end
end

local function done(t, db, handle)
  t.ok(db:wait(handle, 10), "answered in time")
  return handle
end

return function(t)
  if not Sqlite.load() then
    t.test("libsqlite3 is on this system", function() t.skip("needs libsqlite3") end)
    return
  end

  for _, mode in ipairs({ "thread", "inline" }) do
    local function open(opts)
      opts = opts or {}
      opts.path = opts.path or ":memory:"
      opts.thread = mode == "thread"
      return Db.open(opts)
    end

    t.test(mode .. ": read only passes through to the connection", function()
      local dir = scratch("ro")
      local writer = open({ path = dir .. "/a.db" })
      done(t, writer, writer:exec("CREATE TABLE n (v INTEGER)"))
      done(t, writer, writer:close())
      local view = open({ path = dir .. "/a.db", readonly = true })
      done(t, view, view.opened)
      t.ok(view.opened.ok, view.opened.error)
      local refused = done(t, view, view:exec("INSERT INTO n VALUES (1)"))
      t.eq(refused.ok, false); t.eq(refused.code, "SQLITE_READONLY")
      t.eq(done(t, view, view:query("SELECT count(*) AS c FROM n")).rows[1].c, 0)
      done(t, view, view:close())
      local none = open({ path = dir .. "/missing.db", readonly = true })
      done(t, none, none.opened)
      t.eq(none.opened.ok, false)
      done(t, none, none:close())
      remove(dir)
    end)

    t.test(mode .. ": create, read, update, delete", function()
      local db = open()
      if mode == "thread" then t.ok(db.thread ~= nil, "a thread of its own") end
      done(t, db, db.opened)
      t.ok(db.opened.ok, db.opened.error); t.ok(db.ready)
      local mig = done(t, db, db:migrate({ "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, qty INTEGER, icon BLOB)" }))
      t.ok(mig.ok, mig.error); t.eq(mig.version, 1)
      local add = done(t, db, db:exec("INSERT INTO items (name, qty, icon) VALUES (:name, :qty, :icon)",
        { name = "rope", qty = 2, icon = Db.blob("\137PNG\0") }))
      t.ok(add.ok, add.error); t.eq(add.changes, 1); t.eq(add.last_id, 1)
      done(t, db, db:exec("INSERT INTO items (name, qty) VALUES (?, ?)", { "lamp", 1 }))
      local list = done(t, db, db:query("SELECT * FROM items ORDER BY id"))
      t.ok(list.ok, list.error); t.eq(#list.rows, 2)
      t.eq(list.rows[1].name, "rope"); t.eq(list.rows[1].icon, "\137PNG\0"); t.eq(list.rows[2].icon, nil)
      local upd = done(t, db, db:exec("UPDATE items SET qty = qty + ? WHERE name = ?", { 3, "rope" }))
      t.eq(upd.changes, 1)
      t.eq(done(t, db, db:query("SELECT qty FROM items WHERE name = 'rope'")).rows[1].qty, 5)
      local del = done(t, db, db:exec("DELETE FROM items WHERE qty < :min", { min = 2 }))
      t.eq(del.changes, 1)
      t.eq(done(t, db, db:query("SELECT count(*) AS n FROM items")).rows[1].n, 1)
      t.ok(done(t, db, db:close()).ok)
    end)

    t.test(mode .. ": errors are results: constraint, syntax, transaction rollback", function()
      local db = open()
      db:exec("CREATE TABLE u (name TEXT UNIQUE)")
      db:exec("INSERT INTO u VALUES ('a')")
      local dup = done(t, db, db:exec("INSERT INTO u VALUES (?)", { "a" }))
      t.eq(dup.ok, false); t.eq(dup.code, "SQLITE_CONSTRAINT"); t.contains(dup.error, "UNIQUE")
      local tx = done(t, db, db:transaction({ { "INSERT INTO u VALUES ('b')" }, { "INSERT INTO u VALUES ('a')" } }))
      t.eq(tx.ok, false); t.eq(tx.index, 2)
      t.eq(done(t, db, db:query("SELECT count(*) AS n FROM u")).rows[1].n, 1, "rolled back")
      local syntax = done(t, db, db:query("SELEC"))
      t.eq(syntax.ok, false); t.eq(syntax.code, "SQLITE_ERROR")
      done(t, db, db:close())
    end)

    t.test(mode .. ": calls are answered in the order they were made", function()
      local db = open()
      db:exec("CREATE TABLE seq (n INTEGER)")
      local handles = {}
      for i = 1, 200 do
        handles[#handles + 1] = db:exec("INSERT INTO seq VALUES (?)", { i })
        if i % 50 == 0 then handles[#handles + 1] = db:query("SELECT count(*) AS n, max(n) AS top FROM seq") end
      end
      local finished = {}
      local seen = 0
      t.ok(db:wait(nil, 10))
      for _, h in ipairs(handles) do
        t.ok(h.done and h.ok, h.error)
        seen = seen + 1
        finished[#finished + 1] = h.id
      end
      for i = 2, #finished do t.ok(finished[i] > finished[i - 1]) end
      t.eq(handles[51].rows[1].n, 50, "each query sees exactly the inserts made before it")
      t.eq(handles[#handles].rows[1].top, 200)
      done(t, db, db:close())
    end)

    t.test(mode .. ": programmer mistakes raise; close then use raises", function()
      local db = open()
      t.ok(not pcall(db.query, db, 42), "SQL must be a string")
      t.ok(not pcall(db.query, db, "   "), "SQL must not be empty")
      t.ok(not pcall(db.exec, db, "SELECT ?", { function() end }), "a function cannot be bound")
      t.ok(not pcall(db.exec, db, "SELECT ?", { { 1, 2 } }), "a plain table cannot be bound")
      t.ok(not pcall(db.transaction, db, {}), "an empty transaction")
      t.ok(not pcall(db.migrate, db, { 7 }), "a migration step is SQL")
      local close = db:close()
      t.eq(db:close(), close, "close twice is the same handle")
      local ok, why = pcall(db.query, db, "SELECT 1")
      t.eq(ok, false); t.contains(tostring(why), "closed")
      done(t, db, close)
      t.ok(close.ok)
    end)

    t.test(mode .. ": a library that is not there fails the open, and every call, as results", function()
      local db = open({ lib = "/nowhere/libsqlite3.so.0" })
      local q = db:query("SELECT 1")
      done(t, db, q)
      t.ok(db.opened.done); t.eq(db.opened.ok, false); t.eq(db.ready, false)
      t.contains(db.opened.error, "/nowhere/libsqlite3.so.0")
      t.eq(q.ok, false); t.contains(q.error, "did not open")
      t.ok(done(t, db, db:close()).ok)
    end)
  end

  t.test("paths: memory and absolute as given, anything else under the save directory", function()
    t.eq(Db.resolve(":memory:"), ":memory:")
    t.eq(Db.resolve("/var/x.db"), "/var/x.db")
    t.eq(Db.resolve("C:\\data\\x.db"), "C:\\data\\x.db")
    local path, relative = Db.resolve("data/program.db", "/home/p/.local/share/love/program/")
    t.eq(path, "/home/p/.local/share/love/program/data/program.db"); t.eq(relative, "data/program.db")
    t.ok(not pcall(Db.resolve, "program.db", nil), "a relative path needs a save directory")
  end)

  t.test("a file database: WAL, survives a reopen, migrations idempotent across runs", function()
    local dir = scratch("file")
    local steps = { "CREATE TABLE notes (id INTEGER PRIMARY KEY, text TEXT)" }
    local db = Db.open({ path = "notes.db", save_dir = dir })
    t.eq(db.path, dir .. "/notes.db")
    t.eq(done(t, db, db:migrate(steps)).applied, 1)
    done(t, db, db:exec("INSERT INTO notes (text) VALUES (?)", { "kept" }))
    t.eq(done(t, db, db:query("PRAGMA journal_mode")).rows[1].journal_mode, "wal")
    done(t, db, db:close())
    local again = Db.open({ path = dir .. "/notes.db" })
    local mig = done(t, again, again:migrate(steps))
    t.ok(mig.ok); t.eq(mig.applied, 0); t.eq(mig.version, 1)
    t.eq(done(t, again, again:query("SELECT text FROM notes")).rows[1].text, "kept")
    done(t, again, again:close())
    remove(dir)
  end)

  t.test("10,000 inserts in one transaction, then a query (timed, not asserted)", function()
    local db = Db.open({ path = ":memory:" })
    done(t, db, db:exec("CREATE TABLE log (id INTEGER PRIMARY KEY, t REAL, kind TEXT, v INTEGER)"))
    local list = {}
    for i = 1, 10000 do list[i] = { "INSERT INTO log (t, kind, v) VALUES (?, ?, ?)", { i * 0.5, i % 3 == 0 and "a" or "b", i } } end
    local tx = done(t, db, db:transaction(list))
    t.ok(tx.ok, tx.error); t.eq(#tx.results, 10000)
    local q = done(t, db, db:query("SELECT id, t, kind, v FROM log WHERE kind = ?", { "a" }))
    t.eq(#q.rows, 3333)
    done(t, db, db:close())
    t.ok(tx.seconds and q.seconds, string.format("insert %.1f ms, query %.1f ms", tx.seconds * 1000, q.seconds * 1000))
  end)
end
