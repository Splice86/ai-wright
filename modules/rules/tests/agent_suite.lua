-- mqtt.request and agent.ask against modules/iot's in-memory broker: a fake external agent
-- that answers (and one that never does), two requests in flight matched by id, partial
-- answers, the size limit, and the site flow with agent.ask end to end.
local json = require("modules.core.json")
local Broker = require("modules.iot.mqtt.broker")
local Client = require("modules.iot.mqtt.client")
local Link = require("modules.iot.mqtt.link")
local Fixture = require("modules.rules.tests.flow_fixture")

local site = require("modules.rules.examples.site_check")

local function copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = copy(v) end
  return out
end

-- The program's client and an "external agent" client on one broker. agent.answer(request) ->
-- a reply table (or nil: say nothing). agent.requests records what it was asked.
local function setup(opts)
  opts = opts or {}
  local broker = Broker.new()
  local now = { t = 1000 }
  local function link(id) return Link.new({ connect = broker.connect, client_id = id, keepalive = 60 }) end
  local mqtt = assert(Client.new({ link = link("panel"), clock = function() return now.t end }))
  local agent_client = assert(Client.new({ link = link("agent"), clock = function() return now.t end }))
  local agent = { requests = {}, answer = opts.answer, held = {} }
  agent_client:subscribe("ai-wright/home/agent/request", 1)
  local camera = Fixture.fake_snapshot()
  local program = Fixture.setup({ now = 1000, library = {
    camera = { cameras = { site = { url = "rtsp://example/sub", width = 640, height = 360 } }, snapshot = camera.fn },
    mqtt = { client = mqtt, program = "home", instance = "panel", encoder = Fixture.fake_encoder(), max_bytes = opts.max_bytes },
  } })
  program.broker, program.mqtt, program.agent = broker, mqtt, agent
  -- One frame: both clients read the network; the program feeds its messages to the engine (as
  -- it does for rules), the agent answers; then the engine ticks.
  function program.frame(dt)
    for _ = 1, 3 do
      for _, e in ipairs(mqtt:receive()) do
        if e.type == "message" then program.engine:feed({ type = "mqtt", topic = e.topic, payload = e.payload }) end
      end
      for _, e in ipairs(agent_client:receive()) do
        if e.type == "message" then
          local request = json.decode(e.payload)
          agent.requests[#agent.requests + 1] = request
          local reply = agent.answer and agent.answer(request, agent)
          if reply then agent_client:publish(request.reply_to, json.encode(reply), { qos = 1 }) end
        end
      end
    end
    program.now = program.now + (dt or 0)
    now.t = program.now
    program.engine:tick()
  end
  function agent.send(topic, reply) agent_client:publish(topic, json.encode(reply), { qos = 1 }) end
  program.frame()                                      -- connect, subscribe
  return program
end

local function problems_text(problems)
  local out = {}
  for _, p in ipairs(problems or {}) do out[#out + 1] = p.message end
  return table.concat(out, "; ")
end

return function(t)
  t.test("mqtt.request publishes with an id and a reply topic, and takes the matching reply", function()
    local program = setup({ answer = function(request)
      return { v = 1, id = request.id, ok = true, echo = request.body or request.ask }
    end })
    local count, problems = program.engine:load({ Fixture.button_flow("req", {
      { id = "ask", ["do"] = "mqtt.request", with = { topic = "ai-wright/home/agent/request", payload = { ask = "{{fact.id}}" }, timeout = 5 } },
      { id = "say", ["do"] = "ui.notify", with = { text = "got {{steps.ask.data.echo}} as {{steps.ask.id}}" } },
    }) })
    t.eq(count, 1, problems_text(problems))
    program.press("req")
    for _ = 1, 3 do program.frame(0.1) end
    local run = program.engine:latest("req")
    t.eq(run.status, "ok")
    t.eq(program.display:latest_toast().text, "got req as panel-1")
    t.eq(program.agent.requests[1].reply_to, "ai-wright/home/agent/reply/panel")
    t.eq(program.agent.requests[1].id, "panel-1")
    t.ok(run.outputs.ask.latency >= 0 and run.outputs.ask.latency < 1, "latency " .. tostring(run.outputs.ask.latency))
  end)

  t.test("an agent that never answers: timeout, then on_error", function()
    local program = setup({ answer = function() return nil end })
    program.engine:load({ Fixture.button_flow("silent", {
      { id = "ask", ["do"] = "agent.ask", with = { prompt = "Anyone there?", timeout = 2 } },
    }, { on_error = { { id = "e", ["do"] = "ui.notify", with = { text = "{{error.code}}: {{error.message}}" } } } }) })
    program.press("silent")
    program.frame(1)
    t.eq(program.engine:latest("silent").status, "running")
    t.eq(#program.agent.requests, 1)
    program.frame(1); program.frame(0.1)
    t.eq(program.engine:latest("silent").status, "failed")
    t.eq(program.display:latest_toast().text, "timeout: no reply on ai-wright/home/agent/reply/panel in 2 s")
  end)

  t.test("two requests in flight are matched by id, answered out of order", function()
    local program = setup({ answer = function(request, agent) agent.held[#agent.held + 1] = request end })
    local flow = Fixture.button_flow("two", {
      { id = "ask", ["do"] = "agent.ask", with = { prompt = "{{fact.q}}" } },
      { id = "log", ["do"] = "echo", with = { q = "{{fact.q}}", a = "{{steps.ask.text}}" } },
    }, { concurrency = "parallel" })
    flow.when[1].match = nil
    program.engine:load({ flow })
    program.engine:feed({ type = "ui", q = "first" })
    program.engine:feed({ type = "ui", q = "second" })
    program.frame(0.1)
    t.eq(#program.agent.held, 2)
    local first, second = program.agent.held[1], program.agent.held[2]
    t.eq(first.prompt, "first"); t.eq(second.prompt, "second")
    t.ok(first.id ~= second.id, "two ids")
    -- answer the second first, with a stray reply for an unknown id in between
    program.agent.send(second.reply_to, { v = 1, id = second.id, ok = true, text = "two" })
    program.agent.send(second.reply_to, { v = 1, id = "someone-else", ok = true, text = "stray" })
    program.agent.send(first.reply_to, { v = 1, id = first.id, ok = true, text = "one" })
    for _ = 1, 3 do program.frame(0.1) end
    local runs = program.engine:runs("two")
    t.eq(runs[1].status, "ok"); t.eq(runs[2].status, "ok")
    t.eq(program.engine:get_run(runs[1].id).outputs.log.a, "one")
    t.eq(program.engine:get_run(runs[2].id).outputs.log.a, "two")
  end)

  t.test("the site with agent.ask: the same flow, another brain", function()
    local program = setup({ answer = function(request, agent)
      agent.held[#agent.held + 1] = request
    end })
    local flow = copy(site)
    flow.steps[2]["do"] = "agent.ask"
    local count, problems = program.engine:load({ flow })
    t.eq(count, 1, problems_text(problems))
    program.press("site")
    program.frame(0.1)
    local request = program.agent.held[1]
    t.eq(request.v, 1); t.eq(request.kind, "ask")
    t.eq(request.prompt, "Is the site clear? Answer yes or no, then one sentence.")
    t.eq(request.images[1].mime, "image/jpeg"); t.eq(request.images[1].data, "SlBFRw==")
    t.eq(request.images[1].width, 640)
    t.eq(request.timeout, 60); t.eq(request.deadline, 1060)
    -- a partial answer streams into the slot, then the final one arrives
    program.agent.send(request.reply_to, { v = 1, id = request.id, partial = true, text = "Yes." })
    program.frame(0.1)
    t.eq(program.display:get("site").text, "Yes.")
    t.eq(program.display:get("site").status, "streaming")
    program.agent.send(request.reply_to, { v = 1, id = request.id, ok = true, text = "Yes. The blue car is home." })
    for _ = 1, 3 do program.frame(0.1) end
    t.eq(program.engine:latest("site").status, "ok")
    t.eq(program.display:get("site").text, "Yes. The blue car is home.")
    t.eq(program.display:latest_toast().text, "Yes. The blue car is home.")
  end)

  t.test("an agent's refusal and an image over the limit are errors with reasons", function()
    local program = setup({ answer = function(request)
      return { v = 1, id = request.id, ok = false, error = { code = "busy", message = "the agent is busy" } }
    end })
    program.engine:load({ Fixture.button_flow("no", { { id = "ask", ["do"] = "agent.ask", with = { prompt = "hi" } } }) })
    program.press("no")
    for _ = 1, 3 do program.frame(0.1) end
    local run = program.engine:latest("no")
    t.eq(run.status, "failed"); t.eq(run.error.code, "busy"); t.eq(run.error.message, "the agent is busy")

    local small = setup({ max_bytes = 4 })
    local flow = copy(site)
    flow.steps[2]["do"] = "agent.ask"
    small.engine:load({ flow })
    small.press("site")
    small.frame(0.1)
    t.eq(small.engine:latest("site").error.code, "too_large")
    t.contains(small.display:latest_toast().text, "over the limit of 4: ask for a smaller width or a lower quality")
    t.eq(#small.agent.requests, 0, "nothing was sent")
  end)

  t.test("mqtt.publish sends text or JSON", function()
    local program = setup()
    program.engine:load({ Fixture.button_flow("pub", {
      { id = "a", ["do"] = "mqtt.publish", with = { topic = "home/hall/light/set", payload = "ON" } },
      { id = "b", ["do"] = "mqtt.publish", with = { topic = "home/log", payload = { who = "{{fact.id}}" } } } }) })
    program.press("pub")
    program.frame(0.1)
    local sent = {}
    for _, p in ipairs(program.broker.published) do sent[#sent + 1] = p.topic .. "=" .. p.payload end
    t.contains(table.concat(sent, " "), "home/hall/light/set=ON")
    t.contains(table.concat(sent, " "), 'home/log={"who":"pub"}')
  end)
end
