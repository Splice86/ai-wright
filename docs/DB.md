# DB: a local SQLite database, off the main thread

`modules/db` keeps records a program queries: an inventory, a log, contacts, notes. It is SQLite,
called through LuaJIT's FFI, and every statement runs on the database's own thread
(`docs/THREADING.md`): the frame sends a request and collects the answer on a later frame.

It is optional and separate from `modules/core`. A program that wants it copies `modules/db`
beside `core`. It needs LuaJIT (the FFI) and libsqlite3 (see "The library" below).

## The quickest start

```lua
local Db = require("modules.db")

local db = Db.open({ path = "inventory.db" })        -- a file in the save directory
db:migrate({
  "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, qty INTEGER NOT NULL)",
})

local added = db:exec("INSERT INTO items (name, qty) VALUES (:name, :qty)", { name = "rope", qty = 2 })
local list = db:query("SELECT * FROM items WHERE qty >= ? ORDER BY name", { 1 })

-- every frame
db:update()
if list.done then
  if list.ok then program.items = list.rows else report(list.error, list.code) end
end

-- on quit
db:wait(db:close(), 2)
```

Every call returns a **handle** at once. `db:update()` (once per frame) fills it in:
`done`, then `ok`, and the call's fields. Handles finish in the order the calls were made, so
a query made after an insert always sees it; there is no need to wait for one before making
the next.

A result that changes the program's state enters it as a command (`THREADING.md`, rule 3):
dispatch `items_loaded { rows = list.rows }` rather than assigning from `update`, so a replay
gets the same rows on the same tick without a database.

## API

| Call | What |
|---|---|
| `Db.open{path, readonly, lib, wal, busy_timeout, timeout, save_dir, thread, clock}` | Open on a new thread. `path`: a file name under the save directory (`"program.db"`, `"data/program.db"`; folders are created), an absolute path, or `":memory:"`. `readonly` (default `false`): see "Read only". `lib`: the SQLite library to load instead of searching. `wal` (default `true`): WAL journal for files. `busy_timeout` (ms, default 5000): how long a locked file is retried. `timeout` (s, default 30): how long a call may wait for its answer. `save_dir`: a folder to use instead of the save directory. `thread = false`: run every call inline (where there is no `love.thread`). `db.opened` is a handle for the open; `db.ready` is true once it succeeded. |
| `db:query(sql, params)` | One statement that returns rows. Handle: `rows` (a list of tables keyed by column name), `columns` (names, in order). |
| `db:exec(sql, params)` | One statement that changes something. Handle: `changes` (rows changed by the last INSERT, UPDATE or DELETE), `last_id` (the last inserted rowid). |
| `db:transaction{ {sql, params}, ... }` | All or none. Handle: `results`, one `{ changes, last_id }` per statement (and `rows`, `columns` for one that returned rows). On a failure everything is rolled back and `index` names the statement that failed. |
| `db:migrate{ sql, ... }` | Bring the schema up to date. Handle: `version`, `applied`. |
| `db:update()` | Collect answers. Once per frame. Returns how many handles finished. |
| `db:wait(handle, timeout)` | Block until the handle (or, with no handle, every call) is done. Loading screens, quitting and tests only. |
| `db:close()` | Close after the calls already made; the thread ends. Returns a handle (the same one if called twice). |
| `Db.blob(bytes)`, `Db.int64(text)` | Parameter values: a BLOB; an exact 64-bit integer from its decimal string. |

A handle also has `id`, `op` and `seconds` (from the call to its answer).

## Parameters: always bound

**Values go in parameters, never into the SQL string.** `"... WHERE name = '" .. name .. "'"`
is an SQL injection (and breaks on the first name with an apostrophe). A bound value is data:
SQLite never parses it as SQL.

```lua
db:query("SELECT * FROM items WHERE name = ?", { name })                 -- positional
db:query("SELECT * FROM items WHERE name = ?2 AND qty > ?1", { 0, name }) -- numbered
db:exec("UPDATE items SET qty = :qty WHERE id = :id", { id = 7, qty = 3 }) -- named (:, @ or $)
```

