-- Setup: the usual wiring for flows in one call: an action registry with the standard
-- library, a display, and an engine that runs rules and flows.
--
--   local kit = require("modules.rules.setup").new({
--     commands = commands, clock = os.time, utc_offset = 3600, jobs = jobs, events = bus,
--     actions = { "mqtt.publish" },                 -- plain rules' allow-list (optional)
--     camera = { cameras = config.cameras },        -- each piece as in modules.rules.library
--     llm = { client = llm_kit:client() },
--     mqtt = { client = mqtt, program = "home", instance = "panel" },
--   })
--   kit.engine:load(flows)        -- kit.registry, kit.display, kit.missing ({ name = why })
--
-- Boundaries: wiring only; every piece is usable alone.
local Actions = require("modules.rules.actions")
local Display = require("modules.rules.display")
local Engine = require("modules.rules.engine")
local Library = require("modules.rules.library")

local Setup = {}

--- opts: commands, clock (required), utc_offset, jobs, events, state, actions, display (made
--- when missing), log, and the library pieces camera, llm, mqtt, http. Returns { engine,
--- registry, display, installed (names), missing ({ name = why }) }.
function Setup.new(opts)
  opts = opts or {}
  local kit = {}
  kit.display = opts.display or Display.new()
  kit.registry = Actions.new({ commands = opts.commands })
  local state = opts.state or {}
  local lib = { commands = opts.commands, display = kit.display, jobs = opts.jobs, state = state, log = opts.log,
    set = function(path, value) kit.engine:set(path, value) end,
    camera = opts.camera, llm = opts.llm, mqtt = opts.mqtt, http = opts.http }
  kit.installed, kit.missing = Library.install(kit.registry, lib)
  kit.engine = Engine.new({ commands = opts.commands, clock = opts.clock, utc_offset = opts.utc_offset,
    events = opts.events, state = state, actions = opts.actions or {}, steps = kit.registry, mode = opts.mode })
  return kit
end

return Setup
