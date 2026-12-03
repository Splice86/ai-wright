-- Worker thread for modules/core/jobs.lua: one member of the pool.
--
-- It waits on the shared request channel, runs `require(module)[fn](args, ctx)` in this
-- thread's own Lua state, and answers on the shared reply channel:
--   { id, started = true, worker }         picked up, by the worker with this id
--   { id, value = ... }                    something the function emitted
--   { id, done = true, ok, result|error }  finished
-- A request of { quit = true } ends the thread.
local requests, replies, search_path, worker_id = ...

if type(search_path) == "string" and search_path ~= "" then package.path = search_path end

-- A thread starts with love.thread, love.data and love.filesystem only.
pcall(require, "love.timer")
pcall(require, "love.math")

local generation = nil
local baseline = {}
for name in pairs(package.loaded) do baseline[name] = true end

--- Forget everything required since the thread started, so reloaded code is read again.
local function forget()
  for name in pairs(package.loaded) do
    if not baseline[name] then package.loaded[name] = nil end
  end
end

while true do
  local request = requests:demand()
  if type(request) ~= "table" or request.quit then break end

  local cancel = request.cancel
  if cancel and cancel:peek() then
    -- Cancelled while it waited: the main thread has already settled the job.
  else
    if generation ~= nil and request.generation ~= generation then forget() end
    generation = request.generation
    replies:push({ id = request.id, started = true, worker = worker_id })

    local ctx = {
      cancelled = function() return cancel ~= nil and cancel:peek() ~= nil end,
      emit = function(value)
        local sent = pcall(replies.push, replies, { id = request.id, value = value })
        if not sent then error("ctx.emit: the value is not plain data and cannot be sent", 2) end
      end,
    }
    local ok, value = pcall(function()
      local module = require(request.module)
      local fn = type(module) == "table" and module[request.fn]
      if type(fn) ~= "function" then
        error(tostring(request.module) .. " has no function " .. tostring(request.fn), 0)
      end
      return fn(request.args, ctx)
    end)

    local reply = ok and { id = request.id, done = true, ok = true, result = value }
      or { id = request.id, done = true, ok = false, error = tostring(value) }
    if not pcall(replies.push, replies, reply) then
      -- The result held something a channel cannot carry (a function, a cdata, a cycle).
      replies:push({ id = request.id, done = true, ok = false,
        error = "the job's result is not plain data and could not be sent back" })
    end
  end
end
