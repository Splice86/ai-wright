-- The standard actions end to end with fakes: the site example (a fake camera, the LLM
-- transcript asserting the request holds the picture and the prompt), the joke example,
-- a JSON answer that picks a branch, a camera that fails, http.request, missing packages.
local Message = require("modules.llm.message")
local Transcript = require("modules.llm.transcript")
local Transport = require("modules.web.transport")
local Http = require("modules.web.http")
local Fixture = require("modules.rules.tests.flow_fixture")

local site = require("modules.rules.examples.site_check")
local joke = require("modules.rules.examples.joke")

local function copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = copy(v) end
  return out
end

local function setup(opts)
  opts = opts or {}
  local script = Transcript.new()
  for _, reply in ipairs(opts.replies or {}) do script:reply(reply) end
  local client = script:client()
  local camera = Fixture.fake_snapshot(opts.camera)
  local encoded = {}
  local program = Fixture.setup({ library = {
    camera = { cameras = { site = { url = "rtsp://example/sub", width = 640, height = 360 } }, snapshot = camera.fn },
    llm = { client = client, encoder = Fixture.fake_encoder(encoded) },
    http = opts.http,
  } })
  program.client, program.camera, program.encoded = client, camera, encoded
  return program
end

local function problems_text(problems)
  local out = {}
  for _, p in ipairs(problems or {}) do out[#out + 1] = p.message end
  return table.concat(out, "; ")
end

return function(t)
  t.test("the site: button -> snapshot -> ask with the picture -> show and notify", function()
    local program = setup({ replies = { "Yes. Nothing is in the way of the gate." } })
    local count, problems = program.engine:load({ copy(site) })
    t.eq(count, 1, problems_text(problems))
    program.press("site")
    t.eq(#program.camera.calls, 1)
    t.eq(program.camera.calls[1].url, "rtsp://example/sub")
    t.eq(program.camera.calls[1].width, 640); t.eq(program.camera.calls[1].height, 360, "a width alone keeps the camera's shape")
    -- the snapshot finished at once; the model was asked in the same frame
    t.eq(#program.client.requests, 1)
    local request = program.client.requests[1]
    local user = request.messages[#request.messages]
    t.eq(user.role, "user")
    t.eq(user.content[1].type, "text")
    t.eq(user.content[1].text, "Is the site clear? Answer yes or no, then one sentence.")
    t.eq(user.content[2].type, "image")
    t.eq(user.content[2].mime, "image/jpeg")
    t.eq(user.content[2].data, "SlBFRw==")
    t.eq(request.stream, true)
    t.eq(program.encoded[1].image:getWidth(), 640, "the camera's ImageData went to the encoder, not a copy")
    t.eq(program.display:get("site").status, "asking")
    program.step(0.1)
    local run = program.engine:latest("site")
    t.eq(run.status, "ok")
    t.eq(run.outputs.ask.text, "Yes. Nothing is in the way of the gate.")
    local slot = program.display:get("site")
    t.eq(slot.text, "Yes. Nothing is in the way of the gate.")
    t.eq(slot.status, "done")
    t.eq(slot.image:getWidth(), 640, "the slot holds the picture for the widget")
    t.eq(program.display:latest_toast().text, "Yes. Nothing is in the way of the gate.")
    local trace = program.engine:runs("site")[1]
    t.eq(trace.steps[1].output, "{camera=\"site\", height=360, image=<ImageData 640x360>, width=640}")
    t.contains(trace.steps[2].input, "image=<ImageData 640x360>")
    -- the records hold descriptions, never the picture
    for _, record in ipairs(program.commands:history()) do
      if record.name == "flow.step" and record.payload.step == "snap" then t.eq(record.payload.output.image, "<ImageData 640x360>") end
      if record.name == "flows.show" then t.eq(record.payload.image, "<ImageData 640x360>") end
    end
  end)

  t.test("the answer streams into the slot while the model talks", function()
    local program = setup({ replies = { "Yes there is a car." } })
    local seen = {}
    local flow = copy(site)
    program.engine:load({ flow })
    program.press("site")
    -- the transcript delivers word by word inside client:update(); watch the slot change
    local real = program.client.update
    program.client.update = function(self)
      local n = real(self)
      seen[#seen + 1] = program.display:get("site").text
      return n
    end
    program.step(0.1)
    t.eq(seen[1], "Yes there is a car.")
    t.eq(program.engine:runs("site")[1].steps[2].status, "ok")
  end)

  t.test("the joke: one press, one joke, the system prompt and the slot", function()
    local program = setup({ replies = { "Why did the scarecrow win an award? He was outstanding in his field." } })
    program.engine:load({ copy(joke) })
    program.press("joke")
    local request = program.client.requests[1]
    t.eq(request.messages[1].role, "system")
    t.eq(Message.text_of(request.messages[1]), "You are a friendly comedian. Keep it clean and short.")
    t.eq(Message.text_of(request.messages[2]), "Tell me a short joke.")
    t.eq(#request.messages[2].content, 1, "no picture")
    t.eq(request.temperature, 0.9)
    program.step(0.1)
    t.eq(program.display:get("joke").text, "Why did the scarecrow win an award? He was outstanding in his field.")
    t.eq(program.display:latest_toast().text, "Why did the scarecrow win an award? He was outstanding in his field.")
  end)

  t.test("a JSON answer is parsed and picks a branch", function()
    local program = setup({ replies = { 'Sure: ```json\n{"car": false, "sentence": "The site is empty."}\n```' } })
    local flow = copy(site)
    flow.steps[2].with.json = "car (true or false), sentence"
    flow.steps[3] = { id = "here", ["do"] = "ui.notify", ["if"] = { step = "ask.data.car", op = "==", value = true },
      with = { text = "The car is here." } }
    flow.steps[4] = { id = "gone", ["do"] = "ui.notify", ["if"] = { step = "ask.data.car", op = "==", value = false },
      with = { text = "No car: {{steps.ask.data.sentence}}", level = "warn" } }
    local count, problems = program.engine:load({ flow })
    t.eq(count, 1, problems_text(problems))
    program.press("site")
    t.contains(Message.text_of(program.client.requests[1].messages[1]), "Answer with only one JSON object")
    t.contains(Message.text_of(program.client.requests[1].messages[1]), "car (true or false), sentence")
    program.step(0.1)
    t.eq(program.engine:latest("site").status, "ok")
    t.eq(program.display:latest_toast().text, "No car: The site is empty.")
    t.eq(program.engine:runs("site")[1].steps[3].status, "skipped")
  end)

  t.test("a camera that fails, and a model that fails, run on_error", function()
    local program = setup({ camera = { error = "connection refused" } })
    program.engine:load({ copy(site) })
    program.press("site")
    program.step(0.1)
    t.eq(program.engine:latest("site").status, "failed")
    t.eq(program.display:latest_toast().text, "Site check failed: connection refused")
    t.eq(#program.client.requests, 0, "no model was asked")

    local program2 = setup({ camera = { wait = true } })
    program2.engine:load({ copy(site) })
    program2.press("site")
    program2.step(0.1)
    t.eq(program2.engine:runs("site")[1].steps[1].status, "running", "the camera is still busy; the frame went on")
    program2.camera.finish()
    program2.step(0.1)                                  -- the snapshot is noticed; the model is asked
    program2.step(0.1)                                  -- the transcript has no reply: an error
    t.eq(program2.engine:latest("site").status, "failed")
    t.contains(program2.display:latest_toast().text, "Site check failed: the transcript has no reply 1")
    t.eq(program2.display:get("site").status, "failed")
  end)

  t.test("http.request through a fake transport", function()
    local fake = Transport.fake({ { status = 200, headers = { ["content-type"] = "application/json" }, body = '{"temp": 21.5}' } })
    local program = setup({ http = { http = Http.new({ transport = fake }),
      headers_for = function() return { Authorization = "Bearer t0ken" } end } })
    local count, problems = program.engine:load({ Fixture.button_flow("weather", {
      { id = "get", ["do"] = "http.request", with = { url = "http://10.0.0.5/api/temp" } },
      { id = "say", ["do"] = "ui.notify", with = { text = "It is {{steps.get.data.temp}} degrees" } } }) })
    t.eq(count, 1, problems_text(problems))
    program.press("weather")
    program.step(0.1)
    t.eq(program.display:latest_toast().text, "It is 21.5 degrees")
    t.eq(fake.requests[1].headers.Authorization, "Bearer t0ken", "the token came from headers_for, not the flow")
    t.ok(not program.engine:explain("weather"):find("t0ken"), "and is not in the trace")
  end)

  t.test("missing packages: the action is not offered, and the flow says why", function()
    local program = Fixture.setup()
    local count, problems = program.engine:load({ copy(site) })
    t.eq(count, 0)
    local text = problems_text(problems)
    t.contains(text, "action camera.snapshot is not registered: no cameras configured")
    t.contains(text, "action llm.ask is not registered: no model configured")
    t.contains(program.engine:explain("site"), "not loaded, because")
  end)
  t.test("the docs' short-text site builds, validates and runs", function()
    local Rules = require("modules.rules")
    local program = setup({ replies = { "No." } })
    local flow, problems = Rules.build({
      id = "site", name = "Is the site clear?",
      when = "fact ui action=press id=site",
      steps = { "snap camera.snapshot camera=site width=640",
                'ask llm.ask prompt="Is the site clear? Answer yes or no, then one sentence." image={{steps.snap.image}} into=site',
                "tell ui.notify text={{steps.ask.text}}" },
      on_error = { 'failed ui.notify text="Site check failed: {{error.message}}" level=bad' },
    }, { steps = program.registry })
    t.eq(problems, nil, problems and problems_text(problems))
    t.eq(program.engine:load({ flow }), 1)
    program.press("site")
    program.step(0.1)
    t.eq(program.client.requests[1].messages[1].content[2].type, "image")
    t.eq(program.display:latest_toast().text, "No.")
  end)
end
