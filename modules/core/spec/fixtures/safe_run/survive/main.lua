-- The real `love.run`, with the dev layer installed: an error in update at frame 10 and a worker thread
-- that dies must not end the process. It quits by itself at frame 40 with exit 0.
local backend = require("modules.core.backend")
local Dev = require("modules.core.dev")
local Jobs = require("modules.core.jobs")
local view = require("modules.core.view")

local frames, after_error = 0, 0
local jobs = Jobs.new({ threads = 1 })
local dying

function love.update()
  frames = frames + 1
  if frames == 2 then dying = jobs:run("modules.core.spec.fixtures.job_module", "kill_worker", {}) end
  jobs:update()
  if frames == 10 then
    local player = nil
    return player.x                 -- a runtime error in program code
  end
end

local dev = Dev.new({ backend = backend.stub({}), dir = view.option(arg, "--dir"), title = "Fixture",
  safe = { watchdog = false } }):install()

-- After the program stopped, the dev layer still runs every frame; count those, then end.
local dev_update = dev.update
function dev.update(self, dt)
  if self.broken then after_error = after_error + 1 end
  if after_error >= 30 then
    local raw = love.thread.newThread("\nerror('a raw thread died')\n")
    raw:start()
    raw:wait()
    love.event.quit(0)
  end
  return dev_update(self, dt)
end
