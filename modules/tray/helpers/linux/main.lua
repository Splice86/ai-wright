-- The ai-wright tray helper for Linux and the BSDs: one tray icon with a menu, driven over
-- stdin/stdout, run by LÖVE with no window (conf.lua). The program (modules/tray) starts it; the
-- protocol is in docs/TRAY.md and the work is in modules/tray/helpers/run.lua.
--
--   love modules/tray/helpers/linux [--id PROGRAM_ID]
--   love modules/tray/helpers/linux --probe

-- The modules this needs sit inside this directory when modules/tray copied the helper out of a
-- .love archive, and four levels up when it runs from the source tree.
if not love.filesystem.getInfo("modules/core/gio.lua") then
  local source = love.filesystem.getSource()
  if source:sub(1, 1) ~= "/" then source = love.filesystem.getWorkingDirectory() .. "/" .. source end
  local root = source:gsub("/+$", "") .. "/../../../.."
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end

function love.run()
  local code = nil
  return function()
    local ok, result = xpcall(function()
      return require("modules.tray.helpers.run").main(love.arg.parseGameArguments(arg))
    end, debug.traceback)
    if ok then
      code = result
    else
      io.stderr:write("tray helper: " .. tostring(result) .. "\n")
      code = 1
    end
    io.stderr:flush()
    return code
  end
end
