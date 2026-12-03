-- Worker thread for modules/core/dev/testing.lua.
--
-- The main thread sends a result channel name, the suite's module name, its display name
-- and its own package.path. The worker loads the suite, runs it with testkit, and pushes
-- one report table onto the result channel. It never touches graphics, audio, input, or
-- the main loop.
local response_name, suite_name, label, search_path = ...
label = label or suite_name
local report

-- A thread is a new Lua state with the default package.path. Use the main thread's, so the
-- suite can require what the program can require.
if type(search_path) == "string" and search_path ~= "" then package.path = search_path end

-- LÖVE loads only `love.thread`, `love.data` and `love.filesystem` into a thread. The timer
-- is what gives a report milliseconds instead of whole seconds.
pcall(require, "love.timer")

local function fail(why)
  return {
    name = tostring(label or "suite"),
    ok = false,
    passed = 0,
    failed = 1,
    skipped = 0,
    cases = { { name = "worker", ok = false, error = tostring(why) } },
    ms = 0,
  }
end

local ok_thread, err_thread = pcall(function()
  local Testkit = require("modules.core.dev.testkit")
  local loaded, suite = pcall(require, suite_name)
  if not loaded then
    report = fail(suite)
  elseif type(suite) ~= "function" then
    report = fail("suite module " .. tostring(suite_name) .. " did not return a function")
  else
    report = Testkit.run(suite, { name = label })
  end
end)

if not ok_thread then report = fail(err_thread) end

local channel = love.thread.getChannel(response_name)
channel:push(report or fail("the worker produced no report"))
