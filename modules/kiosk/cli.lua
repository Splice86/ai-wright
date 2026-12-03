-- modules/kiosk/cli.lua -- the generator behind `tools/kiosk-install.sh`: arguments in, unit and desktop
-- files out (printed, or written under a directory). Plain Lua and `io`; no LÖVE.
--
--   Cli.main({ "--name", "hall", "--runner", "/r/kiosk-run.sh", "--out", "/tmp/x", "/home/pi/hall" }, io.stdout, io.stderr)
--
-- Options: --name NAME, --runner PATH (required), --love PATH, --kind systemd|desktop|both (default both),
-- --watchdog SECONDS, --dev, --env NAME=VALUE (repeatable), --run-opt WORD (repeatable: passed to kiosk-run.sh),
-- --out DIR (write there; without it, print). The first other word is the program; the words after it are its own.
-- Exit: 0 written/printed, 2 bad arguments, 1 a file could not be written.
local Autostart = require("modules.kiosk.autostart")

local Cli = {}

local VALUE = { ["--name"] = "name", ["--runner"] = "runner", ["--love"] = "love", ["--kind"] = "kind",
  ["--watchdog"] = "watchdog", ["--out"] = "out" }

function Cli.parse(argv)
  local opts = { env = {}, runner_args = {}, args = {} }
  local index = 1
  while index <= #argv do
    local word = argv[index]
    if opts.program then
      opts.args[#opts.args + 1] = word
    elseif VALUE[word] then
      if argv[index + 1] == nil then return nil, word .. " needs a value" end
      opts[VALUE[word]] = argv[index + 1]
      index = index + 1
    elseif word == "--dev" then
      opts.dev = true
    elseif word == "--env" or word == "--run-opt" then
      local value = argv[index + 1]
      if value == nil then return nil, word .. " needs a value" end
      if word == "--env" then
        local key, rest = value:match("^([%w_]+)=(.*)$")
        if not key then return nil, "--env wants NAME=VALUE, not " .. value end
        opts.env[#opts.env + 1] = { key, rest }
      else
        opts.runner_args[#opts.runner_args + 1] = value
      end
      index = index + 1
    elseif word:sub(1, 2) == "--" then
      return nil, "unknown option " .. word
    else
      opts.program = word
    end
    index = index + 1
  end
  if not opts.program then return nil, "no program given" end
  if not opts.runner then return nil, "--runner is required" end
  if opts.program:sub(1, 1) ~= "/" then return nil, "the program path must be absolute: " .. opts.program end
  if opts.watchdog and not tonumber(opts.watchdog) then return nil, "--watchdog wants seconds" end
  return opts
end

local function shell_quote(text)
  return "'" .. tostring(text):gsub("'", "'\\''") .. "'"
end

function Cli.main(argv, out, err)
  out, err = out or io.stdout, err or io.stderr
  local opts, why = Cli.parse(argv)
  if not opts then
    err:write("kiosk-install: " .. why .. "\n")
    return 2
  end
  local ok, files = pcall(Autostart.files, opts)
  if not ok then
    err:write("kiosk-install: " .. tostring(files) .. "\n")
    return 2
  end
  for _, file in ipairs(files) do
    if opts.out then
      local path = opts.out .. "/" .. file.path
      os.execute("mkdir -p " .. shell_quote(path:match("^(.*)/[^/]+$")))
      local handle = io.open(path, "wb")
      if not handle then
        err:write("kiosk-install: cannot write " .. path .. "\n")
        return 1
      end
      handle:write(file.text)
      handle:close()
      out:write("wrote " .. path .. "\n")
    else
      out:write("# --- " .. file.path .. "\n" .. file.text)
    end
  end
  return 0
end

return Cli
