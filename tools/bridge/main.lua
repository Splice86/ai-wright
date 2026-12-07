-- The ai-wright MCP bridge: the agent's program_* tools into a running program.
--
--   love tools/bridge --root /path/to/program [--run DIR] [--name NAME]
--   love tools/bridge --test        the bridge's own tests (a fake program, no window)
--
-- An MCP server over stdio, run by LÖVE with no window (conf.lua disables every module it
-- does not use). An MCP client (Pi, Claude Code, anything that speaks MCP) starts it; the
-- agent then reaches the program in the same directory through the run directory's files.
--
-- `--root`, not `--game`: LÖVE itself reads `--game DIR` anywhere on its command line and
-- runs DIR instead of this bridge.
--
-- stdout carries only protocol JSON; diagnostics go to stderr. A thread reads stdin, so the
-- main loop keeps polling the program while it waits for the agent. On stdin EOF the bridge
-- answers what is still in flight and exits 0.

local USAGE = "usage: love tools/bridge [--root DIR] [--run DIR] [--name NAME] | --test"

local function log(message)
  io.stderr:write(tostring(message), "\n")
  io.stderr:flush()
end

local function parse(argv, cwd)
  local out = { root = cwd, name = "bridge" }
  local index = 1
  while index <= #argv do
    local value = argv[index]
    if value == "--mcp" then -- the only mode; accepted so existing configurations keep working
    elseif value == "--root" then index = index + 1 out.root = argv[index]
    elseif value == "--run" then index = index + 1 out.run = argv[index]
    elseif value == "--name" then index = index + 1 out.name = argv[index]
    elseif value == "--test" then out.test = true
    elseif value == "--help" or value == "-h" then out.help = true
    else return nil, "unknown argument: " .. tostring(value) end
    if argv[index] == nil then return nil, "missing a value after " .. tostring(value) end
    index = index + 1
  end
  return out
end

-- The toolkit beside this bridge (tools/bridge/../..) provides modules.core; the program root
-- is the fallback, for a bridge copied somewhere else.
local function add_path(dir)
  package.path = package.path .. ";" .. dir .. "/?.lua;" .. dir .. "/?/init.lua"
end

local READER = [[
local lines = ...
while true do
  local line = io.stdin:read("*l")
  if line == nil then lines:push(false) return end
  lines:push(line)
end
]]

local function serve(opts, cwd)
  local Protocol = require("modules.core.dev.protocol")
  local Mcp = require("mcp")
  local protocol = Protocol.new({ dir = opts.run, name = opts.name, side = "bridge" })
  for _, file in ipairs({ protocol.to_program, protocol.to_bridge }) do
    local handle = io.open(file, "ab")
    if handle then handle:close() end
  end
  io.stdout:setvbuf("full")
  local server = Mcp.new({
    protocol = protocol, root = opts.root, cwd = cwd, log = log,
    write = function(line) io.stdout:write(line, "\n") io.stdout:flush() end,
    base64 = function(bytes) return love.data.encode("string", "base64", bytes) end,
    clock = love.timer.getTime,
  })
  local lines = love.thread.newChannel()
  love.thread.newThread(READER):start(lines)
  local ended = false
  return function()
    local line = lines:demand(0.04)
    while line ~= nil do
      if line == false then ended = true else server:handle(line) end
      line = lines:pop()
    end
    server:poll()
    if ended and server:pending_count() == 0 then return 0 end
  end
end

function love.run()
  local cwd = love.filesystem.getWorkingDirectory()
  local opts, err = parse(love.arg.parseGameArguments(arg), cwd)
  if not opts then
    log(err)
    log(USAGE)
    return function() return 2 end
  end
  if opts.help then
    print(USAGE)
    return function() return 0 end
  end
  local source = love.filesystem.getSource()
  if not (source:sub(1, 1) == "/" or source:match("^%a:[/\\]")) then source = cwd .. "/" .. source end
  package.path = source .. "/../../?.lua;" .. source .. "/../../?/init.lua;" .. package.path
  local Mcp = require("mcp")
  opts.root = Mcp.resolve(cwd, opts.root)
  opts.run = Mcp.resolve(cwd, opts.run or (opts.root .. "/.ai-wright/run"))
  add_path(opts.root)

  if opts.test then
    local Testkit = require("modules.core.dev.testkit")
    local report = Testkit.run(require("test.bridge_suite"), { name = "bridge", clock = love.timer.getTime })
    for _, case in ipairs(report.cases) do
      print((case.skipped and "skip " or case.ok and "ok   " or "FAIL ") .. case.name
        .. (case.error and ("\n     " .. case.error) or ""))
    end
    print(string.format("bridge: %d passed, %d failed, %d skipped (%.0f ms)",
      report.passed, report.failed, report.skipped, report.ms))
    return function() return report.ok and 0 or 1 end
  end

  local ok, step = pcall(serve, opts, cwd)
  if not ok then
    log("bridge failed to start: " .. tostring(step))
    return function() return 1 end
  end
  return function()
    local fine, code = xpcall(step, debug.traceback)
    if not fine then
      log("bridge: " .. tostring(code))
      return 1
    end
    return code
  end
end
