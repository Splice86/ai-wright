-- db.sqlite: the thin LuaJIT FFI binding to libsqlite3. Only what modules.db uses is declared.
--
--   local Sqlite = require("modules.db.sqlite")
--   local lib, why = Sqlite.load({ lib = "/opt/program/libsqlite3.so" })   -- or {} to search
--   local db, why = Sqlite.open(lib, "/abs/path.db")                  -- sqlite3* or nil
--   local stmt, tail_or_why = Sqlite.prepare(lib, db, "SELECT ?")
--   Sqlite.bind(lib, stmt, 1, value) ... lib.sqlite3_step(stmt) ... Sqlite.column(lib, stmt, 0)
--   lib.sqlite3_reset(stmt) (to run it again) or lib.sqlite3_finalize(stmt); lib.sqlite3_close_v2(db)
--
-- Values: a Lua number that is a whole number within +-2^53 binds as an INTEGER, any other
-- number as a REAL; a string as TEXT; a boolean as INTEGER 1 or 0; nil as NULL; a table
-- { blob = bytes } as a BLOB; a table { int64 = "9223372036854775807" } as an exact INTEGER.
-- Read back, an INTEGER within +-2^53 is a Lua number and one outside that range is its
-- decimal string (a double cannot hold it exactly); a REAL is a number, TEXT and BLOB are
-- Lua strings, NULL is nil.
--
-- The declarations are copied from sqlite3.h (3.7.14 or newer: sqlite3_close_v2,
-- sqlite3_errstr). A wrong declaration does not raise; it corrupts memory, which is why this
-- file declares nothing it does not call and `tests/sqlite_suite.lua` calls all of it.
--
-- Boundaries: a native adapter. It runs on the thread that owns the connection; a sqlite3*
-- or sqlite3_stmt* never leaves that thread.
local ffi = require("ffi")
local bit = require("bit")

local Sqlite = {}

-- Result codes and open flags, from sqlite3.h.
Sqlite.OK, Sqlite.ROW, Sqlite.DONE = 0, 100, 101
Sqlite.INTEGER, Sqlite.FLOAT, Sqlite.TEXT, Sqlite.BLOB, Sqlite.NULL = 1, 2, 3, 4, 5
Sqlite.OPEN_READONLY, Sqlite.OPEN_READWRITE, Sqlite.OPEN_CREATE = 0x00000001, 0x00000002, 0x00000004

-- Primary result code -> its name, for `code` in a result.
Sqlite.CODES = {
  [1] = "SQLITE_ERROR", [2] = "SQLITE_INTERNAL", [3] = "SQLITE_PERM", [4] = "SQLITE_ABORT",
  [5] = "SQLITE_BUSY", [6] = "SQLITE_LOCKED", [7] = "SQLITE_NOMEM", [8] = "SQLITE_READONLY",
  [9] = "SQLITE_INTERRUPT", [10] = "SQLITE_IOERR", [11] = "SQLITE_CORRUPT", [12] = "SQLITE_NOTFOUND",
  [13] = "SQLITE_FULL", [14] = "SQLITE_CANTOPEN", [15] = "SQLITE_PROTOCOL", [16] = "SQLITE_EMPTY",
  [17] = "SQLITE_SCHEMA", [18] = "SQLITE_TOOBIG", [19] = "SQLITE_CONSTRAINT", [20] = "SQLITE_MISMATCH",
  [21] = "SQLITE_MISUSE", [22] = "SQLITE_NOLFS", [23] = "SQLITE_AUTH", [24] = "SQLITE_FORMAT",
  [25] = "SQLITE_RANGE", [26] = "SQLITE_NOTADB", [27] = "SQLITE_NOTICE", [28] = "SQLITE_WARNING",
}

local declared = false

local function declare()
  if declared then return end
  -- A second ffi.cdef of the same declarations in this Lua state raises; once is enough.
  local ok, why = pcall(ffi.cdef, [[
    typedef struct sqlite3 sqlite3;
    typedef struct sqlite3_stmt sqlite3_stmt;
    const char *sqlite3_libversion(void);
    int sqlite3_open_v2(const char *filename, sqlite3 **ppDb, int flags, const char *zVfs);
    int sqlite3_close_v2(sqlite3 *db);
    int sqlite3_busy_timeout(sqlite3 *db, int ms);
    int sqlite3_exec(sqlite3 *db, const char *sql, void *callback, void *arg, char **errmsg);
    int sqlite3_changes(sqlite3 *db);
    int64_t sqlite3_last_insert_rowid(sqlite3 *db);
    const char *sqlite3_errmsg(sqlite3 *db);
    int sqlite3_extended_errcode(sqlite3 *db);
    const char *sqlite3_errstr(int rc);
    int sqlite3_prepare_v2(sqlite3 *db, const char *zSql, int nByte, sqlite3_stmt **ppStmt, const char **pzTail);
    int sqlite3_bind_parameter_count(sqlite3_stmt *stmt);
    const char *sqlite3_bind_parameter_name(sqlite3_stmt *stmt, int index);
    int sqlite3_bind_null(sqlite3_stmt *stmt, int index);
    int sqlite3_bind_int64(sqlite3_stmt *stmt, int index, int64_t value);
    int sqlite3_bind_double(sqlite3_stmt *stmt, int index, double value);
    int sqlite3_bind_text(sqlite3_stmt *stmt, int index, const char *value, int n, void (*destructor)(void *));
    int sqlite3_bind_blob(sqlite3_stmt *stmt, int index, const void *value, int n, void (*destructor)(void *));
    int sqlite3_step(sqlite3_stmt *stmt);
    int sqlite3_column_count(sqlite3_stmt *stmt);
    const char *sqlite3_column_name(sqlite3_stmt *stmt, int col);
    int sqlite3_column_type(sqlite3_stmt *stmt, int col);
    int64_t sqlite3_column_int64(sqlite3_stmt *stmt, int col);
    double sqlite3_column_double(sqlite3_stmt *stmt, int col);
    const unsigned char *sqlite3_column_text(sqlite3_stmt *stmt, int col);
    const void *sqlite3_column_blob(sqlite3_stmt *stmt, int col);
    int sqlite3_column_bytes(sqlite3_stmt *stmt, int col);
    int sqlite3_reset(sqlite3_stmt *stmt);
    int sqlite3_finalize(sqlite3_stmt *stmt);
  ]])
  if not ok and not tostring(why):match("redefine") then error(why, 0) end
  declared = true
