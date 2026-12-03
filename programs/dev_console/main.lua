package.path = package.path .. ";./?/init.lua"

-- `love . --test` runs every modules/*/tests/*_suite.lua on worker threads with no window,
-- prints the verdict and exits. It must not load the program: the program opens a window.
-- A packaged build has no dev layer and no suites: then this is skipped.
local has_tests, TestRun = pcall(require, "modules.core.dev.testrun")
if has_tests and TestRun.requested() then return TestRun.main() end

-- Bootstrap only. The program lives in modules/program; the toolkit lives in modules/core.
local Program = require("modules.program")

function love.load()
  Program.install()
end
