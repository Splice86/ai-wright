-- Shared test fixtures: a fake clock, a commands instance with the example actions, the
-- door rule, and a helper for local times.
local Commands = require("modules.core.commands")
local Rules = require("modules.rules")

local Fixture = {}

Fixture.DAY = 86400
--: Day 20000 of the Unix clock (2024-10-04), a Friday.
Fixture.BASE_DAY = 20000

--- Seconds for "HH:MM[:SS]" on day BASE_DAY + days_later (utc_offset 0).
function Fixture.at(clock_text, days_later)
  local h, m, s = clock_text:match("^(%d+):(%d+):?(%d*)$")
  return (Fixture.BASE_DAY + (days_later or 0)) * Fixture.DAY + tonumber(h) * 3600 + tonumber(m) * 60 + (tonumber(s) or 0)
end

Fixture.ACTIONS = { "mqtt.publish", "ui.show_camera", "notify" }

--- The door rule, as a person would ask for it, in canonical form.
function Fixture.door_rule()
  return {
    id = "door_night", name = "Door at night", enabled = true, cooldown = 60,
    when = { { on = "fact", type = "mqtt", topic = "home/door/front", match = { payload = "open" } } },
    ["if"] = { after = "22:00", before = "06:00" },
    ["then"] = {
      { action = "ui.show_camera", params = { camera = 3 } },
      { action = "mqtt.publish", params = { topic = "home/hall/light/set", payload = "ON" } },
      { action = "notify", params = { text = "Door {{fact.topic}} opened at {{time}}" } },
    },
  }
end

--- A program with the three actions as commands, a settable clock and an engine over them.
--- Returns program (program.now, program.camera, program.outbox, program.notes, program.commands, program.engine).
function Fixture.setup(opts)
  opts = opts or {}
  local program = { now = opts.now or Fixture.at("12:00"), outbox = {}, notes = {}, state = opts.state or {} }
  local function clock() return program.now end
  local commands = Commands.new({ state = program, clock = clock })
  commands:define("ui.show_camera", {
    validate = function(_, p) return type(p.camera) == "number", "camera is a number" end,
    apply = function(state, p) state.camera = p.camera end,
  })
  commands:define("mqtt.publish", {
    validate = function(_, p) return type(p.topic) == "string", "topic is text" end,
    apply = function(state, p) state.outbox[#state.outbox + 1] = p.topic .. "=" .. tostring(p.payload) end,
  })
  commands:define("notify", {
    apply = function(state, p) state.notes[#state.notes + 1] = p.text end,
  })
  commands:define("shutdown", { apply = function(state) state.shut = true end })
  program.commands = commands
  program.engine = Rules.new({ commands = commands, clock = clock, actions = opts.actions or Fixture.ACTIONS,
    state = program.state, events = opts.events, mode = opts.mode })
  return program
end

--- A synthetic MQTT fact.
function Fixture.mqtt(topic, payload, at)
  return { type = "mqtt", topic = topic, payload = payload, at = at }
end

--- The names of the actions of a list of fires, "rule:action" each, joined by ", ".
function Fixture.fired(fires)
  local out = {}
  for _, fire in ipairs(fires) do
    for _, action in ipairs(fire.actions) do out[#out + 1] = fire.rule .. ":" .. action.action end
  end
  return table.concat(out, ", ")
end

return Fixture
