-- The client against the fake transport: no thread, no network, every path.
local json = require("modules.core.json")
local Client = require("modules.llm.client")
local Message = require("modules.llm.message")
local Transport = require("modules.llm.transport")

local PROVIDER = { id = "lan", dialect = "openai", base_url = "http://10.0.0.5:8080/v1", model = "local" }

local function reply_json(text)
  return { status = 200, body = json.encode({ choices = { { finish_reason = "stop", message = { role = "assistant", content = text } } },
    usage = { prompt_tokens = 4, completion_tokens = 2 } }) }
end

local function stream(pieces)
  local chunks = {}
  for index, piece in ipairs(pieces) do
    chunks[index] = "data: " .. json.encode({ choices = { { delta = { content = piece } } } }) .. "\n\n"
  end
  chunks[#chunks + 1] = 'data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":3,"completion_tokens":5}}\n\n'
  chunks[#chunks + 1] = "data: [DONE]\n\n"
  return chunks
end

return function(t)
  t.test("chat returns at once and finishes on update", function()
    local fake = Transport.fake({ reply_json("Blue.") })
    local client = Client.new({ provider = PROVIDER, transport = fake })
    local handle = client:chat({ messages = { Message.user("A colour?") } })
    t.eq(handle.done, false, "nothing is finished inside chat")
    t.eq(client:busy(), true)
    client:update()
    t.eq(handle.ok, true)
    t.eq(Message.text_of(handle.response.message), "Blue.")
    t.eq(handle.text, "Blue.")
    t.eq(fake.requests[1].url, "http://10.0.0.5:8080/v1/chat/completions")
    t.eq(fake.requests[1].method, "POST")
    t.eq(client:usage().input, 4); t.eq(client:usage().requests, 1)
    t.eq(client:busy(), false)
  end)

  t.test("a stream delivers text as it arrives and folds into one reply", function()
    local client = Client.new({ provider = PROVIDER, transport = Transport.fake({ { status = 200, chunks = stream({ "Red, ", "green, ", "blue." }) } }) })
    local seen = {}
    local handle = client:chat({ messages = { Message.user("Three colours?") }, stream = true,
      on_delta = function(delta) seen[#seen + 1] = delta.text end })
    client:update()
    t.eq(table.concat(seen, "|"), "Red, |green, |blue.")
    t.eq(handle.text, "Red, green, blue.")
    t.eq(Message.text_of(handle.response.message), "Red, green, blue.")
    t.eq(handle.response.usage.output, 5)
  end)

  t.test("a server that ignores `stream` and answers whole is still understood", function()
    local client = Client.new({ provider = PROVIDER, transport = Transport.fake({ reply_json("Whole.") }) })
    local handle = client:chat({ messages = { Message.user("?") }, stream = true })
    client:update()
    t.eq(handle.ok, true); t.eq(handle.text, "Whole.")
  end)

  t.test("429 and 5xx are retried a bounded number of times, with a growing delay", function()
    local time = 0
    local fake = Transport.fake({ { status = 503, body = "busy" }, { status = 429, body = "slow down" }, reply_json("Finally.") })
    local client = Client.new({ provider = PROVIDER, transport = fake, retries = 2, retry_delay = 1, clock = function() return time end })
    local handle = client:chat({ messages = { Message.user("?") } })
    client:update()
    t.eq(handle.done, false); t.eq(#fake.requests, 1)
    time = 0.5; client:update()
    t.eq(#fake.requests, 1, "not before the delay")
    time = 1.1; client:update(); client:update()
    t.eq(#fake.requests, 2)
    time = 2; client:update()
    t.eq(#fake.requests, 2, "the second delay is longer")
    time = 3.2; client:update(); client:update()
    t.eq(handle.ok, true); t.eq(handle.attempts, 3)

    local stubborn = Transport.fake(function() return { status = 500, body = "no" } end)
    local limited = Client.new({ provider = PROVIDER, transport = stubborn, retries = 1, retry_delay = 0 })
    local failed = limited:chat({ messages = { Message.user("?") } })
    for _ = 1, 6 do limited:update() end
    t.eq(failed.ok, false); t.eq(failed.error.code, "http_500"); t.eq(#stubborn.requests, 2)
  end)

  t.test("a 4xx is not retried, and its provider message is the error", function()
    local fake = Transport.fake({ { status = 404, body = '{"error":{"message":"model not found","type":"not_found"}}' } })
    local client = Client.new({ provider = PROVIDER, transport = fake })
    local handle = client:chat({ messages = { Message.user("?") } })
    client:update(); client:update()
    t.eq(handle.error.code, "not_found"); t.eq(handle.error.message, "model not found"); t.eq(handle.error.status, 404)
    t.eq(#fake.requests, 1)
  end)

  t.test("network failures, bad JSON and a missing transport are errors with codes", function()
    local refused = Client.new({ provider = PROVIDER, transport = Transport.fake({ { status = 0, error = "connection refused" } }), retries = 0 })
    local a = refused:chat({ messages = { Message.user("?") } })
    refused:update()
    t.eq(a.error.code, "network"); t.contains(a.error.message, "refused")
    local garbled = Client.new({ provider = PROVIDER, transport = Transport.fake({ { status = 200, body = "<html>proxy</html>" } }) })
    local b = garbled:chat({ messages = { Message.user("?") } })
    garbled:update()
    t.eq(b.error.code, "bad_response")
    local nowhere = Client.new({ provider = { id = "x", dialect = "openai", base_url = "ftp://nope/v1" } })
    local c = nowhere:chat({ messages = { Message.user("?") } })
    t.eq(c.done, true); t.eq(c.error.code, "no_transport")
    local no_jobs = Client.new({ provider = PROVIDER, transport = "socket" })
    t.eq(no_jobs:chat({ messages = {} }).error.code, "no_jobs")
  end)

  t.test("cancel ends a request that is waiting to retry", function()
    local client = Client.new({ provider = PROVIDER, transport = Transport.fake({ { status = 503 } }), retry_delay = 100 })
    local handle = client:chat({ messages = { Message.user("?") } })
    client:update()
    t.eq(client:cancel(handle), true)
    t.eq(handle.error.code, "cancelled")
    t.eq(client:cancel(handle), false)
    client:update()
    t.eq(client:busy(), false)
  end)

  t.test("models lists what the server has: the connection test", function()
    local fake = Transport.fake({ { status = 200, body = '{"data":[{"id":"qwen"},{"id":"llama"}]}' } })
    local client = Client.new({ provider = PROVIDER, transport = fake })
    local handle = client:models()
    client:update()
    t.eq(table.concat(handle.response, ","), "llama,qwen")
    t.eq(fake.requests[1].method, "GET"); t.eq(fake.requests[1].url, "http://10.0.0.5:8080/v1/models")
    t.eq(fake.requests[1].body, nil)
  end)

  t.test("the transport picks by URL, and the curl config keeps secrets off the command line", function()
    t.eq(Transport.pick("http://10.0.0.5:8080/v1", { socket = true, curl = true }), "socket")
    t.eq(Transport.pick("https://api.example/v1", { socket = true, curl = true }), "curl")
    t.eq(Transport.pick("https://api.example/v1", { socket = true, https = true }), "https")
    local name, why = Transport.pick("https://api.example/v1", { socket = true })
    t.eq(name, nil); t.contains(why, "HTTPS needs")
    local config = Transport.curl_config({ url = "https://h/v1/x", method = "POST", headers = { Authorization = 'Bearer a"b' }, timeout = 30 }, "/tmp/b")
    t.contains(config, 'header = "Authorization: Bearer a\\"b"')
    t.contains(config, 'data-binary = "@/tmp/b"')
    t.contains(config, "max-time = 30")
    t.eq(Transport.run({ transport = "carrier-pigeon" }).error, "unknown transport: carrier-pigeon")
  end)

  t.test("a real request to a server, when one is offered", function()
    local url = os.getenv("AI_WRIGHT_LLM_TEST_URL")
    if not url or url == "" then t.skip("set AI_WRIGHT_LLM_TEST_URL (and AI_WRIGHT_LLM_TEST_MODEL) to run against a real server") end
    local Jobs = require("modules.core.jobs")
    local jobs = Jobs.new({ threads = 1 })
    local client = Client.new({ provider = { id = "live", dialect = "openai", base_url = url, model = os.getenv("AI_WRIGHT_LLM_TEST_MODEL") or "default" }, jobs = jobs })
    local seen = {}
    local handle = client:chat({ messages = { Message.user("Reply with the single word: ready") }, stream = true, max_tokens = 16,
      on_delta = function(delta) seen[#seen + 1] = delta.text end })
    local started = love.timer.getTime()
    while not handle.done and love.timer.getTime() - started < 60 do client:update(); love.timer.sleep(0.01) end
    jobs:shutdown()
    t.ok(handle.done, "no answer in 60 s")
    t.ok(handle.ok, handle.error and (handle.error.code .. ": " .. handle.error.message))
    t.ok(#handle.text > 0)
  end)
end
