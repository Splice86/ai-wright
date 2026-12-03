-- Fixture for notify_spec: stands in for `Notify.exec` on a worker, so nothing is shown.
-- Each function answers as the real one would in one situation.
local M = {}

--- The tool exists and showed the notification.
function M.shown(args)
  return { ok = true, available = true, command = args.command }
end

--- The tool is not installed.
function M.missing(args)
  return { ok = false, available = false, error = "no notification tool: " .. tostring(args.platform) .. " tool was not found" }
end

--- The tool ran and failed.
function M.failed()
  return { ok = false, available = true, error = "notify-send failed (exit 1): no daemon" }
end

--- The tool hangs (no notification daemon answering): longer than any timeout in the spec.
function M.hangs()
  if love and love.timer and love.timer.sleep then love.timer.sleep(1) end
  return { ok = true, available = true }
end

return M
