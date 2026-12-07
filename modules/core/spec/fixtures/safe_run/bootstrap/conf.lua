-- A fixture for safe_run_spec: run as its own process, with no window, from the repository root
-- given as `--root DIR`. The crash handler is installed first, as the real conf.lua does.
local root = "."
for index, value in ipairs(arg or {}) do
  if value == "--root" and arg[index + 1] then root = arg[index + 1] end
end
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
require("modules.core.crash").install()

function love.conf(t)
  t.identity = "ai_wright-spec-fixture"
  t.modules.window = false
  t.modules.graphics = false
  t.modules.audio = false
  t.modules.sound = false
end
