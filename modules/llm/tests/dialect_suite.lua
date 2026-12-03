-- Messages, the stream parser and the two wire dialects: pure functions over data.
local json = require("modules.core.json")
local Message = require("modules.llm.message")
local SSE = require("modules.llm.sse")
local OpenAI = require("modules.llm.dialects.openai")
local Anthropic = require("modules.llm.dialects.anthropic")

local PROVIDER = { id = "lan", dialect = "openai", base_url = "http://10.0.0.5:8080/v1", model = "local-model" }

return function(t)
  t.test("messages are built from strings and parts, and checked", function()
    local message = Message.user("look at this", Message.image("image/png", "QUJD"))
    t.eq(#message.content, 2)
    t.eq(Message.text_of(message), "look at this")
    t.eq(Message.has_image(message), true)
    t.eq(Message.check(message), true)
    local ok, why = Message.check({ role = "wizard", content = {} })
    t.eq(ok, false); t.contains(why, "wizard")
    ok, why = Message.check({ role = "user", content = { { type = "image" } } })
    t.contains(why, "image needs")
    t.eq(Message.mime_for("shots/Frame.JPG"), "image/jpeg")
    t.eq(Message.mime_for("notes.txt"), nil)
    t.eq(Message.summary(message).content[2].bytes, 4, "a summary keeps the size of an image, not its data")
    t.eq(Message.summary(message).content[2].data, nil)
  end)

  t.test("the stream parser survives any cut of the bytes", function()
    local stream = 'data: {"a":1}\n\n: keep-alive\n\nevent: ping\ndata: one\ndata: two\n\ndata: [DONE]\n\n'
    for size = 1, 7 do
      local parser, events = SSE.new(), {}
      for at = 1, #stream, size do
        for _, event in ipairs(parser:feed(stream:sub(at, at + size - 1))) do events[#events + 1] = event end
      end
      t.eq(#events, 3, "chunk size " .. size)
      t.eq(events[1].data, '{"a":1}')
      t.eq(events[2].event, "ping"); t.eq(events[2].data, "one\ntwo")
      t.eq(events[3].data, "[DONE]")
    end
    local parser = SSE.new()
    parser:feed("data: tail\r\n")
    t.eq(parser:finish()[1].data, "tail", "an event without its blank line still counts at the end")
  end)

  t.test("openai: a request carries text, an image, tools and the key in one header", function()
    local wire = OpenAI.request(PROVIDER, {
      messages = { Message.system("Be brief."), Message.user("What is this?", Message.image("image/png", "QUJD")) },
      tools = { { name = "roll", description = "Roll a die.", parameters = { type = "object", properties = json.object() } } },
      stream = true, max_tokens = 64,
    }, "sk-secret")
    t.eq(wire.method, "POST"); t.eq(wire.path, "/chat/completions")
    t.eq(wire.headers.Authorization, "Bearer sk-secret")
    t.eq(wire.body.model, "local-model")
    t.eq(wire.body.messages[1].content, "Be brief.", "text-only content is a plain string")
    t.eq(wire.body.messages[2].content[2].image_url.url, "data:image/png;base64,QUJD")
    t.eq(wire.body.tools[1]["function"].name, "roll")
    local encoded = json.encode(wire.body)
    t.contains(encoded, '"properties":{}', "an empty schema object stays an object")
    t.eq(encoded:find("sk-secret", 1, true), nil, "the key is not in the body")
    t.eq(OpenAI.request(PROVIDER, { messages = {} }).headers.Authorization, nil, "no key, no header")
  end)

  t.test("openai: tool calls go out and come back with their arguments", function()
    local history = {
      Message.user("Roll."),
      Message.assistant(Message.tool_call("c1", "roll", {})),
      Message.tool({ Message.tool_result("c1", "roll", { value = 4 }) }),
    }
    local wire = OpenAI.messages(history)
    t.eq(wire[2].tool_calls[1]["function"].arguments, "{}", "no arguments is an empty object, not an empty array")
    t.eq(wire[3].role, "tool"); t.eq(wire[3].tool_call_id, "c1"); t.eq(wire[3].content, '{"value":4}')
    local reply = OpenAI.response(json.decode([[{"choices":[{"finish_reason":"tool_calls","message":{"role":"assistant",
      "content":null,"tool_calls":[{"id":"c9","type":"function","function":{"name":"give","arguments":"{\"item\":\"potion\",\"count\":2}"}}]}}],
      "usage":{"prompt_tokens":12,"completion_tokens":7}}]]))
    t.eq(reply.finish, "tool_calls")
    local call = Message.tool_calls(reply.message)[1]
    t.eq(call.name, "give"); t.eq(call.arguments.count, 2)
    t.eq(reply.usage.input, 12); t.eq(reply.usage.output, 7)
  end)

  t.test("openai: errors and malformed replies are data", function()
    local reply, err = OpenAI.response(json.decode('{"error":{"message":"model not found","type":"invalid_request_error"}}'), 404)
    t.eq(reply, nil); t.eq(err.message, "model not found"); t.eq(err.status, 404)
    reply, err = OpenAI.response({})
    t.eq(err.code, "bad_response")
    reply, err = OpenAI.response(json.decode('{"choices":[{"message":{"tool_calls":[{"id":"x","function":{"name":"f","arguments":"{oops"}}]}}]}'))
    t.eq(err.code, "bad_tool_call")
  end)

  t.test("openai: a stream folds into the same reply, with text deltas on the way", function()
    local state, text = OpenAI.stream_new(), {}
    local chunks = {
      '{"choices":[{"delta":{"role":"assistant","content":"Hel"}}]}',
      '{"choices":[{"delta":{"content":"lo"}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"give","arguments":"{\\"item\\":"}}]}}]}',
      '{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"potion\\"}"}}]}}]}',
      '{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}',
      '{"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":9}}',
    }
    for _, data in ipairs(chunks) do
      for _, delta in ipairs(OpenAI.stream_event(state, data)) do text[#text + 1] = delta.text end
    end
    local _, done = OpenAI.stream_event(state, "[DONE]")
    t.eq(done, true)
    t.eq(table.concat(text), "Hello")
    local reply = OpenAI.stream_finish(state)
    t.eq(Message.text_of(reply.message), "Hello")
    t.eq(Message.tool_calls(reply.message)[1].arguments.item, "potion")
    t.eq(reply.finish, "tool_calls"); t.eq(reply.usage.output, 9)
    local _, err = OpenAI.stream_event(OpenAI.stream_new(), '{"error":{"message":"overloaded"}}')
    t.eq(err.message, "overloaded")
    t.eq(#OpenAI.stream_event(OpenAI.stream_new(), "not json"), 0, "noise in a stream is ignored, not fatal")
  end)

  t.test("openai: model lists are read from either common shape", function()
    t.eq(table.concat(OpenAI.models_response({ data = { { id = "b" }, { id = "a" } } }), ","), "a,b")
    t.eq(table.concat(OpenAI.models_response({ models = { { name = "llama3" } } }), ","), "llama3")
    t.eq(#OpenAI.models_response("nonsense"), 0)
  end)

  t.test("anthropic: system is separate, blocks carry images and tools, the key has its own header", function()
    local provider = { id = "claude", dialect = "anthropic", base_url = "https://api.anthropic.com/v1", model = "m" }
    local wire = Anthropic.request(provider, {
      messages = {
        Message.system("Be brief."), Message.user("See", Message.image("image/jpeg", "QUJD")),
        Message.assistant("ok", Message.tool_call("t1", "roll", {})),
        Message.tool({ Message.tool_result("t1", "roll", { value = 2 }) }),
      },
      tools = { { name = "roll", description = "Roll." } },
    }, "sk-ant")
    t.eq(wire.path, "/messages"); t.eq(wire.headers["x-api-key"], "sk-ant"); t.eq(wire.headers.Authorization, nil)
    t.eq(wire.body.system, "Be brief."); t.eq(#wire.body.messages, 3)
    t.eq(wire.body.messages[1].content[2].source.media_type, "image/jpeg")
    t.eq(wire.body.messages[2].content[2].type, "tool_use")
    t.eq(wire.body.messages[3].role, "user"); t.eq(wire.body.messages[3].content[1].tool_use_id, "t1")
    t.ok(wire.body.max_tokens > 0, "this API requires max_tokens")
    t.contains(json.encode(wire.body), '"input":{}')
  end)

  t.test("anthropic: replies and streams become the same neutral reply", function()
    local reply = Anthropic.response(json.decode([[{"content":[{"type":"text","text":"Rolling."},
      {"type":"tool_use","id":"t1","name":"roll","input":{"sides":6}}],"stop_reason":"tool_use","usage":{"input_tokens":3,"output_tokens":4}}]]))
    t.eq(reply.finish, "tool_calls"); t.eq(Message.tool_calls(reply.message)[1].arguments.sides, 6)
    local state, text = Anthropic.stream_new(), {}
    for _, data in ipairs({
      '{"type":"message_start","message":{"usage":{"input_tokens":3}}}',
      '{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}',
      '{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi "}}',
      '{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"there"}}',
      '{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t2","name":"roll"}}',
      '{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"sides\\":"}}',
      '{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"20}"}}',
      '{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":11}}',
    }) do
      for _, delta in ipairs(Anthropic.stream_event(state, data)) do text[#text + 1] = delta.text end
    end
    local _, done = Anthropic.stream_event(state, '{"type":"message_stop"}')
    t.eq(done, true); t.eq(table.concat(text), "Hi there")
    local streamed = Anthropic.stream_finish(state)
    t.eq(Message.tool_calls(streamed.message)[1].arguments.sides, 20)
    t.eq(streamed.usage.input, 3); t.eq(streamed.usage.output, 11)
    local _, err = Anthropic.response(json.decode('{"type":"error","error":{"type":"authentication_error","message":"bad key"}}'), 401)
    t.eq(err.code, "authentication_error")
  end)
end
