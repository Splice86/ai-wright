-- Thread body for modules/db/db.lua: owns one SQLite connection for its whole life.
--
-- Started by `Db.open` with (requests, replies, package.path, opts). It opens the connection
-- (opts: path, relative, lib, wal, busy_timeout, readonly), answers { id = 0, ok, error, code, version },
-- then takes requests from its own channel, one at a time and in order, and answers each with
-- the connection's result plus the request's id. { op = "close" } closes the connection and
-- ends the thread; so does { quit = true }.
--
-- Boundaries: the only place the sqlite3* lives. Nothing but plain tables crosses back.
local requests, replies, search_path, opts = ...

if type(search_path) == "string" and search_path ~= "" then package.path = search_path end

local Conn = require("modules.db.conn")

local conn, why, code = Conn.open(opts)
replies:push({ id = 0, ok = conn ~= nil, error = why, code = code, version = conn and conn.version or nil })

while true do
  local request = requests:demand()
  if type(request) ~= "table" or request.quit then break end
  local result
  if not conn and request.op == "close" then
    result = { ok = true }
  elseif not conn then
    result = { ok = false, error = "the database did not open: " .. tostring(why), code = code or "SQLITE_CANTOPEN", rc = 14 }
  else
    local ok, value = pcall(conn.handle, conn, request)
    result = ok and value or { ok = false, error = "db worker: " .. tostring(value), code = "lua", rc = 1 }
  end
  result.id = request.id
  if not pcall(replies.push, replies, result) then
    replies:push({ id = request.id, ok = false, error = "the result could not be sent back", code = "lua", rc = 1 })
  end
  if request.op == "close" then break end
end

if conn then conn:close() end
