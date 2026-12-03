-- `tools/kiosk-install.sh` runs this with LÖVE (a Linux panel has `love`, not always `lua`): it puts the
-- repository on package.path and hands the arguments to modules/kiosk/cli.lua.
function love.load(args)
  local source = love.filesystem.getSource():gsub("/+$", "")
  local root = source:gsub("/tools/kiosk%-gen$", "")
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
  local ok, code = xpcall(function()
    return require("modules.kiosk.cli").main(args or {}, io.stdout, io.stderr)
  end, debug.traceback)
  if not ok then
    io.stderr:write("kiosk-install: " .. tostring(code) .. "\n")
    code = 2
  end
  io.stdout:flush()
  io.stderr:flush()
  os.exit(code)
end
