-- The Linux tray helper has to run from a copy, too: modules/tray copies the files listed in
-- Host.HELPERS out of a .love archive. A require added without its file there would only fail in a
-- packaged program, so it fails here.
local helpers = require("modules.core.spec.helpers")
local Host = require("modules.tray.host")

local function q(text) return "'" .. tostring(text):gsub("'", "'\\''") .. "'" end

return function(t)
  local helper = Host.HELPERS.linux

  t.test("every module the helper requires is in its file list", function()
    local listed = {}
    for _, path in ipairs(helper.files) do listed[path] = true end
    for _, path in ipairs(helper.files) do
      local code = assert(love.filesystem.read(path), path .. " is listed but missing")
      for name in code:gmatch("require%s*%(?%s*[\"'](modules%.[%w_%.]+)[\"']") do
        local file = name:gsub("%.", "/") .. ".lua"
        t.ok(listed[file], path .. " requires " .. name .. ", which is not in Host.HELPERS.linux.files")
      end
    end
  end)

  t.test("a copy of only those files runs and answers the probe", function()
    if love.system.getOS() ~= "Linux" or not io.popen then return t.skip("Linux only") end
    local pipe = io.popen("mktemp -d " .. q(helpers.tmp_path("tray.XXXXXXXX")))
    local dir = pipe:read("*l")
    pipe:close()
    local prefix = helper.script .. "/"
    for _, path in ipairs(helper.files) do
      local name = path:sub(1, #prefix) == prefix and path:sub(#prefix + 1) or path
      local full = dir .. "/" .. name
      os.execute("mkdir -p " .. q(full:match("^(.*)/")))
      local handle = assert(io.open(full, "wb"))
      handle:write((assert(love.filesystem.read(path))))    -- read returns the size too
      handle:close()
    end
    local run = io.popen("cd / && timeout 30 " .. q(love.filesystem.getExecutablePath()) .. " " .. q(dir) .. " --probe 2>&1")
    local out = run:read("*a")
    run:close()
    os.execute("rm -rf " .. q(dir))
    -- With or without a tray on this machine, the helper must start and say which.
    t.contains(out, '"event":"probe"')
  end)
end
