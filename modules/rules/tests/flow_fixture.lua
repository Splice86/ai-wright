-- Shared fixtures for the flow suites: a settable clock, commands, a registry with the basic
-- library and fake async actions, an engine over them, and a fake camera frame.
local Commands = require("modules.core.commands")
local Events = require("modules.core.events")
local Rules = require("modules.rules")
local Actions = require("modules.rules.actions")
local Display = require("modules.rules.display")
local Library = require("modules.rules.library")

local Fixture = {}

--- An ImageData stand-in: getDimensions, getString, type.
function Fixture.fake_image(width, height)
  local image = { w = width or 640, h = height or 360 }
  function image:getDimensions() return self.w, self.h end
  function image:getWidth() return self.w end
  function image:getHeight() return self.h end
  function image:getString() return string.rep("\0", 4) end
  function image:type() return "ImageData" end
  return image
end

--- A snapshot function in the shape of modules.video's: a job-like table, finished at once,
--- or (opts.wait) when `fake.finish()` is called. `calls` records what it was asked.
function Fixture.fake_snapshot(opts)
  opts = opts or {}
  local fake = { calls = {}, jobs = {} }
  local function settle(job, args)
    if opts.error then job.done, job.ok, job.result = true, true, { error = opts.error }
    else job.done, job.ok, job.result = true, true, { width = args.width, height = args.height, data = Fixture.fake_image(args.width, args.height) } end
  end
  fake.fn = function(_, args)
    fake.calls[#fake.calls + 1] = args
    local job = { done = false, ok = false, args = args }
    if opts.wait then fake.jobs[#fake.jobs + 1] = job else settle(job, args) end
    return job
  end
  function fake.finish()
    for _, job in ipairs(fake.jobs) do settle(job, job.args) end
    fake.jobs = {}
  end
  return fake
end

--- An encoder that never touches love: every picture becomes a tiny JPEG-ish part.
function Fixture.fake_encoder(calls)
  return function(image, opts)
    if calls then calls[#calls + 1] = { image = image, opts = opts } end
    local w, h = 0, 0
    local target = type(image) == "table" and image.image or image
    if type(target) == "table" and target.getDimensions then w, h = target:getDimensions() end
    return Actions.done({ mime = "image/jpeg", base64 = "SlBFRw==", bytes = 8, width = w, height = h })
  end
end

--- A program: program.now (seconds), program.commands, program.events (and program.seen), program.registry,
--- program.display, program.engine, program.state. opts.install(registry, program) adds actions; opts.library
--- is passed to Library.install.
function Fixture.setup(opts)
  opts = opts or {}
  local program = { now = opts.now or 1000, state = opts.state or {}, seen = {} }
  local function clock() return program.now end
  program.clock = clock
  program.events = Events.new()
  for _, name in ipairs({ "flow_started", "flow_step", "flow_finished", "flow_dropped", "rule_fired" }) do
    program.events:on(name, function(e) program.seen[#program.seen + 1] = name .. ":" .. tostring(e.run or e.flow) .. (e.step and (":" .. e.step) or "") .. (e.status and (":" .. e.status) or "") end)
  end
  program.commands = Commands.new({ state = program, clock = clock })
  program.display = Display.new()
  program.registry = Actions.new({ commands = program.commands })
  local lib = { commands = program.commands, display = program.display, state = program.state,
    set = function(path, value) program.engine:set(path, value) end }
  for k, v in pairs(opts.library or {}) do lib[k] = v end
  Library.install(program.registry, lib)
  Fixture.fake_actions(program)
  if opts.install then opts.install(program.registry, program) end
  program.engine = Rules.new({ commands = program.commands, clock = clock, steps = program.registry, events = program.events,
    state = program.state, actions = opts.actions or {} })
  --- Advance the clock by dt and tick, `count` times.
  function program.step(dt, count)
    for _ = 1, count or 1 do
      program.now = program.now + (dt or 0)
      program.engine:tick()
    end
  end
  function program.press(id)
    return program.engine:feed({ type = "ui", action = "press", id = id })
  end
  return program
end

--- Fake actions: `slow` (finishes `seconds` later with { value }, or fails with `fail`),
--- `echo` (sync, returns its input), `boom` (raises), `never` (async, never finishes; counts
--- cancels in program.cancelled).
function Fixture.fake_actions(program)
  program.cancelled = 0
  program.order = {}
  program.registry:define("slow", { async = true, open_inputs = true, inputs = {},
    start = function(input, ctx)
      program.order[#program.order + 1] = "start " .. ctx.step
      local h = Actions.handle()
      local due = ctx.now + (input.seconds or 1)
      function h:poll(now)
        if now >= due then
          program.order[#program.order + 1] = "end " .. ctx.step
          if input.fail then self:fail("fake", input.fail) else self:finish({ value = input.value }) end
        end
      end
      function h:cancel() program.cancelled = program.cancelled + 1 end
      return h
    end })
  program.registry:define("echo", { open_inputs = true, run = function(input, ctx)
    program.order[#program.order + 1] = "echo " .. ctx.step
    return input
  end })
  program.registry:define("boom", { run = function() error("kaboom") end })
  program.registry:define("never", { async = true, start = function()
    local h = Actions.handle()
    function h:cancel() program.cancelled = program.cancelled + 1 end
    return h
  end })
end

function Fixture.button_flow(id, steps, extra)
  local flow = { id = id, when = { { on = "fact", type = "ui", match = { action = "press", id = id } } }, steps = steps }
  for k, v in pairs(extra or {}) do flow[k] = v end
  return flow
end

return Fixture
