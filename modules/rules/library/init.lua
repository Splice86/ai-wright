-- The standard actions for flows, each a small adapter over a module the program already has.
-- Nothing is registered unless the program installs it, and an action whose package or service
-- is missing is recorded as unavailable, so a flow that uses it fails validation with the
-- reason ("camera.snapshot is not registered: modules/video is not installed").
--
--   local Library = require("modules.rules.library")
--   local installed, missing = Library.install(registry, {
--     commands = commands, display = display, set = function(p, v) engine:set(p, v) end,
--     camera = { jobs = jobs, cameras = config.cameras },
--     llm = { client = kit:client(), jobs = jobs },
--     mqtt = { client = mqtt, program = "home", instance = "panel", jobs = jobs },
--     http = { http = Http.new({ jobs = jobs }), speak = { url = "http://..." } },
--   })
--
--   wait, log, state.set, ui.notify, ui.show       basic (always; ui.* need display)
--   camera.snapshot                                camera = { jobs, cameras, snapshot? }
--   llm.ask                                        llm = { client | clients | client_for, jobs | encoder }
--   mqtt.publish, mqtt.request, agent.ask          mqtt = { client, program, instance, jobs | encoder }
--   http.request, speak                            http = { http, headers_for?, speak? }
--
-- Boundaries: wiring only. Each piece is in its own file and can be installed alone.
local Library = {}

Library.Basic = require("modules.rules.library.basic")
Library.Image = require("modules.rules.library.image")

local PIECES = { { "camera", "modules.rules.library.camera" }, { "llm", "modules.rules.library.llm" },
  { "mqtt", "modules.rules.library.mqtt" }, { "http", "modules.rules.library.http" } }

--- Install the basic actions and every piece configured in opts. A piece's options default
--- `display` and `jobs` to the top-level ones. Returns the registered names and a
--- { name = why } table of the ones that are not available.
function Library.install(registry, opts)
  opts = opts or {}
  Library.Basic.install(registry, { commands = opts.commands, display = opts.display, set = opts.set,
    state = opts.state, log = opts.log })
  for _, piece in ipairs(PIECES) do
    local key, path = piece[1], piece[2]
    local sub = {}
    for k, v in pairs(opts[key] or {}) do sub[k] = v end
    if sub.display == nil then sub.display = opts.display end
    if sub.jobs == nil then sub.jobs = opts.jobs end
    require(path).install(registry, sub)
  end
  local missing = {}
  for name, why in pairs(registry.missing_reasons) do missing[name] = why end
  return registry:names(), missing
end

return Library
