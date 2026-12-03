-- modules.recorder: keep sensor and metric history on disk across restarts. Optional, and a
-- sibling of `modules/core`, not part of it: a dashboard or tool whose charts must survive a
-- restart copies `modules/recorder` beside `core` (and `charts`, to draw the history).
--
--   local Recorder = require("modules.recorder")
--   local rec = Recorder.new({ jobs = jobs, dir = Persist.save_path("history"), retention = { days = 30 } })
--   rec:push("room1", os.time(), 21.5)
--   rec:update()                                   -- every frame
--   rec:load_into(room1_series, { window = 3600 })
--   rec:close()                                    -- on quit
--
-- The pieces (see docs/RECORDER.md):
--   Recorder.new (recorder.recorder)  the main-thread API: push, update, query, load_into, close
--   Recorder.Store                    the disk work, run on a worker through modules.core.jobs
--   Recorder.Format, Recorder.Rollup  the file format and the bucket arithmetic, pure
--
-- Boundaries: this file only gives access to the pieces. It holds no state.
local Recorder = require("modules.recorder.recorder")

local PIECES = {
  Store = "modules.recorder.store", Format = "modules.recorder.format", Rollup = "modules.recorder.rollup",
}

return setmetatable({ new = Recorder.new, Recorder = Recorder }, { __index = function(self, name)
  if not PIECES[name] then return nil end
  local value = require(PIECES[name])
  rawset(self, name, value)
  return value
end })
