-- The flow button and result widget on the headless backend: press everything, a press runs
-- the flow, the result shows the status, the streamed answer and the picture.
local Testkit = require("modules.core.dev.testkit")
local Transcript = require("modules.llm.transcript")
local FlowsUi = require("modules.rules.ui.flows")
local Fixture = require("modules.rules.tests.flow_fixture")

local site = require("modules.rules.examples.site_check")

local function copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = copy(v) end
  return out
end

local function open(replies)
  local script = Transcript.new()
  for _, reply in ipairs(replies or {}) do script:reply(reply) end
  local camera = Fixture.fake_snapshot({ wait = true })
  local program = Fixture.setup({ library = {
    camera = { cameras = { site = { url = "rtsp://example/sub", width = 640, height = 360 } }, snapshot = camera.fn },
    llm = { client = script:client(), encoder = Fixture.fake_encoder() },
  } })
  program.camera = camera
  assert(program.engine:load({ copy(site) }) == 1)
  local screen = Testkit.screen(function(ui)
    program.engine:tick()
    FlowsUi.button(ui, { id = "site", rect = { x = 16, y = 16, w = 200, h = 32 }, label = "Check the site", engine = program.engine })
    FlowsUi.result(ui, { id = "site:result", rect = { x = 16, y = 64, w = 600, h = 240 }, engine = program.engine,
      flow = "site", display = program.display })
    FlowsUi.toasts(ui, program.display)
  end)
  screen.frame()
  return screen, program
end

return function(t)
  t.test("nothing on the screen can crash it", function()
    local screen = open({ "Yes.", "Yes.", "Yes." })
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.eq(result.unnamed, 0)
  end)

  t.test("a press runs the flow; the result follows it to the answer and the picture", function()
    local screen, program = open({ "Yes, the car is home." })
    t.ok(screen.bot:check("#site:result:status", { value = "not run yet" }))
    screen.bot:click("#site")
    screen.frame()
    t.eq(program.engine:latest("site").status, "running")
    t.ok(screen.bot:check("#site", { value = "running" }))
    t.ok(screen.bot:check("#site:result:status", { value = "running snap" }))
    screen.bot:click("#site")
    t.eq(#program.engine:runs("site"), 1, "a second press while it runs is dropped")
    program.camera.finish()
    screen.frame(3)
    t.eq(program.engine:latest("site").status, "ok")
    t.ok(screen.bot:check("#site:result:text", { value = "Yes, the car is home." }))
    t.ok(screen.bot:find("#site:result:image"), "the picture is shown")
    local view = FlowsUi.view({ engine = program.engine, flow = "site", display = program.display })
    t.contains(view.line, "ok ")
    t.ok(screen.bot:check("#site", { value = "idle" }))
  end)
end
