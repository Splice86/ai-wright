-- Expose one ai-wright window to Linux screen readers (Orca) through AT-SPI2, run by LÖVE with no
-- window (conf.lua). See docs/ACCESSIBILITY.md.
--
--   love tools/a11y-atspi --prefix PREFIX [--name NAME] [--pid PID] [--origin X,Y]   the adapter
--   love tools/a11y-atspi --probe --program NAME [--press LABEL] [--events SECONDS]  read it back

-- The toolkit beside this tool (tools/a11y-atspi/../..) provides modules.core.
local source = love.filesystem.getSource()
if source:sub(1, 1) ~= "/" then source = love.filesystem.getWorkingDirectory() .. "/" .. source end
source = source:gsub("/+$", "")
package.path = source .. "/../../?.lua;" .. source .. "/../../?/init.lua;" .. package.path

function love.run()
  return function()
    local ok, result = xpcall(function()
      local argv = love.arg.parseGameArguments(arg)
      if argv[1] == "--probe" then
        table.remove(argv, 1)
        return require("probe").main(argv)
      end
      return require("server").main(argv)
    end, debug.traceback)
    io.stdout:flush()
    if ok then return result end
    io.stderr:write("a11y-atspi: " .. tostring(result) .. "\n")
    return 1
  end
end
