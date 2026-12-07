-- The shell tooling that creates programs: tools/new-project.sh, tools/new-program.sh and
-- agent/install.sh, run for real in a temporary directory. POSIX only.
local helpers = require("modules.core.spec.helpers")

local function q(text) return "'" .. tostring(text):gsub("'", "'\\''") .. "'" end

local function shell(command)
  local handle = io.popen("(" .. command .. ") 2>&1; echo \"exit=$?\"")
  local out = handle:read("*a")
  handle:close()
  return tonumber(out:match("exit=(%d+)%s*$")), (out:gsub("exit=%d+%s*$", ""))
end

local function read(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

local INSTALLED = {
  ".mcp.json", ".pi/mcp.json", ".pi/settings.json", ".pi/prompts/build-program.md",
  ".pi/prompts/fix-visible-bug.md", ".pi/prompts/review-architecture.md",
  ".agents/skills/ai-wright-program-dev/SKILL.md",
}

return function(t)
  local function setup()
    if package.config:sub(1, 1) == "\\" or not io.popen or not (love and love.filesystem) then return nil end
    local root = love.filesystem.getSource()
    local code, out = shell("mktemp -d " .. q(helpers.tmp_path("scaffold.XXXXXXXX")))
    if code ~= 0 then return nil end
    return root, (out:gsub("%s+$", ""))
  end

  local function installed(dir)
    for _, name in ipairs(INSTALLED) do t.ok(read(dir .. "/" .. name), "installed " .. name) end
  end

  t.test("agent/install.sh installs every file and leaves an existing one alone", function()
    local root, scratch = setup()
    if not root then return t.skip("POSIX only") end
    local dir = scratch .. "/with space"
    shell("mkdir -p " .. q(dir))
    local handle = assert(io.open(dir .. "/.mcp.json", "wb"))
    handle:write("mine\n"); handle:close()
    local code, out = shell(q(root .. "/agent/install.sh") .. " " .. q(dir))
    t.eq(code, 0, out)
    installed(dir)
    t.eq(read(dir .. "/.mcp.json"), "mine\n", "a file of the user's own is kept")
    t.eq(shell(q(root .. "/agent/install.sh") .. " " .. q(scratch .. "/missing")), 2)
    t.eq(shell(q(root .. "/agent/install.sh")), 2)
    shell("rm -rf " .. q(scratch))
  end)

  t.test("new-project.sh makes a program with the agent setup, and its tests pass", function()
    local root, scratch = setup()
    if not root then return t.skip("POSIX only") end
    if shell("command -v git") ~= 0 then return t.skip("no git") end
    local dir = scratch .. "/made"
    local code, out = shell(q(root .. "/tools/new-project.sh") .. " 'My Program' " .. q(dir))
    t.eq(code, 0, out)
    installed(dir)
    t.ok(not read(dir .. "/agent/install.sh"), "the templates themselves are not copied")
    t.contains(read(dir .. "/conf.lua"), "My Program")
    local status, log = shell("cd " .. q(dir) .. " && git status --porcelain")
    t.eq(status, 0); t.eq((log:gsub("%s", "")), "", "everything is in the first commit")
    code, out = shell("timeout 90 " .. q(love.filesystem.getExecutablePath()) .. " " .. q(dir) .. " --test")
    t.eq(code, 0, out)
    t.eq(shell(q(root .. "/tools/new-project.sh") .. " x " .. q(dir)), 1, "an existing directory is refused")
    t.eq(shell(q(root .. "/tools/new-project.sh") .. " 'bad/name' " .. q(scratch .. "/bad")), 2)
    code, out = shell(q(root .. "/tools/new-game.sh") .. " Old " .. q(scratch .. "/old"))
    t.eq(code, 0, out); t.contains(out, "deprecated")
    shell("rm -rf " .. q(scratch))
  end)

  t.test("new-program.sh installs the agent setup for each kind", function()
    local root, scratch = setup()
    if not root then return t.skip("POSIX only") end
    if shell("command -v git") ~= 0 then return t.skip("no git") end
    for _, kind in ipairs({ "dashboard", "kiosk", "llm" }) do
      local dir = scratch .. "/" .. kind
      local code, out = shell(q(root .. "/tools/new-program.sh") .. " --kind " .. kind .. " Panel " .. q(dir))
      t.eq(code, 0, out)
      installed(dir)
      local readme = read(dir .. "/README.md")
      t.contains(readme, "# Panel")
      t.ok(not readme:find("tools/new-program.sh", 1, true), kind .. ": the README speaks of the toolkit")
      t.ok(not readme:find("toolkit only", 1, true) and not readme:find("in the toolkit repository", 1, true), kind)
    end
    shell("rm -rf " .. q(scratch))
  end)
end