end

-- SQLITE_TRANSIENT: SQLite copies the bound bytes before the call returns.
local TRANSIENT
local SAFE_MAX, SAFE_MIN

--- The names `Sqlite.load` tries, in order, on this operating system (`ffi.os`), when no
--- explicit path is given. `base` is the folder the program runs from (Windows looks there first).
function Sqlite.candidates(os_name, base)
  if os_name == "Windows" then
    local list = {}
    if base and base ~= "" then list[#list + 1] = base .. "/sqlite3.dll" end
    list[#list + 1] = "sqlite3.dll"
    list[#list + 1] = "sqlite3"
    return list
  elseif os_name == "OSX" then
    return { "libsqlite3.dylib", "/usr/lib/libsqlite3.dylib", "sqlite3" }
  end
  return { "sqlite3", "libsqlite3.so.0", "libsqlite3.so" }
end

local function program_base()
  local ok, base = pcall(function() return love.filesystem.getSourceBaseDirectory() end)
  return ok and base or nil
end

--- Load libsqlite3. opts.lib: an explicit path or name, tried alone; opts.names: the list to
--- try instead of `Sqlite.candidates`. Returns the library, or nil and a message naming
--- every name tried and why each failed.
function Sqlite.load(opts)
  opts = opts or {}
  local names
  if opts.lib then
    assert(type(opts.lib) == "string", "Sqlite.load: opts.lib must be a path or library name")
    names = { opts.lib }
  else
    names = opts.names or Sqlite.candidates(ffi.os, program_base())
  end
  local tried = {}
  for _, name in ipairs(names) do
    local ok, lib = pcall(ffi.load, name)
    if ok then
      declare()
      local has = pcall(function() return lib.sqlite3_close_v2 end)
      if has then
        TRANSIENT = TRANSIENT or ffi.cast("void (*)(void *)", -1)
        SAFE_MAX = SAFE_MAX or ffi.new("int64_t", 9007199254740992)
        SAFE_MIN = SAFE_MIN or ffi.new("int64_t", -9007199254740992)
        return lib
      end
      tried[#tried + 1] = name .. " (loaded, but it is not SQLite 3.7.14 or newer)"
    else
      tried[#tried + 1] = name .. " (" .. tostring(lib):gsub("%s+$", "") .. ")"
    end
  end
  return nil, "libsqlite3 could not be loaded on " .. ffi.os .. "; tried: " .. table.concat(tried, "; ")
    .. ". Install SQLite 3 on the system, ship sqlite3.dll / libsqlite3 beside the program, or pass opts.lib"
end

--- The library's version string, e.g. "3.46.1".
function Sqlite.version(lib)
  return ffi.string(lib.sqlite3_libversion())
end

--- The connection's last error: message, primary code name, extended code number.
function Sqlite.error_of(lib, db)
  local rc = tonumber(lib.sqlite3_extended_errcode(db))
  return ffi.string(lib.sqlite3_errmsg(db)), Sqlite.CODES[rc % 256] or ("SQLITE_" .. rc), rc
end

--- Open a connection. Returns the sqlite3*, or nil, message, code name, code number.
function Sqlite.open(lib, path, flags)
  local out = ffi.new("sqlite3 *[1]")
  local rc = lib.sqlite3_open_v2(path, out, flags or bit.bor(Sqlite.OPEN_READWRITE, Sqlite.OPEN_CREATE), nil)
  local db = out[0]
  if rc ~= Sqlite.OK then
    local message, code, number
    if db ~= nil then
      message, code, number = Sqlite.error_of(lib, db)
      lib.sqlite3_close_v2(db)
    else
      message, code, number = ffi.string(lib.sqlite3_errstr(rc)), Sqlite.CODES[rc % 256], rc
    end
    return nil, "cannot open " .. path .. ": " .. message, code, number
  end
  return db
end

--- Run SQL with no parameters and no rows (one or more statements). Returns true, or nil,
--- message, code name, code number.
function Sqlite.exec(lib, db, sql)
  if lib.sqlite3_exec(db, sql, nil, nil, nil) ~= Sqlite.OK then
    return nil, Sqlite.error_of(lib, db)
  end
  return true
end

--- Compile the first statement in `sql`. Returns the statement (nil when `sql` holds only
--- whitespace or comments) and the unparsed rest; or false, message, code name, code number.
function Sqlite.prepare(lib, db, sql)
  local stmt, tail = ffi.new("sqlite3_stmt *[1]"), ffi.new("const char *[1]")
  if lib.sqlite3_prepare_v2(db, sql, #sql, stmt, tail) ~= Sqlite.OK then
    return false, Sqlite.error_of(lib, db)
  end
  local rest = tail[0] ~= nil and ffi.string(tail[0]) or ""
  if stmt[0] == nil then return nil, rest end
  return stmt[0], rest
end

--- The statement's parameters: a list, per index, of its name without the prefix
--- (":id" -> "id"), the position for "?" and "?NNN", for binding.
function Sqlite.parameters(lib, stmt)
  local list = {}
  for index = 1, lib.sqlite3_bind_parameter_count(stmt) do
    local raw = lib.sqlite3_bind_parameter_name(stmt, index)
    if raw == nil then
      list[index] = index
    else
      local name = ffi.string(raw)
      list[index] = name:sub(1, 1) == "?" and tonumber(name:sub(2)) or name:sub(2)
    end
  end
  return list
end

-- "-9223372036854775808" -> int64_t, or nil when it is not a whole number in range.
local function parse_int64(text)
  if type(text) ~= "string" or not text:match("^%-?%d+$") then return nil end
  local negative = text:sub(1, 1) == "-"
  local digits = text:gsub("^%-", ""):gsub("^0+(%d)", "%1")
  local value = ffi.new("int64_t", 0)
  for i = 1, #digits do value = value * 10 - (digits:byte(i) - 48) end   -- built negative: -2^63 fits
  if not negative then value = -value end
  local back = tostring(value):gsub("LL$", "")
  if back ~= (negative and digits ~= "0" and "-" .. digits or digits) then return nil end
  return value
end
Sqlite.parse_int64 = parse_int64

--- Bind one Lua value at `index` (see the header for the mapping). Returns the result code;
--- an unsupported value returns nil and a message.
function Sqlite.bind(lib, stmt, index, value)
  local kind = type(value)
  if value == nil then
    return lib.sqlite3_bind_null(stmt, index)
  elseif kind == "number" then
    if value == math.floor(value) and value >= -9007199254740992 and value <= 9007199254740992 then
      return lib.sqlite3_bind_int64(stmt, index, value)
    end
    return lib.sqlite3_bind_double(stmt, index, value)
  elseif kind == "string" then
    return lib.sqlite3_bind_text(stmt, index, value, #value, TRANSIENT)
  elseif kind == "boolean" then
    return lib.sqlite3_bind_int64(stmt, index, value and 1 or 0)
  elseif kind == "table" and type(value.blob) == "string" then
    return lib.sqlite3_bind_blob(stmt, index, value.blob, #value.blob, TRANSIENT)
  elseif kind == "table" and value.int64 ~= nil then
    local exact = parse_int64(value.int64)
    if not exact then return nil, "int64 " .. tostring(value.int64) .. " is not a whole number in -2^63..2^63-1" end
    return lib.sqlite3_bind_int64(stmt, index, exact)
  end
  return nil, "a " .. kind .. " cannot be bound"
end

--- An int64_t as a Lua number when a double holds it exactly (within +-2^53), else as its
--- decimal string.
function Sqlite.integer(value)
  if value <= SAFE_MAX and value >= SAFE_MIN then return tonumber(value) end
  return (tostring(value):gsub("LL$", ""))
end

--- Column `col` (0-based) of the current row, as a Lua value (see the header).
function Sqlite.column(lib, stmt, col)
  local kind = lib.sqlite3_column_type(stmt, col)
  if kind == Sqlite.INTEGER then
    return Sqlite.integer(lib.sqlite3_column_int64(stmt, col))
  elseif kind == Sqlite.FLOAT then
    return lib.sqlite3_column_double(stmt, col)
  elseif kind == Sqlite.TEXT then
    local text = lib.sqlite3_column_text(stmt, col)
    return ffi.string(text, lib.sqlite3_column_bytes(stmt, col))
  elseif kind == Sqlite.BLOB then
    local data = lib.sqlite3_column_blob(stmt, col)
    local size = lib.sqlite3_column_bytes(stmt, col)
    if data == nil or size == 0 then return "" end
    return ffi.string(data, size)
  end
  return nil
end

--- The statement's column names, in order (1-based list).
function Sqlite.columns(lib, stmt)
  local names = {}
  for col = 0, lib.sqlite3_column_count(stmt) - 1 do names[col + 1] = ffi.string(lib.sqlite3_column_name(stmt, col)) end
  return names
end

return Sqlite
