-- The LLM program's screen and chat with no window and no network: the kit talks to a fake transport, and
-- Testkit.screen draws modules/program/ui.lua on the headless backend.
local json = require("modules.core.json")
local Testkit = require("modules.core.dev.testkit")
local LLM = require("modules.llm")
local Panel = require("modules.llm.ui.providers")
local Transport = require("modules.llm.transport")
local Chat = require("modules.program.chat")
local View = require("modules.program.ui")

local function reply(text)
  return { status = 200, body = json.encode({ choices = { { finish_reason = "stop",
    message = { role = "assistant", content = text } } }, usage = { prompt_tokens = 3, completion_tokens = 2 } }) }
end

-- A kit kept in memory: no save directory, no keychain, no network.
local function kit_with(script, provider)
  local kit = LLM.setup({ providers = LLM.Providers.new(), transport = Transport.fake(script or {}),
    credentials = LLM.Credentials.new({ backends = { LLM.Credentials.memory() } }) })
  if provider then kit.providers:from_preset("llamacpp", { base_url = "http://10.0.0.5:8080/v1", model = "local" }) end
  return kit
end

local function open(kit)
  local program = { kit = kit, chat = Chat.new({ kit = kit }), panel = Panel.new({ kit = kit }),
    page = kit.providers:default() and "chat" or "settings" }
  local screen = Testkit.screen(function(ui, state)
    state.panel:update()
    state.chat:update()
    View.draw(ui, ui:root(), state)
  end, { program = program })
  return screen.frame()
end

return function(t)
  t.test("nothing on the screen can crash it, with no provider or with one", function()
    for _, provider in ipairs({ false, true }) do
      local result = Testkit.exercise(open(kit_with(function() return reply("Hi.") end, provider)), { rounds = 3 })
      t.ok(result.ok, result.message)
      t.eq(result.unnamed, 0, "a control without an id cannot be driven or tested")
    end
  end)

  t.test("with no provider it opens on the settings screen, and the chat waits for one", function()
    local screen = open(kit_with())
    t.ok(screen.bot:find("#llm:providers:add"), "the settings screen is shown")
    t.ok(screen.bot:check("#program:chat", { disabled = true }), "no provider, no chat")
    t.ok(not screen.bot:find("#chat:input"), "no chat field yet")
    screen.bot:click("#llm:providers:add")
    screen.frame()
    t.ok(screen.bot:check("#program:chat", { disabled = false }), "a provider was added")
    screen.bot:click("#program:chat")
    screen.frame()
    t.ok(screen.bot:find("#chat:input"), "the chat is shown")
  end)

  t.test("a message goes to the default provider and its reply is shown", function()
    local kit = kit_with({ reply("Hello, human.") }, true)
    local screen = open(kit)
    screen.bot:click("#chat:input")
    screen.bot:type("Hello")
    screen.bot:click("#chat:send")
    screen.frame(2)
    t.eq(kit.transport.requests[1].url, "http://10.0.0.5:8080/v1/chat/completions")
    t.ok(screen.bot:check("#chat:line:1", { value = "You: Hello" }))
    t.ok(screen.bot:check("#chat:line:2", { value = "Model: Hello, human." }))
    t.eq(screen.program.chat.input, "", "the field is emptied")
    t.eq(#screen.program.chat.history, 2)
  end)

  t.test("a failed request is shown as an error, and the question can be asked again", function()
    local chat = Chat.new({ kit = kit_with({ { status = 401, body = "unauthorized" } }, true) })
    t.eq(chat:send("Hi"), true)
    chat:update()
    t.eq(chat.lines[2].who, "error")
    t.eq(#chat.history, 0)
    t.eq(chat:busy(), false)
  end)

  t.test("nothing is sent without a provider or without words", function()
    local chat = Chat.new({ kit = kit_with() })
    local ok, why = chat:send("Hi")
    t.eq(ok, false); t.contains(why, "no provider")
    ok, why = Chat.new({ kit = kit_with(nil, true) }):send("   ")
    t.eq(ok, false); t.eq(why, "nothing to send")
  end)
end
