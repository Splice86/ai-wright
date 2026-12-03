-- The deprecated names (docs/API_CONTRACT.md, "Deprecated names") still work: each old name reaches the
-- same thing as its new one, so a program written against the old names keeps running.
local Testkit = require("modules.core.dev.testkit")
local Dev = require("modules.core.dev")
local Audit = require("modules.core.audit")
local crash = require("modules.core.crash")
local Autostart = require("modules.kiosk.autostart")
local Loader = require("modules.addons.loader")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

local OLD = "app"  -- the deprecated word, built into each old name below

local function memory_fs()
  local files = {}
  return {
    files = files,
    mkdir = function() return true end,
    write = function(path, text) files[path] = text return true end,
    read = function(path) return files[path] end,
    remove = function(path) files[path] = nil return true end,
    list = function(dir)
      local out = {}
      for path in pairs(files) do
        local name = path:match("^" .. dir:gsub("%p", "%%%0") .. "/(.+)$")
        if name then out[#out + 1] = name end
      end
      return out
    end,
  }
end

-- Run a shell command from the repository root; returns its output and exit code, or nil when there is no shell.
local function shell(command)
  if love.system and love.system.getOS() == "Windows" then return nil end
  local root = love.filesystem.getSource()
  local handle = io.popen(string.format("cd '%s' && %s 2>&1; echo \"exit=$?\"", root, command))
  if not handle then return nil end
  local out = handle:read("*a")
  handle:close()
  return out, tonumber(out:match("exit=(%d+)%s*$"))
end

return function(t)
  t.test("Testkit.screen: opts." .. OLD .. " is the program, and screen." .. OLD .. " reads and writes screen.program", function()
    local seen
    local screen = Testkit.screen(function(ui, program)
      seen = program
      if widgets.button(ui, { id = "go", label = "Go", rect = rect.new(10, 10, 80, 30) }) then
        program.clicks = (program.clicks or 0) + 1
      end
    end, { [OLD] = { clicks = 0 } })
    screen.frame()
    t.ok(screen.program == seen, "the old option became the program")
    t.ok(screen[OLD] == screen.program, "the old field reads the program")
    screen.bot:click("#go")
    t.eq(screen[OLD].clicks, 1)
    screen[OLD] = { clicks = 10 }
    t.eq(screen.program.clicks, 10, "writing the old field writes the program")
    t.eq(rawget(screen, OLD), nil)
  end)

  t.test("Dev:run_" .. OLD .. " is Dev:run_program", function()
    t.ok(Dev["run_" .. OLD] == Dev.run_program)
  end)

  t.test("crash reports take " .. OLD .. "_version as program_version", function()
    local fs = memory_fs()
    local id = crash.file_report("boom", "trace", { fs = fs, clock = function() return 1796225400 end,
      [OLD .. "_version"] = "1.2", argv = {} })
    t.ok(id)
    t.eq(crash.read(id, { fs = fs }).program.version, "1.2")
  end)

  t.test("the audit: opts." .. OLD .. " names the program, a watch on source \"" .. OLD .. "\" matches \"program\"", function()
    local screen = Testkit.screen(function() end)
    local audit = Audit.new({ ui = screen.ui, [OLD] = "old-name" })
    t.eq(audit.program, "old-name")
    t.ok(Audit.matches({ source = OLD }, { action = "change", source = "program" }))
    t.ok(not Audit.matches({ source = OLD }, { action = "change", source = "human" }))
  end)

  t.test("kiosk autostart: opts." .. OLD .. " is the program to run", function()
    local old = Autostart.files({ name = "hall", [OLD] = "/home/pi/hall", runner = "/r/kiosk-run.sh" })
    local new = Autostart.files({ name = "hall", program = "/home/pi/hall", runner = "/r/kiosk-run.sh" })
    t.eq(#old, #new)
    for index = 1, #new do t.eq(old[index].text, new[index].text) end
  end)

  t.test("an add-on folder with only the old default entry file still loads", function()
    local tree = { ["addons/hello/" .. OLD .. ".lua"] = "return { v = 1 }" }
    local loader = Loader.new({ roots = { "addons" }, read = function(path) return tree[path] end })
    local source, err = loader:load("hello")
    t.ok(source, err)
    t.eq(source.path, "addons/hello/" .. OLD .. ".lua")
    t.eq(source.chunk().v, 1)
    tree["addons/hello/program.lua"] = "return { v = 2 }"
    t.eq(loader:load("hello").chunk().v, 2, "the new default wins when both are there")
  end)

  t.test("the old script names still run the new scripts, with a note", function()
    local out, code = shell("sh tools/new-gui-" .. OLD .. ".sh --help")
    if not out then return t.skip("needs a POSIX shell") end
    t.contains(out, "deprecated")
    t.contains(out, "usage: new-program.sh")
    t.eq(code, 2)
    out, code = shell("sh tools/run-" .. OLD .. ".sh")
    t.contains(out, "deprecated")
    t.contains(out, "run-program.sh")
    t.ok(code ~= 0, "no directory given: the new script's usage error")
    out = shell("sh tools/package.sh /nonexistent-dir --love-" .. OLD .. " love.app")
    t.ok(not out:find("unknown option", 1, true), "--love-" .. OLD .. " still parses")
  end)

  t.test("the dev panel's log filter \"game\" (deprecated) matches what \"program\" matches", function()
    local Overlay = require("modules.core.dev.overlay")
    for _, record in ipairs({ { kind = "command" }, { kind = "event" }, { kind = "pin" } }) do
      t.eq(Overlay.matches("game", record), Overlay.matches("program", record))
    end
    t.eq(Overlay.matches("game", { kind = "command" }), true)
  end)

  t.test("host.dev{ game_clock = } (deprecated) still fills the clock block", function()
    local dir = require("modules.core.spec.helpers").tmp_path("deprecated-clock")
    local dev = Dev.new({ backend = require("modules.core.backend").stub({}), dir = dir,
      game_clock = function() return { tick = 9 } end })
    t.eq(dev:program_clock().tick, 9)
  end)
end
