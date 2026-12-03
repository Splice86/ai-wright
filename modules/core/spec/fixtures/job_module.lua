-- Fixture for jobs_spec: a pure module a worker can require.
local M = {}

function M.sum(args)
  local total = 0
  for _, value in ipairs(args.values) do total = total + value end
  return { total = total, on_main = love ~= nil and love.graphics ~= nil, noise = love and love.math and love.math.noise(0.5) or nil }
end

function M.boom() error("job failed on purpose") end

function M.not_data() return { fn = function() end } end

--- Emits `count` values, stopping early when asked to. Returns how many it emitted.
function M.count(args, ctx)
  local emitted = 0
  for index = 1, args.count do
    if ctx.cancelled() then break end
    ctx.emit({ n = index })
    emitted = emitted + 1
    if args.pause and love and love.timer then love.timer.sleep(args.pause) end
  end
  return emitted
end

function M.version() return M.VERSION or 1 end

--- Kills the worker that runs it: the thread's loop calls `pcall` after the job returns, outside any
--- protection, so with it gone the thread dies with an error. Only ever run on a worker thread.
function M.kill_worker()
  _G.pcall = nil
  return true
end

return M