- A parameter the statement has and `params` does not is NULL. That is also how a NULL is
  passed: leave it out (`{ 1, nil, 3 }` works for positions).
- A key in `params` the statement does not have is an error (`SQLITE_RANGE`): it is almost
  always a misspelt name.
- Table and column names cannot be parameters. If one comes from data, check it against a
  list of the names you allow.

## Values

| Lua | SQLite | Back in Lua |
|---|---|---|
| a whole number within ±2^53 | INTEGER | number |
| any other number | REAL | number |
| string | TEXT | string |
| `true` / `false` | INTEGER 1 / 0 | number |
| `nil` | NULL | absent from the row table |
| `Db.blob(bytes)` | BLOB | string (the bytes) |
| `Db.int64("9223372036854775807")` | INTEGER, exact | — |
| INTEGER outside ±2^53 | | its decimal string, e.g. `"9223372036854775807"` |

A double holds every integer up to 2^53 exactly and no further, so a larger INTEGER is
returned as a string rather than silently rounded; pass it back with `Db.int64`. A NULL column
is missing from its row (`row.note == nil`); `handle.columns` still lists it. Two columns with
the same name (`a.id`, `b.id`) overwrite each other: name them with `AS`.

## Errors

What SQLite refuses is a result, not an error: `ok = false`, `error` (SQLite's message),
`code` (the primary code's name: `"SQLITE_CONSTRAINT"`, `"SQLITE_ERROR"` for bad SQL,
`"SQLITE_BUSY"`, ...), `rc` (the extended code: 2067 is a UNIQUE violation). The module's own
codes are `"timeout"` (no answer in `timeout` seconds), `"newer"` (see migrations) and `"lua"`
(the thread died). A failed call does not affect the next.

A programmer mistake raises at the call: SQL that is not a non-empty string, `params` that is
not a table, a value that cannot be bound (a function, a plain table), a call after `close`.

`query` and `exec` take **one statement**; a second one in the string is refused
(`SQLITE_MISUSE`) rather than half run. Several statements go in a transaction or a migration.

## Migrations

```lua
local SCHEMA = {
  "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, qty INTEGER NOT NULL)",
  "ALTER TABLE items ADD COLUMN note TEXT; CREATE INDEX items_qty ON items(qty)",
}
db:migrate(SCHEMA)
```

`SCHEMA[i]` takes the database from version `i - 1` to `i`; the version is kept in the file
(`PRAGMA user_version`). On each open, only the steps not yet applied run, all in one
transaction with the version update, so a failing step leaves the database exactly as it was
(the handle has `step`). Running it again changes nothing. A step may hold several statements;
it takes no parameters. **Never edit or reorder a step that has shipped**: add one. A database
at a higher version than the list (an older build opened a newer file) is refused with
`code = "newer"`.

## Read only

```lua
local view = Db.open({ path = "inventory.db", readonly = true })
local list = view:query("SELECT * FROM items ORDER BY name")
```

For looking at a database another part of the program, or another program, writes: a viewer, an
export, a check of a backup. The file must exist (nothing is created, no folders either), its
contents and its journal mode are left as they are, and every write is refused as a result with
`code = "SQLITE_READONLY"`. `db:migrate(SCHEMA)` applies nothing: it succeeds when the file is
already at that version, fails with `"newer"` for a newer file and with `"SQLITE_READONLY"` for an
older one. `db:transaction` takes no write lock, so several queries see one consistent state. A
`":memory:"` database cannot be opened read only. A file that is not a database fails at the open.

A database in WAL mode needs its `-wal` and `-shm` side files to be read: if they are not there
(the writer closed cleanly) SQLite makes them, so the folder must be writable; on read-only media
such a database cannot be opened. A backup meant for read-only media should be left in the default
journal mode (`VACUUM INTO` writes it that way).

## Threading

Why not `modules.core.jobs`: a jobs pool hands each job to whichever worker is free, and keeps
nothing between jobs. A connection is a native handle that must stay on the thread that made
it, a `":memory:"` database exists only inside its connection, and statements must run in the
order they were asked. So each `Db.open` starts one dedicated `love.thread`
(`modules/db/worker.lua`) with a request channel and a reply channel. The thread opens the
connection, then answers requests one at a time; nothing but plain tables crosses back.

- **One connection per thread, one thread per `Db.open`.** Two `Db.open` on the same file are
  two connections; SQLite's file locking (and `busy_timeout`) keeps them consistent, and WAL
  lets readers run while one writes.
- **Order.** One thread, one queue: answers come in call order.
- **Timeouts.** A call not answered in `timeout` seconds (counted from the call) fails with
  `code = "timeout"`; a late answer is dropped. SQLite cannot be stopped mid-statement from
  here, so the thread finishes it first.
- **A dead thread** fails every waiting handle with `code = "lua"` and the thread's error.
- **Quit.** `db:wait(db:close(), 2)` before LÖVE quits or restarts (`THREADING.md`, rule 9).
- **Live reload.** A reload of `modules.db.db` does not touch a db already open; its thread keeps
  the code it started with. Reopen to pick up a changed `conn.lua`.

The cost on the main thread is the copy: a request's parameters and a query's rows are Lua
tables, and a channel copies tables. See "Cost".

## The library

The binding (`modules/db/sqlite.lua`) declares only the functions it calls, copied from
`sqlite3.h`, and needs SQLite 3.7.14 or newer. Without `lib`, it tries, in order:

| System | Tried | Notes |
|---|---|---|
| Linux | `sqlite3`, `libsqlite3.so.0`, `libsqlite3.so` | `libsqlite3.so.0` is on almost every desktop (package `libsqlite3-0`). |
| macOS | `libsqlite3.dylib`, `/usr/lib/libsqlite3.dylib`, `sqlite3` | macOS ships it. Untested. |
| Windows | `<program folder>/sqlite3.dll`, `sqlite3.dll`, `sqlite3` | Windows does not ship it: put `sqlite3.dll` (sqlite.org's x64 build) beside the fused `.exe`. Untested. |

If none loads, the open fails (as a result) with a message naming every name tried and why
it failed, and saying what to do. A native library cannot be loaded from inside a `.love`
archive (`NATIVE.md`, `PACKAGING.md`): ship it beside the executable, or pass its full path
as `lib`. There is no fallback database without the library.

## Paths

A relative `path` is under the program's save directory (`love.filesystem.getSaveDirectory()`), and
its folders are created; an absolute path is used as it is, its folder must exist. WAL mode
puts two files beside the database (`-wal`, `-shm`) while it is open; copy all three, or close
first, to back it up.

Tests use `":memory:"` or a file under `os.getenv("TMPDIR") or "/tmp"` (pass it as an
absolute path, or as `save_dir`), never the save directory.

## Cost

Statements are compiled once and kept (64 per connection), so the same SQL run again is not
parsed again. What remains on the main thread is the copy, on the order of a microsecond or two
per statement sent and per row received: 1,000 rows cost about a millisecond of the frame to
receive, and thousands of rows or statements in one go cost several. A single-row query makes the
round trip in under a millisecond. So:

- **Page large reads** (`LIMIT ? OFFSET ?`, or `WHERE id > ?`): a screen shows a few hundred
  rows.
- **Split a large import** across frames (a few hundred statements per transaction per frame),
  or accept the hitch behind a loading screen.
- **Aggregate in SQL** (`count`, `sum`, `GROUP BY`) rather than fetching rows to count them.

## Not here

- No ORM, query builder or schema description: SQL strings and parameters.
- No cursors or streaming: a query's rows come back together. Page instead.
- No user-defined SQL functions, no extension loading, no `ATTACH` helpers (plain SQL still works).
- No encryption (SQLCipher would be a different library behind the same binding).
- No cancelling a statement that is already running.
